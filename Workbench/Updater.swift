import AppKit
import Security

/// Why an update could not be checked or installed. Nothing on disk changes.
enum UpdateError: LocalizedError, Equatable {
    case noDMG, noApp, notSigned
    case versionMismatch(found: String, expected: String)
    case commandFailed(String)
    case badStatus(Int)

    var errorDescription: String? {
        switch self {
        case .noDMG: L10n.updateErrorNoDMG
        case .noApp: L10n.updateErrorNoApp
        case .notSigned: L10n.updateErrorNotSigned
        case .versionMismatch(let found, let expected): L10n.updateErrorVersion(found: found, expected: expected)
        case .commandFailed(let tool): L10n.updateErrorCommand(tool)
        case .badStatus(let status): L10n.updateErrorStatus(status)
        }
    }

    /// What to do next: a bad release needs a new release, and anything else
    /// may work on a later try.
    var hint: String {
        switch self {
        case .noDMG, .noApp, .notSigned, .versionMismatch: L10n.updateReleaseHint
        case .commandFailed, .badStatus: L10n.updateRetryHint
        }
    }
}

/// An app copied out of the DMG and verified, waiting for Workbench to quit.
struct StagedUpdate {
    let app: URL
    let temporaryFolder: URL
    let version: String
}

/// A release of Workbench on GitHub, as the releases API lists it.
struct GitHubRelease: Decodable, Equatable {
    struct Asset: Decodable, Equatable {
        let name: String
        let browserDownloadURL: URL

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }

    let tagName: String
    let draft: Bool
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case draft, assets
    }

    /// The tag without its leading `v`: `v0.5.0` is `0.5.0`.
    var version: String { tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName }

    /// The release's DMG, which holds the app.
    var dmg: Asset? { assets.first { $0.name.hasSuffix(".dmg") } }
}

/// Updates from the GitHub releases of `craigmdennis/agent-workbench`
/// (spec `2026-12-02-update-from-github-design.md`).
enum Updater {
    /// Every Workbench release is a pre-release, so the update comes from the
    /// list; GitHub's "latest release" skips pre-releases.
    static let releasesURL = URL(
        string: "https://api.github.com/repos/craigmdennis/agent-workbench/releases?per_page=10"
    )!

    /// Compares each run of digits as a number, so 0.10.0 is newer than 0.9.0.
    static func isNewer(_ version: String, than current: String) -> Bool {
        version.compare(current, options: .numeric) == .orderedDescending
    }

    /// The newest release that is not a draft, has a DMG and a version for a
    /// tag, when it is newer than `current`.
    static func newestUpdate(in releases: [GitHubRelease], current: String) -> GitHubRelease? {
        let candidates = releases.filter {
            !$0.draft && $0.dmg != nil && $0.version.wholeMatch(of: /\d+(\.\d+)*/) != nil
        }
        guard let newest = candidates.max(by: { isNewer($1.version, than: $0.version) }),
            isNewer(newest.version, than: current)
        else { return nil }
        return newest
    }

    // MARK: - Download, mount and verify

    /// The requirement every installed app meets: Workbench, signed with
    /// Tungsten Design AB's Developer ID. The two field markers are Apple's
    /// Developer ID intermediate certificate and Developer ID Application leaf
    /// certificate, so the team's Apple Development certificates fail.
    static let requirement =
        #"anchor apple generic and identifier "com.workbench.Workbench" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "C56P94M635""#

    /// Workbench can replace itself only from a folder the person can write
    /// to, and never from a disk image or App Translocation.
    static func canReplace(appAt url: URL) -> Bool {
        let path = url.path
        return !path.hasPrefix("/Volumes/") && !path.contains("/AppTranslocation/")
            && FileManager.default.isWritableFile(atPath: url.deletingLastPathComponent().path)
    }

    /// Throws `.notSigned` unless the app meets `requirement`, and
    /// `.versionMismatch` unless its version is `version`.
    static func verify(appAt url: URL, version: String) throws {
        var code: SecStaticCode?
        var requirementRef: SecRequirement?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
            SecRequirementCreateWithString(requirement as CFString, [], &requirementRef) == errSecSuccess,
            let requirementRef,
            SecStaticCodeCheckValidity(
                code,
                SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate),
                requirementRef
            ) == errSecSuccess
        else { throw UpdateError.notSigned }
        let found = Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        guard found == version else { throw UpdateError.versionMismatch(found: found, expected: version) }
    }

    /// Downloads the release's DMG, copies the app out of it and verifies the
    /// copy. `progress` gets the download's fraction done, from 0 to 1, on a
    /// background queue. The temporary folder is on the installed app's disk;
    /// on any error, cancellation included, it is deleted and nothing else changes.
    static func stage(
        _ release: GitHubRelease,
        replacing installed: URL,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> StagedUpdate {
        guard let dmg = release.dmg else { throw UpdateError.noDMG }
        let fm = FileManager.default
        let temp = try fm.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: installed,
            create: true
        )
        do {
            let (download, response) = try await URLSession.shared.download(
                from: dmg.browserDownloadURL,
                delegate: DownloadProgress(progress)
            )
            if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
                throw UpdateError.badStatus(status)
            }
            let image = temp.appending(path: dmg.name)
            try fm.moveItem(at: download, to: image)
            let mount = temp.appending(path: "mount")
            let staged = temp.appending(path: "staged/Workbench.app")
            // `diskutil image` replaces `hdiutil attach` and `detach`, which macOS 27 deprecates.
            try run(
                "/usr/sbin/diskutil",
                ["image", "attach", "--readOnly", "--nobrowse", "--mountPoint", mount.path, image.path],
                tool: "diskutil"
            )
            // `diskutil eject` finds the disk only by its real path: /private/var, never /var.
            let mountPath = (try? mount.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath) ?? mount.path
            defer { try? run("/usr/sbin/diskutil", ["eject", "force", mountPath], tool: "diskutil") }
            let mountedApp = mount.appending(path: "Workbench.app")
            guard fm.fileExists(atPath: mountedApp.path) else { throw UpdateError.noApp }
            try run("/usr/bin/ditto", [mountedApp.path, staged.path], tool: "ditto")
            try verify(appAt: staged, version: release.version)
            return StagedUpdate(app: staged, temporaryFolder: temp, version: release.version)
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
    }

    /// Runs a command to the end; a non-zero exit throws `.commandFailed(tool)`.
    private static func run(_ executable: String, _ arguments: [String], tool: String) throws {
        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError.commandFailed(tool) }
    }

    /// The quit confirmation's body, with a line for an update waiting to install.
    static func quitAlertBody(updateVersion: String?) -> String {
        guard let updateVersion else { return L10n.quitAlertBody }
        return L10n.quitAlertBody + "\n\n" + L10n.quitAlertUpdateNote(updateVersion)
    }

    // MARK: - Swap and reopen

    /// Arguments: Workbench's process ID, the installed app, the staged app and
    /// the temporary folder. It waits for Workbench to quit, for up to 60
    /// seconds, swaps the app, puts the old one back if the copy fails, and
    /// reopens Workbench. If the old app cannot be put back, it stops and
    /// keeps the backup in the temporary folder. It ignores the signals a
    /// logout sends. `OPEN` and `WAIT_SECONDS` exist for the tests; Workbench
    /// starts it with only `PATH` set.
    static let swapScript = """
        trap '' TERM HUP INT
        pid=$1 installed=$2 staged=$3 temp=$4
        tries=$(( ${WAIT_SECONDS:-60} * 10 ))
        while kill -0 "$pid" 2>/dev/null; do
          tries=$((tries - 1))
          [ "$tries" -le 0 ] && exit 1
          sleep 0.1
        done
        backup="$temp/backup.app"
        mv "$installed" "$backup" || exit 1
        if ! ditto "$staged" "$installed"; then
          { rm -rf "$installed" && mv "$backup" "$installed"; } || exit 1
        fi
        rm -rf "$temp"
        "${OPEN:-/usr/bin/open}" "$installed"
        """

    /// The swap script's process, not started.
    static func swapProcess(pid: Int32, installed: URL, staged: URL, temporaryFolder: URL) -> Process {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", swapScript, "sh", String(pid), installed.path, staged.path, temporaryFolder.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        return process
    }

    /// Starts the swap script and does not wait: it outlives Workbench.
    static func startSwap(pid: Int32, installed: URL, staged: URL, temporaryFolder: URL) throws {
        try swapProcess(pid: pid, installed: installed, staged: staged, temporaryFolder: temporaryFolder).run()
    }

    /// A quit for logout, restart or shutdown, which no confirmation blocks
    /// and during which no update installs.
    static func isSessionEnding(_ quitEvent: NSAppleEventDescriptor?) -> Bool {
        guard let quitEvent, quitEvent.eventID == AEEventID(kAEQuitApplication),
            let reason = quitEvent.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))?.enumCodeValue
        else { return false }
        return [kAEShutDown, kAERestart, kAEReallyLogOut].contains(reason)
    }

    /// The staged app may have changed since it was staged, so it passes the
    /// check again; the next launch offers an update the session's end skipped.
    static func shouldInstall(_ staged: StagedUpdate, sessionEnding: Bool) -> Bool {
        !sessionEnding && (try? verify(appAt: staged.app, version: staged.version)) != nil
    }
}

/// Passes a download task's fraction done to `report`, as the task's
/// `Progress` changes.
private final class DownloadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?

    init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted, options: [.new]) { [report] progress, _ in
            report(progress.fractionCompleted)
        }
    }
}

/// Runs the update check and its alerts. A launch check shows an alert only
/// for an update; a check from the menu also shows "newest version" and errors.
@MainActor
final class UpdateController {
    private var isChecking = false
    private var staged: StagedUpdate?

    /// The version of the update waiting to install as Workbench quits.
    var stagedVersion: String? { staged?.version }

    private var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    func check(userInitiated: Bool) async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        if let staged {
            // The person cancelled the quit confirmation after choosing Update.
            guard userInitiated else { return }
            let answer = await show(
                title: L10n.updateReadyTitle(staged.version),
                body: L10n.updateReadyBody(currentVersion),
                buttons: [L10n.updateNow, L10n.updateLater]
            )
            if answer == .alertFirstButtonReturn { NSApp.terminate(nil) }
            return
        }
        let release: GitHubRelease?
        do {
            let (data, response) = try await URLSession.shared.data(from: Updater.releasesURL)
            if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
                throw UpdateError.badStatus(status)
            }
            release = Updater.newestUpdate(
                in: try JSONDecoder().decode([GitHubRelease].self, from: data),
                current: currentVersion
            )
        } catch {
            if userInitiated { await show(title: L10n.updateCheckFailed, body: Self.body(for: error)) }
            return
        }
        guard let release else {
            if userInitiated { await show(title: L10n.updateNewest(currentVersion)) }
            return
        }
        let answer = await show(
            title: L10n.updateAvailableTitle(release.version),
            body: L10n.updateAvailableBody(currentVersion),
            buttons: [L10n.updateNow, L10n.updateLater]
        )
        guard answer == .alertFirstButtonReturn else { return }
        await update(to: release)
    }

    private func update(to release: GitHubRelease) async {
        let installed = Bundle.main.bundleURL
        guard Updater.canReplace(appAt: installed) else {
            await show(title: L10n.updateMoveTitle, body: L10n.updateMoveBody)
            return
        }
        let sheet = DownloadSheet(version: release.version)
        let download = Task {
            try await Updater.stage(release, replacing: installed) { fraction in
                DispatchQueue.main.async { MainActor.assumeIsolated { sheet.show(fraction) } }
            }
        }
        sheet.onCancel = { download.cancel() }
        sheet.present()
        let result = await download.result
        sheet.close()
        // Cancel during the copy or the check lets staging finish; its result is discarded.
        if download.isCancelled {
            if case .success(let update) = result { try? FileManager.default.removeItem(at: update.temporaryFolder) }
            return
        }
        switch result {
        case .success(let update):
            staged = update
            NSApp.terminate(nil)
        case .failure(let error):
            await show(title: L10n.updateFailed, body: Self.body(for: error))
        }
    }

    /// Called as Workbench quits. With no update staged, it does nothing.
    func installStagedUpdate() {
        guard let staged,
            Updater.shouldInstall(
                staged,
                sessionEnding: Updater.isSessionEnding(NSAppleEventManager.shared().currentAppleEvent)
            )
        else { return }
        try? Updater.startSwap(
            pid: ProcessInfo.processInfo.processIdentifier,
            installed: Bundle.main.bundleURL,
            staged: staged.app,
            temporaryFolder: staged.temporaryFolder
        )
    }

    /// The error, a blank line, then what to do next.
    private static func body(for error: Error) -> String {
        let hint = (error as? UpdateError)?.hint ?? L10n.updateRetryHint
        return error.localizedDescription + "\n\n" + hint
    }

    /// A sheet on the key window, or a modal alert when no window is visible,
    /// as the quit confirmation does.
    @discardableResult
    private func show(
        title: String,
        body: String? = nil,
        buttons: [String] = [L10n.ok]
    ) async -> NSApplication.ModalResponse {
        let alert = NSAlert()
        alert.messageText = title
        if let body { alert.informativeText = body }
        for button in buttons { alert.addButton(withTitle: button) }
        guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) else {
            return alert.runModal()
        }
        return await alert.beginSheetModal(for: window)
    }
}

/// The sheet that shows the download, then the copy and the check, with
/// Cancel. Without a visible window it is a window of its own.
@MainActor
private final class DownloadSheet: NSObject {
    private let alert = NSAlert()
    private let bar = NSProgressIndicator(frame: NSRect(x: 0, y: 0, width: 300, height: 20))
    private let version: String
    private var parent: NSWindow?
    private var isOpen = false
    var onCancel: () -> Void = {}

    init(version: String) {
        self.version = version
        super.init()
        alert.messageText = L10n.updateDownloadingTitle(version)
        alert.informativeText = L10n.updateProgressBody
        bar.isIndeterminate = false
        bar.minValue = 0
        bar.maxValue = 1
        bar.setAccessibilityLabel(L10n.updateDownloadProgressLabel)
        alert.accessoryView = bar
        let cancel = alert.addButton(withTitle: L10n.cancel)
        cancel.target = self
        cancel.action = #selector(cancel(_:))
    }

    func present() {
        alert.layout()
        isOpen = true
        if let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) {
            parent = window
            window.beginSheet(alert.window)
        } else {
            alert.window.center()
            alert.window.makeKeyAndOrderFront(nil)
        }
    }

    /// The download's fraction done; at 1 the sheet moves on to the check.
    func show(_ fraction: Double) {
        guard !bar.isIndeterminate else { return }
        bar.doubleValue = fraction
        guard fraction >= 1 else { return }
        alert.messageText = L10n.updateCheckingTitle(version)
        bar.setAccessibilityLabel(L10n.updateCheckingProgressLabel)
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        alert.layout()
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        if let parent { parent.endSheet(alert.window) } else { alert.window.orderOut(nil) }
    }

    @objc private func cancel(_ sender: Any?) {
        onCancel()
        close()
    }
}

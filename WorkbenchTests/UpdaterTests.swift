import AppKit
import Synchronization
import Testing

@testable import Workbench

/// Updates from GitHub releases: which release is the update.
struct UpdaterTests {
    private func release(_ tag: String, draft: Bool = false, dmg: Bool = true) -> GitHubRelease {
        let url = URL(string: "https://github.com/craigmdennis/agent-workbench/releases/download/\(tag)/Workbench.dmg")!
        let assets = dmg ? [GitHubRelease.Asset(name: "Workbench-\(tag).dmg", browserDownloadURL: url)] : []
        return GitHubRelease(tagName: tag, draft: draft, assets: assets)
    }

    // MARK: - Choosing the release

    @Test func `A higher version is newer, compared by number`() {
        #expect(Updater.isNewer("0.10.0", than: "0.9.0"))
        #expect(Updater.isNewer("0.5.1", than: "0.5.0"))
        #expect(!Updater.isNewer("0.5.0", than: "0.5.0"))
        #expect(!Updater.isNewer("0.4.1", than: "0.5.0"))
    }

    @Test func `The newest release with a DMG is the update`() {
        let releases = [release("v0.5.0"), release("v0.10.0"), release("v0.9.0")]
        #expect(Updater.newestUpdate(in: releases, current: "0.5.0")?.tagName == "v0.10.0")
    }

    @Test func `Drafts, releases without a DMG and tags that are not versions are skipped`() {
        let releases = [
            release("v0.9.0", draft: true), release("v0.8.0", dmg: false), release("nightly"), release("v0.6.0"),
        ]
        #expect(Updater.newestUpdate(in: releases, current: "0.5.0")?.tagName == "v0.6.0")
    }

    @Test func `No update when the newest release is the running version`() {
        #expect(Updater.newestUpdate(in: [release("v0.5.0"), release("v0.4.1")], current: "0.5.0") == nil)
    }

    @Test func `The GitHub answer decodes`() throws {
        let json =
            #"[{"tag_name":"v0.5.0","draft":false,"assets":[{"name":"Workbench-0.5.0.dmg","browser_download_url":"https://github.com/craigmdennis/agent-workbench/releases/download/v0.5.0/Workbench-0.5.0.dmg"}]}]"#
        let releases = try JSONDecoder().decode([GitHubRelease].self, from: Data(json.utf8))
        #expect(releases.first?.version == "0.5.0")
        #expect(releases.first?.dmg?.name == "Workbench-0.5.0.dmg")
    }

    // MARK: - Where the app runs, and what is installed

    @Test func `An app on a disk image or in App Translocation cannot be replaced`() {
        #expect(!Updater.canReplace(appAt: URL(filePath: "/Volumes/Workbench/Workbench.app")))
        #expect(!Updater.canReplace(appAt: URL(filePath: "/private/var/folders/x/AppTranslocation/y/d/Workbench.app")))
        #expect(!Updater.canReplace(appAt: URL(filePath: "/System/Applications/Calculator.app")))
    }

    @Test func `An app in a writable folder can be replaced`() throws {
        let app = FileManager.default.temporaryDirectory.appending(
            path: "UpdaterTests-\(UUID().uuidString)/Workbench.app"
        )
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        #expect(Updater.canReplace(appAt: app))
    }

    @Test func `An app signed by another team is rejected`() {
        #expect(throws: UpdateError.notSigned) {
            try Updater.verify(appAt: URL(filePath: "/System/Applications/Calculator.app"), version: "1.0")
        }
    }

    /// `Fixtures/AppleDevelopmentSigned.zip` holds a Workbench.app 9.9.9 that
    /// returns 0, signed with an Apple Development certificate of team C56P94M635.
    @Test func `An app signed with the team's Apple Development certificate is rejected`() throws {
        let zip = URL(filePath: #filePath).deletingLastPathComponent().appending(
            path: "Fixtures/AppleDevelopmentSigned.zip"
        )
        let folder = FileManager.default.temporaryDirectory.appending(path: "UpdaterTests-\(UUID().uuidString)")
        let unzip = Process()
        unzip.executableURL = URL(filePath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", zip.path, folder.path]
        try unzip.run()
        unzip.waitUntilExit()
        #expect(unzip.terminationStatus == 0)
        #expect(throws: UpdateError.notSigned) {
            try Updater.verify(appAt: folder.appending(path: "Workbench.app"), version: "9.9.9")
        }
    }

    /// A release 9.9.9 whose DMG holds an unsigned Workbench.app, and an
    /// installed app to replace, in a new folder. The DMG's name is unique,
    /// so a test can find its own image in `hdiutil info`.
    private func unsignedRelease() throws -> (release: GitHubRelease, installed: URL) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "UpdaterTests-\(UUID().uuidString)")
        let source = root.appending(path: "source/Workbench.app/Contents")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        let image = root.appending(path: "Workbench-\(UUID().uuidString).dmg")
        let create = Process()
        create.executableURL = URL(filePath: "/usr/bin/hdiutil")
        create.arguments = [
            "create", "-quiet", "-fs", "HFS+", "-srcfolder", root.appending(path: "source").path, image.path,
        ]
        try create.run()
        create.waitUntilExit()
        #expect(create.terminationStatus == 0)

        let installed = root.appending(path: "installed/Workbench.app")
        try fm.createDirectory(at: installed, withIntermediateDirectories: true)
        let release = GitHubRelease(
            tagName: "v9.9.9",
            draft: false,
            assets: [.init(name: image.lastPathComponent, browserDownloadURL: image)]
        )
        return (release, installed)
    }

    @Test func `The download reports its progress up to the whole file`() async throws {
        let (release, installed) = try unsignedRelease()
        let fractions = Mutex<[Double]>([])
        _ = try? await Updater.stage(release, replacing: installed) { fraction in
            fractions.withLock { $0.append(fraction) }
        }
        #expect(fractions.withLock { $0.last } == 1)
    }

    @Test(
        .disabled(
            if: ProcessInfo.processInfo.environment["WORKBENCH_CI"] != nil,
            "diskutil fails on the macos-26 CI runner: issue #47"
        )
    )
    func `A DMG whose app fails the check is detached`() async throws {
        let (release, installed) = try unsignedRelease()
        await #expect(throws: UpdateError.notSigned) {
            _ = try await Updater.stage(release, replacing: installed)
        }

        let info = Process()
        let pipe = Pipe()
        info.executableURL = URL(filePath: "/usr/bin/hdiutil")
        info.arguments = ["info"]
        info.standardOutput = pipe
        try info.run()
        let mounted = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        info.waitUntilExit()
        #expect(!mounted.contains(release.dmg!.name))
    }

    @Test func `The quit confirmation names a waiting update`() {
        #expect(Updater.quitAlertBody(updateVersion: nil) == L10n.quitAlertBody)
        #expect(
            Updater.quitAlertBody(updateVersion: "0.6.0") == L10n.quitAlertBody + "\n\n"
                + L10n.quitAlertUpdateNote("0.6.0")
        )
    }

    @Test func `A bad release asks to check the release, and a failed step asks to try again`() {
        #expect(UpdateError.notSigned.hint == L10n.updateReleaseHint)
        #expect(UpdateError.versionMismatch(found: "0.5.1", expected: "0.6.0").hint == L10n.updateReleaseHint)
        #expect(UpdateError.commandFailed("hdiutil").hint == L10n.updateRetryHint)
        #expect(UpdateError.badStatus(403).hint == L10n.updateRetryHint)
    }

    // MARK: - The swap script

    /// A folder with `installed/Workbench.app/old` and `temp/staged/Workbench.app/new`.
    /// Plain folders stand in for app bundles.
    private struct SwapFolders {
        let root: URL
        var installed: URL { root.appending(path: "installed/Workbench.app") }
        var temp: URL { root.appending(path: "temp") }
        var staged: URL { temp.appending(path: "staged/Workbench.app") }

        init() throws {
            root = FileManager.default.temporaryDirectory.appending(path: "UpdaterTests-\(UUID().uuidString)")
            let fm = FileManager.default
            try fm.createDirectory(at: installed, withIntermediateDirectories: true)
            try fm.createDirectory(at: staged, withIntermediateDirectories: true)
            try Data().write(to: installed.appending(path: "old"))
            try Data().write(to: staged.appending(path: "new"))
        }

        func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    }

    /// The process ID of a process that has exited.
    private func exitedPID() throws -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/true")
        try process.run()
        process.waitUntilExit()
        return process.processIdentifier
    }

    /// Runs the swap script to the end, with `open` replaced, and returns its exit status.
    private func runSwap(pid: Int32, installed: URL, staged: URL, temp: URL, waitSeconds: Int? = nil) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", Updater.swapScript, "sh", String(pid), installed.path, staged.path, temp.path]
        var environment = ProcessInfo.processInfo.environment
        environment["OPEN"] = "/usr/bin/true"
        if let waitSeconds { environment["WAIT_SECONDS"] = String(waitSeconds) }
        process.environment = environment
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    @Test func `The swap replaces the installed app and deletes the temporary folder`() throws {
        let folders = try SwapFolders()
        let status = try runSwap(
            pid: try exitedPID(),
            installed: folders.installed,
            staged: folders.staged,
            temp: folders.temp
        )
        #expect(status == 0)
        #expect(folders.exists(folders.installed.appending(path: "new")))
        #expect(!folders.exists(folders.installed.appending(path: "old")))
        #expect(!folders.exists(folders.temp))
    }

    @Test func `A failed copy puts the old app back`() throws {
        let folders = try SwapFolders()
        let missing = folders.temp.appending(path: "missing/Workbench.app")
        _ = try runSwap(pid: try exitedPID(), installed: folders.installed, staged: missing, temp: folders.temp)
        #expect(folders.exists(folders.installed.appending(path: "old")))
        #expect(!folders.exists(folders.installed.appending(path: "new")))
    }

    @Test func `The swap changes nothing while Workbench still runs`() throws {
        let folders = try SwapFolders()
        let status = try runSwap(
            pid: ProcessInfo.processInfo.processIdentifier,
            installed: folders.installed,
            staged: folders.staged,
            temp: folders.temp,
            waitSeconds: 1
        )
        #expect(status == 1)
        #expect(folders.exists(folders.installed.appending(path: "old")))
        #expect(folders.exists(folders.staged))
    }

    @Test func `A failed restore keeps the backup`() throws {
        // `ditto` copies the locked file, then fails on the unreadable one;
        // `rm` cannot delete the locked copy, so the restore cannot complete.
        let folders = try SwapFolders()
        defer { _ = try? run("/usr/bin/chflags", ["-R", "nouchg", folders.root.path]) }
        let locked = folders.staged.appending(path: "locked")
        let unreadable = folders.staged.appending(path: "unreadable")
        try Data("a".utf8).write(to: locked)
        try Data("b".utf8).write(to: unreadable)
        try run("/usr/bin/chflags", ["uchg", locked.path])
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: unreadable.path)

        let status = try runSwap(
            pid: try exitedPID(),
            installed: folders.installed,
            staged: folders.staged,
            temp: folders.temp
        )
        #expect(status == 1)
        #expect(folders.exists(folders.temp.appending(path: "backup.app/old")))
    }

    @Test func `The swap ignores the terminate signal`() throws {
        let folders = try SwapFolders()
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = [
            "-c", Updater.swapScript, "sh", String(ProcessInfo.processInfo.processIdentifier),
            folders.installed.path, folders.staged.path, folders.temp.path,
        ]
        process.environment = ["PATH": "/usr/bin:/bin", "OPEN": "/usr/bin/true", "WAIT_SECONDS": "2"]
        try process.run()
        Thread.sleep(forTimeInterval: 0.5)
        process.terminate()
        process.waitUntilExit()
        #expect(process.terminationReason == .exit)
        #expect(process.terminationStatus == 1)
    }

    @Test func `The swap runs with the system PATH and nothing else from Workbench's environment`() {
        let url = URL(filePath: "/tmp/x")
        let process = Updater.swapProcess(pid: 1, installed: url, staged: url, temporaryFolder: url)
        #expect(process.environment == ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"])
    }

    // MARK: - Installing as Workbench quits

    @Test func `Logout, restart and shutdown end the session; a plain quit does not`() {
        func quit(reason: OSType?) -> NSAppleEventDescriptor {
            let event = NSAppleEventDescriptor(
                eventClass: AEEventClass(kCoreEventClass),
                eventID: AEEventID(kAEQuitApplication),
                targetDescriptor: nil,
                returnID: AEReturnID(kAutoGenerateReturnID),
                transactionID: AETransactionID(kAnyTransactionID)
            )
            if let reason {
                event.setAttribute(NSAppleEventDescriptor(enumCode: reason), forKeyword: AEKeyword(kAEQuitReason))
            }
            return event
        }
        #expect(Updater.isSessionEnding(quit(reason: OSType(kAEShutDown))))
        #expect(Updater.isSessionEnding(quit(reason: OSType(kAERestart))))
        #expect(Updater.isSessionEnding(quit(reason: OSType(kAEReallyLogOut))))
        #expect(!Updater.isSessionEnding(quit(reason: nil)))
        #expect(!Updater.isSessionEnding(nil))
    }

    @Test func `A staged app is installed only after it passes the check again, and never as the session ends`() throws
    {
        let calculator = StagedUpdate(
            app: URL(filePath: "/System/Applications/Calculator.app"),
            temporaryFolder: URL(filePath: "/tmp/x"),
            version: "1.0"
        )
        #expect(!Updater.shouldInstall(calculator, sessionEnding: false))
        #expect(!Updater.shouldInstall(calculator, sessionEnding: true))
    }

    @discardableResult
    private func run(_ executable: String, _ arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
}

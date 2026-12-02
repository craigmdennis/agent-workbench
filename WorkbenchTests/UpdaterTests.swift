import Foundation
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
        let releases = [release("v0.9.0", draft: true), release("v0.8.0", dmg: false), release("nightly"), release("v0.6.0")]
        #expect(Updater.newestUpdate(in: releases, current: "0.5.0")?.tagName == "v0.6.0")
    }

    @Test func `No update when the newest release is the running version`() {
        #expect(Updater.newestUpdate(in: [release("v0.5.0"), release("v0.4.1")], current: "0.5.0") == nil)
    }

    @Test func `The GitHub answer decodes`() throws {
        let json = #"[{"tag_name":"v0.5.0","draft":false,"assets":[{"name":"Workbench-0.5.0.dmg","browser_download_url":"https://github.com/craigmdennis/agent-workbench/releases/download/v0.5.0/Workbench-0.5.0.dmg"}]}]"#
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
        let app = FileManager.default.temporaryDirectory.appending(path: "UpdaterTests-\(UUID().uuidString)/Workbench.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        #expect(Updater.canReplace(appAt: app))
    }

    @Test func `An app signed by another team is rejected`() {
        #expect(throws: UpdateError.notSigned) {
            try Updater.verify(appAt: URL(filePath: "/System/Applications/Calculator.app"), version: "1.0")
        }
    }

    @Test func `A DMG whose app fails the check is detached`() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "UpdaterTests-\(UUID().uuidString)")
        let source = root.appending(path: "source/Workbench.app/Contents")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        let image = root.appending(path: "Workbench-9.9.9.dmg")
        let create = Process()
        create.executableURL = URL(filePath: "/usr/bin/hdiutil")
        create.arguments = ["create", "-quiet", "-fs", "HFS+", "-srcfolder", root.appending(path: "source").path, image.path]
        try create.run()
        create.waitUntilExit()
        #expect(create.terminationStatus == 0)

        let installed = root.appending(path: "installed/Workbench.app")
        try fm.createDirectory(at: installed, withIntermediateDirectories: true)

        let release = GitHubRelease(tagName: "v9.9.9", draft: false,
                                    assets: [.init(name: image.lastPathComponent, browserDownloadURL: image)])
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
        #expect(!mounted.contains("Workbench-9.9.9.dmg"))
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
        let status = try runSwap(pid: try exitedPID(), installed: folders.installed, staged: folders.staged, temp: folders.temp)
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
        let status = try runSwap(pid: ProcessInfo.processInfo.processIdentifier, installed: folders.installed,
                                 staged: folders.staged, temp: folders.temp, waitSeconds: 1)
        #expect(status == 1)
        #expect(folders.exists(folders.installed.appending(path: "old")))
        #expect(folders.exists(folders.staged))
    }
}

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
}

import Foundation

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
    static let releasesURL = URL(string: "https://api.github.com/repos/craigmdennis/agent-workbench/releases?per_page=10")!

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
              isNewer(newest.version, than: current) else { return nil }
        return newest
    }
}

import Foundation

/// A report's type (feedback S3): each is a label on the GitHub issue.
enum FeedbackKind: CaseIterable {
    case bug, featureRequest

    /// The issue's label on GitHub.
    var label: String {
        switch self {
        case .bug: "bug"
        case .featureRequest: "enhancement"
        }
    }

    /// The pop-up item.
    var title: String {
        switch self {
        case .bug: L10n.feedbackBug
        case .featureRequest: L10n.feedbackFeatureRequest
        }
    }

    /// The description's placeholder, which follows the type.
    var placeholder: String {
        switch self {
        case .bug: L10n.feedbackBugPlaceholder
        case .featureRequest: L10n.feedbackFeaturePlaceholder
        }
    }
}

/// The Feedback sheet's text (S3 to S7). The model holds it while the sheet
/// opens; a fixture opens the sheet with text in it.
struct FeedbackDraft: Identifiable {
    let id = UUID()
    var kind = FeedbackKind.bug
    var title = ""
    var description = ""
    /// S6: macOS did not open the last link.
    var openFailed = false
}

/// What goes with a report, and nothing else: the Workbench version and
/// build, and the macOS version.
struct AppDetails: Equatable {
    let version: String
    let build: String
    let macOS: String

    static let current = AppDetails(
        version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
        build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
        macOS: macOSVersion(ProcessInfo.processInfo.operatingSystemVersion))

    /// Major and minor, then the patch when it is not 0: "27.2", "27.2.1".
    static func macOSVersion(_ version: OperatingSystemVersion) -> String {
        let parts = [version.majorVersion, version.minorVersion] + (version.patchVersion == 0 ? [] : [version.patchVersion])
        return parts.map(String.init).joined(separator: ".")
    }
}

/// GitHub's new-issue page, filled in through its URL. Workbench sends
/// nothing itself; the user finishes the issue on GitHub (feedback S5).
enum FeedbackLink {
    static let newIssue = URL(string: "https://github.com/craigmdennis/agent-workbench/issues/new")!
    /// The longest link Workbench opens (S7); browsers and GitHub cut longer ones.
    static let maxLength = 8_000

    /// The description, a blank line, a rule and the app details.
    static func body(description: String, details: AppDetails) -> String {
        let footer = "---\n" + L10n.feedbackSentFrom(details)
        let text = description.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? footer : text + "\n\n" + footer
    }

    /// The filled-in page, or nil when its URL passes `maxLength` (S7).
    static func url(kind: FeedbackKind, title: String, description: String, details: AppDetails) -> URL? {
        guard var components = URLComponents(url: newIssue, resolvingAgainstBaseURL: false) else { return nil }
        components.queryItems = [
            URLQueryItem(name: "labels", value: kind.label),
            URLQueryItem(name: "title", value: title.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "body", value: body(description: description, details: details)),
        ]
        // URLComponents leaves `+` as it is, and GitHub reads it as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url, url.absoluteString.count <= maxLength else { return nil }
        return url
    }
}

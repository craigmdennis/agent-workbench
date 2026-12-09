import Foundation
import Testing

@testable import Workbench

struct FeedbackLinkTests {

    private let details = AppDetails(version: "0.2.0", build: "202611281200", macOS: "27.2.1")

    private func queryItems(_ url: URL?) throws -> [String: String] {
        let url = try #require(url)
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    @Test(arguments: [(FeedbackKind.bug, "bug"), (.featureRequest, "enhancement")])
    func `Each type has its label`(kind: FeedbackKind, label: String) throws {
        let items = try queryItems(FeedbackLink.url(kind: kind, title: "Title", description: "", details: details))
        #expect(items["labels"] == label)
    }

    @Test func `Other sends no label`() throws {
        let items = try queryItems(FeedbackLink.url(kind: .other, title: "Title", description: "", details: details))
        #expect(items["labels"] == nil)
        #expect(Set(items.keys) == ["title", "body"])
    }

    @Test(arguments: FeedbackKind.allCases)
    func `The body is the same for every type`(kind: FeedbackKind) throws {
        let description = "It crashed.\nTwice."
        let items = try queryItems(
            FeedbackLink.url(kind: kind, title: "Title", description: description, details: details)
        )
        #expect(
            items["body"] == "It crashed.\nTwice.\n\n---\nSent from Workbench 0.2.0 (build 202611281200), macOS 27.2.1"
        )
    }

    @Test func `A new report starts as a bug`() {
        #expect(FeedbackDraft().kind == .bug)
    }

    @Test func `Space on the type pop-up steps through the types and back to Bug`() {
        #expect(FeedbackKind.bug.next == .featureRequest)
        #expect(FeedbackKind.featureRequest.next == .other)
        #expect(FeedbackKind.other.next == .bug)
    }

    @Test func `The link opens the repository's new-issue page`() throws {
        let url = try #require(FeedbackLink.url(kind: .bug, title: "Title", description: "", details: details))
        #expect(url.absoluteString.hasPrefix("https://github.com/craigmdennis/agent-workbench/issues/new?"))
    }

    @Test func `The body is the description, a blank line, a rule and the app details`() {
        #expect(
            FeedbackLink.body(description: "It crashed.\nTwice.", details: details)
                == "It crashed.\nTwice.\n\n---\nSent from Workbench 0.2.0 (build 202611281200), macOS 27.2.1"
        )
    }

    @Test func `An empty description leaves the rule and the app details`() {
        #expect(
            FeedbackLink.body(description: " \n ", details: details)
                == "---\nSent from Workbench 0.2.0 (build 202611281200), macOS 27.2.1"
        )
    }

    @Test func `Special characters and new lines survive the link`() throws {
        let title = "Tabs & sidebar #3 + more?"
        let description = "a=b & c\n100% #1 + 2"
        let url = try #require(FeedbackLink.url(kind: .bug, title: title, description: description, details: details))
        let query = try #require(url.query(percentEncoded: true))
        #expect(!query.contains("+"))
        #expect(query.contains("%2B") && query.contains("%26") && query.contains("%23") && query.contains("%0A"))
        let items = try queryItems(url)
        #expect(items["title"] == title)
        #expect(items["body"] == FeedbackLink.body(description: description, details: details))
        #expect(items.count == 3)
    }

    @Test func `The title is sent without surrounding spaces`() throws {
        let items = try queryItems(FeedbackLink.url(kind: .bug, title: "  Crash \n", description: "", details: details))
        #expect(items["title"] == "Crash")
    }

    @Test func `A link longer than 8,000 characters is refused`() throws {
        let base = try #require(FeedbackLink.url(kind: .bug, title: "T", description: "a", details: details))
        let fitting = String(repeating: "a", count: 1 + FeedbackLink.maxLength - base.absoluteString.count)
        let longest = try #require(FeedbackLink.url(kind: .bug, title: "T", description: fitting, details: details))
        #expect(longest.absoluteString.count == FeedbackLink.maxLength)
        #expect(FeedbackLink.url(kind: .bug, title: "T", description: fitting + "a", details: details) == nil)
    }

    @Test(arguments: [
        (OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0), "27.2"),
        (OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 1), "27.2.1"),
        (OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0), "26.0"),
    ])
    func `The macOS version drops a zero patch`(version: OperatingSystemVersion, text: String) {
        #expect(AppDetails.macOSVersion(version) == text)
    }
}

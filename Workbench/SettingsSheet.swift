import AppKit
import MarkdownUI
import SwiftUI

/// The settings, in `UserDefaults`. Each one keeps its default until the user changes it.
enum AppSettings {
    /// A Markdown link clicked in a terminal opens in a Markdown tab. Off: in the file's default app.
    static let markdownLinksInWorkbench = "markdownLinksInWorkbench"
    /// A Markdown tab loads images from the web. Loading one tells its host that the file was opened.
    static let markdownWebImages = "markdownWebImages"
    /// The new-work tab's prompt box turns into a grid and moves into the launcher's button.
    static let launchAnimation = "launchAnimation"
    /// A merged worktree with no changes goes to the Trash, and its branch is deleted (issue 10).
    static let removeMergedWorktrees = "removeMergedWorktrees"

    /// The launch animation's default: off when Reduce Motion is on in System Settings.
    /// A value the user saved wins, so turning it on with Reduce Motion on shows it.
    static var launchAnimationDefault: Bool {
        !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static func isOn(_ key: String, default value: Bool = true) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? value
    }
}

/// The Settings sheet: the sidebar's Settings button and Workbench > Settings….
/// A change applies at once, so the sheet has no Cancel.
struct SettingsSheet: View {
    @AppStorage(AppSettings.markdownLinksInWorkbench) private var linksInWorkbench = true
    @AppStorage(AppSettings.markdownWebImages) private var webImages = true
    @AppStorage(AppSettings.launchAnimation) private var launchAnimation = AppSettings.launchAnimationDefault
    @AppStorage(AppSettings.removeMergedWorktrees) private var removeMerged = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sheetGroup) {
            Text(L10n.settingsButton)
                .font(Theme.Typography.sheetTitle)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: Theme.Spacing.sheetGroup) {
                SettingsSection(L10n.settingsMarkdownSection) {
                    SettingsRow(L10n.settingsMarkdownLinks, hint: L10n.settingsMarkdownLinksHint) {
                        Picker(L10n.settingsMarkdownLinks, selection: $linksInWorkbench) {
                            Text(L10n.settingsLinksWorkbench).tag(true)
                            Text(L10n.settingsLinksDefaultApp).tag(false)
                        }
                        .labelsHidden()
                        .fixedSize()
                        .keyboardFocusable(RoundedRectangle(cornerRadius: Theme.Radius.control)) {
                            linksInWorkbench.toggle()
                        }
                    }
                    SettingsRow(L10n.settingsWebImages, hint: L10n.settingsWebImagesHint) {
                        SettingsSwitch(L10n.settingsWebImages, isOn: $webImages)
                    }
                }
                Hairline()
                SettingsSection(L10n.settingsNewWorkSection) {
                    SettingsRow(L10n.settingsLaunchAnimation, hint: L10n.settingsLaunchAnimationHint) {
                        SettingsSwitch(L10n.settingsLaunchAnimation, isOn: $launchAnimation)
                    }
                }
                Hairline()
                SettingsSection(L10n.settingsWorktreesSection) {
                    SettingsRow(L10n.settingsRemoveMerged, hint: L10n.settingsRemoveMergedHint) {
                        SettingsSwitch(L10n.settingsRemoveMerged, isOn: $removeMerged)
                    }
                }
            }
            HStack {
                Spacer()
                FocusableButton(L10n.done) { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Theme.Spacing.sheet)
        .frame(width: Theme.Size.feedbackSheetWidth)
        .focusRingsFollowKeyboard()
        // Escape closes the sheet, which has no Cancel button to take it.
        .onExitCommand { dismiss() }
    }
}

/// A group of settings under an upper-case heading (concept `.eyebrow`).
private struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            SectionLabel(title)
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) { content }
        }
    }
}

/// One setting: its title and hint on the left, its control at the right edge.
private struct SettingsRow<Control: View>: View {
    let title: String
    let hint: String
    @ViewBuilder let control: Control

    init(_ title: String, hint: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.hint = hint
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xl) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(title).font(Theme.Typography.emphasis)
                Hint(hint).fixedSize(horizontal: false, vertical: true)
            }
            // The control carries the title for VoiceOver.
            .accessibilityHidden(true)
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
    }
}

/// A small switch, a Tab stop that Space turns (rule 7).
private struct SettingsSwitch: View {
    let title: String
    @Binding var isOn: Bool

    init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        self._isOn = isOn
    }

    var body: some View {
        Toggle(title, isOn: $isOn)
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
            .keyboardFocusable(Capsule()) { isOn.toggle() }
    }
}

/// A Markdown tab's images: files always, and web images only when `loadsWeb`.
struct MarkdownImageProvider: ImageProvider, InlineImageProvider {
    let loadsWeb: Bool

    func allows(_ url: URL?) -> Bool {
        url.map { $0.isFileURL || loadsWeb } ?? false
    }

    func makeImage(url: URL?) -> some View {
        DefaultImageProvider.default.makeImage(url: allows(url) ? url : nil)
    }

    func image(with url: URL, label: String) async throws -> Image {
        guard allows(url) else { throw URLError(.unsupportedURL) }
        return try await DefaultInlineImageProvider.default.image(with: url, label: label)
    }
}

import SwiftUI

/// A checkout warning (spec "Checkout warnings") in a `Notice`: the title, the
/// body under it, then Run, Fix and Dismiss. The new-work tab's warning has no buttons.
struct CheckoutWarningView: View {
    let title: String
    let message: String
    var run: Run?
    var fix: Fix?
    var dismiss: Dismiss?

    /// Fix with the tab's own agent: it pastes a prompt and sends nothing.
    struct Fix {
        let agent: FixAgent
        let folderName: String
        let help: String
        let isWaiting: Bool
        let isPasted: Bool
        let action: () -> Void
    }

    /// A button with the terminal mark that runs `action`, such as Log in to GitHub.
    struct Run {
        let title: String
        let help: String
        let action: () -> Void
    }

    struct Dismiss {
        let folderName: String
        let action: () -> Void
    }

    var body: some View {
        Notice(title: title, message: message) {
            if let run {
                SmallButton(
                    title: run.title,
                    agent: .terminal,
                    help: run.help,
                    accessibilityLabel: run.title,
                    action: run.action
                )
            }
            if let fix { fixButton(fix) }
            if let dismiss { dismissButton(dismiss) }
        }
    }

    private func fixButton(_ fix: Fix) -> some View {
        let title = fix.isPasted ? L10n.fixPasted(fix.agent.name) : L10n.fixWith(fix.agent.name)
        return SmallButton(
            title: title,
            agent: fix.agent.agent,
            help: fix.isWaiting ? L10n.fixNeedsYou(fix.agent.name) : fix.help,
            accessibilityLabel: fix.isPasted
                ? title : L10n.fixAccessible(agent: fix.agent.name, folder: fix.folderName),
            action: fix.action
        )
        .disabled(fix.isWaiting || fix.isPasted)
    }

    /// Text only, below Fix in priority (decision 67). Hover changes the text colour only.
    private func dismissButton(_ dismiss: Dismiss) -> some View {
        FocusableButton(action: dismiss.action) {
            Text(L10n.dismissWarning)
                .font(Theme.Typography.small)
                .padding(Theme.Spacing.smallButton)
        }
        .buttonStyle(HoverButtonStyle())
        .help(L10n.dismissWarningTooltip)
        .accessibilityLabel(L10n.dismissWarningAccessible(dismiss.folderName))
    }
}

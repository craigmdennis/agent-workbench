import AppKit
import SwiftUI

/// The Feedback sheet (feedback F3 to F7): the report's type, title and
/// description become a GitHub issue, which the user finishes on GitHub's page
/// in the browser. Cancel discards the text.
struct FeedbackSheet: View {
    @State private var draft: FeedbackDraft
    @State private var descriptionEditing = false
    @FocusState private var titleFocused: Bool
    @Environment(\.dismiss) private var dismiss
    private let details = AppDetails.current

    init(draft: FeedbackDraft) {
        self.draft = draft
    }

    /// The filled-in page, or nil when the report is too long for the link (F7).
    private var link: URL? {
        FeedbackLink.url(kind: draft.kind, title: draft.title, description: draft.description, details: details)
    }

    private var hasTitle: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// F7, else F6: they never show together.
    private var error: String? {
        if link == nil { return L10n.feedbackTooLong }
        return draft.openFailed ? L10n.feedbackOpenFailed : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sheetGroup) {
            Text(L10n.feedbackSheetTitle)
                .font(Theme.Typography.sheetTitle)
                .accessibilityAddTraits(.isHeader)
            // `Form`'s columns, with the spacing set: the labels at the right
            // of the first column, the controls in the second.
            VStack(alignment: .leading, spacing: Theme.Spacing.formRow) {
                FormRow(L10n.feedbackTypeLabel) {
                    Picker(L10n.feedbackTypeLabel, selection: $draft.kind) {
                        ForEach(FeedbackKind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .keyboardFocusable(RoundedRectangle(cornerRadius: Theme.Radius.control)) {
                        draft.kind = draft.kind.next
                    }
                }
                FormRow(L10n.feedbackTitleLabel) {
                    TextField(L10n.feedbackTitleLabel, text: $draft.title, prompt: Text(L10n.feedbackTitlePlaceholder))
                        .labelsHidden()
                        .focused($titleFocused)
                        // Return in the one-line field runs the default button, as in any Mac sheet.
                        .onSubmit(continueOnGitHub)
                }
                FormRow(L10n.feedbackDescriptionLabel) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.fieldMessage) {
                        PromptField(
                            text: $draft.description,
                            isEditing: $descriptionEditing,
                            accessibilityLabel: L10n.feedbackDescriptionLabel,
                            placeholder: draft.kind.placeholder,
                            returnSubmits: false,
                            onCancel: { dismiss() },
                            style: .textField,
                            onSubmit: continueOnGitHub
                        )
                        if let error {
                            MessageLabel(tone: .error, accessibilityLabel: error) {
                                Text(error)
                                    .foregroundStyle(Theme.Palette.error)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
            FormRow {
                Hint(L10n.feedbackDetails(details))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                FocusableButton(L10n.cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                // Return belongs to the description, so Command-Return runs this from any field.
                FocusableButton(L10n.feedbackContinue, action: continueOnGitHub)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!hasTitle || link == nil)
            }
        }
        .padding(Theme.Spacing.sheet)
        .frame(width: Theme.Size.feedbackSheetWidth)
        .focusRingsFollowKeyboard()
        .defaultFocus($titleFocused, true)
        .task { titleFocused = true }
    }

    /// F5: opens the page and closes the sheet. F6: macOS did not open it; the text stays.
    private func continueOnGitHub() {
        guard hasTitle, let link else { return }
        if NSWorkspace.shared.open(link) {
            dismiss()
        } else {
            draft.openFailed = true
        }
    }
}

/// A row of the sheet's form: the label, right-aligned in the first column,
/// beside its control on the control's first baseline, or the control alone
/// in the second column. Every row's first column is as wide as the widest
/// label, so the controls line up as in `Form`'s columns style, and text in
/// the second column wraps at its width (a `Grid` measured it too tall).
private struct FormRow<Content: View>: View {
    private static var labels: [String] {
        [L10n.feedbackTypeLabel, L10n.feedbackTitleLabel, L10n.feedbackDescriptionLabel]
    }

    let label: String?
    @ViewBuilder let content: Content

    init(_ label: String? = nil, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.formLabel) {
            ZStack(alignment: .trailing) {
                ForEach(Self.labels, id: \.self) { Text($0).hidden() }
                if let label {
                    Text(label)
                        // The control carries the label for VoiceOver.
                        .accessibilityHidden(true)
                }
            }
            content
        }
    }
}

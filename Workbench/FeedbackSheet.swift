import SwiftUI
import AppKit

/// The Feedback sheet (feedback S3 to S7): the report's type, title and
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

    /// The filled-in page, or nil when the report is too long for the link (S7).
    private var link: URL? {
        FeedbackLink.url(kind: draft.kind, title: draft.title, description: draft.description, details: details)
    }

    private var hasTitle: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// S7, else S6: they never show together.
    private var error: String? {
        if link == nil { return L10n.feedbackTooLong }
        return draft.openFailed ? L10n.feedbackOpenFailed : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
            Text(L10n.feedbackSheetTitle)
                .font(Theme.Typography.sheetTitle)
                .accessibilityAddTraits(.isHeader)
            Form {
                Picker(L10n.feedbackTypeLabel, selection: $draft.kind) {
                    ForEach(FeedbackKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .fixedSize()
                .keyboardFocusable(RoundedRectangle(cornerRadius: Theme.Radius.control)) {
                    draft.kind = draft.kind == .bug ? .featureRequest : .bug
                }
                TextField(L10n.feedbackTitleLabel, text: $draft.title, prompt: Text(L10n.feedbackTitlePlaceholder))
                    .focused($titleFocused)
                    // Return in the one-line field runs the default button, as in any Mac sheet.
                    .onSubmit(continueOnGitHub)
                LabeledContent(L10n.feedbackDescriptionLabel) {
                    PromptField(text: $draft.description, isEditing: $descriptionEditing,
                                accessibilityLabel: L10n.feedbackDescriptionLabel, placeholder: draft.kind.placeholder,
                                returnSubmits: false, onCancel: { dismiss() }, onSubmit: continueOnGitHub)
                }
                if let error {
                    MessageLabel(tone: .error, accessibilityLabel: error) {
                        Text(error)
                            .foregroundStyle(Theme.Palette.error)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Hint(L10n.feedbackDetails(details))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .formStyle(.columns)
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
        .padding()
        .frame(width: Theme.Size.feedbackSheetWidth)
        .focusRingsFollowKeyboard()
        .defaultFocus($titleFocused, true)
        .task { titleFocused = true }
    }

    /// S5: opens the page and closes the sheet. S6: macOS did not open it; the text stays.
    private func continueOnGitHub() {
        guard hasTitle, let link else { return }
        if NSWorkspace.shared.open(link) {
            dismiss()
        } else {
            draft.openFailed = true
        }
    }
}

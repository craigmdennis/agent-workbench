import AppKit
import SwiftUI

/// The prompt's text area (concept `textarea.prompt`): a system text view that
/// fills its box, the padding included, so the pointer is the I-beam anywhere in
/// the box and a click anywhere places the caret, below the last line at the end
/// (rule 11, decision 80). It grows with its text from `minHeight` up to
/// `maxLines`, then scrolls inside the box.
struct PromptTextView: NSViewRepresentable {
    @Binding var text: String
    /// True while the text view edits. Setting it to true asks for the focus.
    @Binding var isEditing: Bool
    let accessibilityLabel: String
    let placeholder: String
    /// Return: starts the work (issue 7). Command-Return always runs it.
    var onSubmit: () -> Void = {}
    /// False: Return adds a line, and only Command-Return runs `onSubmit` (the Feedback sheet).
    var returnSubmits = true
    /// Escape, when the text view's container closes on it (the Feedback sheet).
    var onCancel: (() -> Void)?
    var font = NSFont.systemFont(ofSize: Theme.Typography.promptSize)
    var inset = NSSize(width: Theme.Spacing.prompt.leading, height: Theme.Spacing.prompt.top)
    /// Nil: the window's text colour, from the terminal's.
    var textColor: NSColor?
    var minHeight = Theme.Size.promptMinHeight
    var maxLines = Theme.Size.promptMaxLines
    /// Receives the text view when it is made.
    var onTextView: (NSTextView) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> FillingScrollView {
        let textView = EditingTextView()
        textView.delegate = context.coordinator
        textView.onEditingChanged = { [weak coordinator = context.coordinator] editing in
            coordinator?.editingChanged(editing)
        }
        textView.isRichText = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.drawsBackground = false
        textView.focusRingType = .none
        textView.font = font
        textView.textContainerInset = inset
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.string = text
        textView.setAccessibilityLabel(accessibilityLabel)
        textView.setAccessibilityPlaceholderValue(placeholder)

        onTextView(textView)

        let scrollView = FillingScrollView()
        scrollView.documentView = textView
        scrollView.drawsBackground = false
        scrollView.focusRingType = .none
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.verticalScrollElasticity = .allowed
        scrollView.horizontalScrollElasticity = .none
        return scrollView
    }

    func updateNSView(_ scrollView: FillingScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? EditingTextView else { return }
        // SwiftUI's `.disabled` does not reach a system text view: the launching new-work tab.
        textView.isEditable = context.environment.isEnabled
        if textView.string != text {
            textView.string = text
        }
        if let textColor {
            // A system text field's colours, with the system's insertion point.
            textView.textColor = textColor
        } else {
            let color = NSColor(context.environment.chrome[.text])
            textView.textColor = color
            textView.insertionPointColor = color
        }
        if isEditing, let window = scrollView.window, window.firstResponder !== textView {
            DispatchQueue.main.async {
                guard window.firstResponder !== textView else { return }
                window.makeFirstResponder(textView)
                textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
            }
        }
    }

    /// The box's height: the text's lines and the insets, between the minimum
    /// height and `maxLines` lines.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FillingScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        let lineHeight = NSLayoutManager().defaultLineHeight(for: font)
        let textWidth = max(1, width - 2 * inset.width)
        var height = (text as NSString).boundingRect(
            with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        ).height
        // A trailing newline starts a line the measurement leaves out; an empty text is one line.
        if text.isEmpty || text.hasSuffix("\n") { height += lineHeight }
        let fitted = ceil(height) + 2 * inset.height
        let maximum = lineHeight * CGFloat(maxLines) + 2 * inset.height
        return CGSize(width: width, height: min(max(fitted, minHeight), max(maximum, minHeight)))
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PromptTextView
        /// The prompt's own undo history. With the window's undo manager, the
        /// text view's undo actions stayed on the window after the prompt was
        /// removed, and Undo then called the freed text view and crashed.
        private let undoManager = UndoManager()

        init(_ parent: PromptTextView) { self.parent = parent }

        func undoManager(for view: NSTextView) -> UndoManager? { undoManager }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }

        func editingChanged(_ editing: Bool) {
            if parent.isEditing != editing { parent.isEditing = editing }
        }

        /// Return submits; Shift-Return and Option-Return insert a line (issue 7).
        /// With `returnSubmits` off, Return inserts a line too. Command-Return
        /// submits. Tab and Shift-Tab move the focus, as the field did; Escape
        /// runs `onCancel`, or does nothing (no completion list).
        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            // Shift-Return also arrives as `insertNewline:`; it inserts a line.
            case #selector(NSResponder.insertNewline(_:)):
                let flags = NSApp.currentEvent?.modifierFlags ?? []
                guard flags.contains(.command) || (parent.returnSubmits && !flags.contains(.shift)) else {
                    return false
                }
                parent.onSubmit()
                return true
            case #selector(NSResponder.insertTab(_:)):
                textView.window?.selectNextKeyView(nil)
                return true
            case #selector(NSResponder.insertBacktab(_:)):
                textView.window?.selectPreviousKeyView(nil)
                return true
            case #selector(NSResponder.cancelOperation(_:)), #selector(NSResponder.complete(_:)):
                parent.onCancel?()
                return true
            default:
                return false
            }
        }
    }
}

/// Reports when it starts and stops editing.
final class EditingTextView: NSTextView {
    var onEditingChanged: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result { onEditingChanged?(true) }
        return result
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result { onEditingChanged?(false) }
        return result
    }
}

/// Keeps its text view at least as tall as the box, so the empty space under
/// the text is the text view too.
final class FillingScrollView: NSScrollView {
    override func tile() {
        super.tile()
        guard let textView = documentView as? NSTextView else { return }
        let height = contentSize.height
        if textView.minSize.height != height {
            textView.minSize = NSSize(width: 0, height: height)
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.sizeToFit()
        }
    }
}

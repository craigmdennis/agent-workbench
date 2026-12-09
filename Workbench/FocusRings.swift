import AppKit
import SwiftUI

// Keyboard focus rings (decisions 45 and 48). Workbench draws its own ring in
// place of the system's, so that the ring shows only when focus moved by
// keyboard, as `:focus-visible` does on the web, and so that it always draws
// in full: `Theme.Focus.outset` outside the control, above its siblings.

extension EnvironmentValues {
    /// Whether the last input in the window was a key press.
    @Entry fileprivate var showsFocusRings = false
}

extension View {
    /// Applied once, to the window's content: a key press shows the rings; a
    /// click hides them and takes keyboard focus off a control, so no ring
    /// stays behind. A text field and the terminal keep the focus a click gives them.
    func focusRingsFollowKeyboard() -> some View {
        modifier(FocusRingsFollowKeyboard())
    }

    /// Makes the view a Tab stop with Workbench's focus ring around `shape`.
    /// The ring draws `Theme.Focus.outset` outside the shape; the container
    /// leaves that much room, and raises the view while it has focus.
    func focusRing<S: InsettableShape>(_ shape: S, isFocusable: Bool = true) -> some View {
        overlay { FocusRing(shape: shape) }
            .focusable(isFocusable)
            .focusEffectDisabled(isFocusable)
    }

    /// Marks an area larger than its text field, such as the prompt's box, where
    /// a click keeps the field editing (decision 53). A click elsewhere ends it.
    func keepsEditingOnClick() -> some View {
        background(EditRegion())
    }
}

/// Decision 53: a click on an empty area ends editing, as in Finder. The text
/// field that edited before the click still edits after it, and the click
/// landed outside the field and its region: nothing else took the focus.
enum EditingClick {
    static func endsEditing(editedBefore: AnyObject?, editedAfter: AnyObject?, clickInEditRegion: Bool) -> Bool {
        guard let editedBefore, editedBefore === editedAfter else { return false }
        return !clickInEditRegion
    }
}

private struct EditRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> EditRegionView { EditRegionView() }
    func updateNSView(_ view: EditRegionView, context: Context) {}
}

/// Takes no clicks; the input monitor reads its frame.
private final class EditRegionView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct FocusRing<S: InsettableShape>: View {
    let shape: S
    @Environment(\.isFocused) private var isFocused
    @Environment(\.showsFocusRings) private var showsFocusRings

    var body: some View {
        FocusRingStroke(shape: shape, isShown: isFocused && showsFocusRings)
    }
}

/// Workbench's focus ring: `Theme.Focus.outset` wide, outside `shape`.
struct FocusRingStroke<S: InsettableShape>: View {
    let shape: S
    let isShown: Bool

    var body: some View {
        shape
            .inset(by: -Theme.Focus.outset / 2)
            .stroke(Theme.Palette.focusRing, lineWidth: Theme.Focus.outset)
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(false)
    }
}

private struct FocusRingsFollowKeyboard: ViewModifier {
    @State private var keyboardMoved = false

    func body(content: Content) -> some View {
        content
            .environment(\.showsFocusRings, keyboardMoved)
            .background(InputMonitor(keyboardMoved: $keyboardMoved))
    }
}

/// Watches the window's key and mouse presses: a key press shows the rings,
/// a click hides them and clears a control's focus.
private struct InputMonitor: NSViewRepresentable {
    @Binding var keyboardMoved: Bool

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) {
        let binding = $keyboardMoved
        view.inputChanged = { byKeyboard in
            if binding.wrappedValue != byKeyboard { binding.wrappedValue = byKeyboard }
        }
    }

    final class MonitorView: NSView {
        var inputChanged: ((Bool) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [
                .keyDown, .leftMouseDown, .leftMouseUp, .rightMouseDown,
            ]) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) }
                return event
            }
        }

        private func handle(_ event: NSEvent) {
            guard let window, event.window === window else { return }
            guard event.type != .keyDown else {
                inputChanged?(true)
                return
            }
            inputChanged?(false)
            // Read before the click is handled, while the frames are the ones clicked.
            let isLeftClick = event.type == .leftMouseDown
            let editedBefore = Self.editedView(in: window)
            let inEditRegion = isLeftClick && Self.isInEditRegion(event.locationInWindow, of: editedBefore, in: window)
            // After the click has done its work: a click on a control or on an
            // empty part of the window leaves no control focused, and ends an edit
            // (a rename saves, the prompt keeps its text).
            Task { @MainActor [weak window] in
                guard let window, let responder = window.firstResponder, responder !== window,
                    !(responder is TerminalSurface)
                else { return }
                if responder is NSText {
                    guard isLeftClick,
                        EditingClick.endsEditing(
                            editedBefore: editedBefore,
                            editedAfter: Self.editedView(in: window),
                            clickInEditRegion: inEditRegion
                        )
                    else { return }
                }
                window.makeFirstResponder(nil)
            }
        }

        /// The text field being edited: the field editor's field, or the text view itself.
        private static func editedView(in window: NSWindow) -> NSView? {
            guard let text = window.firstResponder as? NSTextView else { return nil }
            if text.isFieldEditor, let field = text.delegate as? NSView { return field }
            return text
        }

        private static func isInEditRegion(_ point: NSPoint, of field: NSView?, in window: NSWindow) -> Bool {
            guard let field else { return false }
            func contains(_ view: NSView) -> Bool { view.convert(view.bounds, to: nil).contains(point) }
            func regions(in view: NSView) -> [NSView] {
                view.subviews.flatMap { ($0 is EditRegionView ? [$0] : []) + regions(in: $0) }
            }
            return contains(field) || (window.contentView.map(regions) ?? []).contains(where: contains)
        }
    }
}

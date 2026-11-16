import SwiftUI
import AppKit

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
}

private struct FocusRing<S: InsettableShape>: View {
    let shape: S
    @Environment(\.isFocused) private var isFocused
    @Environment(\.showsFocusRings) private var showsFocusRings

    var body: some View {
        shape
            .inset(by: -Theme.Focus.outset / 2)
            .stroke(Theme.Palette.focusRing, lineWidth: Theme.Focus.outset)
            .opacity(isFocused && showsFocusRings ? 1 : 0)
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
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .leftMouseUp, .rightMouseDown]) { [weak self] event in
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
            // After the click has done its work: a click on a control or on an
            // empty part of the window leaves no control focused.
            Task { @MainActor [weak window] in
                guard let window, let responder = window.firstResponder, responder !== window,
                      !(responder is NSText), !(responder is TerminalSurface) else { return }
                window.makeFirstResponder(nil)
            }
        }
    }
}

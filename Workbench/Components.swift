import SwiftUI
import AppKit

// The shared controls (rule 9). A piece of UI that shows in more than one
// place is one view here.

extension View {
    /// Rule 7: a button is a Tab stop even with the system's keyboard navigation
    /// off, and Space runs it, as it does a focused button. With keyboard
    /// navigation on, the button takes focus itself.
    func keyboardFocusable(_ action: @escaping () -> Void) -> some View {
        focusable(!NSApp.isFullKeyboardAccessEnabled)
            .onKeyPress(.space) {
                action()
                return .handled
            }
    }
}

/// A button that is a Tab stop and runs on Space (rule 7).
struct FocusableButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) { label }
            .keyboardFocusable(action)
    }
}

extension FocusableButton where Label == Text {
    init(_ title: String, action: @escaping () -> Void) {
        self.init(action: action) { Text(title) }
    }
}

/// The fill behind a clickable item: under the pointer, pressed or selected (rule 6).
struct HoverFill: View {
    let opacity: Double
    var cornerRadius = Theme.Radius.item

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius).fill(Color.primary.opacity(opacity))
    }
}

/// A borderless button with a subtle fill under the pointer, as macOS draws
/// behind toolbar and source list items (rule 6).
struct HoverButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverBody(configuration: configuration)
    }

    private struct HoverBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        private var opacity: Double {
            guard isEnabled else { return 0 }
            return configuration.isPressed ? Theme.Fill.pressed : hovering ? Theme.Fill.hover : 0
        }

        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .background(HoverFill(opacity: opacity, cornerRadius: Theme.Radius.control))
                .onHover { hovering = $0 }
        }
    }
}

/// A message in place of a panel's content: a symbol, a title, an optional
/// message and actions. An error is red and says what is wrong (rule 5).
struct MessagePanel<Actions: View>: View {
    enum Role { case error, placeholder }

    var role = Role.error
    var symbol = Theme.Symbol.warning
    let title: String
    var titleFont = Font.title3
    var message: String?
    @ViewBuilder let actions: Actions

    private var tint: AnyShapeStyle {
        role == .error ? AnyShapeStyle(Theme.Palette.error) : AnyShapeStyle(.secondary)
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.l) {
            Image(symbol)
                .font(Theme.Typography.panelSymbol)
                .foregroundStyle(tint)
            Text(title)
                .font(titleFont)
                .foregroundStyle(role == .error ? AnyShapeStyle(Theme.Palette.error) : AnyShapeStyle(.primary))
                .textSelection(.enabled)
            if let message {
                Text(message).foregroundStyle(.secondary)
            }
            actions
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: Theme.Size.panelTextWidth)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

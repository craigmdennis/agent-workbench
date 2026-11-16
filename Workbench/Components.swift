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

/// The fill behind a clickable item under the pointer or pressed (rule 6).
struct HoverFill: View {
    let opacity: Double
    var cornerRadius = Theme.Radius.row

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius).fill(Theme.Palette.text.opacity(opacity))
    }
}

/// A borderless button in the muted colour that takes the text colour under
/// the pointer (rule 6, concept `.tabplus` and `.tab .x`). With `fills`, it
/// also takes a fill, as the sidebar's footer button does (concept `.footbtn`).
struct HoverButtonStyle: ButtonStyle {
    var fills = false
    var cornerRadius = Theme.Radius.control

    func makeBody(configuration: Configuration) -> some View {
        HoverBody(configuration: configuration, fills: fills, cornerRadius: cornerRadius)
    }

    private struct HoverBody: View {
        let configuration: ButtonStyleConfiguration
        let fills: Bool
        let cornerRadius: CGFloat
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        private var active: Bool { isEnabled && (hovering || configuration.isPressed) }

        private var fill: Double {
            guard fills, isEnabled else { return 0 }
            return configuration.isPressed ? Theme.Fill.pressed : hovering ? Theme.Fill.hover : 0
        }

        var body: some View {
            configuration.label
                .foregroundStyle(active ? Theme.Palette.text : Theme.Palette.muted)
                .contentShape(Rectangle())
                .background(HoverFill(opacity: fill, cornerRadius: cornerRadius))
                .onHover { hovering = $0 }
        }
    }
}

/// A borderless symbol button with a hover fill: `plus`, a tab's close and
/// rename buttons, and the sidebar toggle.
struct IconButton: View {
    let symbol: Theme.Symbol
    let width: CGFloat
    let height: CGFloat
    let help: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(symbol).frame(width: width, height: height)
        }
        .buttonStyle(HoverButtonStyle())
        .help(help)
        .accessibilityLabel(label)
    }
}

/// A one-point line in the line colour: under the title bar row, the tab
/// header, and on the sidebar's edge.
struct Hairline: View {
    var axis = Axis.horizontal

    var body: some View {
        Rectangle()
            .fill(Theme.Palette.line)
            .frame(width: axis == .vertical ? Theme.Spacing.hairline : nil,
                   height: axis == .horizontal ? Theme.Spacing.hairline : nil)
    }
}

/// The title bar row over a column with no tabs: empty, so the title bar
/// moves the window, with the hairline under it (concept `.chrome`, `.tabs`).
struct TitleRow: View {
    let height: CGFloat

    var body: some View {
        Color.clear
            .frame(height: height)
            .overlay(alignment: .bottom) { Hairline() }
    }
}

/// An error in place of a panel's content: a symbol, a title, an optional
/// message and actions. It is red and says what is wrong (rule 5).
struct MessagePanel<Actions: View>: View {
    var symbol = Theme.Symbol.warning
    let title: String
    var titleFont = Font.title3
    var message: String?
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: Theme.Spacing.l) {
            Image(symbol)
                .font(Theme.Typography.panelSymbol)
                .foregroundStyle(Theme.Palette.error)
            Text(title)
                .font(titleFont)
                .foregroundStyle(Theme.Palette.error)
                .textSelection(.enabled)
            if let message {
                Text(message).foregroundStyle(Theme.Palette.muted)
            }
            actions
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: Theme.Size.panelTextWidth)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

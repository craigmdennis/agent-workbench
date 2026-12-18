import SwiftUI

/// The launch buttons' drag, outside the view so it can be tested. The
/// buttons wrap onto more lines, so the tab bar's one-line `TabBarLayout`
/// does not apply. Apple's `reorderable()` replaces this from macOS 27 (BUGS.md).
enum LaunchRowLayout {
    /// The slot a button dragged to `pointer` lands in: the nearest line
    /// first, then the nearest slot on it, so a pointer past a line's end
    /// lands at that line's end. `slots` are the frames when the drag began,
    /// so the target does not move under the pointer as the buttons move.
    static func dropIndex(pointer: CGPoint, slots: [CGRect]) -> Int {
        func gap(_ low: CGFloat, _ value: CGFloat, _ high: CGFloat) -> CGFloat { max(low - value, 0, value - high) }
        func distance(_ slot: CGRect) -> (CGFloat, CGFloat) {
            (gap(slot.minY, pointer.y, slot.maxY), gap(slot.minX, pointer.x, slot.maxX))
        }
        return slots.indices.min { distance(slots[$0]) < distance(slots[$1]) } ?? 0
    }

    /// The sizes of `shown` during a drag. `captured` is from the drag's start,
    /// when `firstAtStart` held the Return icon; the icon's width, `extra`,
    /// moves to the button first in `shown`, as the row draws it.
    static func sizes<T: Hashable>(_ captured: [T: CGSize], shown: [T], firstAtStart: T?, extra: CGFloat) -> [CGSize] {
        shown.map { item in
            var size = captured[item] ?? .zero
            if item == firstAtStart { size.width -= extra }
            if item == shown.first { size.width += extra }
            return size
        }
    }

    /// `items` with `item` moved to `index`.
    static func reordered<T: Equatable>(_ items: [T], moving item: T, to index: Int) -> [T] {
        guard let from = items.firstIndex(of: item) else { return items }
        var result = items
        result.remove(at: from)
        result.insert(item, at: min(max(index, 0), result.count))
        return result
    }
}

/// Places its views left to right, and starts a new line when the next one
/// would pass the row's width.
struct WrappingRow: Layout {
    var spacing: CGFloat

    static func frames(for sizes: [CGSize], width: CGFloat, spacing: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        for size in sizes {
            if x > 0 && x + size.width > width {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return frames
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = Self.frames(
            for: subviews.map { $0.sizeThatFits(.unspecified) },
            width: proposal.width ?? .infinity,
            spacing: spacing
        )
        // The row takes the width it is offered, so a drag computes its lines at the width the row places them.
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? frames.map(\.maxX).max() ?? 0
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = Self.frames(
            for: subviews.map { $0.sizeThatFits(.unspecified) },
            width: bounds.width,
            spacing: spacing
        )
        for (subview, frame) in zip(subviews, frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }
}

/// The new-work tab's launch buttons and the Add button, in a row that wraps.
/// The first button shows the Return key, and Return in the prompt starts it.
/// Every button can be dragged to a new place, as a tab can (issue 3).
struct LaunchButtons: View {
    let model: AppModel
    let tabID: UUID
    let tooltip: (Launcher) -> String
    /// The button with a lit border: it started the work that is launching.
    let lit: Launcher?
    /// Starts the work: the new-work tab sends the prompt's text into the button.
    let launch: (Launcher) -> Void
    /// Each button's frame in the new-work tab's coordinate space.
    let onFrame: (Launcher, CGRect) -> Void
    @State private var drag: Drag?
    @State private var frames: [Launcher: CGRect] = [:]
    @State private var adding = false

    /// The button being dragged, the slots when the drag began, and where it would land.
    private struct Drag {
        let launcher: Launcher
        let slots: [CGRect]
        let sizes: [Launcher: CGSize]
        let width: CGFloat
        /// The button first when the drag began, and the width its Return icon adds.
        let firstAtStart: Launcher?
        let returnWidth: CGFloat
        var target: Int
        var translation: CGSize
    }

    nonisolated private static let space = "launchButtons"
    private var launchers: [Launcher] { model.store.launchers }

    /// The order on screen: during a drag, the dragged button sits where it would land.
    private var shown: [Launcher] {
        guard let drag else { return launchers }
        return LaunchRowLayout.reordered(launchers, moving: drag.launcher, to: drag.target)
    }

    var body: some View {
        let shown = shown
        WrappingRow(spacing: Theme.Spacing.m) {
            ForEach(shown, id: \.self) { launcher in
                button(launcher, isFirst: launcher == shown.first, shown: shown)
            }
            addButton
        }
        .coordinateSpace(.named(Self.space))
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            rowWidth = $0
        }
        .sheet(isPresented: $adding) { AddAgentSheet(model: model) }
    }

    @State private var rowWidth: CGFloat = 0
    @State private var returnIconWidth: CGFloat = 0

    /// Where the dragged button's slot is in `shown`: computed with the row's
    /// own layout, so the button stays under the pointer in the same frame its slot moves.
    private func slotOrigin(of launcher: Launcher, in shown: [Launcher], drag: Drag) -> CGPoint {
        let sizes = LaunchRowLayout.sizes(
            drag.sizes,
            shown: shown,
            firstAtStart: drag.firstAtStart,
            extra: drag.returnWidth
        )
        let frames = WrappingRow.frames(for: sizes, width: drag.width, spacing: Theme.Spacing.m)
        return shown.firstIndex(of: launcher).map { frames[$0].origin } ?? .zero
    }

    private func button(_ launcher: Launcher, isFirst: Bool, shown: [Launcher]) -> some View {
        let dragged = drag?.launcher == launcher
        var offset = CGSize.zero
        if dragged, let drag, let start = drag.slots[safe: launchers.firstIndex(of: launcher)] {
            let slot = slotOrigin(of: launcher, in: shown, drag: drag)
            offset = CGSize(
                width: drag.translation.width + start.minX - slot.x,
                height: drag.translation.height + start.minY - slot.y
            )
        }
        return FocusableButton(focusShape: RoundedRectangle(cornerRadius: Theme.Radius.button)) {
            launch(launcher)
        } label: {
            HStack(spacing: Theme.Spacing.iconGap) {
                LauncherLabel(launcher: launcher, title: launcher.displayName)
                if isFirst {
                    Icon(.returnKey, scale: .small).foregroundStyle(Theme.Palette.muted)
                        .onGeometryChange(for: CGFloat.self) {
                            $0.size.width
                        } action: {
                            returnIconWidth = $0
                        }
                }
            }
        }
        .buttonStyle(OutlinedButtonStyle())
        .overlay {
            if launcher == lit {
                RoundedRectangle(cornerRadius: Theme.Radius.button)
                    .strokeBorder(Theme.Palette.accent, lineWidth: 1.5)
            }
        }
        .help(tooltip(launcher))
        .accessibilityLabel(accessibilityLabel(launcher))
        .contextMenu {
            if launcher != .terminal {
                Button(L10n.removeAgent) { model.removeLauncher(launcher) }
            }
        }
        .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .named(Self.space))
        } action: {
            frames[launcher] = $0
        }
        .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .named(NewWorkTabView.space))
        } action: {
            onFrame(launcher, $0)
        }
        .offset(offset)
        // The dragged button follows the pointer; only the buttons it passes animate.
        .transaction { if dragged { $0.animation = nil } }
        .zIndex(dragged ? 1 : 0)
        // High priority: a drag cancels the button's click, so a drop starts nothing.
        .highPriorityGesture(reorderGesture(launcher), including: launchers.count > 1 ? .all : .subviews)
    }

    private func accessibilityLabel(_ launcher: Launcher) -> String {
        switch launcher {
        case .claude: L10n.startClaudeLabel
        case .terminal: L10n.startTerminalLabel
        case .custom: L10n.startAgentLabel(launcher.displayName)
        }
    }

    private func reorderGesture(_ launcher: Launcher) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if drag == nil, let from = launchers.firstIndex(of: launcher) {
                    drag = Drag(
                        launcher: launcher,
                        slots: launchers.map { frames[$0] ?? .zero },
                        sizes: frames.mapValues(\.size),
                        width: rowWidth,
                        firstAtStart: launchers.first,
                        returnWidth: returnIconWidth + Theme.Spacing.iconGap,
                        target: from,
                        translation: .zero
                    )
                }
                guard var current = drag else { return }
                current.translation = value.translation
                let to = LaunchRowLayout.dropIndex(pointer: value.location, slots: current.slots)
                if to != current.target {
                    current.target = to
                    withAnimation(TabBarView.motion) { drag = current }
                } else {
                    drag = current
                }
            }
            .onEnded { _ in
                guard let drag else { return }
                withAnimation(TabBarView.motion) {
                    model.moveLauncher(drag.launcher, to: drag.target)
                    self.drag = nil
                }
            }
    }

    private var addButton: some View {
        FocusableButton(focusShape: RoundedRectangle(cornerRadius: Theme.Radius.button)) {
            adding = true
        } label: {
            HStack(spacing: Theme.Spacing.iconGap) {
                Icon(.add).foregroundStyle(Theme.Palette.muted)
                Text(L10n.addAgent)
            }
        }
        .buttonStyle(OutlinedButtonStyle(dashed: true))
        .help(L10n.addAgentTip)
        .accessibilityLabel(L10n.addAgentLabel)
    }
}

extension Array {
    fileprivate subscript(safe index: Int?) -> Element? {
        guard let index, indices.contains(index) else { return nil }
        return self[index]
    }
}

/// The Add modal: one command field, checked in the user's login shell
/// before its button is added, and how a command receives the prompt.
struct AddAgentSheet: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var command = ""
    @State private var checking = false
    @State private var result: AddLauncherResult?
    @State private var copied = false
    @FocusState private var fieldFocused: Bool
    /// The installed agents to offer; nil while the shell is asked.
    @State private var installed: [Launcher]?

    /// What the user copies: the variable, quoted, ready to paste into a command.
    static let variable = "\"$\(WorkNaming.promptVariable)\""

    private var trimmed: String { command.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var message: String? {
        switch result {
        case .notFound(let name): L10n.addAgentNotFound(name)
        case .invalid: L10n.addAgentInvalid
        case .duplicate: L10n.addAgentDuplicate
        case .added, nil: nil
        }
    }

    private var fieldShape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.Radius.field) }

    // The order: what the command needs, the command, then the variable to copy.
    // The field matches the prompt on the new-work tab (concept `textarea.prompt`).
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.section) {
            HStack(alignment: .center) {
                Text(L10n.addAgentTitle).font(.headline)
                Spacer()
                IconButton(
                    symbol: .close,
                    width: TabBarLayout.plusWidth,
                    height: TabBarLayout.plusHeight,
                    help: L10n.addAgentClose,
                    label: L10n.addAgentClose
                ) { dismiss() }
                .keyboardShortcut(.cancelAction)
            }
            installedAgents
            Text(L10n.addAgentInfo)
                .font(Theme.Typography.hint)
                .foregroundStyle(Theme.Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                TextField(
                    L10n.addAgentField,
                    text: $command,
                    prompt: Text(verbatim: "opencode --prompt \(Self.variable)")
                )
                .textFieldStyle(.plain)
                .font(.system(size: Theme.Typography.promptSize, design: .monospaced))
                .focused($fieldFocused)
                .focusEffectDisabled()
                .padding(Theme.Spacing.prompt)
                .background(fieldShape.fill(Theme.Palette.panel))
                // The accent border shows the focus; there is no focus ring.
                .overlay(
                    fieldShape.strokeBorder(
                        fieldFocused
                            ? AnyShapeStyle(Theme.Palette.accent)
                            : AnyShapeStyle(Theme.Palette.line),
                        lineWidth: Theme.Spacing.hairline
                    )
                )
                .disabled(checking)
                .onChange(of: command) { result = nil }
                if let message {
                    Notice(tone: .error, title: message)
                }
            }
            // The copy icon sits 8 points after the variable, with no frame around either.
            HStack(spacing: Theme.Spacing.m) {
                Text(verbatim: Self.variable)
                    .font(Theme.Typography.body.monospaced())
                    .textSelection(.enabled)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Self.variable, forType: .string)
                    copied = true
                } label: {
                    // Both symbols are always laid out, so the button keeps one size when they swap.
                    ZStack {
                        Icon(.copy).opacity(copied ? 0 : 1)
                        Icon(.copied).opacity(copied ? 1 : 0)
                    }
                }
                .buttonStyle(HoverButtonStyle())
                .help(copied ? L10n.addAgentCopied : L10n.addAgentCopy)
                .accessibilityLabel(L10n.addAgentCopyLabel)
            }
            HStack(spacing: Theme.Spacing.m) {
                if checking {
                    ProgressView().controlSize(.small)
                    Text(L10n.addAgentChecking).font(Theme.Typography.hint).foregroundStyle(Theme.Palette.muted)
                }
                Spacer()
                Button(L10n.addAgentAdd, action: add)
                    .keyboardShortcut(.defaultAction)
                    .disabled(checking || trimmed.isEmpty)
            }
        }
        .padding(Theme.Spacing.header)
        .frame(width: 460)
        .presentationBackground(Theme.Palette.sidebar)
        .onAppear { fieldFocused = true }
        .task { installed = await model.installedAgentSuggestions() }
    }

    /// The command a listed agent's button starts: its tooltip.
    private static func command(of launcher: Launcher) -> String {
        if case .custom(let line) = launcher { return line }
        return "claude"
    }

    /// The known agents the shell finds that have no launch button. A click adds one;
    /// the modal stays open for the next.
    @ViewBuilder private var installedAgents: some View {
        if let installed {
            if !installed.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    Text(L10n.addAgentInstalled).font(Theme.Typography.emphasis)
                    WrappingRow(spacing: Theme.Spacing.m) {
                        ForEach(installed, id: \.self) { launcher in
                            Button {
                                model.addInstalled(launcher)
                                self.installed?.removeAll { $0 == launcher }
                            } label: {
                                HStack(spacing: Theme.Spacing.iconGap) {
                                    LauncherLabel(launcher: launcher, title: launcher.displayName)
                                    Icon(.add, scale: .small).foregroundStyle(Theme.Palette.muted)
                                }
                            }
                            .buttonStyle(OutlinedButtonStyle(size: .small))
                            .help(Self.command(of: launcher))
                            .accessibilityLabel(L10n.addAgentInstalledLabel(launcher.displayName))
                        }
                    }
                }
                Divider()
                Text(L10n.addAgentOther).font(Theme.Typography.emphasis)
            }
        } else {
            HStack(spacing: Theme.Spacing.m) {
                ProgressView().controlSize(.small)
                Text(L10n.addAgentSearching)
            }
            .font(Theme.Typography.hint)
            .foregroundStyle(Theme.Palette.muted)
        }
    }

    private func add() {
        guard !checking, !trimmed.isEmpty else { return }
        checking = true
        Task {
            let outcome = await model.addLauncher(command: trimmed)
            checking = false
            if outcome == .added { dismiss() } else { result = outcome }
        }
    }
}

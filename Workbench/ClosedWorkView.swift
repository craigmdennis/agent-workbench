import SwiftUI

// MARK: - Closed work (C1 to C5, C8, C9)

/// Concept `.closed`: under the launch buttons, a hairline, the label, and one
/// row per piece of closed work, newest first (C2), or one muted line (C1).
/// Rows open into `newWorkTab`.
struct ClosedWorkSection: View {
    let project: Project
    let newWorkTab: WorkTab
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(L10n.closedWorkLabel, accessibilityLabel: L10n.closedWorkLabelAccessible)
                .padding(.bottom, Theme.Spacing.s)
            // Nothing under the label until git answers, so C1 never flashes.
            if let items = model.closedWork[project.id] {
                if items.isEmpty {
                    Text(L10n.closedWorkEmpty)
                        .foregroundStyle(Theme.Palette.muted)
                        .padding(.vertical, Theme.Spacing.ml)
                } else {
                    ForEach(items) { item in
                        ClosedWorkRow(item: item, project: project, newWorkTab: newWorkTab, model: model)
                    }
                }
            }
        }
        .padding(.top, Theme.Spacing.closedList)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Hairline() }
    }
}

/// Concept `.citem`: the name and kind badge, the first prompt, the meta line,
/// the buttons on the right, and any message across the row under them.
private struct ClosedWorkRow: View {
    let item: ClosedWorkItem
    let project: Project
    let newWorkTab: WorkTab
    let model: AppModel

    private var message: ClosedWorkMessage? { model.closedWorkMessages[item.id] }
    private var isBusy: Bool { message?.isBusy ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            // Every row is as tall as a row with all three lines (decision 70):
            // a hidden three-line row sets the height, and the text and the
            // buttons sit centred in it.
            ZStack {
                RowHeight()
                HStack(alignment: .center, spacing: Theme.Spacing.xl) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.rowLines) {
                        HStack(spacing: Theme.Spacing.m) {
                            Text(item.name)
                                .font(Theme.Typography.rowTitle)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(item.name)
                            // A long name truncates; the badge keeps its size.
                            KindBadge(kind: badgeKind, branch: item.branch)
                                .fixedSize()
                        }
                        if let text = item.session?.recap ?? item.session?.firstPrompt {
                            Text(text)
                                .foregroundStyle(Theme.Palette.text)
                                .lineLimit(2)
                                .help(text)
                        }
                        RowMeta(item: item)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    buttons
                }
            }
            .disabled(isBusy)
            .probeFrame("row-\(item.name)")
            messageView
        }
        .padding(.vertical, Theme.Spacing.ml)
        .overlay(alignment: .bottom) { Hairline() }
    }

    private var badgeKind: KindBadge.Kind {
        switch item.kind {
        case .worktree: .worktree
        case .branch, .missingWorktree: .branch
        // A worktree's earlier session, replaced by `/clear` or a new session, is a stored row (issue 15).
        case .mainCheckout: item.storedKind == .worktree ? .worktree : .mainCheckout
        case .folder: .folder
        }
    }

    // C2: Resume or Open, then Remove (C5). No button is primary. A C9 row,
    // whose worktree is gone, opens its branch in a new worktree.
    private var buttons: some View {
        HStack(spacing: Theme.Spacing.s) {
            if item.session == nil, item.canResume, let agent = item.agentSession?.agent {
                SmallButton(
                    title: L10n.resume,
                    launcher: .custom(agent.rawValue),
                    help: L10n.resumeTooltipAgent(agent.displayName),
                    accessibilityLabel: L10n.resumeAccessible(item.name)
                ) {
                    model.resume(item, into: newWorkTab.id)
                }
            } else if item.canResume {
                SmallButton(
                    title: L10n.resume,
                    agent: .claude,
                    help: L10n.resumeTooltip,
                    accessibilityLabel: L10n.resumeAccessible(item.name)
                ) {
                    model.resume(item, into: newWorkTab.id)
                }
            } else {
                openButton
            }
            removeButton
        }
    }

    // C5: every row. Workbench's own work is deleted from disk; any other row
    // is only hidden (decision 63). A borderless `xmark`, a lower priority
    // than Resume or Open (decision 67); a `trash` when the delete loses
    // commits the Trash cannot restore.
    private var removeButton: some View {
        InlineIconButton(
            symbol: item.hasUnmergedCommits ? .delete : .close,
            help: removeTooltip,
            label: removeAccessibilityLabel,
            isTabStop: true
        ) {
            model.remove(item, from: project.id)
        }
    }

    private var removeAccessibilityLabel: String {
        item.isOwnWork ? L10n.deleteAccessible(item.name) : L10n.removeAccessible(item.name)
    }

    private var removeTooltip: String {
        if item.isOwnWork {
            // A C9 row's folder is already gone: only its branch is left.
            return item.kind == .worktree ? L10n.removeTooltipDelete : L10n.removeTooltipDeleteBranch
        }
        return switch item.kind {
        case .worktree, .mainCheckout: L10n.removeTooltip
        case .branch, .missingWorktree: L10n.removeTooltipBranch
        case .folder: L10n.removeTooltipFolder
        }
    }

    private var openButton: some View {
        SmallButton(
            title: L10n.open,
            agent: .terminal,
            help: openTooltip,
            accessibilityLabel: L10n.openAccessible(item.name)
        ) {
            model.open(item, into: newWorkTab.id)
        }
    }

    private var openTooltip: String {
        switch item.kind {
        case .worktree: L10n.openTooltipWorktree
        case .branch, .missingWorktree: L10n.openTooltipBranch
        case .mainCheckout: L10n.openTooltipMain
        case .folder: L10n.openTooltipFolder
        }
    }

    private var branchName: String { item.branch ?? item.name }

    // C4, C8: a message only after Open or Resume, one at a time. The list
    // shows no warning of its own.
    @ViewBuilder
    private var messageView: some View {
        switch message {
        case .creatingWorktree:
            HStack(spacing: Theme.Spacing.m) {
                ProgressView().controlSize(.small)
                Text(L10n.creatingWorktree(branchName))
                    .accessibilityLabel(L10n.creatingWorktreeAccessible)
            }
            .font(Theme.Typography.hint)
            .foregroundStyle(Theme.Palette.muted)
        case .worktreeFailed(let error):
            Notice(
                tone: .error,
                title: error.isEmpty ? L10n.worktreeErrorEmpty : L10n.worktreeError(error),
                message: L10n.worktreeOpenErrorBody
            )
        case .confirmDelete(let loss):
            Notice(tone: .warning, title: L10n.deleteConfirmTitle(item.name), message: L10n.deleteConfirmBody(loss)) {
                SmallButton(
                    title: L10n.delete,
                    help: removeTooltip,
                    accessibilityLabel: L10n.deleteAccessible(item.name)
                ) {
                    model.confirmDelete(item, from: project.id)
                }
                SmallButton(title: L10n.cancel, help: L10n.cancel, accessibilityLabel: L10n.cancel) {
                    model.cancelDelete(item)
                }
            }
        case .deleteFailed(let error):
            Notice(
                tone: .error,
                title: error.isEmpty ? L10n.deleteErrorEmpty : L10n.deleteError(error),
                message: L10n.deleteErrorBody
            )
        case .resumeFailed(let sessionID):
            Notice(tone: .error, title: L10n.resumeError(sessionID), message: L10n.resumeErrorBody) {
                openButton
            }
        case .busy, nil:
            EmptyView()
        }
    }
}

/// The height of a row with all three lines: the name with a badge, two lines
/// of Claude's recap or the first prompt, and the meta line, in the row's own fonts and spacing. Hidden;
/// it only sets the height.
private struct RowHeight: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.rowLines) {
            HStack(spacing: Theme.Spacing.m) {
                Text(verbatim: " ").font(Theme.Typography.rowTitle)
                KindBadge(kind: .folder, branch: nil)
            }
            Text(verbatim: " ").lineLimit(2, reservesSpace: true)
            Text(verbatim: " ").font(Theme.Typography.path)
        }
        .hidden()
        .accessibilityHidden(true)
    }
}

/// Concept `.citem .meta`: the branch, the agent's mark and name, and when the
/// session last ran, or the last commit for a row with no session (rule 12).
private struct RowMeta: View {
    let item: ClosedWorkItem

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            if let branch = item.branch {
                Text(branch).lineLimit(1).truncationMode(.middle)
                if item.date != nil { Text(verbatim: "·").accessibilityHidden(true) }
            }
            if item.session != nil {
                Icon(TabAgent.claude.symbol)
                // The time's accessible name says "Claude last ran …".
                Text(L10n.agentClaude).accessibilityHidden(true)
            } else if let agent = item.agentSession?.agent {
                // The time's accessible name says "OpenCode tab closed …".
                LauncherLabel(launcher: .custom(agent.rawValue), title: agent.displayName).accessibilityHidden(true)
            }
            if let time = item.timeText {
                Text(time).accessibilityLabel(item.timeAccessibilityLabel ?? time)
            }
        }
        .font(Theme.Typography.path)
        .foregroundStyle(Theme.Palette.muted)
        .accessibilityElement(children: .combine)
    }
}

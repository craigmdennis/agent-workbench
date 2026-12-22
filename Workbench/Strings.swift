import Foundation

/// Localized strings from `copy.md`, resolved through the String Catalog
/// (`Localizable.xcstrings`). S12 uses the catalog's plural.
enum L10n {
    static let noProjectsTitle = String(localized: "noProjectsTitle")
    static let noProjectsBody = String(localized: "noProjectsBody")
    static let newProject = String(localized: "newProject")
    static let projectsLabel = String(localized: "projectsLabel")
    static let pickerMessage = String(localized: "pickerMessage")
    static let pickerAdd = String(localized: "pickerAdd")
    static let duplicateBody = String(localized: "duplicateBody")
    static let addAnyway = String(localized: "addAnyway")
    static let cancel = String(localized: "cancel")
    static let done = String(localized: "done")
    static let restartShell = String(localized: "restartShell")
    static let missingBody = String(localized: "missingBody")
    static let locateFolder = String(localized: "locateFolder")
    static let removeProject = String(localized: "removeProject")
    static let openConfiguration = String(localized: "openConfiguration")
    static let tryAgain = String(localized: "tryAgain")
    static let newTab = String(localized: "newTab")
    static let promptPlaceholder = String(localized: "promptPlaceholder")
    static let promptLabel = String(localized: "promptLabel")
    static let createWorktree = String(localized: "createWorktree")
    static let hintWorktree = String(localized: "hintWorktree")
    static let hintMainCheckout = String(localized: "hintMainCheckout")
    static let agentTerminal = String(localized: "agentTerminal")
    static let agentClaude = String(localized: "agentClaude")
    static let addAgent = String(localized: "addAgent")
    static let addAgentLabel = String(localized: "addAgentLabel")
    static let addAgentTip = String(localized: "addAgentTip")
    static let addAgentTitle = String(localized: "addAgentTitle")
    static let addAgentField = String(localized: "addAgentField")
    static let addAgentInfo = String(localized: "addAgentInfo")
    static let addAgentCopy = String(localized: "addAgentCopy")
    static let addAgentCopied = String(localized: "addAgentCopied")
    static let addAgentCopyLabel = String(localized: "addAgentCopyLabel")
    static let addAgentClose = String(localized: "addAgentClose")
    static let addAgentInstalled = String(localized: "addAgentInstalled")
    static let addAgentSearching = String(localized: "addAgentSearching")
    static let addAgentOther = String(localized: "addAgentOther")
    static let addAgentAdd = String(localized: "addAgentAdd")
    static let addAgentChecking = String(localized: "addAgentChecking")
    static let addAgentInvalid = String(localized: "addAgentInvalid")
    static let addAgentDuplicate = String(localized: "addAgentDuplicate")
    static let removeAgent = String(localized: "removeAgent")
    static let startTerminalLabel = String(localized: "startTerminalLabel")
    static let startClaudeLabel = String(localized: "startClaudeLabel")
    static let tipTerminalWorktree = String(localized: "tipTerminalWorktree")
    static let tipClaudeWorktree = String(localized: "tipClaudeWorktree")
    static let tipTerminalMain = String(localized: "tipTerminalMain")
    static let tipClaudeMain = String(localized: "tipClaudeMain")
    static let tipTerminalFolder = String(localized: "tipTerminalFolder")
    static let tipClaudeFolder = String(localized: "tipClaudeFolder")
    static let noGitLine = String(localized: "noGitLine")
    static let noCommitsLine = String(localized: "noCommitsLine")
    static let mainInUseBody = String(localized: "mainInUseBody")
    static let progressNaming = String(localized: "progressNaming")
    static let progressWorktree = String(localized: "progressWorktree")
    static let progressWorktreeAccessible = String(localized: "progressWorktreeAccessible")
    static let badgeWorktree = String(localized: "badgeWorktree")
    static let badgeFolder = String(localized: "badgeFolder")
    static let badgeMainTooltip = String(localized: "badgeMainTooltip")
    static let pathTooltip = String(localized: "pathTooltip")
    static let renameTooltip = String(localized: "renameTooltip")
    static let closeTooltip = String(localized: "closeTooltip")
    static let previewUnreadable = String(localized: "previewUnreadable")
    static func closeBodyMergedWorktree(_ branch: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("closeBodyMergedWorktree", comment: ""), branch)
    }
    static let closeAlertTitle = String(localized: "closeAlertTitle")
    static let closeAlertTitleMerged = String(localized: "closeAlertTitleMerged")
    static let closeBodyProcessStops = String(localized: "closeBodyProcessStops")
    static let closeAlertClose = String(localized: "closeAlertClose")
    static let worktreeErrorEmpty = String(localized: "worktreeErrorEmpty")
    static let worktreeErrorBody = String(localized: "worktreeErrorBody")
    static let worktreeErrorTitle = String(localized: "worktreeErrorTitle")
    static let worktreeNoCommits = String(localized: "worktreeNoCommits")
    static let worktreeNoCommitsBody = String(localized: "worktreeNoCommitsBody")
    static let commandNotFoundBody = String(localized: "commandNotFoundBody")
    static let missingTabBody = String(localized: "missingTabBody")
    static let quitAlertTitle = String(localized: "quitAlertTitle")
    static let quitAlertBody = String(localized: "quitAlertBody")
    static let quitAlertQuit = String(localized: "quitAlertQuit")
    static let closeTabButton = String(localized: "closeTabButton")
    static let showSidebar = String(localized: "showSidebar")
    static let hideSidebar = String(localized: "hideSidebar")
    static let showSidebars = String(localized: "showSidebars")
    static let hideSidebars = String(localized: "hideSidebars")
    static let focusProjects = String(localized: "focusProjects")
    static let renameTabMenu = String(localized: "renameTabMenu")
    static let renameProjectMenu = String(localized: "renameProjectMenu")
    static let renameProjectTooltip = String(localized: "renameProjectTooltip")

    static func duplicateTitle(folder: String, other: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("duplicateTitle", comment: ""), folder, other)
    }

    static func missingTitle(folder: String, parent: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("missingTitle", comment: ""), folder, parent)
    }

    static func missingTooltip(folder: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("missingTooltip", comment: ""), folder)
    }

    static func configErrors(_ count: Int) -> String {
        String.localizedStringWithFormat(NSLocalizedString("configErrors", comment: ""), count)
    }

    static func failedToStart(folder: String, error: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("failedToStart", comment: ""), folder, error)
    }

    static func failedToStartNoError(folder: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("failedToStartNoError", comment: ""), folder)
    }

    static func mainInUseTitle(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("mainInUseTitle", comment: ""), a0)
    }

    static func mainInUseAccessible(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("mainInUseAccessible", comment: ""), a0)
    }

    static func progressFetching(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("progressFetching", comment: ""), a0)
    }

    static func progressStarting(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("progressStarting", comment: ""), a0)
    }

    static func badgeMainAccessible(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("badgeMainAccessible", comment: ""), a0)
    }

    static func branchTooltip(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("branchTooltip", comment: ""), a0)
    }

    static func agentTooltip(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("agentTooltip", comment: ""), a0)
    }

    static func pathAccessible(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("pathAccessible", comment: ""), a0)
    }

    static func renameAccessible(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("renameAccessible", comment: ""), a0)
    }

    static func closeAccessible(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("closeAccessible", comment: ""), a0)
    }

    static func worktreeError(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("worktreeError", comment: ""), a0)
    }

    static func fetchWarning(_ a0: String, _ a1: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("fetchWarning", comment: ""), a0, a1)
    }

    static func fetchWarningAccessible(_ a0: String, _ a1: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("fetchWarningAccessible", comment: ""), a0, a1)
    }

    static func addAgentInstalledLabel(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("addAgentInstalledLabel", comment: ""), a0)
    }
    static func addAgentNotFound(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("addAgentNotFound", comment: ""), a0)
    }
    static func startAgentLabel(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("startAgentLabel", comment: ""), a0)
    }
    static func tipAgentWorktree(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("tipAgentWorktree", comment: ""), a0)
    }
    static func tipAgentMain(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("tipAgentMain", comment: ""), a0)
    }
    static func tipAgentFolder(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("tipAgentFolder", comment: ""), a0)
    }
    static func commandNotFound(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("commandNotFound", comment: ""), a0)
    }

    static func tryAgainAccessible(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("tryAgainAccessible", comment: ""), a0)
    }

    // MARK: - Closed work (C1 to C5, C8 to C11)

    static let closedWorkLabel = String(localized: "closedWorkLabel")
    static let closedWorkLabelAccessible = String(localized: "closedWorkLabelAccessible")
    static let closedWorkEmpty = String(localized: "closedWorkEmpty")
    static let resume = String(localized: "resume")
    static let resumeTooltip = String(localized: "resumeTooltip")
    static let open = String(localized: "open")
    static let linkOpenTitle = String(localized: "linkOpenTitle")
    static let fileOpenTitle = String(localized: "fileOpenTitle")
    static let folderOpenTitle = String(localized: "folderOpenTitle")
    static let fileRevealTitle = String(localized: "fileRevealTitle")
    static func linkOpensIn(_ app: String) -> String { format("linkOpensIn", app) }
    static let fileRevealBody = String(localized: "fileRevealBody")
    static let fileNoAppBody = String(localized: "fileNoAppBody")
    static let linkNoAppBody = String(localized: "linkNoAppBody")
    static let showInFinder = String(localized: "showInFinder")
    static let ok = String(localized: "ok")
    static let openTooltipWorktree = String(localized: "openTooltipWorktree")
    static let openTooltipBranch = String(localized: "openTooltipBranch")
    static let openTooltipMain = String(localized: "openTooltipMain")
    static let openTooltipFolder = String(localized: "openTooltipFolder")
    static let remove = String(localized: "remove")
    static let removeTooltip = String(localized: "removeTooltip")
    static let removeTooltipBranch = String(localized: "removeTooltipBranch")
    static let removeTooltipFolder = String(localized: "removeTooltipFolder")
    static let removeTooltipDelete = String(localized: "removeTooltipDelete")
    static let removeTooltipDeleteBranch = String(localized: "removeTooltipDeleteBranch")
    static let delete = String(localized: "delete")
    static let deleteErrorEmpty = String(localized: "deleteErrorEmpty")
    static let deleteErrorBody = String(localized: "deleteErrorBody")
    static let resumeErrorBody = String(localized: "resumeErrorBody")
    static let creatingWorktreeAccessible = String(localized: "creatingWorktreeAccessible")
    static let worktreeOpenErrorBody = String(localized: "worktreeOpenErrorBody")
    static let resumeBarText = String(localized: "resumeBarText")
    static let resumeBarTooltip = String(localized: "resumeBarTooltip")
    static let resumeSessionMenu = String(localized: "resumeSessionMenu")
    static let closeBodyWorktreeClaude = String(localized: "closeBodyWorktreeClaude")
    static let closeBodyWorktreeShell = String(localized: "closeBodyWorktreeShell")
    static let closeBodySharedClaude = String(localized: "closeBodySharedClaude")
    static let closeBodyMainShell = String(localized: "closeBodyMainShell")
    static let closeBodyFolderShell = String(localized: "closeBodyFolderShell")

    static func resumeAccessible(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("resumeAccessible", comment: ""), a0)
    }

    static func openAccessible(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("openAccessible", comment: ""), a0)
    }

    static func badgeBranch(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("badgeBranch", comment: ""), a0)
    }

    // Rule 12: a relative time names its event, as one string with the date as
    // its argument. A date in the future (clock skew) reads as now.

    static func lastRan(_ date: Date) -> String {
        String(
            localized: "lastRan",
            defaultValue: "last ran \(min(date, .now), format: .relative(presentation: .named))",
            comment:
                "Closed work row with a Claude session: follows the agent's mark and name, as in “Claude last ran yesterday”. The argument is a relative time."
        )
    }

    static func lastRanAccessible(_ date: Date) -> String {
        String(
            localized: "lastRanAccessible",
            defaultValue: "Claude last ran \(min(date, .now), format: .relative(presentation: .named))",
            comment:
                "Accessible name of a Closed work row's time with a Claude session. The argument is a relative time."
        )
    }

    static func committed(_ date: Date) -> String {
        String(
            localized: "committed",
            defaultValue: "Committed \(min(date, .now), format: .relative(presentation: .named))",
            comment:
                "Closed work row with no session: the last commit, as in “Committed 3 hours ago”. The argument is a relative time."
        )
    }

    static func committedAccessible(_ date: Date) -> String {
        String(
            localized: "committedAccessible",
            defaultValue: "Last committed \(min(date, .now), format: .relative(presentation: .named))",
            comment: "Accessible name of a Closed work row's last commit time. The argument is a relative time."
        )
    }

    static func removeAccessible(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("removeAccessible", comment: ""), a0)
    }

    static func deleteAccessible(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("deleteAccessible", comment: ""), a0)
    }

    static func deleteConfirmTitle(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("deleteConfirmTitle", comment: ""), a0)
    }

    static func deleteError(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("deleteError", comment: ""), a0)
    }

    /// The confirmation's detail: the non-zero parts of what a delete loses.
    static func deleteConfirmBody(_ loss: ClosedWork.Loss) -> String {
        var parts: [String] = []
        if loss.changedFiles > 0 {
            parts.append(
                String.localizedStringWithFormat(
                    NSLocalizedString("deleteConfirmChanges", comment: ""),
                    loss.changedFiles
                )
            )
        }
        if loss.isUnreadable {
            parts.append(String(localized: "deleteConfirmUnreadable"))
        }
        if loss.unmergedCommits > 0 {
            parts.append(
                String.localizedStringWithFormat(
                    NSLocalizedString("deleteConfirmCommits", comment: ""),
                    loss.unmergedCommits
                )
            )
        }
        return parts.joined(separator: " ")
    }

    static func warningAccessible(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("warningAccessible", comment: ""), a0)
    }

    static func resumeError(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("resumeError", comment: ""), a0)
    }

    static func creatingWorktree(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("creatingWorktree", comment: ""), a0)
    }

    static func resumeBarAccessible(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("resumeBarAccessible", comment: ""), a0)
    }

    // MARK: - Agent status (A1 to A3, N1, N2, E1)

    static let agentCodex = String(localized: "agentCodex")
    static let statusWorkingTip = String(localized: "statusWorkingTip")
    static let statusYourTurnTip = String(localized: "statusYourTurnTip")
    static let statusNeedsYouTip = String(localized: "statusNeedsYouTip")
    static let statusLoopTip = String(localized: "statusLoopTip")
    static let hooksOffTitleNoDetail = String(localized: "hooksOffTitleNoDetail")
    static let hooksOffBody = String(localized: "hooksOffBody")

    static func statusWorkingLabel(_ agent: String) -> String { format("statusWorkingLabel", agent) }
    static func statusYourTurnLabel(_ agent: String) -> String { format("statusYourTurnLabel", agent) }
    static func statusNeedsYouLabel(_ agent: String) -> String { format("statusNeedsYouLabel", agent) }
    static func notifyTurnEndedTitle(_ tab: String) -> String { format("notifyTurnEndedTitle", tab) }
    static func notifyTurnEndedSubtitle(_ project: String) -> String { format("notifyTurnEndedSubtitle", project) }
    static func notifyTurnEndedBodyWithMessage(_ message: String) -> String {
        format("notifyTurnEndedBodyWithMessage", message)
    }
    static func notifyTurnEndedBody(_ agent: String) -> String { format("notifyTurnEndedBody", agent) }
    static func notifyNeedsYouTitle(_ tab: String) -> String { format("notifyNeedsYouTitle", tab) }
    static func notifyNeedsYouSubtitle(_ project: String) -> String { format("notifyNeedsYouSubtitle", project) }
    static func notifyNeedsYouBodyWithMessage(_ message: String) -> String {
        format("notifyNeedsYouBodyWithMessage", message)
    }
    static func notifyNeedsYouBodyTool(_ agent: String, _ tool: String) -> String {
        format("notifyNeedsYouBodyTool", agent, tool)
    }
    static func notifyNeedsYouBody(_ agent: String) -> String { format("notifyNeedsYouBody", agent) }
    static func hooksOffTitle(_ error: String) -> String { format("hooksOffTitle", error) }
    static func errorAccessible(_ title: String) -> String { format("errorAccessible", title) }

    // MARK: - Worktrees left in their old folder

    static let worktreeSkipsTitle = String(localized: "worktreeSkipsTitle")
    static let worktreeSkipsFix = String(localized: "worktreeSkipsFix")

    static func worktreeFolderUnsafe(_ folder: String) -> String { format("worktreeFolderUnsafe", folder) }

    static func worktreeSkip(_ skip: WorktreeMigration.Skip) -> String {
        switch skip.reason {
        case .exists(let target): format("worktreeSkipExists", skip.path, target)
        case .failed(let message): format("worktreeSkipFailed", skip.path, message)
        }
    }

    // MARK: - Feedback (S1 to S7)

    static let feedbackButton = String(localized: "feedbackButton")
    static let sendFeedbackMenu = String(localized: "sendFeedbackMenu")
    static let feedbackSheetTitle = String(localized: "feedbackSheetTitle")
    static let feedbackTypeLabel = String(localized: "feedbackTypeLabel")
    static let feedbackBug = String(localized: "feedbackBug")
    static let feedbackFeatureRequest = String(localized: "feedbackFeatureRequest")
    static let feedbackOther = String(localized: "feedbackOther")
    static let feedbackTitleLabel = String(localized: "feedbackTitleLabel")
    static let feedbackTitlePlaceholder = String(localized: "feedbackTitlePlaceholder")
    static let feedbackDescriptionLabel = String(localized: "feedbackDescriptionLabel")
    static let feedbackBugPlaceholder = String(localized: "feedbackBugPlaceholder")
    static let feedbackFeaturePlaceholder = String(localized: "feedbackFeaturePlaceholder")
    static let feedbackOtherPlaceholder = String(localized: "feedbackOtherPlaceholder")
    static let feedbackContinue = String(localized: "feedbackContinue")
    static let feedbackOpenFailed = String(localized: "feedbackOpenFailed")
    static let feedbackTooLong = String(localized: "feedbackTooLong")

    // MARK: - Settings

    static let settingsButton = String(localized: "settingsButton")
    static let settingsMenu = String(localized: "settingsMenu")
    static let settingsMarkdownSection = String(localized: "settingsMarkdownSection")
    static let settingsNewWorkSection = String(localized: "settingsNewWorkSection")
    static let settingsMarkdownLinks = String(localized: "settingsMarkdownLinks")
    static let settingsMarkdownLinksHint = String(localized: "settingsMarkdownLinksHint")
    static let settingsLinksWorkbench = String(localized: "settingsLinksWorkbench")
    static let settingsLinksDefaultApp = String(localized: "settingsLinksDefaultApp")
    static let settingsWebImages = String(localized: "settingsWebImages")
    static let settingsWebImagesHint = String(localized: "settingsWebImagesHint")
    static let settingsLaunchAnimation = String(localized: "settingsLaunchAnimation")
    static let settingsWorktreesSection = String(localized: "settingsWorktreesSection")
    static let settingsRemoveMerged = String(localized: "settingsRemoveMerged")
    static let settingsRemoveMergedHint = String(localized: "settingsRemoveMergedHint")
    static let settingsLaunchAnimationHint = String(localized: "settingsLaunchAnimationHint")

    static func feedbackDetails(_ details: AppDetails) -> String {
        format("feedbackDetails", details.version, details.build, details.macOS)
    }

    static func feedbackSentFrom(_ details: AppDetails) -> String {
        format("feedbackSentFrom", details.version, details.build, details.macOS)
    }

    // MARK: - Updates

    static let updateErrorNoDMG = String(localized: "updateErrorNoDMG")
    static let updateErrorNoApp = String(localized: "updateErrorNoApp")
    static let updateErrorNotSigned = String(localized: "updateErrorNotSigned")
    static let updateRetryHint = String(localized: "updateRetryHint")
    static let updateReleaseHint = String(localized: "updateReleaseHint")
    static let checkForUpdates = String(localized: "checkForUpdates")
    static let updateNow = String(localized: "updateNow")
    static let updateLater = String(localized: "updateLater")
    static let updateCheckFailed = String(localized: "updateCheckFailed")
    static let updateFailed = String(localized: "updateFailed")
    static let updateMoveTitle = String(localized: "updateMoveTitle")
    static let updateMoveBody = String(localized: "updateMoveBody")
    static let updateProgressBody = String(localized: "updateProgressBody")
    static let updateDownloadProgressLabel = String(localized: "updateDownloadProgressLabel")
    static let updateCheckingProgressLabel = String(localized: "updateCheckingProgressLabel")

    static func updateAvailableTitle(_ version: String) -> String { format("updateAvailableTitle", version) }
    static func updateAvailableBody(_ version: String) -> String { format("updateAvailableBody", version) }
    static func updateNewest(_ version: String) -> String { format("updateNewest", version) }
    static func updateReadyTitle(_ version: String) -> String { format("updateReadyTitle", version) }
    static func updateReadyBody(_ version: String) -> String { format("updateReadyBody", version) }
    static func updateDownloadingTitle(_ version: String) -> String { format("updateDownloadingTitle", version) }
    static func updateCheckingTitle(_ version: String) -> String { format("updateCheckingTitle", version) }
    static func quitAlertUpdateNote(_ version: String) -> String { format("quitAlertUpdateNote", version) }

    static func updateErrorVersion(found: String, expected: String) -> String {
        format("updateErrorVersion", found, expected)
    }
    static func updateErrorCommand(_ tool: String) -> String { format("updateErrorCommand", tool) }
    static func updateErrorStatus(_ status: Int) -> String { format("updateErrorStatus", status) }

    private static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: NSLocalizedString(key, comment: ""), locale: .current, arguments: arguments)
    }
}

// MARK: - Checkout warnings and the current folder (spec "Checkout warnings", "Current folder and branch")

extension L10n {
    /// "1 uncommitted file", "5 uncommitted files".
    static func uncommittedFiles(_ count: Int) -> String {
        count == 1 ? String(localized: "uncommittedFilesOne") : format("uncommittedFilesOther", count)
    }
    static func checkoutFilesTitle(_ files: String) -> String { format("checkoutFilesTitle", files) }
    static func checkoutFilesCause(
        folder: String,
        files: String,
        branch: String,
        pullRequest: Int,
        date: String
    ) -> String {
        format("checkoutFilesCause", folder, files, branch, pullRequest, date)
    }
    static func checkoutFilesAction(count: Int, defaultBranch: String) -> String {
        format(count == 1 ? "checkoutFileActionHere" : "checkoutFilesActionHere", defaultBranch)
    }
    static func checkoutMergedTitle(_ branch: String) -> String { format("checkoutMergedTitle", branch) }
    static func checkoutMergedCause(pullRequest: Int, date: String, folder: String, defaultBranch: String) -> String {
        format("checkoutMergedCause", pullRequest, date, folder, defaultBranch)
    }
    static func checkoutMergedFix(agent: String, defaultBranch: String) -> String {
        format("checkoutMergedFix", agent, defaultBranch)
    }
    static func checkoutMergedAsk(defaultBranch: String) -> String { format("checkoutMergedAsk", defaultBranch) }
    static func checkoutPromptFiles(branch: String, pullRequest: Int, files: String, defaultBranch: String) -> String {
        format("checkoutPromptFiles", branch, pullRequest, files, defaultBranch)
    }
    static func checkoutPromptMerged(branch: String, pullRequest: Int, remote: String, defaultBranch: String) -> String
    {
        format("checkoutPromptMerged", branch, pullRequest, remote, defaultBranch)
    }
    static func fixWith(_ agent: String) -> String { format("fixWith", agent) }
    static func fixPasted(_ agent: String) -> String { format("fixPasted", agent) }
    static func fixTooltip(agent: String, prompt: String) -> String { format("fixTooltip", agent, prompt) }
    static func fixNeedsYou(_ agent: String) -> String { format("fixNeedsYou", agent) }
    static func fixAccessible(agent: String, folder: String) -> String { format("fixAccessible", agent, folder) }
    static let dismissWarning = String(localized: "dismissWarning")
    static let dismissWarningTooltip = String(localized: "dismissWarningTooltip")
    static func dismissWarningAccessible(_ folder: String) -> String { format("dismissWarningAccessible", folder) }
    static func movedFrom(_ path: String) -> String { format("movedFrom", path) }
    static let gitHubNoticeTitle = String(localized: "gitHubNoticeTitle")
    static let gitHubSignedOut = String(localized: "gitHubSignedOut")
    static let gitHubSignIn = String(localized: "gitHubSignIn")
    static let gitHubSignOut = String(localized: "gitHubSignOut")
    static let gitHubSignInTitle = String(localized: "gitHubSignInTitle")
    static let gitHubSignInBody = String(localized: "gitHubSignInBody")
    static let gitHubCopyAndOpen = String(localized: "gitHubCopyAndOpen")
    static let gitHubWaiting = String(localized: "gitHubWaiting")
    static let gitHubCodeExpired = String(localized: "gitHubCodeExpired")
    static let gitHubDenied = String(localized: "gitHubDenied")
    static let gitHubUnreachable = String(localized: "gitHubUnreachable")
    static func branchOther(_ defaultBranch: String) -> String { format("branchOther", defaultBranch) }
    static func branchMerged(pullRequest: Int, date: String) -> String { format("branchMerged", pullRequest, date) }
    static func branchMergedForAgent(_ pullRequest: Int) -> String { format("branchMergedForAgent", pullRequest) }
    static func newWorkAgentFilesTitle(_ count: Int) -> String {
        format("newWorkAgentFilesTitle", uncommittedFiles(count))
    }
    static func newWorkAgentFilesBody(folder: String, count: Int, branch: String, which: String) -> String {
        format("newWorkAgentFilesBody", folder, uncommittedFiles(count), branch, which)
    }
    static func newWorktreeKeepsFiles(folder: String, count: Int, branch: String, defaultBranch: String) -> String {
        format(
            count == 1 ? "newWorktreeKeepsFile" : "newWorktreeKeepsFiles",
            folder,
            uncommittedFiles(count),
            branch,
            defaultBranch
        )
    }
    static func agentFilesRequest(branch: String, which: String, files: String) -> String {
        format("agentFilesRequest", branch, which, files)
    }
    static func agentFilesRequest(branch: String, which: String, files: String, task: String) -> String {
        format("agentFilesRequestThenTask", branch, which, files, task)
    }
    static func agentWorktreeNote(folder: String, files: String, branch: String) -> String {
        format("agentWorktreeNote", folder, files, branch)
    }
}

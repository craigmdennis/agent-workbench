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
    static let startTerminalLabel = String(localized: "startTerminalLabel")
    static let startClaudeLabel = String(localized: "startClaudeLabel")
    static let tipTerminalWorktree = String(localized: "tipTerminalWorktree")
    static let tipClaudeWorktree = String(localized: "tipClaudeWorktree")
    static let tipTerminalMain = String(localized: "tipTerminalMain")
    static let tipClaudeMain = String(localized: "tipClaudeMain")
    static let tipTerminalFolder = String(localized: "tipTerminalFolder")
    static let tipClaudeFolder = String(localized: "tipClaudeFolder")
    static let noGitLine = String(localized: "noGitLine")
    static let mainInUseBody = String(localized: "mainInUseBody")
    static let progressWorktreeAccessible = String(localized: "progressWorktreeAccessible")
    static let badgeWorktree = String(localized: "badgeWorktree")
    static let badgeFolder = String(localized: "badgeFolder")
    static let badgeMainTooltip = String(localized: "badgeMainTooltip")
    static let pathTooltip = String(localized: "pathTooltip")
    static let renameTooltip = String(localized: "renameTooltip")
    static let closeTooltip = String(localized: "closeTooltip")
    static let closeAlertTitle = String(localized: "closeAlertTitle")
    static let closeAlertBody = String(localized: "closeAlertBody")
    static let closeAlertClose = String(localized: "closeAlertClose")
    static let worktreeErrorEmpty = String(localized: "worktreeErrorEmpty")
    static let worktreeErrorBody = String(localized: "worktreeErrorBody")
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

    static func progressWorktree(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("progressWorktree", comment: ""), a0)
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

    static func renameProjectAccessible(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("renameProjectAccessible", comment: ""), a0)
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

    static func commandNotFound(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("commandNotFound", comment: ""), a0)
    }

    static func tryAgainAccessible(_ a0: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("tryAgainAccessible", comment: ""), a0)
    }
}

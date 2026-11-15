import Foundation

/// Localized strings from `copy.md`, resolved through the String Catalog
/// (`Localizable.xcstrings`). S12 uses the catalog's plural.
enum L10n {
    static let noProjectsTitle = String(localized: "noProjectsTitle")
    static let noProjectsBody = String(localized: "noProjectsBody")
    static let newProject = String(localized: "newProject")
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

    static func duplicateTitle(folder: String, other: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("duplicateTitle", comment: ""), folder, other)
    }

    static func restoredFrom(_ quitTime: String) -> String {
        String.localizedStringWithFormat(NSLocalizedString("restoredFrom", comment: ""), quitTime)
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
}

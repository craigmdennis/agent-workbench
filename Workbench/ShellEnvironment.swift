import Foundation
import AppKit

/// Process-environment setup that runs before libghostty starts.
enum ShellEnvironment {
    static let ghosttyBundleID = "com.mitchellh.ghostty"

    /// Names of the variables a shell must not inherit from Workbench: any
    /// that starts with `CLAUDE`, so Claude Code in a Workbench terminal does
    /// not see itself as a child session.
    static func hiddenVariableNames(in environment: [String: String]) -> [String] {
        environment.keys.filter { $0.hasPrefix("CLAUDE") }.sorted()
    }

    /// libghostty has no per-surface way to remove a variable, so the
    /// variables leave Workbench's own environment.
    static func scrubProcessEnvironment() {
        for name in hiddenVariableNames(in: ProcessInfo.processInfo.environment) {
            unsetenv(name)
        }
    }

    /// The `Contents/Resources/ghostty` folder of the Ghostty app at `appURL`,
    /// or nil when the app is missing or has no such folder.
    static func resourcesDirectory(inApp appURL: URL?) -> String? {
        guard let appURL else { return nil }
        let url = appURL.appendingPathComponent("Contents/Resources/ghostty", isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        return url.path
    }

    /// Points libghostty at the installed Ghostty app's themes. An existing
    /// `GHOSTTY_RESOURCES_DIR` wins; with no Ghostty installed it stays unset.
    static func configureGhosttyResources(appURL: URL? = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ghosttyBundleID)) {
        guard getenv("GHOSTTY_RESOURCES_DIR") == nil,
              let path = resourcesDirectory(inApp: appURL) else { return }
        setenv("GHOSTTY_RESOURCES_DIR", path, 1)
    }
}

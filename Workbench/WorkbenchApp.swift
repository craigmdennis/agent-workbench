import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak static var model: AppModel?
    let updates = UpdateController()
    /// Markdown files opened with Workbench before the window appeared; `AppModel.start` opens them.
    static var pendingMarkdownFiles: [URL] = []
    /// The main window's identifier, and SwiftUI's action that opens it, which `ContentView` stores.
    static let mainWindowID = "main"
    static var openWindow: OpenWindowAction?

    /// A Markdown file opened with Workbench from Finder opens in a Markdown tab.
    func application(_ application: NSApplication, open urls: [URL]) {
        let files = urls.filter {
            $0.isFileURL && GhosttyRuntime.markdownExtensions.contains($0.pathExtension.lowercased())
        }
        guard let model = Self.model, model.hasStarted else {
            Self.pendingMarkdownFiles += files
            return
        }
        for file in files { model.openMarkdown(file: file, fromTab: nil) }
        // Workbench keeps running with its window closed; the open event adds no window.
        if !files.isEmpty, !NSApp.windows.contains(where: \.isVisible) {
            Self.openWindow?(id: Self.mainWindowID)
        }
    }

    /// S18: ask before quitting when a terminal runs a process. A logout, restart or
    /// shutdown is never blocked, as in Ghostty.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = Self.model, model.needsConfirmQuit else { return .terminateNow }
        if Updater.isSessionEnding(NSAppleEventManager.shared().currentAppleEvent) {
            return .terminateNow
        }
        let alert = NSAlert()
        alert.messageText = L10n.quitAlertTitle
        alert.informativeText = Updater.quitAlertBody(updateVersion: updates.stagedVersion)
        alert.addButton(withTitle: L10n.quitAlertQuit)  // default
        alert.addButton(withTitle: L10n.cancel)
        let answer: (NSApplication.ModalResponse) -> Void = { response in
            NSApp.reply(toApplicationShouldTerminate: response == .alertFirstButtonReturn)
        }
        if let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) {
            alert.beginSheetModal(for: window, completionHandler: answer)
        } else {
            answer(alert.runModal())
        }
        return .terminateLater
    }

    /// The hook socket's file and folder go with the app.
    func applicationWillTerminate(_ notification: Notification) {
        Self.model?.stopAgentHooks()
        updates.installStagedUpdate()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if !DEBUG
        Task { await updates.check(userInitiated: false) }
        #endif
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        #if DEBUG
        // Force light or dark appearance from a `-appearance` launch argument,
        // for screenshots. Debug only.
        if let appearance = UserDefaults.standard.string(forKey: "appearance") {
            switch appearance {
            case "light": NSApp.appearance = NSAppearance(named: .aqua)
            case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
            default: break
            }
        }
        #endif
    }
}

@main
@MainActor
struct WorkbenchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    // A private `@State` defers its initial value until SwiftUI installs the
    // state, after NSApplication exists; the Ghostty runtime needs `NSApp`.
    @State private var model = AppModel(initial: initialState())

    private static func initialState() -> AppInitialState {
        #if DEBUG
        if let fixture = Fixture.fromLaunchArguments() {
            return FixtureFactory.makeInitialState(for: fixture)
        }
        #endif
        return .fromPersistence()
    }

    var body: some Scene {
        WindowGroup(id: AppDelegate.mainWindowID) {
            ContentView(model: model)
        }
        // AppDelegate opens files; an open event adds no window.
        .handlesExternalEvents(matching: [])
        // The concept's title bar row is 42 pt; the compact toolbar is the nearest system height.
        .windowToolbarStyle(.unifiedCompact)
        .commands {
            #if !DEBUG
            CommandGroup(after: .appInfo) {
                Button(L10n.checkForUpdates) { Task { await appDelegate.updates.check(userInitiated: true) } }
            }
            #endif
            // Replaces the system's Control-Command-S item (decision 32).
            CommandGroup(before: .sidebar) {
                Button(model.sidebarVisible ? L10n.hideSidebar : L10n.showSidebar) { model.toggleSidebar() }
                    .keyboardShortcut("b", modifiers: .command)
                Button(model.anySidebarVisible ? L10n.hideSidebars : L10n.showSidebars) { model.toggleAllSidebars() }
                    .keyboardShortcut(".", modifiers: .command)
                Button(L10n.focusProjects) { model.focusProjects() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                Divider()
            }

            CommandGroup(after: .newItem) {
                Button("New Tab") { model.addTab() }
                    .keyboardShortcut("t", modifiers: .command)
                    .disabled(model.store.selectedProject == nil)
                // Rule 7: each rename has a menu item as well as the double-click.
                Button(L10n.renameTabMenu, action: model.renameActiveTab)
                    .disabled(!model.canRenameActiveTab)
                Button(L10n.renameProjectMenu, action: model.renameSelectedProject)
                    .disabled(model.store.selectedProject == nil)
                // Rule 7: the C10 bar's Resume.
                Button(L10n.resumeSessionMenu, action: model.resumeActiveTab)
                    .disabled(!model.canResumeActiveTab)
            }

            // Replaces the window's "Close" so that Command-W closes the tab, as in Ghostty.
            CommandGroup(replacing: .saveItem) {
                Button("Close Tab") { model.closeSelectedTab() }
                    .keyboardShortcut("w", modifiers: .command)
                    .disabled(!model.canCloseActiveTab)
                Button("Close Window") { NSApp.keyWindow?.performClose(nil) }
                    .keyboardShortcut("w", modifiers: [.command, .shift])
            }

            CommandGroup(after: .windowArrangement) {
                Divider()
                Button("Show Previous Tab") { model.selectTab(.previous) }
                    .keyboardShortcut("[", modifiers: [.command, .shift])
                Button("Show Next Tab") { model.selectTab(.next) }
                    .keyboardShortcut("]", modifiers: [.command, .shift])
                Menu("Select Tab") {
                    ForEach(1...8, id: \.self) { number in
                        Button("Tab \(number)") { model.selectTab(.number(number)) }
                            .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .command)
                    }
                    Button("Last Tab") { model.selectTab(.last) }
                        .keyboardShortcut("9", modifiers: .command)
                }
                .disabled(model.store.selectedProject == nil)
            }

            // Rule 7: the sidebar's Settings button, also with the sidebar hidden.
            CommandGroup(replacing: .appSettings) {
                Button(L10n.settingsMenu, action: model.presentSettings)
                    .keyboardShortcut(",", modifiers: .command)
                    .disabled(model.settingsShown || model.feedbackDraft != nil || model.signIn != nil)
            }
            // Rule 7: the sidebar's Feedback button, also with the sidebar hidden.
            CommandGroup(after: .help) {
                Button(L10n.sendFeedbackMenu, action: model.presentFeedback)
                    .disabled(model.feedbackDraft != nil || model.settingsShown || model.signIn != nil)
            }

            // The system Edit menu stays whole (rule 11): its items go to the
            // first responder, a text field or the terminal (`TerminalSurface`).
            // Find, Spelling and Grammar, Substitutions, Transformations and Speech.
            TextEditingCommands()
            // SwiftUI's Edit menu has no Paste and Match Style; it goes to the
            // first responder, as the system item does.
            CommandGroup(after: .pasteboard) {
                Button("Paste and Match Style") {
                    NSApp.sendAction(#selector(NSTextView.pasteAsPlainText(_:)), to: nil, from: nil)
                }
                .keyboardShortcut("v", modifiers: [.command, .option, .shift])
            }
        }
    }
}

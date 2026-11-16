import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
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
    @StateObject private var model: AppModel

    init() {
        let initial: AppInitialState
        #if DEBUG
        if let fixture = Fixture.fromLaunchArguments() {
            initial = FixtureFactory.makeInitialState(for: fixture)
        } else {
            initial = .fromPersistence()
        }
        #else
        initial = .fromPersistence()
        #endif
        _model = StateObject(wrappedValue: AppModel(initial: initial))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
        }
        .commands {
            SidebarCommands()

            CommandGroup(after: .newItem) {
                Button("New Tab") { model.addTab() }
                    .keyboardShortcut("t", modifiers: .command)
                    .disabled(model.store.selectedProject == nil)
            }

            // Replaces the window's "Close" so that Command-W closes the tab, as in Ghostty.
            CommandGroup(replacing: .saveItem) {
                Button("Close Tab") { model.closeSelectedTab() }
                    .keyboardShortcut("w", modifiers: .command)
                    .disabled(model.activeTab == nil)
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

            CommandGroup(replacing: .pasteboard) {
                Button("Copy") {
                    model.performEditAction("copy_to_clipboard")
                }
                .keyboardShortcut("c", modifiers: .command)

                Button("Paste") {
                    model.performEditAction("paste_from_clipboard")
                }
                .keyboardShortcut("v", modifiers: .command)

                Button("Select All") {
                    model.performEditAction("select_all")
                }
                .keyboardShortcut("a", modifiers: .command)
            }
        }
    }
}

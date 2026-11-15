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

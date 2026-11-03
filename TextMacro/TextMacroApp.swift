import AppKit
import SwiftUI

@main
struct TextMacroApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let controller = AppController.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent()
                .environment(controller)
        } label: {
            MenuBarLabel()
                .environment(controller)
        }

        Window("TextMacro", id: "editor") {
            EditorView()
                .environment(controller)
        }
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        Window("TextMacro Settings", id: "settings") {
            SettingsView()
                .environment(controller)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppController.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppController.shared.runner.restoreClipboardNow()
        AppController.shared.store.saveNow()
    }
}

/// The menu bar icon. It's on screen from launch, so it also hooks up window opening.
private struct MenuBarLabel: View {
    @Environment(AppController.self) private var controller
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: symbol)
            .task {
                controller.openWindowAction = { openWindow(id: $0) }
                if controller.shouldShowEditorAtLaunch { controller.showWindow("editor") }
            }
    }

    private var symbol: String {
        if !controller.permissions.isTrusted { return "exclamationmark.triangle" }
        return controller.isPaused ? "pause.circle" : "keyboard"
    }
}

private struct MenuContent: View {
    @Environment(AppController.self) private var controller

    var body: some View {
        @Bindable var controller = controller
        if !controller.permissions.isTrusted {
            Button("Turn On Accessibility Permission…") { controller.permissions.openSystemSettings() }
            Divider()
        }
        Toggle("Pause Macros", isOn: $controller.isPaused)
        Button(quickSearchTitle) { controller.quickSearch.show() }
        Divider()
        Button("Edit Macros…") { controller.showWindow("editor") }
        Button("Settings…") { controller.showWindow("settings") }
            .keyboardShortcut(",")
        Divider()
        Button("Quit TextMacro") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var quickSearchTitle: String {
        guard let combo = controller.store.settings.quickSearchShortcut else { return "Quick Search" }
        return "Quick Search (\(combo.displayString))"
    }
}

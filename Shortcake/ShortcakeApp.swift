// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit
import SwiftUI

@main
struct ShortcakeApp: App {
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
        .commands {
            // The app menu while the editor is open.
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { AppController.shared.windows.show(.settings) }
                    .keyboardShortcut(",")
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Shortcake launches as a regular app and steps back to menu-bar-only here, before
    /// any window or Dock icon appears. (Declaring LSUIElement in Info.plist instead makes
    /// macOS skip setting up the app's menu bar, and when a window later turns Shortcake into
    /// a regular app, its menus at the top of the screen take seconds to open until you
    /// switch to another app and back.)
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppController.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppController.shared.runner.restoreClipboardNow()
        AppController.shared.store.saveNow()
    }

    /// Clicking the Dock icon (shown while a window is open) brings the editor back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { AppController.shared.windows.show(.editor) }
        return true
    }
}

/// The menu bar icon. It's on screen from launch, so it also opens the editor on first run.
private struct MenuBarLabel: View {
    @Environment(AppController.self) private var controller

    var body: some View {
        icon
            .task {
                if controller.shouldShowEditorAtLaunch { controller.windows.show(.editor) }
            }
    }

    /// The cake glyph, or a system symbol when something needs attention.
    @ViewBuilder private var icon: some View {
        if let symbol {
            Image(systemName: symbol)
        } else {
            Image(.menuBarIcon)
                .accessibilityLabel("Shortcake")
        }
    }

    private var symbol: String? {
        if !controller.permissions.isTrusted { return "exclamationmark.triangle" }
        return controller.isPaused ? "pause.circle" : nil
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
        Button("Edit Macros…") { controller.windows.show(.editor) }
        Button("Settings…") { controller.windows.show(.settings) }
            .keyboardShortcut(",")
        Button("Show Expansion Log…") { controller.windows.show(.log) }
        Button(updateTitle, action: showUpdate)
        Divider()
        Button("Quit Shortcake") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// "Check for Updates…", or "Install Shortcake 0.9.7…" once a check has found one.
    private var updateTitle: String {
        guard let release = controller.updater.newest else { return "Check for Updates…" }
        if case .working = controller.updater.phase { return "Installing Shortcake \(release.version)…" }
        return "Install Shortcake \(release.version)…"
    }

    private func showUpdate() {
        if controller.updater.newest == nil { controller.updater.checkNow() }
        controller.windows.show(.update)
    }

    private var quickSearchTitle: String {
        guard let combo = controller.store.settings.quickSearchShortcut else { return "Quick Search" }
        return "Quick Search (\(combo.displayString))"
    }
}

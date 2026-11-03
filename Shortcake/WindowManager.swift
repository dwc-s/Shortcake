// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit
import SwiftUI

enum AppWindow {
    case editor
    case settings
}

/// Opens the editor and settings windows.
///
/// Shortcake normally runs as a menu bar app with no Dock icon. Apps like that
/// don't reliably get keyboard focus for their windows, so while one of our windows
/// is open we switch to a regular app (Dock icon, ⌘-Tab, normal focus) and switch
/// back when the last one closes.
final class WindowManager: NSObject, NSWindowDelegate {
    private unowned let controller: AppController
    private var windows: [AppWindow: NSWindow] = [:]

    init(controller: AppController) {
        self.controller = controller
    }

    func show(_ kind: AppWindow) {
        let window = windows[kind] ?? makeWindow(kind)
        windows[kind] = window
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        // Becoming a regular app takes effect a moment later; ask again once it has.
        DispatchQueue.main.async {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        let othersOpen = windows.values.contains { $0 !== closing && $0.isVisible }
        if !othersOpen {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private func makeWindow(_ kind: AppWindow) -> NSWindow {
        let window: NSWindow
        switch kind {
        case .editor:
            let hosting = NSHostingController(rootView: AnyView(EditorView().environment(controller)))
            hosting.sceneBridgingOptions = [.toolbars, .title]
            hosting.sizingOptions = [.minSize]
            window = NSWindow(contentViewController: hosting)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.title = "Shortcake"
            window.toolbarStyle = .unified
            window.setContentSize(NSSize(width: 960, height: 620))
            window.setFrameAutosaveName("ShortcakeEditor")
        case .settings:
            let hosting = NSHostingController(rootView: AnyView(SettingsView().environment(controller)))
            hosting.sizingOptions = [.preferredContentSize]
            window = NSWindow(contentViewController: hosting)
            window.styleMask = [.titled, .closable]
            window.title = "Shortcake Settings"
        }
        window.isReleasedWhenClosed = false
        // Open on the desktop Space you're looking at, not wherever it was last.
        window.collectionBehavior = [.moveToActiveSpace]
        window.delegate = self
        if !window.setFrameUsingName(window.frameAutosaveName) { window.center() }
        return window
    }
}

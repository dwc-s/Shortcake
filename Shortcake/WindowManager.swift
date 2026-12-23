// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit
import SwiftUI

enum AppWindow {
    case editor
    case settings
    case update
    case log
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
            window = NSWindow(contentViewController: hosting)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.title = "Shortcake"
            window.toolbarStyle = .unified
            window.contentMinSize = NSSize(width: 860, height: 520)
            window.setContentSize(NSSize(width: 960, height: 620))
            window.setFrameAutosaveName("ShortcakeEditor")
        case .settings:
            let hosting = NSHostingController(rootView: AnyView(SettingsView().environment(controller)))
            window = NSWindow(contentViewController: hosting)
            window.styleMask = [.titled, .closable, .resizable]
            window.title = "Shortcake Settings"
            window.contentMinSize = NSSize(width: 480, height: 360)
            window.setContentSize(NSSize(width: 560, height: 600))
            window.setFrameAutosaveName("ShortcakeSettings")
        case .update:
            let hosting = NSHostingController(rootView: AnyView(UpdateView().environment(controller)))
            window = NSWindow(contentViewController: hosting)
            window.styleMask = [.titled, .closable, .resizable]
            window.title = "Software Update"
            window.contentMinSize = NSSize(width: 440, height: 300)
            window.setContentSize(NSSize(width: 520, height: 460))
            window.setFrameAutosaveName("ShortcakeUpdate")
        case .log:
            let hosting = NSHostingController(rootView: AnyView(ExpansionLogView().environment(controller)))
            window = NSWindow(contentViewController: hosting)
            window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
            window.title = "Expansion Log"
            window.contentMinSize = NSSize(width: 460, height: 300)
            window.setContentSize(NSSize(width: 620, height: 520))
            window.setFrameAutosaveName("ShortcakeExpansionLog")
        }
        // The window's size is ours, not SwiftUI's. Letting the hosting controller
        // resize the window to fit its content (sizingOptions) can loop forever on
        // scaled Retina screens, where rounding to whole pixels makes the measured
        // height flip back and forth, and AppKit then stops the app.
        (window.contentViewController as? NSHostingController<AnyView>)?.sizingOptions = []
        window.isReleasedWhenClosed = false
        // Open on the desktop Space you're looking at, not wherever it was last.
        window.collectionBehavior = [.moveToActiveSpace]
        window.delegate = self
        if !window.setFrameUsingName(window.frameAutosaveName) { window.center() }
        return window
    }
}

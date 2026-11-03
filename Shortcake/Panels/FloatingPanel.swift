// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit
import SwiftUI

/// A Spotlight-style popup that takes keyboard focus without bringing Shortcake to the
/// front, so when it closes, focus goes straight back to the app you were typing in.
final class FloatingPanel: NSPanel {
    var onClose: (() -> Void)?

    static var isOwnPanelKey: Bool {
        NSApp.windows.contains { $0 is FloatingPanel && $0.isKeyWindow }
    }

    init<Content: View>(rootView: Content) {
        super.init(
            contentRect: .zero,
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
            backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        animationBehavior = .utilityWindow
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = true
        }
        let hosting = NSHostingView(rootView: rootView)
        contentView = hosting
        setContentSize(hosting.fittingSize)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Shows the panel near the top of the screen the mouse is on.
    func present() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            let origin = NSPoint(
                x: visible.midX - frame.width / 2,
                y: visible.maxY - visible.height * 0.22 - frame.height)
            setFrameOrigin(origin)
        }
        makeKeyAndOrderFront(nil)
    }

    /// Clicking anywhere else dismisses the panel.
    override func resignKey() {
        super.resignKey()
        dismiss()
    }

    override func cancelOperation(_ sender: Any?) {
        dismiss()
    }

    /// Safe to call more than once; ordering out triggers resignKey, which calls this again.
    func dismiss() {
        guard !isDismissed else { return }
        isDismissed = true
        orderOut(nil)
        let callback = onClose
        onClose = nil
        callback?()
    }

    private var isDismissed = false
}

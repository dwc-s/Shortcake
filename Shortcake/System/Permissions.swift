// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit
import ApplicationServices

/// Tracks the Accessibility permission, which lets Shortcake see typing in
/// other apps and type into them.
@Observable
final class Permissions {
    private(set) var isTrusted = AXIsProcessTrusted()
    /// Called after every check (every 1.5 seconds), not just when permission changes.
    @ObservationIgnored var onCheck: ((Bool) -> Void)?
    @ObservationIgnored private var watchTask: Task<Void, Never>?

    /// Shows the system's "allow accessibility" prompt if permission is missing.
    func requestIfNeeded() {
        guard !isTrusted else { return }
        // The documented key kAXTrustedCheckOptionPrompt is a mutable C global, which
        // Swift 6 won't read from here, so use its string value directly.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        update(AXIsProcessTrustedWithOptions(options))
    }

    func openSystemSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    /// Permission can be granted or removed at any time in System Settings, so poll.
    func startWatching() {
        watchTask?.cancel()
        watchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                self?.update(AXIsProcessTrusted())
            }
        }
    }

    private func update(_ trusted: Bool) {
        if trusted != isTrusted { isTrusted = trusted }
        onCheck?(trusted)
    }
}

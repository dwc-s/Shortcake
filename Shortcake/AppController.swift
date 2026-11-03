// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit
import ServiceManagement

/// Ties everything together: storage, sync, permission, the keyboard watcher,
/// shortcuts, popups and windows.
@Observable
final class AppController {
    static let shared = AppController()

    let store = MacroStore()
    let permissions = Permissions()
    @ObservationIgnored private(set) lazy var sync = ICloudSync(store: store)
    @ObservationIgnored private(set) lazy var runner = MacroRunner(controller: self)
    @ObservationIgnored private(set) lazy var monitor = KeyboardMonitor(controller: self)
    @ObservationIgnored private(set) lazy var quickSearch = QuickSearchController(controller: self)
    @ObservationIgnored private(set) lazy var suggestions = SuggestionController()
    @ObservationIgnored private(set) lazy var windows = WindowManager(controller: self)

    var isPaused = false {
        didSet {
            monitor.reset()
            refreshHotKeys()
        }
    }

    /// True while a shortcut field is listening, so existing shortcuts don't fire.
    var isRecordingShortcut = false {
        didSet { refreshHotKeys() }
    }

    /// Macros whose shortcut another app (or macro) already owns.
    private(set) var unavailableShortcuts: Set<UUID> = []
    private(set) var quickSearchShortcutUnavailable = false
    /// A macro just created with +, whose first abbreviation box should get the cursor.
    @ObservationIgnored var macroToFocus: UUID?

    @ObservationIgnored private var frontmostBundleID: String?
    @ObservationIgnored private var frontmostPID: pid_t = 0
    @ObservationIgnored private var hotKeysBlocked = false

    private init() {}

    func start() {
        store.load()
        store.onChange = { [weak self] in self?.refreshHotKeys() }
        store.onLocalEdit = { [weak self] in self?.sync.localDidChange() }
        sync.startIfEnabled()

        HotKeyCenter.shared.install()
        if let app = NSWorkspace.shared.frontmostApplication {
            frontmostBundleID = app.bundleIdentifier
            frontmostPID = app.processIdentifier
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier
            let pid = app?.processIdentifier ?? 0
            MainActor.assumeIsolated { self?.frontmostAppChanged(bundleID: bundleID, pid: pid) }
        }
        // Catch up on edits from other Macs after the Mac wakes up.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync.syncNow() }
        }

        permissions.onChange = { [weak self] trusted in
            guard let self else { return }
            if trusted { monitor.start() } else { monitor.stop() }
        }
        permissions.startWatching()
        if permissions.isTrusted {
            monitor.start()
        } else {
            permissions.requestIfNeeded()
        }

        refreshHotKeys()
        if store.isFirstLaunch { try? SMAppService.mainApp.register() }
    }

    /// Whether typed abbreviations should be expanded right now.
    var abbreviationsActive: Bool {
        !isPaused && !isFrontmostBlocked && frontmostPID != getpid() && !FloatingPanel.isOwnPanelKey
    }

    /// Open the editor on launch the first time, or while permission is missing.
    var shouldShowEditorAtLaunch: Bool {
        store.isFirstLaunch || !permissions.isTrusted
    }

    // MARK: Blocked apps and shortcuts

    private var isFrontmostBlocked: Bool {
        guard let frontmostBundleID else { return false }
        return store.settings.blockedApps.contains { $0.bundleID == frontmostBundleID }
    }

    private func frontmostAppChanged(bundleID: String?, pid: pid_t) {
        frontmostBundleID = bundleID
        frontmostPID = pid
        monitor.reset()
        if isFrontmostBlocked != hotKeysBlocked { refreshHotKeys() }
    }

    func refreshHotKeys() {
        let center = HotKeyCenter.shared
        center.unregisterAll()
        hotKeysBlocked = isFrontmostBlocked

        var unavailable: Set<UUID> = []
        var searchUnavailable = false
        defer {
            if unavailableShortcuts != unavailable { unavailableShortcuts = unavailable }
            if quickSearchShortcutUnavailable != searchUnavailable { quickSearchShortcutUnavailable = searchUnavailable }
        }
        // Inside a blocked app every shortcut goes back to that app.
        guard !isRecordingShortcut, !hotKeysBlocked else { return }

        if let combo = store.settings.quickSearchShortcut {
            searchUnavailable = !center.register(combo) { [weak self] in self?.quickSearch.toggle() }
        }
        guard !isPaused else { return }
        for macro in store.activeMacros {
            guard let combo = macro.shortcut else { continue }
            if combo == store.settings.quickSearchShortcut {
                unavailable.insert(macro.id)
                continue
            }
            let id = macro.id
            let registered = center.register(combo) { [weak self] in
                guard let self, let current = store.macro(id) else { return }
                runner.runFromShortcut(current)
            }
            if !registered { unavailable.insert(macro.id) }
        }
    }
}

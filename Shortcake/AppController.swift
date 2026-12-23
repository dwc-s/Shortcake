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
    @ObservationIgnored let updater = Updater()
    @ObservationIgnored let expansionLog = ExpansionLog()

    var isPaused = false {
        didSet {
            monitor.reset()
            refreshHotKeys()
            expansionLog.add(isPaused ? "Macros paused: nothing expands until you turn them back on." : "Macros back on.", isProblem: isPaused)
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
    /// So a keyboard watcher that keeps failing to start is noted in the log once, not every check.
    @ObservationIgnored private var watcherFailureLogged = false

    private init() {}

    func start() {
        store.load()
        if !store.unreadableFiles.isEmpty {
            DispatchQueue.main.async { [self] in showUnreadableFilesAlert() }
        }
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
            MainActor.assumeIsolated {
                self?.sync.syncNow(.wake)
                self?.updater.checkIfDue()
            }
        }

        // On every check, not just when permission changes, so a keyboard watcher that
        // couldn't start gets another try instead of macros silently not working.
        permissions.onCheck = { [weak self] trusted in
            guard let self, trusted != monitor.isRunning else { return }
            if !trusted {
                monitor.stop()
                expansionLog.add("Accessibility permission is off, so Shortcake can't see typing. Turn it on in System Settings › Privacy & Security › Accessibility.", isProblem: true)
            } else if !monitor.start(), !watcherFailureLogged {
                watcherFailureLogged = true
                expansionLog.add("The keyboard watcher couldn't start; Shortcake keeps trying every few seconds.", isProblem: true)
            }
        }
        permissions.startWatching()
        if permissions.isTrusted {
            monitor.start()
        } else {
            permissions.requestIfNeeded()
        }

        refreshHotKeys()
        updater.start()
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

    /// Tells the user that a data file was damaged and where the set-aside copy is.
    private func showUnreadableFilesAlert() {
        let files = store.unreadableFiles
        let lostMacros = files.contains { $0.lastPathComponent.hasPrefix("library-") }
        let lostSettings = files.contains { $0.lastPathComponent.hasPrefix("settings-") }
        let lost = [lostMacros ? "macros" : nil, lostSettings ? "settings" : nil].compactMap(\.self)
        let names = files.map { "“\($0.lastPathComponent)”" }.joined(separator: " and ")
        let startedWith = [lostMacros ? "an empty library" : nil, lostSettings ? "the standard settings" : nil]
            .compactMap(\.self).joined(separator: " and ")

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Shortcake couldn't read your \(lost.joined(separator: " and "))"
        var details = files.count == 1
            ? "The file was damaged, so Shortcake set it aside"
            : "The files were damaged, so Shortcake set them aside"
        details += " as \(names) in its data folder and started with \(startedWith)."
        if sync.isEnabled {
            details += " Because iCloud sync is on, your \(lost.joined(separator: " and ")) will come back from iCloud."
        } else if lostMacros {
            details += " If you have an export, you can bring your macros back with Settings › Backup › Import Macros."
        }
        alert.informativeText = details
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Show in Finder")
        NSApp.activate()
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.activateFileViewerSelecting(files)
        }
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
        if isFrontmostBlocked {
            expansionLog.add("This app is in Settings › Blocked Apps, so abbreviations and shortcuts are off while it's in front.", isProblem: true)
        }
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

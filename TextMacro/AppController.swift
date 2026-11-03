import AppKit
import ServiceManagement

/// Ties everything together: storage, permission, the keyboard watcher, shortcuts and popups.
@Observable
final class AppController {
    static let shared = AppController()

    let store = MacroStore()
    let permissions = Permissions()
    @ObservationIgnored private(set) lazy var runner = MacroRunner(controller: self)
    @ObservationIgnored private(set) lazy var monitor = KeyboardMonitor(controller: self)
    @ObservationIgnored private(set) lazy var quickSearch = QuickSearchController(controller: self)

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

    @ObservationIgnored private var frontmostBundleID: String?
    @ObservationIgnored private var frontmostPID: pid_t = 0
    @ObservationIgnored private var hotKeysBlocked = false
    /// Set by the SwiftUI layer so non-view code can open windows.
    @ObservationIgnored var openWindowAction: ((String) -> Void)?

    private init() {}

    func start() {
        store.load()
        store.onChange = { [weak self] in self?.refreshHotKeys() }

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

    func showWindow(_ id: String) {
        openWindowAction?(id)
        NSApp.activate()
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

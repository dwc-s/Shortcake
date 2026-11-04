// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit

/// Keeps macros and settings in step across Macs through a file in iCloud Drive
/// (iCloud Drive › Shortcake › Shortcake Library.json).
///
/// Each Mac keeps its own copy in Application Support and merges with the iCloud
/// file (see `SyncMerge`) when either side changes, when the app starts, and every
/// half minute as a safety net. File work happens off the main thread so a slow
/// iCloud download can never stall typing.
@Observable
final class ICloudSync {
    enum Status: Equatable {
        case off
        case unavailable
        case waitingForDownload
        case syncing
        case synced(Date)
        case failed(String)
    }

    private(set) var status: Status = .off

    var isEnabled: Bool {
        get { access(keyPath: \.isEnabled); return UserDefaults.standard.bool(forKey: Self.enabledKey) }
        set {
            withMutation(keyPath: \.isEnabled) { UserDefaults.standard.set(newValue, forKey: Self.enabledKey) }
            newValue ? start() : stop()
        }
    }

    @ObservationIgnored private unowned let store: MacroStore
    @ObservationIgnored private var watcher: SyncFolderWatcher?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var isSyncing = false
    @ObservationIgnored private var needsAnotherPass = false

    private static let enabledKey = "SyncWithICloudDrive"
    /// For testing: a folder to use instead of iCloud Drive (`defaults write … SyncFolderOverride /path`).
    private static let overrideKey = "SyncFolderOverride"
    private static let fileName = "Shortcake Library.json"

    init(store: MacroStore) {
        self.store = store
    }

    /// iCloud Drive › Shortcake, or nil if iCloud Drive is off on this Mac.
    static var folderURL: URL? {
        if let override = UserDefaults.standard.string(forKey: overrideKey), !override.isEmpty {
            return URL(filePath: override, directoryHint: .isDirectory)
        }
        let drive = URL.homeDirectory.appending(path: "Library/Mobile Documents/com~apple~CloudDocs", directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: drive.path) else { return nil }
        return drive.appending(path: "Shortcake", directoryHint: .isDirectory)
    }

    static var fileURL: URL? { folderURL?.appending(path: fileName) }

    func startIfEnabled() {
        if isEnabled { start() }
    }

    /// Call after a local edit has been saved.
    func localDidChange() {
        guard isEnabled else { return }
        scheduleSync(after: .seconds(1))
    }

    func syncNow() {
        guard isEnabled else { return }
        Task { await sync() }
    }

    // MARK: Lifecycle

    private func start() {
        guard let folder = Self.folderURL else {
            status = .unavailable
            return
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        watcher?.stop()
        watcher = SyncFolderWatcher(folder: folder) { [weak self] in
            Task { @MainActor in self?.scheduleSync(after: .milliseconds(500)) }
        }
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sync()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func stop() {
        watcher?.stop()
        watcher = nil
        pollTask?.cancel()
        pollTask = nil
        debounceTask?.cancel()
        status = .off
    }

    private func scheduleSync(after delay: Duration) {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.sync()
        }
    }

    // MARK: Syncing

    private func sync() async {
        guard isEnabled, let url = Self.fileURL else { return }
        if isSyncing {
            needsAnotherPass = true
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        if case .synced = status {} else { status = .syncing }

        do {
            let remote = try await Task.detached(priority: .utility) { try SyncFile.read(url) }.value
            // Sync may have been switched off while the file was being read.
            guard isEnabled else { return }
            // (Everything below reads the store after the await, so edits made meanwhile are included.)
            let local = store.syncState
            var merged: SyncState
            if let remote, store.isUntouchedStarterSet {
                // A brand-new Mac still on the starter macros simply takes what's in iCloud,
                // rather than adding a second set of examples.
                merged = remote
                if local.settings.modified > remote.settings.modified { merged.settings = local.settings }
            } else if let remote {
                merged = SyncMerge.merge(local: local, remote: remote)
            } else {
                merged = local
            }
            store.applySynced(merged)
            if merged != remote {
                try await Task.detached(priority: .utility) { try SyncFile.write(merged, to: url) }.value
            }
            if isEnabled { status = .synced(Date()) }
        } catch SyncFile.Problem.notDownloaded {
            if isEnabled { status = .waitingForDownload }
        } catch {
            if isEnabled { status = .failed(error.localizedDescription) }
            NSLog("Shortcake: iCloud sync failed: \(error)")
        }

        if needsAnotherPass {
            needsAnotherPass = false
            scheduleSync(after: .milliseconds(200))
        }
    }
}

/// Reads and writes the iCloud file with file coordination, so iCloud never hands us
/// (or uploads) a half-written file. Runs off the main thread.
nonisolated enum SyncFile {
    enum Problem: Error {
        /// The file is in iCloud but not on this Mac yet; a download has been requested.
        case notDownloaded
    }

    /// Returns nil if there's no iCloud file yet.
    static func read(_ url: URL) throws -> SyncState? {
        let files = FileManager.default
        if !files.fileExists(atPath: url.path) {
            // iCloud Drive may have moved the file to the cloud only, leaving a
            // ".name.icloud" placeholder. Never mistake that for "no file".
            let placeholder = url.deletingLastPathComponent().appending(path: ".\(url.lastPathComponent).icloud")
            if files.fileExists(atPath: placeholder.path) {
                try? files.startDownloadingUbiquitousItem(at: url)
                throw Problem.notDownloaded
            }
            return nil
        }

        var state: SyncState?
        var readError: Error?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            do {
                state = try JSONDecoder().decode(SyncState.self, from: Data(contentsOf: readURL))
            } catch {
                readError = error
            }
        }
        if let error = coordinationError ?? readError { throw error }

        // If two Macs wrote while offline, iCloud keeps the losing copies as conflict
        // versions. Fold them in, then let iCloud forget them.
        if var merged = state, let conflicts = NSFileVersion.unresolvedConflictVersionsOfItem(at: url), !conflicts.isEmpty {
            for version in conflicts {
                if let data = try? Data(contentsOf: version.url),
                   let other = try? JSONDecoder().decode(SyncState.self, from: data) {
                    merged = SyncMerge.merge(local: merged, remote: other)
                }
                version.isResolved = true
            }
            try? NSFileVersion.removeOtherVersionsOfItem(at: url)
            state = merged
        }
        return state
    }

    static func write(_ state: SyncState, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)

        var writeError: Error?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { writeURL in
            do {
                try data.write(to: writeURL, options: .atomic)
            } catch {
                writeError = error
            }
        }
        if let error = coordinationError ?? writeError { throw error }
    }
}

/// Tells us when anything in the sync folder changes (another Mac's edit arriving through iCloud).
nonisolated final class SyncFolderWatcher: NSObject, NSFilePresenter, @unchecked Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        return queue
    }()
    private let onChange: @Sendable () -> Void

    init(folder: URL, onChange: @escaping @Sendable () -> Void) {
        presentedItemURL = folder
        self.onChange = onChange
        super.init()
        NSFileCoordinator.addFilePresenter(self)
    }

    func stop() {
        NSFileCoordinator.removeFilePresenter(self)
    }

    func presentedItemDidChange() { onChange() }
    func presentedSubitemDidChange(at url: URL) { onChange() }
    func presentedSubitem(at oldURL: URL, didMoveTo newURL: URL) { onChange() }
}

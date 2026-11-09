// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit

/// Keeps macros and settings in step across Macs through a file in iCloud Drive
/// (iCloud Drive › Shortcake › Shortcake Library.json).
///
/// Each Mac keeps its own copy in Application Support and merges with the iCloud
/// file (see `SyncMerge`) when either side changes, when the app starts, and every
/// half minute as a safety net. File work happens off the main thread so a slow
/// iCloud download can never stall typing. Every sync writes its steps to `log`,
/// which the editor's sidebar shows.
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

    /// Why a sync started, as the log's first line says it.
    enum Trigger: String {
        case started = "Sync started"
        case button = "You pressed Sync Now"
        case timer = "Regular check (every 30 seconds)"
        case folderChanged = "Something changed in the iCloud folder"
        case localEdit = "You changed something on this Mac"
        case wake = "This Mac woke up"
        case again = "More changes came in during the last sync"
    }

    /// One step of a sync, for the log.
    struct LogEntry: Identifiable, Equatable {
        let id = UUID()
        let time = Date()
        let text: String
        var isProblem = false
    }

    private(set) var status: Status = .off
    private(set) var isSyncing = false
    /// The steps of the sync that's running, or of the last one.
    private(set) var log: [LogEntry] = []
    /// One line about the last finished sync, e.g. "Synced 8:42 · got 1 change, sent none".
    private(set) var summary: String?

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
    @ObservationIgnored private var uploadCheck: Task<Void, Never>?
    @ObservationIgnored private var needsAnotherPass = false

    private static let enabledKey = "SyncWithICloudDrive"
    /// For testing: a folder to use instead of iCloud Drive (`defaults write … SyncFolderOverride /path`).
    private static let overrideKey = "SyncFolderOverride"
    private static let fileName = "Shortcake Library.json"
    /// Saved in the iCloud file, so the other Mac's log can say who wrote it.
    private static let macName = Host.current().localizedName ?? "a Mac"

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
        scheduleSync(.localEdit, after: .seconds(1))
    }

    func syncNow(_ trigger: Trigger = .button) {
        guard isEnabled else { return }
        Task { await sync(trigger) }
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
            Task { @MainActor in self?.scheduleSync(.folderChanged, after: .milliseconds(500)) }
        }
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            var trigger = Trigger.started
            while !Task.isCancelled {
                await self?.sync(trigger)
                trigger = .timer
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
        uploadCheck?.cancel()
        status = .off
    }

    private func scheduleSync(_ trigger: Trigger, after delay: Duration) {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.sync(trigger)
        }
    }

    // MARK: Syncing

    private func sync(_ trigger: Trigger) async {
        guard isEnabled, let url = Self.fileURL else { return }
        if isSyncing {
            needsAnotherPass = true
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        if case .synced = status {} else { status = .syncing }
        uploadCheck?.cancel()
        log = []
        note("\(trigger.rawValue). Syncing with “\(url.lastPathComponent)” in \(Self.folderDescription).")

        do {
            try await fetchLatestCopy(url)
            let contents = try await read(url)
            // Sync may have been switched off while the file was being read.
            guard isEnabled else {
                note("Sync was switched off, so this sync stops here.")
                return
            }
            let remote = contents?.state
            // (Everything below reads the store after the awaits, so edits made meanwhile are included.)
            let local = store.syncState
            var merged: SyncState
            if let remote, store.isUntouchedStarterSet {
                // A brand-new Mac still on the starter macros simply takes what's in iCloud,
                // rather than adding a second set of examples.
                note("This Mac still has only the starter macros, so it takes everything from iCloud.")
                merged = remote
                if local.settings.modified > remote.settings.modified { merged.settings = local.settings }
            } else if let remote {
                merged = SyncMerge.merge(local: local, remote: remote)
            } else {
                merged = local
            }

            let received = SyncChanges.describe(from: local, to: merged)
            if received.isEmpty {
                note(remote == nil ? "Nothing to take in: there's no iCloud copy yet." : "Nothing new in the iCloud copy.")
            } else {
                note("From iCloud: \(Self.listed(received)). Saving on this Mac.")
            }
            store.applySynced(merged)

            var sent: [String] = []
            if merged != remote {
                sent = SyncChanges.describe(from: remote ?? .empty, to: merged)
                note(sent.isEmpty
                    ? "Rewriting the iCloud copy (nothing visible changed)…"
                    : "Sending to iCloud: \(Self.listed(sent))…")
                let file = SyncFile.Contents(state: merged, savedBy: Self.macName, savedAt: Date())
                try await Task.detached(priority: .utility) { try SyncFile.write(file, to: url) }.value
                note("Saved the iCloud copy. iCloud Drive now uploads it to your other Macs.")
                watchUpload(url)
            } else {
                note("The iCloud copy already has everything from this Mac. Nothing to send.")
            }

            if isEnabled {
                let now = Date()
                status = .synced(now)
                summary = "Synced \(now.formatted(date: .omitted, time: .shortened)) · "
                    + (received.isEmpty && sent.isEmpty
                        ? "nothing new"
                        : "got \(Self.count(received)), sent \(Self.count(sent))")
                note("Done.")
            }
        } catch SyncFile.Problem.notDownloaded {
            note("The iCloud copy isn't on this Mac yet. Asked iCloud to download it; trying again when it arrives.", isProblem: true)
            if isEnabled { status = .waitingForDownload }
            summary = "Waiting for iCloud to download the file"
        } catch {
            note("Sync failed: \(error.localizedDescription)", isProblem: true)
            if isEnabled { status = .failed(error.localizedDescription) }
            summary = "Sync failed. Open the details below."
            NSLog("Shortcake: iCloud sync failed: \(error)")
        }

        if needsAnotherPass {
            needsAnotherPass = false
            scheduleSync(.again, after: .milliseconds(200))
        }
    }

    /// The copy on this Mac can lag behind iCloud's: iCloud Drive downloads another
    /// Mac's change when it gets to it. Reading the old copy would miss that change, so
    /// ask iCloud to fetch the new one and give it a little while.
    private func fetchLatestCopy(_ url: URL) async throws {
        note("Asking iCloud whether this Mac has its latest copy…")
        let freshness = await Task.detached(priority: .utility) { SyncFile.freshness(of: url) }.value
        switch freshness {
        case .noFile:
            note("There's no Shortcake file in iCloud yet.")
        case .notInICloud:
            note("This folder isn't in iCloud Drive (test setup), so there's nothing to download.")
        case .current:
            note("This Mac has iCloud's latest copy.")
        case .older:
            note("iCloud has a newer copy than this Mac (another Mac changed it). Downloading it…")
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            let deadline = ContinuousClock.now + .seconds(15)
            while ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(500))
                let now = await Task.detached(priority: .utility) { SyncFile.freshness(of: url) }.value
                if now == .current {
                    note("Downloaded the newer copy.")
                    return
                }
            }
            note("iCloud hasn't delivered the newer copy within 15 seconds. Going on with the copy on this Mac; the newer one gets merged when it arrives.", isProblem: true)
        }
    }

    /// Reads the iCloud file off the main thread, noting in the log if iCloud keeps us waiting.
    private func read(_ url: URL) async throws -> SyncFile.Contents? {
        let reading = Task.detached(priority: .utility) { try SyncFile.read(url) }
        let reminder = Task { [weak self] in
            var waited = 0
            while true {
                try await Task.sleep(for: .seconds(10))
                waited += 10
                self?.note("Still waiting for iCloud to hand over the file (\(waited) seconds)…", isProblem: true)
            }
        }
        defer { reminder.cancel() }
        let contents = try await reading.value
        if let contents {
            let macros = contents.state.macros.count
            if let by = contents.savedBy, let at = contents.savedAt {
                note("Read the iCloud copy (\(macros) macros), saved by \(by) at \(at.formatted(date: .abbreviated, time: .standard)).")
            } else {
                note("Read the iCloud copy (\(macros) macros), saved by a version of Shortcake that doesn't say which Mac.")
            }
        }
        return contents
    }

    /// Follows iCloud's upload of the file we just wrote for up to a minute, and logs how it went.
    private func watchUpload(_ url: URL) {
        uploadCheck?.cancel()
        uploadCheck = Task { [weak self] in
            let started = ContinuousClock.now
            try? await Task.sleep(for: .seconds(1))
            while !Task.isCancelled {
                let upload = await Task.detached(priority: .utility) { SyncFile.upload(of: url) }.value
                switch upload {
                case .notInICloud:
                    return
                case .uploaded:
                    let seconds = Int((ContinuousClock.now - started).components.seconds)
                    self?.note("iCloud finished uploading it (\(seconds) s).")
                    return
                case .failed(let reason):
                    self?.note("iCloud couldn't upload it: \(reason)", isProblem: true)
                    return
                case .uploading:
                    if ContinuousClock.now - started > .seconds(60) {
                        self?.note("iCloud still hasn't finished uploading after a minute. Check that this Mac is online and signed in to iCloud.", isProblem: true)
                        return
                    }
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func note(_ text: String, isProblem: Bool = false) {
        log.append(LogEntry(text: text, isProblem: isProblem))
    }

    private static var folderDescription: String {
        UserDefaults.standard.string(forKey: overrideKey).map { "the test folder \($0)" } ?? "iCloud Drive › Shortcake"
    }

    /// "1 change", "3 changes", "none".
    private static func count(_ changes: [String]) -> String {
        switch changes.count {
        case 0: "none"
        case 1: "1 change"
        default: "\(changes.count) changes"
        }
    }

    /// The first few changes in words, then how many more.
    private static func listed(_ changes: [String], limit: Int = 4) -> String {
        let shown = changes.prefix(limit).joined(separator: ", ")
        return changes.count > limit ? "\(shown) and \(changes.count - limit) more" : shown
    }
}

/// Reads and writes the iCloud file with file coordination, so iCloud never hands us
/// (or uploads) a half-written file. Runs off the main thread.
nonisolated enum SyncFile {
    enum Problem: Error {
        /// The file is in iCloud but not on this Mac yet; a download has been requested.
        case notDownloaded
    }

    /// What's in the iCloud file: the shared state, plus which Mac saved it and when.
    /// (Versions before 0.9.5 neither write nor need those two.)
    struct Contents: Codable, Sendable {
        var state: SyncState
        var savedBy: String?
        var savedAt: Date?

        private enum Keys: String, CodingKey {
            case savedBy, savedAt
        }

        init(state: SyncState, savedBy: String?, savedAt: Date?) {
            self.state = state
            self.savedBy = savedBy
            self.savedAt = savedAt
        }

        // The two extra keys sit next to the state's own, so older versions still read the file.
        init(from decoder: Decoder) throws {
            state = try SyncState(from: decoder)
            let c = try decoder.container(keyedBy: Keys.self)
            savedBy = try c.decodeIfPresent(String.self, forKey: .savedBy)
            savedAt = try c.decodeIfPresent(Date.self, forKey: .savedAt)
        }

        func encode(to encoder: Encoder) throws {
            try state.encode(to: encoder)
            var c = encoder.container(keyedBy: Keys.self)
            try c.encodeIfPresent(savedBy, forKey: .savedBy)
            try c.encodeIfPresent(savedAt, forKey: .savedAt)
        }
    }

    enum Freshness: Equatable {
        case noFile
        case notInICloud
        case current
        /// iCloud has a newer copy, or this Mac has none downloaded yet.
        case older
    }

    static func freshness(of url: URL) -> Freshness {
        guard FileManager.default.fileExists(atPath: url.path) else { return .noFile }
        guard let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
              values.isUbiquitousItem == true, let status = values.ubiquitousItemDownloadingStatus
        else { return .notInICloud }
        return status == .current ? .current : .older
    }

    enum Upload: Equatable {
        case notInICloud
        case uploading
        case uploaded
        case failed(String)
    }

    static func upload(of url: URL) -> Upload {
        let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey, .ubiquitousItemUploadingErrorKey]
        guard let values = try? url.resourceValues(forKeys: keys), values.isUbiquitousItem == true else { return .notInICloud }
        if let error = values.ubiquitousItemUploadingError { return .failed(error.localizedDescription) }
        return values.ubiquitousItemIsUploaded == true ? .uploaded : .uploading
    }

    /// Returns nil if there's no iCloud file yet.
    static func read(_ url: URL) throws -> Contents? {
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

        var contents: Contents?
        var readError: Error?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            do {
                contents = try JSONDecoder().decode(Contents.self, from: Data(contentsOf: readURL))
            } catch {
                readError = error
            }
        }
        if let error = coordinationError ?? readError { throw error }

        // If two Macs wrote while offline, iCloud keeps the losing copies as conflict
        // versions. Fold them in, then let iCloud forget them.
        if var merged = contents, let conflicts = NSFileVersion.unresolvedConflictVersionsOfItem(at: url), !conflicts.isEmpty {
            for version in conflicts {
                if let data = try? Data(contentsOf: version.url),
                   let other = try? JSONDecoder().decode(Contents.self, from: data) {
                    merged.state = SyncMerge.merge(local: merged.state, remote: other.state)
                }
                version.isResolved = true
            }
            try? NSFileVersion.removeOtherVersionsOfItem(at: url)
            contents = merged
        }
        return contents
    }

    static func write(_ contents: Contents, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(contents)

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

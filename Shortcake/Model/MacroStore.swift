// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit

/// Holds all macros, groups and settings, and saves them to
/// ~/Library/Application Support/Shortcake.
///
/// Every change stamps the changed items with the current time and remembers
/// deletions, so iCloud sync can tell which copy of an item is newest.
@Observable
final class MacroStore {
    var groups: [MacroGroup] = [] { didSet { groupsChanged(from: oldValue) } }
    var macros: [Macro] = [] { didSet { macrosChanged(from: oldValue) } }
    var settings = AppSettings() { didSet { settingsChanged(from: oldValue) } }

    /// Called after any change that could affect shortcuts or blocked apps.
    @ObservationIgnored var onChange: (() -> Void)?
    /// Called after local edits are saved (not after applying a synced copy).
    @ObservationIgnored var onLocalEdit: (() -> Void)?
    /// Every active abbreviation, longest first.
    @ObservationIgnored private(set) var abbreviationEntries: [AbbreviationEntry] = []
    @ObservationIgnored private(set) var isFirstLaunch = false
    /// Data files that couldn't be read at launch. Each was moved aside under a new
    /// name (rather than overwritten), so nothing in it is lost.
    @ObservationIgnored private(set) var unreadableFiles: [URL] = []
    @ObservationIgnored private(set) var deletions: [String: Date] = [:]
    @ObservationIgnored private var isLoading = false
    @ObservationIgnored private var isApplyingSync = false
    @ObservationIgnored private var isStamping = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    static let folder = URL.applicationSupportDirectory.appending(path: "Shortcake", directoryHint: .isDirectory)
    /// Where TextMacro (this app's earlier name) kept its data.
    private static let legacyFolder = URL.applicationSupportDirectory.appending(path: "TextMacro", directoryHint: .isDirectory)
    private var libraryURL: URL { Self.folder.appending(path: "library.json") }
    private var settingsURL: URL { Self.folder.appending(path: "settings.json") }

    // MARK: Queries

    var activeMacros: [Macro] {
        let enabledGroups = Set(groups.filter(\.isEnabled).map(\.id))
        return macros.filter { $0.isEnabled && enabledGroups.contains($0.groupID) }
    }

    func macro(_ id: UUID) -> Macro? {
        macros.first { $0.id == id }
    }

    func group(_ id: UUID) -> MacroGroup? {
        groups.first { $0.id == id }
    }

    func macros(in groupID: UUID?) -> [Macro] {
        guard let groupID else { return macros }
        return macros.filter { $0.groupID == groupID }
    }

    /// Another macro whose abbreviation clashes with `abbreviation` of a macro that does
    /// (or doesn't) match case, if any. Two abbreviations clash when the same typing
    /// could set off either: the same letters, or letters that differ only in capitals
    /// when neither macro matches case ("pt" and "PT" are fine if either one does: an
    /// exact match wins, so "PT" gives PT's macro and "Pt" the other).
    func macroUsing(abbreviation: String, matchCase: Bool, except id: UUID) -> Macro? {
        guard !abbreviation.isEmpty else { return nil }
        return macros.first { other in
            other.id != id && other.activeAbbreviations.contains {
                $0 == abbreviation
                    || (!matchCase && !other.matchCase && $0.compare(abbreviation, options: .caseInsensitive) == .orderedSame)
            }
        }
    }

    func shortcutClashes(for macro: Macro) -> [Macro] {
        guard let shortcut = macro.shortcut else { return [] }
        return macros.filter { $0.id != macro.id && $0.shortcut == shortcut }
    }

    // MARK: Editing

    @discardableResult
    func addMacro(in groupID: UUID?) -> Macro {
        let target = groupID ?? groups.first?.id ?? addGroup(named: "My Macros").id
        let macro = Macro(abbreviations: [""], groupID: target)
        macros.append(macro)
        return macro
    }

    @discardableResult
    func duplicate(_ id: UUID) -> Macro? {
        guard let original = macro(id), let index = macros.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = original
        copy.id = UUID()
        copy.shortcut = nil // shortcuts must be unique
        macros.insert(copy, at: index + 1)
        return copy
    }

    func updateMacro(_ id: UUID, _ change: (inout Macro) -> Void) {
        guard let index = macros.firstIndex(where: { $0.id == id }) else { return }
        change(&macros[index])
    }

    /// Deletes macros. Given the window's undo manager, Edit › Undo puts them back.
    func deleteMacros(_ ids: Set<UUID>, undoManager: UndoManager? = nil) {
        let removedMacros = Self.removed(from: macros) { ids.contains($0.id) }
        guard !removedMacros.isEmpty else { return }
        macros.removeAll { ids.contains($0.id) }
        let name = removedMacros.count == 1 ? "Delete Macro" : "Delete \(removedMacros.count) Macros"
        registerUndo(undoManager, name: name, groups: [], macros: removedMacros, addedGroupID: nil) {
            $0.deleteMacros(ids, undoManager: undoManager)
        }
    }

    @discardableResult
    func addGroup(named name: String) -> MacroGroup {
        let group = MacroGroup(name: name)
        groups.append(group)
        return group
    }

    func updateGroup(_ id: UUID, _ change: (inout MacroGroup) -> Void) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        change(&groups[index])
    }

    /// Deletes a group and the macros in it. Given the window's undo manager,
    /// Edit › Undo puts them back.
    func deleteGroup(_ id: UUID, undoManager: UndoManager? = nil) {
        let removedGroups = Self.removed(from: groups) { $0.id == id }
        guard !removedGroups.isEmpty else { return }
        let removedMacros = Self.removed(from: macros) { $0.groupID == id }
        macros.removeAll { $0.groupID == id }
        groups.removeAll { $0.id == id }
        let addedGroupID = groups.isEmpty ? addGroup(named: "My Macros").id : nil
        registerUndo(undoManager, name: "Delete Group", groups: removedGroups, macros: removedMacros, addedGroupID: addedGroupID) {
            $0.deleteGroup(id, undoManager: undoManager)
        }
    }

    // MARK: Undoing deletes

    /// Something a delete removed, and where it was.
    private struct Removed<Item> {
        var index: Int
        var item: Item
    }

    private static func removed<Item>(from items: [Item], where test: (Item) -> Bool) -> [Removed<Item>] {
        items.enumerated().filter { test($0.element) }.map { Removed(index: $0.offset, item: $0.element) }
    }

    /// Lets Undo put back what a delete removed; Redo then runs `redo`, the delete again.
    private func registerUndo(
        _ undoManager: UndoManager?, name: String, groups removedGroups: [Removed<MacroGroup>],
        macros removedMacros: [Removed<Macro>], addedGroupID: UUID?, redo: @escaping (MacroStore) -> Void
    ) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { store in
            store.restore(groups: removedGroups, macros: removedMacros, addedGroupID: addedGroupID)
            undoManager.registerUndo(withTarget: store, handler: redo)
            undoManager.setActionName(name)
        }
        undoManager.setActionName(name)
    }

    private func restore(groups removedGroups: [Removed<MacroGroup>], macros removedMacros: [Removed<Macro>], addedGroupID: UUID?) {
        // Going through them in their old order puts each back exactly where it was.
        var newGroups = groups
        for removed in removedGroups { newGroups.insert(removed.item, at: min(removed.index, newGroups.count)) }
        // The empty "My Macros" made because the last group was deleted isn't needed any more.
        if let addedGroupID, !macros.contains(where: { $0.groupID == addedGroupID }) {
            newGroups.removeAll { $0.id == addedGroupID }
        }
        var newMacros = macros
        for removed in removedMacros { newMacros.insert(removed.item, at: min(removed.index, newMacros.count)) }
        // Forget the deletions. The restored items count as changed now, so they also
        // win over the deletion on any Mac that has already synced it.
        for id in removedGroups.map(\.item.id) + removedMacros.map(\.item.id) {
            deletions[id.uuidString] = nil
        }
        groups = newGroups
        macros = newMacros
    }

    // MARK: Import / export

    func exportData() throws -> Data {
        try Self.encoder.encode(LibraryFile(groups: groups, macros: macros))
    }

    /// Adds the imported groups and macros, or replaces everything with them.
    func importLibrary(_ library: LibraryFile, replacing: Bool) {
        if replacing {
            let newGroups = library.groups.isEmpty ? [MacroGroup(name: "My Macros")] : library.groups
            let known = Set(newGroups.map(\.id))
            groups = newGroups
            macros = library.macros.map { macro in
                var macro = macro
                if !known.contains(macro.groupID) { macro.groupID = newGroups[0].id }
                return macro
            }
            return
        }

        // Merge: groups with the same name are combined; every imported macro gets
        // a fresh ID; imported shortcuts already in use are dropped.
        var groupMap: [UUID: UUID] = [:]
        var newGroups = groups
        for imported in library.groups {
            if let existing = newGroups.first(where: { $0.name.caseInsensitiveCompare(imported.name) == .orderedSame }) {
                groupMap[imported.id] = existing.id
            } else {
                let group = MacroGroup(name: imported.name, isEnabled: imported.isEnabled)
                newGroups.append(group)
                groupMap[imported.id] = group.id
            }
        }
        if newGroups.isEmpty { newGroups = [MacroGroup(name: "My Macros")] }
        let fallback = newGroups[0].id
        var usedShortcuts = Set(macros.compactMap(\.shortcut))
        var newMacros = macros
        for imported in library.macros {
            var macro = imported
            macro.id = UUID()
            macro.groupID = groupMap[imported.groupID] ?? fallback
            if let shortcut = macro.shortcut {
                if usedShortcuts.contains(shortcut) { macro.shortcut = nil } else { usedShortcuts.insert(shortcut) }
            }
            newMacros.append(macro)
        }
        groups = newGroups
        macros = newMacros
    }

    // MARK: Sync

    var syncState: SyncState {
        SyncState(groups: groups, macros: macros, deletions: deletions, settings: settings)
    }

    /// True while the library is still the untouched starter set (nothing to lose by
    /// replacing it with what's in iCloud).
    var isUntouchedStarterSet: Bool {
        deletions.isEmpty && Examples.isUntouchedStarterSet(groups: groups, macros: macros)
    }

    /// Replaces the library with a synced copy, without stamping anything as changed here.
    func applySynced(_ state: SyncState) {
        guard state != syncState else { return }
        isApplyingSync = true
        groups = state.groups
        macros = state.macros
        deletions = state.deletions
        settings = state.settings
        isApplyingSync = false
        rebuildIndex()
        scheduleSave(isLocalEdit: false)
        onChange?()
    }

    // MARK: Loading and saving

    func load() {
        isLoading = true
        defer {
            isLoading = false
            rebuildIndex()
        }
        let files = FileManager.default
        try? files.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        migrateLegacyFolder()

        if files.fileExists(atPath: settingsURL.path) {
            do {
                settings = try JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: settingsURL))
            } catch {
                setAside(settingsURL, error: error)
            }
        }

        if files.fileExists(atPath: libraryURL.path) {
            do {
                let library = try JSONDecoder().decode(LibraryFile.self, from: Data(contentsOf: libraryURL))
                groups = library.groups
                macros = library.macros
                deletions = library.deletions
            } catch {
                setAside(libraryURL, error: error)
            }
        } else {
            isFirstLaunch = true
            (groups, macros) = Examples.make()
        }
        if groups.isEmpty { groups = [Examples.defaultGroup()] }
        saveNow()
    }

    /// Moves an unreadable file out of the way instead of overwriting it, e.g.
    /// library.json → library-unreadable-1793800000.json.
    private func setAside(_ url: URL, error: Error) {
        NSLog("Shortcake: could not read \(url.lastPathComponent): \(error)")
        let stamp = Int(Date().timeIntervalSince1970)
        let name = url.deletingPathExtension().lastPathComponent
        let backup = Self.folder.appending(path: "\(name)-unreadable-\(stamp).json")
        do {
            try FileManager.default.moveItem(at: url, to: backup)
            unreadableFiles.append(backup)
        } catch {
            NSLog("Shortcake: could not set aside \(url.lastPathComponent): \(error)")
        }
    }

    /// Copies data over from TextMacro the first time Shortcake runs. The old folder is left as a backup.
    private func migrateLegacyFolder() {
        let files = FileManager.default
        guard !files.fileExists(atPath: libraryURL.path),
              files.fileExists(atPath: Self.legacyFolder.appending(path: "library.json").path) else { return }
        for name in ["library.json", "settings.json"] {
            try? files.copyItem(at: Self.legacyFolder.appending(path: name), to: Self.folder.appending(path: name))
        }
    }

    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            let library = LibraryFile(groups: groups, macros: macros, deletions: deletions)
            try Self.encoder.encode(library).write(to: libraryURL, options: .atomic)
            try Self.encoder.encode(settings).write(to: settingsURL, options: .atomic)
        } catch {
            NSLog("Shortcake: could not save: \(error)")
        }
    }

    private func scheduleSave(isLocalEdit: Bool) {
        guard !isLoading else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self else { return }
            saveNow()
            if isLocalEdit { onLocalEdit?() }
        }
    }

    // MARK: Change tracking

    private func macrosChanged(from old: [Macro]) {
        guard !isLoading, !isStamping else { return }
        if !isApplyingSync {
            let stamped = stamp(macros, comparedWith: old) { $0.sameContent(as: $1) }
            if stamped != macros {
                isStamping = true
                macros = stamped
                isStamping = false
            }
        }
        libraryDidChange()
    }

    private func groupsChanged(from old: [MacroGroup]) {
        guard !isLoading, !isStamping else { return }
        if !isApplyingSync {
            let stamped = stamp(groups, comparedWith: old) { $0.sameContent(as: $1) }
            if stamped != groups {
                isStamping = true
                groups = stamped
                isStamping = false
            }
        }
        libraryDidChange()
    }

    private func settingsChanged(from old: AppSettings) {
        guard !isLoading, !isStamping else { return }
        if !isApplyingSync, !settings.sameContent(as: old) {
            isStamping = true
            settings.modified = Date()
            isStamping = false
        }
        guard !isApplyingSync else { return }
        scheduleSave(isLocalEdit: true)
        onChange?()
    }

    /// Marks new and changed items as modified now, and records deleted ones.
    private func stamp<Item: SyncItem & Equatable>(
        _ items: [Item], comparedWith old: [Item], sameContent: (Item, Item) -> Bool
    ) -> [Item] {
        let now = Date()
        let oldByID = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result = items
        for index in result.indices {
            if let previous = oldByID[result[index].id], sameContent(previous, result[index]) { continue }
            result[index].modified = now
        }
        let remaining = Set(items.map(\.id))
        for item in old where !remaining.contains(item.id) {
            deletions[item.id.uuidString] = now
        }
        return result
    }

    private func libraryDidChange() {
        guard !isApplyingSync else { return }
        rebuildIndex()
        scheduleSave(isLocalEdit: true)
        onChange?()
    }

    private func rebuildIndex() {
        abbreviationEntries = AbbreviationMatcher.entries(for: activeMacros)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()
}

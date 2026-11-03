import AppKit

/// Holds all macros, groups and settings, and saves them to
/// ~/Library/Application Support/TextMacro.
@Observable
final class MacroStore {
    var groups: [MacroGroup] = [] { didSet { libraryDidChange() } }
    var macros: [Macro] = [] { didSet { libraryDidChange() } }
    var settings = AppSettings() { didSet { settingsDidChange() } }

    /// Called after any change that could affect shortcuts or blocked apps.
    @ObservationIgnored var onChange: (() -> Void)?
    /// Enabled macros with an abbreviation, longest abbreviation first.
    @ObservationIgnored private(set) var abbreviationCandidates: [Macro] = []
    @ObservationIgnored private(set) var isFirstLaunch = false
    @ObservationIgnored private var isLoading = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    static let folder = URL.applicationSupportDirectory.appending(path: "TextMacro", directoryHint: .isDirectory)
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

    /// Other macros with the same abbreviation (ignoring case).
    func abbreviationClashes(for macro: Macro) -> [Macro] {
        guard !macro.abbreviation.isEmpty else { return [] }
        return macros.filter {
            $0.id != macro.id && $0.abbreviation.compare(macro.abbreviation, options: .caseInsensitive) == .orderedSame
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
        let macro = Macro(name: "New Macro", groupID: target)
        macros.append(macro)
        return macro
    }

    @discardableResult
    func duplicate(_ id: UUID) -> Macro? {
        guard let original = macro(id), let index = macros.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = original
        copy.id = UUID()
        copy.name = original.displayName + " copy"
        copy.shortcut = nil // shortcuts must be unique
        macros.insert(copy, at: index + 1)
        return copy
    }

    func deleteMacros(_ ids: Set<UUID>) {
        macros.removeAll { ids.contains($0.id) }
    }

    @discardableResult
    func addGroup(named name: String) -> MacroGroup {
        let group = MacroGroup(name: name)
        groups.append(group)
        return group
    }

    /// Deletes a group and the macros in it.
    func deleteGroup(_ id: UUID) {
        macros.removeAll { $0.groupID == id }
        groups.removeAll { $0.id == id }
        if groups.isEmpty { addGroup(named: "My Macros") }
    }

    // MARK: Import / export

    func exportData() throws -> Data {
        try Self.encoder.encode(LibraryFile(groups: groups, macros: macros))
    }

    /// Adds the imported groups and macros, or replaces everything with them.
    func importLibrary(_ library: LibraryFile, replacing: Bool) {
        if replacing {
            groups = library.groups.isEmpty ? [MacroGroup(name: "My Macros")] : library.groups
            let known = Set(groups.map(\.id))
            let fallback = groups[0].id
            macros = library.macros.map { macro in
                var macro = macro
                if !known.contains(macro.groupID) { macro.groupID = fallback }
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
        let fallback = newGroups.first?.id ?? UUID()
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
        if newGroups.isEmpty { newGroups = [MacroGroup(id: fallback, name: "My Macros")] }
        groups = newGroups
        macros = newMacros
    }

    // MARK: Loading and saving

    func load() {
        isLoading = true
        defer {
            isLoading = false
            rebuildIndex()
        }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)

        if let data = try? Data(contentsOf: settingsURL), let saved = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = saved
        }

        if FileManager.default.fileExists(atPath: libraryURL.path) {
            do {
                let library = try JSONDecoder().decode(LibraryFile.self, from: Data(contentsOf: libraryURL))
                groups = library.groups
                macros = library.macros
            } catch {
                // Keep the unreadable file rather than overwrite it, so nothing is lost.
                let stamp = Int(Date().timeIntervalSince1970)
                try? FileManager.default.moveItem(at: libraryURL, to: Self.folder.appending(path: "library-unreadable-\(stamp).json"))
                NSLog("TextMacro: could not read library.json: \(error)")
            }
        } else {
            isFirstLaunch = true
            (groups, macros) = Examples.make()
        }
        if groups.isEmpty { groups = [MacroGroup(name: "My Macros")] }
        saveNow()
    }

    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try exportData().write(to: libraryURL, options: .atomic)
            try Self.encoder.encode(settings).write(to: settingsURL, options: .atomic)
        } catch {
            NSLog("TextMacro: could not save: \(error)")
        }
    }

    private func scheduleSave() {
        guard !isLoading else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    private func libraryDidChange() {
        guard !isLoading else { return }
        rebuildIndex()
        scheduleSave()
        onChange?()
    }

    private func settingsDidChange() {
        guard !isLoading else { return }
        scheduleSave()
        onChange?()
    }

    private func rebuildIndex() {
        abbreviationCandidates = activeMacros
            .filter { !$0.abbreviation.isEmpty && !$0.abbreviation.contains(where: \.isWhitespace) }
            .sorted { $0.abbreviation.count > $1.abbreviation.count }
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()
}

enum Examples {
    static func make() -> ([MacroGroup], [Macro]) {
        let mine = MacroGroup(name: "My Macros")
        let examples = MacroGroup(name: "Examples")
        let macros = [
            Macro(name: "between", abbreviation: "btwn", text: "between", groupID: examples.id),
            Macro(name: "Today's date", abbreviation: "ddate", text: "{date}", groupID: examples.id),
            Macro(name: "Quotes around the cursor", abbreviation: "qq", text: "\"{cursor}\"", groupID: examples.id),
            Macro(
                name: "Meeting notes", abbreviation: "mtgnotes",
                text: "Meeting with {input:Who} on {date:EEEE, MMMM d}\n\nNotes:\n{cursor}",
                groupID: examples.id),
            Macro(
                name: "Quote what I copied",
                shortcut: KeyCombo(keyCode: 12, modifiers: [.control, .option]), // ⌃⌥Q
                text: "“{clipboard}”", groupID: examples.id),
        ]
        return ([mine, examples], macros)
    }
}

// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit

// The model types are `nonisolated` so iCloud sync can read and merge them off the main thread.

/// Something sync can merge item by item: the newest `modified` wins.
nonisolated protocol SyncItem: Identifiable where ID == UUID {
    var modified: Date { get set }
}

/// A saved piece of text plus the ways to trigger it.
nonisolated struct Macro: SyncItem, Hashable, Codable, Sendable {
    var id = UUID()
    /// No longer shown or edited (a macro goes by its abbreviation), but kept so files
    /// read by older versions still show it.
    var name = ""
    /// Typed triggers such as "btwn". Blank entries are ignored.
    var abbreviations: [String] = []
    /// Fire only when typed with exactly these capitals ("PT", not "pt" or "Pt"), and
    /// insert the text as written. Off: any capitals fire, and they carry over (Pt → Patient).
    var matchCase = false
    var shortcut: KeyCombo?
    var text = ""
    var isEnabled = true
    var groupID: UUID
    /// When this macro was last changed on any Mac.
    var modified = Date.distantPast

    /// The abbreviations that can actually fire (non-blank, no spaces).
    var activeAbbreviations: [String] {
        abbreviations.filter { !$0.isEmpty && !$0.contains(where: \.isWhitespace) }
    }

    /// What the macro is called: its first abbreviation, else its keyboard shortcut,
    /// else the first line of its text.
    @MainActor var displayName: String {
        if let first = activeAbbreviations.first { return first }
        if let shortcut { return shortcut.displayString }
        let firstLine = text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
        return firstLine.isEmpty ? "Untitled" : firstLine
    }

    /// Whether this macro fires when `typed` was typed for its abbreviation `saved`.
    func fires(on typed: String, for saved: String) -> Bool {
        matchCase ? typed == saved : typed.compare(saved, options: .caseInsensitive) == .orderedSame
    }

    func sameContent(as other: Macro) -> Bool {
        var copy = other
        copy.modified = modified
        return copy == self
    }
}

extension Macro {
    private enum CodingKeys: String, CodingKey {
        case id, name, abbreviations, matchCase, shortcut, text, isEnabled, groupID, modified
        case abbreviation // single abbreviation, written by TextMacro 1.0
    }

    // Decoded by hand so files written by older/newer versions still load.
    nonisolated init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(.id, default: UUID())
        name = try c.decode(.name, default: "")
        if let list = try c.decodeIfPresent([String].self, forKey: .abbreviations) {
            abbreviations = list
        } else if let single = try c.decodeIfPresent(String.self, forKey: .abbreviation), !single.isEmpty {
            abbreviations = [single]
        }
        matchCase = try c.decode(.matchCase, default: false)
        shortcut = try c.decodeIfPresent(KeyCombo.self, forKey: .shortcut)
        text = try c.decode(.text, default: "")
        isEnabled = try c.decode(.isEnabled, default: true)
        groupID = try c.decode(UUID.self, forKey: .groupID)
        modified = try c.decode(.modified, default: .distantPast)
    }

    nonisolated func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(abbreviations, forKey: .abbreviations)
        if matchCase { try c.encode(matchCase, forKey: .matchCase) } // absent means off, as in older files
        try c.encodeIfPresent(shortcut, forKey: .shortcut)
        try c.encode(text, forKey: .text)
        try c.encode(isEnabled, forKey: .isEnabled)
        try c.encode(groupID, forKey: .groupID)
        try c.encode(modified, forKey: .modified)
    }
}

nonisolated struct MacroGroup: SyncItem, Hashable, Codable, Sendable {
    var id = UUID()
    var name: String
    /// Switching a group off disables every macro in it.
    var isEnabled = true
    var modified = Date.distantPast

    func sameContent(as other: MacroGroup) -> Bool {
        var copy = other
        copy.modified = modified
        return copy == self
    }
}

extension MacroGroup {
    nonisolated init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(.id, default: UUID())
        name = try c.decode(.name, default: "Group")
        isEnabled = try c.decode(.isEnabled, default: true)
        modified = try c.decode(.modified, default: .distantPast)
    }
}

/// A key plus modifier keys, e.g. ⌥Space.
nonisolated struct KeyCombo: Hashable, Codable, Sendable {
    var keyCode: UInt16
    /// Raw value of `NSEvent.ModifierFlags`, limited to ⌘⌥⌃⇧.
    var modifierFlags: UInt

    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifierFlags = modifiers.intersection(Self.relevantModifiers).rawValue
    }

    var modifiers: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifierFlags) }

    @MainActor var displayString: String {
        var result = ""
        if modifiers.contains(.control) { result += "⌃" }
        if modifiers.contains(.option) { result += "⌥" }
        if modifiers.contains(.shift) { result += "⇧" }
        if modifiers.contains(.command) { result += "⌘" }
        return result + KeyNames.name(for: keyCode)
    }
}

nonisolated struct BlockedApp: Identifiable, Hashable, Codable, Sendable {
    var bundleID: String
    var name: String
    var id: String { bundleID }
}

/// Settings that sync between Macs. (Start-at-login and the sync switch itself are per Mac.)
nonisolated struct AppSettings: Equatable, Codable, Sendable {
    var playSound = true
    var soundName = "Tink"
    var quickSearchShortcut: KeyCombo? = KeyCombo(keyCode: 49, modifiers: .option) // ⌥Space
    var dateFormat = Self.defaultDateFormat
    var timeFormat = Self.defaultTimeFormat
    var blockedApps: [BlockedApp] = []
    /// Show a list of matching macros while typing, when there are two or more.
    var showSuggestions = true
    var modified = Date.distantPast

    static let defaultDateFormat = "yyyy-MM-dd"
    /// Follows the system clock setting: 14:05 on a 24-hour Mac, 2:05 PM otherwise.
    static var defaultTimeFormat: String {
        switch Locale.current.hourCycle {
        case .zeroToTwentyThree, .oneToTwentyFour: "HH:mm"
        default: "h:mm a"
        }
    }

    init() {}

    func sameContent(as other: AppSettings) -> Bool {
        var copy = other
        copy.modified = modified
        return copy == self
    }

    init(from decoder: Decoder) throws {
        let defaults = AppSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        playSound = try c.decode(.playSound, default: defaults.playSound)
        soundName = try c.decode(.soundName, default: defaults.soundName)
        // A missing key means "never set" (use the default); an explicit null means "cleared".
        quickSearchShortcut = c.contains(.quickSearchShortcut)
            ? try c.decodeIfPresent(KeyCombo.self, forKey: .quickSearchShortcut)
            : defaults.quickSearchShortcut
        dateFormat = try c.decode(.dateFormat, default: defaults.dateFormat)
        timeFormat = try c.decode(.timeFormat, default: defaults.timeFormat)
        blockedApps = try c.decode(.blockedApps, default: defaults.blockedApps)
        showSuggestions = try c.decode(.showSuggestions, default: defaults.showSuggestions)
        modified = try c.decode(.modified, default: .distantPast)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(playSound, forKey: .playSound)
        try c.encode(soundName, forKey: .soundName)
        try c.encode(quickSearchShortcut, forKey: .quickSearchShortcut) // writes null when cleared
        try c.encode(dateFormat, forKey: .dateFormat)
        try c.encode(timeFormat, forKey: .timeFormat)
        try c.encode(blockedApps, forKey: .blockedApps)
        try c.encode(showSuggestions, forKey: .showSuggestions)
        try c.encode(modified, forKey: .modified)
    }

    private enum CodingKeys: String, CodingKey {
        case playSound, soundName, quickSearchShortcut, dateFormat, timeFormat, blockedApps, showSuggestions, modified
    }
}

/// Groups and macros as written to disk and to export files.
nonisolated struct LibraryFile: Codable, Sendable {
    var version = 2
    var groups: [MacroGroup]
    var macros: [Macro]
    /// IDs of deleted macros and groups, with when they were deleted, so a
    /// deletion on one Mac isn't undone by sync from another.
    var deletions: [String: Date] = [:]
}

extension LibraryFile {
    nonisolated init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(.version, default: 1)
        groups = try c.decode([MacroGroup].self, forKey: .groups)
        macros = try c.decode([Macro].self, forKey: .macros)
        deletions = try c.decode(.deletions, default: [:])
    }
}

/// Everything iCloud sync shares between Macs.
nonisolated struct SyncState: Codable, Equatable, Sendable {
    var version = 1
    var groups: [MacroGroup]
    var macros: [Macro]
    var deletions: [String: Date]
    var settings: AppSettings

    /// No iCloud copy yet: what the first upload is compared with.
    static let empty = SyncState(groups: [], macros: [], deletions: [:], settings: AppSettings())
}

extension KeyedDecodingContainer {
    nonisolated func decode<T: Decodable>(_ key: Key, default fallback: T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? fallback
    }
}

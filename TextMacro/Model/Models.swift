import AppKit

/// A saved piece of text plus the ways to trigger it.
struct Macro: Identifiable, Hashable, Codable {
    var id = UUID()
    var name = ""
    /// Typed trigger such as "btwn". Empty means the macro has no abbreviation.
    var abbreviation = ""
    var shortcut: KeyCombo?
    var text = ""
    var isEnabled = true
    var groupID: UUID

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if !abbreviation.isEmpty { return abbreviation }
        let firstLine = text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
        return firstLine.isEmpty ? "Untitled" : firstLine
    }
}

extension Macro {
    // Decoded by hand so files written by older/newer versions still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(.id, default: UUID())
        name = try c.decode(.name, default: "")
        abbreviation = try c.decode(.abbreviation, default: "")
        shortcut = try c.decodeIfPresent(KeyCombo.self, forKey: .shortcut)
        text = try c.decode(.text, default: "")
        isEnabled = try c.decode(.isEnabled, default: true)
        groupID = try c.decode(UUID.self, forKey: .groupID)
    }
}

struct MacroGroup: Identifiable, Hashable, Codable {
    var id = UUID()
    var name: String
    /// Switching a group off disables every macro in it.
    var isEnabled = true
}

extension MacroGroup {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(.id, default: UUID())
        name = try c.decode(.name, default: "Group")
        isEnabled = try c.decode(.isEnabled, default: true)
    }
}

/// A key plus modifier keys, e.g. ⌥Space.
struct KeyCombo: Hashable, Codable {
    var keyCode: UInt16
    /// Raw value of `NSEvent.ModifierFlags`, limited to ⌘⌥⌃⇧.
    var modifierFlags: UInt

    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifierFlags = modifiers.intersection(Self.relevantModifiers).rawValue
    }

    var modifiers: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifierFlags) }

    var displayString: String {
        var result = ""
        if modifiers.contains(.control) { result += "⌃" }
        if modifiers.contains(.option) { result += "⌥" }
        if modifiers.contains(.shift) { result += "⇧" }
        if modifiers.contains(.command) { result += "⌘" }
        return result + KeyNames.name(for: keyCode)
    }
}

struct BlockedApp: Identifiable, Hashable, Codable {
    var bundleID: String
    var name: String
    var id: String { bundleID }
}

struct AppSettings: Equatable, Codable {
    var playSound = true
    var soundName = "Tink"
    var quickSearchShortcut: KeyCombo? = KeyCombo(keyCode: 49, modifiers: .option) // ⌥Space
    var dateFormat = Self.defaultDateFormat
    var timeFormat = Self.defaultTimeFormat
    var blockedApps: [BlockedApp] = []

    nonisolated static let defaultDateFormat = "yyyy-MM-dd"
    /// Follows the system clock setting: 14:05 on a 24-hour Mac, 2:05 PM otherwise.
    nonisolated static var defaultTimeFormat: String {
        switch Locale.current.hourCycle {
        case .zeroToTwentyThree, .oneToTwentyFour: "HH:mm"
        default: "h:mm a"
        }
    }

    init() {}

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
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(playSound, forKey: .playSound)
        try c.encode(soundName, forKey: .soundName)
        try c.encode(quickSearchShortcut, forKey: .quickSearchShortcut) // writes null when cleared
        try c.encode(dateFormat, forKey: .dateFormat)
        try c.encode(timeFormat, forKey: .timeFormat)
        try c.encode(blockedApps, forKey: .blockedApps)
    }

    private enum CodingKeys: String, CodingKey {
        case playSound, soundName, quickSearchShortcut, dateFormat, timeFormat, blockedApps
    }
}

/// What gets written to disk and to export files.
struct LibraryFile: Codable {
    var version = 1
    var groups: [MacroGroup]
    var macros: [Macro]
}

extension KeyedDecodingContainer {
    func decode<T: Decodable>(_ key: Key, default fallback: T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? fallback
    }
}

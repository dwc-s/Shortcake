// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import Foundation

/// The starter macros a new install begins with.
///
/// They use fixed IDs and an old "last changed" date so that two Macs' starter sets
/// sync as one set instead of doubling up, and any real edit or deletion wins.
nonisolated enum Examples {
    static let myMacrosID = UUID(uuidString: "5C0A7C0E-0000-4000-8000-000000000001")!
    static let examplesID = UUID(uuidString: "5C0A7C0E-0000-4000-8000-000000000002")!
    private static let created = Date(timeIntervalSince1970: 0)

    static func defaultGroup() -> MacroGroup {
        MacroGroup(id: myMacrosID, name: "My Macros", modified: created)
    }

    static func make() -> ([MacroGroup], [Macro]) {
        let examples = MacroGroup(id: examplesID, name: "Examples", modified: created)
        func macro(_ number: Int, _ name: String, _ abbreviations: [String], shortcut: KeyCombo? = nil, _ text: String) -> Macro {
            let id = UUID(uuidString: String(format: "5C0A7C0E-0000-4000-8000-0000000001%02d", number))!
            return Macro(id: id, name: name, abbreviations: abbreviations, shortcut: shortcut, text: text,
                         groupID: examples.id, modified: created)
        }
        let macros = [
            macro(1, "between", ["btwn", "betw"], "between"),
            macro(2, "Today's date", ["ddate"], "{date}"),
            macro(3, "Quotes around the cursor", ["qq"], "\"{cursor}\""),
            macro(4, "Meeting notes", ["mtgnotes"],
                  "Meeting with {input:Who} on {date:EEEE, MMMM d}\n\nNotes:\n{cursor}"),
            macro(5, "Quote what I copied", [], shortcut: KeyCombo(keyCode: 12, modifiers: [.control, .option]), // ⌃⌥Q
                  "“{clipboard}”"),
        ]
        return ([defaultGroup(), examples], macros)
    }

    /// True if every macro and group is still one of the untouched starters.
    static func isUntouchedStarterSet(groups: [MacroGroup], macros: [Macro]) -> Bool {
        let (starterGroups, starterMacros) = make()
        let groupsByID = Dictionary(uniqueKeysWithValues: starterGroups.map { ($0.id, $0) })
        let macrosByID = Dictionary(uniqueKeysWithValues: starterMacros.map { ($0.id, $0) })
        return groups.allSatisfy { groupsByID[$0.id]?.sameContent(as: $0) == true }
            && macros.allSatisfy { macrosByID[$0.id]?.sameContent(as: $0) == true }
    }
}

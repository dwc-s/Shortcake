// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import Foundation

/// Puts what a sync changed into words for the sync log, e.g. “mos” updated.
nonisolated enum SyncChanges {
    /// What turning `old` into `new` changed: one short phrase per macro, group or
    /// settings change, macros first.
    static func describe(from old: SyncState, to new: SyncState) -> [String] {
        var changes: [String] = []
        let oldMacros = Dictionary(old.macros.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let newMacroIDs = Set(new.macros.map(\.id))
        for macro in new.macros {
            if let before = oldMacros[macro.id] {
                if !before.sameContent(as: macro) { changes.append("“\(macro.displayName)” updated") }
            } else {
                changes.append("“\(macro.displayName)” added")
            }
        }
        for macro in old.macros where !newMacroIDs.contains(macro.id) {
            changes.append("“\(macro.displayName)” removed")
        }

        let oldGroups = Dictionary(old.groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let newGroupIDs = Set(new.groups.map(\.id))
        for group in new.groups {
            if let before = oldGroups[group.id] {
                if !before.sameContent(as: group) { changes.append("group “\(group.name)” changed") }
            } else {
                changes.append("group “\(group.name)” added")
            }
        }
        for group in old.groups where !newGroupIDs.contains(group.id) {
            changes.append("group “\(group.name)” removed")
        }

        if !new.settings.sameContent(as: old.settings) { changes.append("settings changed") }
        return changes
    }
}

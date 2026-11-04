// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import Foundation

/// Combines two copies of the library (this Mac's and iCloud's) item by item.
///
/// - Each macro and group keeps whichever copy was changed most recently.
/// - Two different copies changed at the same moment (in practice: never changed,
///   like starter macros or default settings) are settled by comparing their
///   contents, so every Mac picks the same one.
/// - A deletion wins over any change made before it, and loses to a change made after.
/// - Settings are one unit: the most recently changed set wins.
/// - Items keep this Mac's order; new items from the other copy go at the end.
nonisolated enum SyncMerge {
    /// Deletion records older than this are dropped to keep the file small.
    static let deletionMemory: TimeInterval = 180 * 24 * 3600

    static func merge(local: SyncState, remote: SyncState, now: Date = Date()) -> SyncState {
        var deletions = local.deletions.merging(remote.deletions) { max($0, $1) }
        deletions = deletions.filter { now.timeIntervalSince($0.value) < deletionMemory }

        var groups = mergeItems(local.groups, remote.groups, deletions: deletions)
        var macros = mergeItems(local.macros, remote.macros, deletions: deletions)

        if groups.isEmpty {
            groups = [Examples.defaultGroup()]
        }
        // A macro whose group was deleted on another Mac moves to the first group.
        let groupIDs = Set(groups.map(\.id))
        for index in macros.indices where !groupIDs.contains(macros[index].groupID) {
            macros[index].groupID = groups[0].id
        }

        let settings = wins(remote.settings, remote.settings.modified, over: local.settings, local.settings.modified)
            ? remote.settings : local.settings
        return SyncState(groups: groups, macros: macros, deletions: deletions, settings: settings)
    }

    private static func mergeItems<Item: SyncItem & Encodable>(_ local: [Item], _ remote: [Item], deletions: [String: Date]) -> [Item] {
        var result: [Item] = []
        var position: [UUID: Int] = [:]
        for item in local {
            position[item.id] = result.count
            result.append(item)
        }
        for item in remote {
            if let index = position[item.id] {
                if wins(item, item.modified, over: result[index], result[index].modified) { result[index] = item }
            } else {
                position[item.id] = result.count
                result.append(item)
            }
        }
        return result.filter { item in
            guard let deleted = deletions[item.id.uuidString] else { return true }
            return item.modified > deleted
        }
    }

    /// Whether `candidate` should replace `current`. A tie on the time needs a rule
    /// every Mac works out the same way: otherwise each Mac keeps its own copy and
    /// rewrites the iCloud file, which makes the other Mac rewrite it back, for ever.
    private static func wins<Item: Encodable>(
        _ candidate: Item, _ candidateModified: Date, over current: Item, _ currentModified: Date
    ) -> Bool {
        if candidateModified != currentModified { return candidateModified > currentModified }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let a = try? encoder.encode(candidate), let b = try? encoder.encode(current) else { return false }
        return b.lexicographicallyPrecedes(a)
    }
}

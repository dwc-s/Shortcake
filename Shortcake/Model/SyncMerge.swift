// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import Foundation

/// Combines two copies of the library (this Mac's and iCloud's) item by item.
///
/// - Each macro and group keeps whichever copy was changed most recently.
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

        let settings = remote.settings.modified > local.settings.modified ? remote.settings : local.settings
        return SyncState(groups: groups, macros: macros, deletions: deletions, settings: settings)
    }

    private static func mergeItems<Item: SyncItem>(_ local: [Item], _ remote: [Item], deletions: [String: Date]) -> [Item] {
        var result: [Item] = []
        var position: [UUID: Int] = [:]
        for item in local {
            position[item.id] = result.count
            result.append(item)
        }
        for item in remote {
            if let index = position[item.id] {
                if item.modified > result[index].modified { result[index] = item }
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
}

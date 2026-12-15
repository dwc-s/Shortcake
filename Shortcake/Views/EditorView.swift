// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import SwiftUI

enum SidebarItem: Hashable {
    case all
    case group(UUID)

    var groupID: UUID? {
        if case .group(let id) = self { id } else { nil }
    }
}

/// The main window: groups on the left, macros in the middle, the selected macro on the right.
struct EditorView: View {
    @Environment(AppController.self) private var controller
    @State private var sidebarSelection: SidebarItem? = .all
    @State private var macroSelection: Set<UUID> = []
    @State private var search = ""

    private var store: MacroStore { controller.store }

    var body: some View {
        NavigationSplitView {
            GroupSidebar(selection: $sidebarSelection)
                .navigationSplitViewColumnWidth(min: 170, ideal: 200)
        } content: {
            MacroList(groupID: sidebarSelection?.groupID, search: search, selection: $macroSelection)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            if macroSelection.count == 1, let id = macroSelection.first, store.macro(id) != nil {
                MacroDetailView(macroID: id)
                    .id(id)
            } else {
                ContentUnavailableView(
                    macroSelection.count > 1 ? "\(macroSelection.count) Macros Selected" : "No Macro Selected",
                    systemImage: "character.cursor.ibeam",
                    description: Text("Select a macro to change its abbreviations, shortcut and text, or press + to make a new one."))
            }
        }
        .searchable(text: $search, placement: .sidebar, prompt: "Search macros")
        .safeAreaInset(edge: .top, spacing: 0) {
            if !controller.permissions.isTrusted { PermissionBanner() }
        }
        .frame(minWidth: 860, minHeight: 520)
        .onAppear(perform: selectFirstMacro)
        .onChange(of: sidebarSelection) {
            macroSelection = []
            selectFirstMacro()
        }
    }

    /// Start with a macro selected, so it's obvious where editing happens.
    private func selectFirstMacro() {
        guard macroSelection.isEmpty, let first = store.macros(in: sidebarSelection?.groupID).first else { return }
        macroSelection = [first.id]
    }
}

private struct PermissionBanner: View {
    @Environment(AppController.self) private var controller

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text("Shortcake needs Accessibility permission")
                    .fontWeight(.semibold)
                Text("Without it, macros can't see what you type or type into other apps. Turn on Shortcake in System Settings › Privacy & Security › Accessibility.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Open System Settings") { controller.permissions.openSystemSettings() }
        }
        .padding(12)
        .background(.orange.opacity(0.12))
        .overlay(alignment: .bottom) { Divider() }
    }
}

// MARK: - Sidebar

private struct GroupSidebar: View {
    @Binding var selection: SidebarItem?
    @Environment(AppController.self) private var controller
    @Environment(\.undoManager) private var undoManager
    @State private var renaming: MacroGroup?
    @State private var newName = ""
    @State private var deleting: MacroGroup?

    var body: some View {
        @Bindable var store = controller.store
        List(selection: $selection) {
            Label("All Macros", systemImage: "tray.full")
                .badge(store.macros.count)
                .tag(SidebarItem.all)

            Section("Groups") {
                ForEach($store.groups) { $group in
                    HStack {
                        Toggle("", isOn: $group.isEnabled)
                            .labelsHidden()
                            .toggleStyle(.checkbox)
                            .help(group.isEnabled ? "Turn off every macro in this group" : "Turn this group back on")
                        Text(group.name)
                            .foregroundStyle(group.isEnabled ? .primary : .secondary)
                    }
                    .badge(store.macros(in: group.id).count)
                    .tag(SidebarItem.group(group.id))
                    .contextMenu {
                        Button("Rename…") { startRenaming(group) }
                        Button("Delete Group…", role: .destructive) { deleting = group }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Button {
                        let group = store.addGroup(named: "New Group")
                        selection = .group(group.id)
                        startRenaming(group)
                    } label: {
                        Label("New Group", systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                    Spacer()
                }
                .padding(10)
                Divider()
                SyncStatusRow()
            }
        }
        .alert("Rename Group", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if let id = renaming?.id, !name.isEmpty, let index = store.groups.firstIndex(where: { $0.id == id }) {
                    store.groups[index].name = name
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .confirmationDialog(
            "Delete “\(deleting?.name ?? "")”?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
        ) {
            Button("Delete Group and Its Macros", role: .destructive) {
                if let id = deleting?.id {
                    if selection == .group(id) { selection = .all }
                    store.deleteGroup(id, undoManager: undoManager)
                }
                deleting = nil
            }
        } message: {
            let count = deleting.map { store.macros(in: $0.id).count } ?? 0
            Text(count == 1 ? "The 1 macro in this group will be deleted too." : "The \(count) macros in this group will be deleted too.")
        }
    }

    private func startRenaming(_ group: MacroGroup) {
        newName = group.name
        renaming = group
    }
}

// MARK: - Macro list

private struct MacroList: View {
    let groupID: UUID?
    let search: String
    @Binding var selection: Set<UUID>
    @Environment(AppController.self) private var controller
    @Environment(\.undoManager) private var undoManager

    private var store: MacroStore { controller.store }

    private var visibleMacros: [Macro] {
        let macros = store.macros(in: groupID)
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return macros }
        return macros.filter {
            $0.displayName.localizedStandardContains(query)
                || $0.activeAbbreviations.contains { $0.localizedStandardContains(query) }
                || $0.text.localizedStandardContains(query)
        }
    }

    var body: some View {
        List(selection: $selection) {
            ForEach(visibleMacros) { macro in
                MacroRow(macro: macro, groupEnabled: store.group(macro.groupID)?.isEnabled ?? true)
                    .tag(macro.id)
                    .contextMenu {
                        Button("Duplicate") {
                            if let copy = store.duplicate(macro.id) { selection = [copy.id] }
                        }
                        Menu("Move to Group") {
                            ForEach(store.groups) { group in
                                Button(group.name) { move(macro.id, to: group.id) }
                                    .disabled(group.id == macro.groupID)
                            }
                        }
                        Divider()
                        Button("Delete", role: .destructive) { delete(selection.contains(macro.id) ? selection : [macro.id]) }
                    }
            }
        }
        .onDeleteCommand { delete(selection) }
        .overlay {
            if visibleMacros.isEmpty {
                ContentUnavailableView(
                    search.isEmpty ? "No Macros" : "No Matches",
                    systemImage: search.isEmpty ? "text.badge.plus" : "magnifyingglass",
                    description: Text(search.isEmpty ? "Press + to add one." : "Try a different search."))
            }
        }
        .navigationTitle(groupID.flatMap { store.group($0)?.name } ?? "All Macros")
        .toolbar {
            ToolbarItemGroup {
                Button {
                    let macro = store.addMacro(in: groupID)
                    controller.macroToFocus = macro.id
                    selection = [macro.id]
                } label: {
                    Label("New Macro", systemImage: "plus")
                }
                .help("New macro")
                Button {
                    delete(selection)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .help("Delete the selected macros")
                .disabled(selection.isEmpty)
            }
        }
    }

    private func delete(_ ids: Set<UUID>) {
        store.deleteMacros(ids, undoManager: undoManager)
        selection.subtract(ids)
    }

    private func move(_ id: UUID, to groupID: UUID) {
        if let index = store.macros.firstIndex(where: { $0.id == id }) {
            store.macros[index].groupID = groupID
        }
    }
}

private struct MacroRow: View {
    let macro: Macro
    let groupEnabled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                // Called by its first abbreviation; any others show as tags.
                Text(macro.displayName)
                    .font(.body.monospaced())
                    .fontWeight(.medium)
                    .lineLimit(1)
                Spacer(minLength: 4)
                AbbreviationBadges(abbreviations: Array(macro.activeAbbreviations.dropFirst()))
                if let shortcut = macro.shortcut, !macro.activeAbbreviations.isEmpty {
                    Text(shortcut.displayString)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text(macro.text.replacingOccurrences(of: "\n", with: " ⏎ "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 2)
        .opacity(macro.isEnabled && groupEnabled ? 1 : 0.45)
    }
}

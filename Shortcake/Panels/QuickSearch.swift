// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit
import SwiftUI

/// The ⌥Space popup: search macros by name, abbreviation or text and insert one.
final class QuickSearchController {
    private unowned let controller: AppController
    private var panel: FloatingPanel?

    init(controller: AppController) {
        self.controller = controller
    }

    func toggle() {
        if let panel, panel.isVisible { panel.dismiss() } else { show() }
    }

    func show() {
        panel?.dismiss()
        var picked: Macro?
        let view = QuickSearchView(macros: controller.store.activeMacros) { [weak self] macro in
            picked = macro
            self?.panel?.dismiss()
        } onCancel: { [weak self] in
            self?.panel?.dismiss()
        }
        let panel = FloatingPanel(rootView: view)
        panel.onClose = { [weak self] in
            self?.panel = nil
            if let picked { self?.controller.runner.runFromSearch(picked) }
        }
        self.panel = panel
        panel.present()
    }
}

struct QuickSearchView: View {
    let macros: [Macro]
    var onPick: (Macro) -> Void
    var onCancel: () -> Void

    @State private var query = ""
    @State private var selectedID: UUID?
    @FocusState private var searchFocused: Bool

    /// Best matches first: exact abbreviation, then name starts with the query,
    /// then name/abbreviation contains it, then the text contains it.
    private var results: [Macro] {
        let terms = query.trimmingCharacters(in: .whitespaces)
        var scored: [(macro: Macro, score: Int)] = []
        for macro in macros {
            if let score = Self.score(macro, terms) { scored.append((macro, score)) }
        }
        scored.sort { a, b in
            if a.score != b.score { return a.score < b.score }
            return a.macro.displayName.localizedStandardCompare(b.macro.displayName) == .orderedAscending
        }
        return scored.map(\.macro)
    }

    private static func score(_ macro: Macro, _ terms: String) -> Int? {
        if terms.isEmpty { return 0 }
        let name = macro.displayName
        let abbreviations = macro.activeAbbreviations
        if abbreviations.contains(where: { $0.localizedCaseInsensitiveCompare(terms) == .orderedSame }) { return 0 }
        if name.localizedStandardRange(of: terms)?.lowerBound == name.startIndex { return 1 }
        if name.localizedStandardContains(terms) || abbreviations.contains(where: { $0.localizedStandardContains(terms) }) {
            return 2
        }
        if macro.text.localizedStandardContains(terms) { return 3 }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                TextField("Search macros", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title2)
                    .focused($searchFocused)
                    .onSubmit(pickSelected)
                    .onKeyPress(.downArrow) { moveSelection(1); return .handled }
                    .onKeyPress(.upArrow) { moveSelection(-1); return .handled }
                    .onKeyPress(.escape) { onCancel(); return .handled }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(results) { macro in
                            QuickSearchRow(macro: macro, isSelected: macro.id == selectedID)
                                .id(macro.id)
                                .contentShape(Rectangle())
                                .onTapGesture { onPick(macro) }
                        }
                    }
                    .padding(6)
                }
                .overlay {
                    if results.isEmpty {
                        Text(macros.isEmpty ? "No macros yet" : "No matches")
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: selectedID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            .frame(height: 300)
        }
        .frame(width: 560)
        .onAppear {
            searchFocused = true
            selectedID = results.first?.id
        }
        .onChange(of: query) {
            selectedID = results.first?.id
        }
    }

    private func moveSelection(_ step: Int) {
        let list = results
        guard !list.isEmpty else { return }
        let current = list.firstIndex { $0.id == selectedID } ?? -step
        selectedID = list[min(max(current + step, 0), list.count - 1)].id
    }

    private func pickSelected() {
        if let macro = results.first(where: { $0.id == selectedID }) ?? results.first {
            onPick(macro)
        }
    }
}

private struct QuickSearchRow: View {
    let macro: Macro
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(macro.displayName)
                    .font(.body.monospaced())
                    .fontWeight(.medium)
                Text(macro.text.replacingOccurrences(of: "\n", with: " ⏎ "))
                    .font(.callout)
                    .foregroundStyle(isSelected ? .white.opacity(0.85) : .secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            AbbreviationBadges(abbreviations: Array(macro.activeAbbreviations.dropFirst()), inverted: isSelected)
            if let shortcut = macro.shortcut, !macro.activeAbbreviations.isEmpty {
                Text(shortcut.displayString)
                    .font(.callout)
                    .foregroundStyle(isSelected ? .white.opacity(0.85) : .secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .foregroundStyle(isSelected ? .white : .primary)
        .background(isSelected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 7))
    }
}

/// A macro's abbreviations as small tags: the first three, then "+2" for the rest.
struct AbbreviationBadges: View {
    let abbreviations: [String]
    var inverted = false

    var body: some View {
        HStack(spacing: 3) {
            ForEach(abbreviations.prefix(3), id: \.self) { AbbreviationBadge(text: $0, inverted: inverted) }
            if abbreviations.count > 3 {
                Text("+\(abbreviations.count - 3)")
                    .font(.caption)
                    .foregroundStyle(inverted ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
            }
        }
    }
}

/// The small rounded tag that shows one abbreviation.
struct AbbreviationBadge: View {
    let text: String
    var inverted = false

    var body: some View {
        Text(text)
            .font(.caption.monospaced())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(inverted ? AnyShapeStyle(.white.opacity(0.25)) : AnyShapeStyle(.quaternary), in: Capsule())
    }
}

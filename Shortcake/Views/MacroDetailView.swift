// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import SwiftUI

/// Edits one macro: its abbreviations and shortcut first (the part people come here
/// to change), then the text, then housekeeping.
struct MacroDetailView: View {
    let macroID: UUID
    @Environment(AppController.self) private var controller
    @State private var editorProxy = TextEditorProxy()
    @State private var showingFillInHelp = false
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case abbreviation(Int)
    }

    private var store: MacroStore { controller.store }
    private var macro: Macro? { store.macro(macroID) }

    var body: some View {
        if let macro {
            Form {
                Section {
                    ForEach(macro.abbreviations.indices, id: \.self) { index in
                        HStack {
                            TextField(
                                "Abbreviation \(index + 1)", text: abbreviation(at: index),
                                prompt: Text(index == 0 ? "e.g. btwn" : "another abbreviation"))
                                .labelsHidden()
                                .font(.body.monospaced())
                                .autocorrectionDisabled()
                                .focused($focusedField, equals: .abbreviation(index))
                            // In the row, not under it: a line appearing below as you type
                            // ("bc" on the way to "bcx") would push everything down and back.
                            if let warning = abbreviationWarning(macro.abbreviations[index]) {
                                Label(warning.short, systemImage: "exclamationmark.triangle.fill")
                                    .font(.callout)
                                    .foregroundStyle(.orange)
                                    .fixedSize()
                                    .help(warning.detail)
                                    .accessibilityLabel(warning.detail)
                            }
                            Button {
                                removeAbbreviation(at: index)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help("Remove this abbreviation")
                            .accessibilityLabel("Remove abbreviation \(index + 1)")
                        }
                    }
                    Button(action: addAbbreviation) {
                        Label("Add Abbreviation", systemImage: "plus.circle")
                    }
                    .buttonStyle(.borderless)
                    Toggle("Match case exactly", isOn: field(\.matchCase, false))
                } header: {
                    Text("Abbreviations")
                } footer: {
                    // Strings, not literals: Text would read a literal as Markdown,
                    // where a backslash before punctuation (\;sig) disappears.
                    let example = macro.activeAbbreviations.first ?? "btwn"
                    let escaped = "\\" + example
                    let casing = macro.matchCase
                        ? "Only exactly as written: \(example), not \(Self.otherCase(of: example)). The text goes in as written."
                        : "Any capitals set it off, and they carry over: \(Self.capitalized(example.lowercased())) gives the text a capital first letter."
                    Text("Type any of these, then Space, Tab, Return or punctuation, and it's replaced with the text below. \(casing) Type a backslash first (\(escaped)) to leave it as it is." as String)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    LabeledContent("Shortcut") {
                        ShortcutRecorder(combo: field(\.shortcut, nil))
                    }
                    if let warning = shortcutWarning(for: macro) {
                        WarningRow(text: warning)
                    }
                } header: {
                    Text("Keyboard Shortcut")
                } footer: {
                    Text(macro.activeAbbreviations.isEmpty && macro.shortcut == nil
                         ? "No trigger yet. You can still insert this macro from quick search."
                         : "Optional. Press it in any app to insert the text.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    MacroTextEditor(text: field(\.text, ""), proxy: editorProxy)
                        .frame(minHeight: 140, idealHeight: 200)
                } header: {
                    HStack {
                        Text("Text")
                        Spacer()
                        FillInMenu { editorProxy.insert($0) }
                        Button {
                            showingFillInHelp.toggle()
                        } label: {
                            Image(systemName: "questionmark.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("How fill-ins work")
                        .accessibilityLabel("Fill-in help")
                        .popover(isPresented: $showingFillInHelp, arrowEdge: .bottom) { FillInHelp() }
                    }
                } footer: {
                    PreviewText(macro: macro, settings: store.settings)
                }

                Section {
                    Picker("Group", selection: field(\.groupID, macro.groupID)) {
                        ForEach(store.groups) { Text($0.name).tag($0.id) }
                    }
                    Toggle("Enabled", isOn: field(\.isEnabled, true))
                }
            }
            .formStyle(.grouped)
            .onAppear {
                // A macro just made with + starts with the cursor in its abbreviation box.
                guard controller.macroToFocus == macroID else { return }
                controller.macroToFocus = nil
                DispatchQueue.main.async { focusedField = .abbreviation(0) }
            }
        }
    }

    /// A binding to one property of this macro, looked up by ID so it stays safe
    /// if the macro list changes underneath us.
    private func field<Value>(_ keyPath: WritableKeyPath<Macro, Value>, _ fallback: Value) -> Binding<Value> {
        Binding {
            store.macro(macroID)?[keyPath: keyPath] ?? fallback
        } set: { value in
            store.updateMacro(macroID) { $0[keyPath: keyPath] = value }
        }
    }

    private func abbreviation(at index: Int) -> Binding<String> {
        Binding {
            guard let list = store.macro(macroID)?.abbreviations, list.indices.contains(index) else { return "" }
            return list[index]
        } set: { value in
            store.updateMacro(macroID) { macro in
                if macro.abbreviations.indices.contains(index) { macro.abbreviations[index] = value }
            }
        }
    }

    private func addAbbreviation() {
        let newIndex = macro?.abbreviations.count ?? 0
        store.updateMacro(macroID) { $0.abbreviations.append("") }
        DispatchQueue.main.async { focusedField = .abbreviation(newIndex) }
    }

    private func removeAbbreviation(at index: Int) {
        focusedField = nil
        store.updateMacro(macroID) { macro in
            if macro.abbreviations.indices.contains(index) { macro.abbreviations.remove(at: index) }
        }
    }

    /// A short warning for the abbreviation's row, and the full one for its tooltip.
    private func abbreviationWarning(_ abbreviation: String) -> (short: String, detail: String)? {
        if abbreviation.contains(where: \.isWhitespace) {
            return ("No spaces", "Abbreviations can't contain spaces.")
        }
        let matchCase = macro?.matchCase ?? false
        if let other = store.macroUsing(abbreviation: abbreviation, matchCase: matchCase, except: macroID) {
            // Macros go by their abbreviation, so name the other one by what it types.
            let firstLine = other.text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
            let types = firstLine.count > 40 ? firstLine.prefix(40) + "…" : firstLine
            let which = types.isEmpty ? "another macro" : "the macro that types “\(types)”"
            return ("Already used", "Already used by \(which). Typing it would set off either one.")
        }
        return nil
    }

    /// "pt" → "PT", anything else → all lowercase, for the footer's example.
    private static func otherCase(of abbreviation: String) -> String {
        abbreviation == abbreviation.lowercased() ? abbreviation.uppercased() : abbreviation.lowercased()
    }

    private static func capitalized(_ abbreviation: String) -> String {
        abbreviation.prefix(1).uppercased() + abbreviation.dropFirst()
    }

    private func shortcutWarning(for macro: Macro) -> String? {
        guard let shortcut = macro.shortcut else { return nil }
        if shortcut == store.settings.quickSearchShortcut {
            return "This is the quick-search shortcut."
        }
        if let other = store.shortcutClashes(for: macro).first {
            return "“\(other.displayName)” uses the same shortcut."
        }
        if controller.unavailableShortcuts.contains(macro.id) {
            return "Another app is already using this shortcut."
        }
        return nil
    }
}

private struct WarningRow: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(.orange)
    }
}

private struct FillInMenu: View {
    var insert: (String) -> Void

    var body: some View {
        Menu {
            Button("Today's Date  {date}") { insert("{date}") }
            Button("Date in Your Own Format  {date:…}") { insert("{date:EEEE, MMMM d, yyyy}") }
            Button("Time  {time}") { insert("{time}") }
            Divider()
            Button("Clipboard  {clipboard}") { insert("{clipboard}") }
            Button("Cursor Position  {cursor}") { insert("{cursor}") }
            Button("Ask Me for a Value  {input:…}") { insert("{input:Name}") }
        } label: {
            Label("Insert Fill-in", systemImage: "curlybraces")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }
}

private struct FillInHelp: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Fill-ins").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                row("{date}", "Today's date, in the format from Settings")
                row("{date:MMM d}", "Today's date in your own format")
                row("{time}", "The current time")
                row("{clipboard}", "Whatever you last copied")
                row("{cursor}", "Where the text cursor ends up")
                row("{input:Name}", "Asks you for “Name” each time")
            }
            Divider()
            Text("Date format codes").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                row("yyyy", "2026")
                row("MM / MMM / MMMM", "11 / Nov / November")
                row("d / dd", "3 / 03")
                row("EEE / EEEE", "Tue / Tuesday")
                row("h:mm a", "9:41 AM")
                row("HH:mm", "21:41")
            }
        }
        .padding(16)
        .frame(width: 380)
    }

    private func row(_ code: String, _ meaning: String) -> some View {
        GridRow {
            Text(code).font(.body.monospaced())
            Text(meaning).foregroundStyle(.secondary)
        }
    }
}

/// Shows roughly what the macro will insert right now.
private struct PreviewText: View {
    let macro: Macro
    let settings: AppSettings

    var body: some View {
        let inputs = Dictionary(
            Template.inputLabels(in: macro.text).map { ($0, "‹\($0)›") },
            uniquingKeysWith: { first, _ in first })
        let context = TemplateContext(
            date: .now, clipboard: "‹clipboard›", inputs: inputs,
            dateFormat: settings.dateFormat, timeFormat: settings.timeFormat)
        let rendered = Template.render(macro.text, context: context)
        VStack(alignment: .leading, spacing: 4) {
            Text("Preview")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(rendered.hasCursor ? rendered.beforeCursor + "▏" + rendered.afterCursor : rendered.full)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

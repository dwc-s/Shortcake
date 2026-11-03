import SwiftUI

/// Edits one macro.
struct MacroDetailView: View {
    let macroID: UUID
    @Environment(AppController.self) private var controller
    @State private var editorProxy = TextEditorProxy()
    @State private var showingFillInHelp = false

    private var store: MacroStore { controller.store }
    private var macro: Macro? { store.macro(macroID) }

    var body: some View {
        if let macro {
            Form {
                Section {
                    TextField("Name", text: field(\.name, ""), prompt: Text("Optional"))
                    Picker("Group", selection: field(\.groupID, macro.groupID)) {
                        ForEach(store.groups) { Text($0.name).tag($0.id) }
                    }
                    Toggle("Enabled", isOn: field(\.isEnabled, true))
                }

                Section {
                    LabeledContent("Abbreviation") {
                        TextField("Abbreviation", text: field(\.abbreviation, ""), prompt: Text("e.g. btwn"))
                            .labelsHidden()
                            .font(.body.monospaced())
                            .autocorrectionDisabled()
                    }
                    if let warning = abbreviationWarning(for: macro) {
                        WarningRow(text: warning)
                    }
                    LabeledContent("Shortcut") {
                        ShortcutRecorder(combo: field(\.shortcut, nil))
                    }
                    if let warning = shortcutWarning(for: macro) {
                        WarningRow(text: warning)
                    }
                } header: {
                    Text("Triggers")
                } footer: {
                    Text(macro.abbreviation.isEmpty && macro.shortcut == nil
                         ? "No trigger yet. You can still insert this macro from quick search."
                         : "Abbreviations fire when you finish the word with Space, Tab, Return or punctuation.")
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
            }
            .formStyle(.grouped)
        }
    }

    /// A binding to one property of this macro, looked up by ID so it stays safe
    /// if the macro list changes underneath us.
    private func field<Value>(_ keyPath: WritableKeyPath<Macro, Value>, _ fallback: Value) -> Binding<Value> {
        Binding {
            store.macro(macroID)?[keyPath: keyPath] ?? fallback
        } set: { value in
            if let index = store.macros.firstIndex(where: { $0.id == macroID }) {
                store.macros[index][keyPath: keyPath] = value
            }
        }
    }

    private func abbreviationWarning(for macro: Macro) -> String? {
        if macro.abbreviation.contains(where: \.isWhitespace) {
            return "Abbreviations can't contain spaces."
        }
        if let other = store.abbreviationClashes(for: macro).first {
            return "“\(other.displayName)” uses the same abbreviation."
        }
        return nil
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

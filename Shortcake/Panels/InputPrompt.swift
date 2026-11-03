// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit
import SwiftUI

/// The small popup that asks for {input:…} values before a macro is inserted.
enum InputPrompt {
    /// Returns the typed values by label, or nil if the user cancels.
    static func ask(macroName: String, labels: [String]) async -> [String: String]? {
        await withCheckedContinuation { continuation in
            var result: [String: String]?
            var panel: FloatingPanel?
            let view = InputPromptView(macroName: macroName, labels: labels) { values in
                result = values
                panel?.dismiss()
            } onCancel: {
                panel?.dismiss()
            }
            panel = FloatingPanel(rootView: view)
            panel?.onClose = {
                panel = nil // break the panel ↔ closure cycle
                continuation.resume(returning: result)
            }
            panel?.present()
        }
    }
}

private struct InputPromptView: View {
    let macroName: String
    let labels: [String]
    var onDone: ([String: String]) -> Void
    var onCancel: () -> Void

    @State private var values: [String: String] = [:]
    @FocusState private var focusedLabel: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(macroName)
                .font(.headline)
            Form {
                ForEach(labels, id: \.self) { label in
                    TextField(label, text: binding(for: label))
                        .focused($focusedLabel, equals: label)
                        .onSubmit(submit)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Insert", action: submit)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { focusedLabel = labels.first }
    }

    private func binding(for label: String) -> Binding<String> {
        Binding(get: { values[label, default: ""] }, set: { values[label] = $0 })
    }

    private func submit() {
        onDone(values)
    }
}

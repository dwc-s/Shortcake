// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit
import SwiftUI

/// The Expansion Log window: what Shortcake did with recently typed abbreviations,
/// newest first, with Copy Log and Clear.
struct ExpansionLogView: View {
    @Environment(AppController.self) private var controller

    var body: some View {
        let log = controller.expansionLog
        VStack(spacing: 0) {
            HStack {
                Text("Newest first. Click Copy Log to send it on when an expansion goes wrong.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Copy Log") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(log.text, forType: .string)
                }
                .disabled(log.entries.isEmpty)
                Button("Clear") { log.clear() }
                    .disabled(log.entries.isEmpty)
            }
            .padding(12)
            Divider()
            if log.entries.isEmpty {
                ContentUnavailableView(
                    "Nothing yet", systemImage: "text.badge.checkmark",
                    description: Text("Type one of your abbreviations, and what Shortcake does with it shows up here."))
            } else {
                List(log.entries) { entry in
                    EntryRow(entry: entry)
                }
            }
            Divider()
            Text("Only your abbreviations, the key that ended them, the app and Shortcake's steps are noted: never the text around them, what was inserted, your clipboard or {input:} answers. Kept until Shortcake quits.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
    }
}

private struct EntryRow: View {
    let entry: ExpansionLog.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(entry.time.formatted(date: .omitted, time: .standard))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(entry.app)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if entry.isProblem {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Text(entry.title)
                .fontWeight(.medium)
                .foregroundStyle(entry.isProblem && entry.steps.isEmpty ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
            ForEach(entry.steps) { step in
                Text(step.text)
                    .font(.callout)
                    .foregroundStyle(step.isProblem ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .padding(.leading, 12)
            }
        }
        .textSelection(.enabled)
        .padding(.vertical, 3)
    }
}

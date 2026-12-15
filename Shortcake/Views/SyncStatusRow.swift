// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit
import SwiftUI

/// The sync section at the bottom of the editor's sidebar: what sync is doing (each
/// step as it happens) or last did, a Sync Now button, and the steps of the last sync.
struct SyncStatusRow: View {
    @Environment(AppController.self) private var controller
    @State private var showingSteps = false

    var body: some View {
        let sync = controller.sync
        VStack(alignment: .leading, spacing: 8) {
            if !sync.isEnabled {
                HStack {
                    Label("Sync is off", systemImage: "icloud.slash")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Turn On") { sync.isEnabled = true }
                }
            } else {
                Label {
                    // A fixed height, so the row (and everything above it in the sidebar)
                    // doesn't jump as each step's text comes and goes during a sync.
                    // Longer steps are cut short here; the full text is in the tooltip and Steps.
                    Text(headline(sync))
                        .lineLimit(sync.status == .unavailable ? 4 : 2, reservesSpace: true)
                        .help(headline(sync))
                } icon: {
                    Image(systemName: symbol(sync))
                        .foregroundStyle(hasProblem(sync) ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                }
                HStack {
                    Button("Sync Now") { sync.syncNow() }
                        .disabled(sync.isSyncing || sync.status == .unavailable)
                    Spacer()
                    Button {
                        showingSteps.toggle()
                    } label: {
                        Label("Steps", systemImage: showingSteps ? "chevron.down" : "chevron.right")
                    }
                    .buttonStyle(.borderless)
                    .disabled(sync.log.isEmpty)
                    .help(showingSteps ? "Hide the steps of the last sync" : "Show the steps of the last sync")
                }
                if showingSteps {
                    SyncSteps(log: sync.log)
                }
            }
        }
        .font(.callout)
        .padding(10)
    }

    /// While syncing, the step it's on; afterwards, the summary.
    private func headline(_ sync: ICloudSync) -> String {
        if sync.status == .unavailable {
            return "iCloud Drive is off on this Mac. Turn it on in System Settings › Apple Account › iCloud."
        }
        if sync.isSyncing { return sync.log.last?.text ?? "Syncing…" }
        return sync.summary ?? "Not synced yet"
    }

    private func symbol(_ sync: ICloudSync) -> String {
        if sync.isSyncing { return "arrow.triangle.2.circlepath" }
        return switch sync.status {
        case .unavailable: "icloud.slash"
        case .waitingForDownload: "icloud.and.arrow.down"
        case .failed: "exclamationmark.icloud"
        case .synced: sync.log.contains(where: \.isProblem) ? "exclamationmark.icloud" : "checkmark.icloud"
        case .off, .syncing: "icloud"
        }
    }

    private func hasProblem(_ sync: ICloudSync) -> Bool {
        switch sync.status {
        case .unavailable, .failed, .waitingForDownload: true
        default: sync.log.contains(where: \.isProblem)
        }
    }
}

/// The steps of the last sync, newest at the bottom, with a button to copy them.
private struct SyncSteps: View {
    let log: [ICloudSync.LogEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(log) { entry in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.time.formatted(date: .omitted, time: .standard))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Text(entry.text)
                                    .font(.caption)
                                    .foregroundStyle(entry.isProblem ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                            .id(entry.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 180) // fixed, so it doesn't shrink and grow as each sync refills it
                .onChange(of: log) {
                    if let last = log.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            Button("Copy Steps", action: copy)
                .buttonStyle(.borderless)
                .font(.caption)
        }
        .padding(8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
    }

    private func copy() {
        let text = log.map { "\($0.time.formatted(date: .omitted, time: .standard))  \($0.text)" }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit
import SwiftUI

/// The Software Update window: what's new in the newer version, with Later and Install,
/// or the result of a check the user asked for.
struct UpdateView: View {
    @Environment(AppController.self) private var controller

    var body: some View {
        let updater = controller.updater
        VStack(alignment: .leading, spacing: 14) {
            switch updater.phase {
            case .checking:
                Spacer()
                HStack { Spacer(); ProgressView("Checking for updates…"); Spacer() }
                Spacer()
            case .upToDate where updater.newest == nil:
                message("You're up to date", "Shortcake \(Updater.currentVersion) is the newest version.", symbol: "checkmark.seal")
                buttons { Button("OK", action: close).keyboardShortcut(.defaultAction) }
            case .failed(let text):
                message("Something went wrong", text, symbol: "exclamationmark.triangle")
                buttons {
                    if let release = updater.newest {
                        Button("Open Download Page") { NSWorkspace.shared.open(release.page) }
                    }
                    Button("Close") { updater.clearMessage(); close() }.keyboardShortcut(.defaultAction)
                }
            default:
                if let release = updater.newest {
                    whatsNew(release, working: workingText(updater.phase))
                } else {
                    message("You're up to date", "Shortcake \(Updater.currentVersion) is the newest version.", symbol: "checkmark.seal")
                    buttons { Button("OK", action: close).keyboardShortcut(.defaultAction) }
                }
            }
        }
        .padding(20)
        .frame(minWidth: 440, minHeight: 300)
    }

    @ViewBuilder
    private func whatsNew(_ release: Updater.Release, working: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Shortcake \(release.version) is available")
                .font(.title2.weight(.semibold))
            Text("You have \(Updater.currentVersion). Installing keeps your macros, settings and Accessibility permission.")
                .foregroundStyle(.secondary)
        }
        ScrollView {
            Text(ReleaseNotes.attributed(release.notes))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(10)
        }
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
        buttons {
            if let working {
                ProgressView().controlSize(.small)
                Text(working).foregroundStyle(.secondary)
                Spacer()
            }
            Button("Later", action: close)
                .keyboardShortcut(.cancelAction)
                .disabled(working != nil)
            Button("Install and Restart") { Task { await controller.updater.install() } }
                .keyboardShortcut(.defaultAction)
                .disabled(working != nil)
        }
    }

    private func message(_ title: String, _ text: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.title3.weight(.semibold))
                Text(text).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func buttons(@ViewBuilder _ content: () -> some View) -> some View {
        HStack {
            Spacer()
            content()
        }
    }

    private func workingText(_ phase: Updater.Phase) -> String? {
        if case .working(let text) = phase { return text }
        return nil
    }

    private func close() {
        NSApp.keyWindow?.performClose(nil)
    }
}

/// Turns GitHub release notes into text SwiftUI can show: headings bold, list items
/// with bullets, and without the install instructions and checksum, which the
/// Install button makes unnecessary.
enum ReleaseNotes {
    static func attributed(_ notes: String) -> AttributedString {
        var lines: [String] = []
        for line in notes.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if line.hasPrefix("### Updating") || line.hasPrefix("### Checksum") { break }
            if line.hasPrefix("#") {
                lines.append("**\(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))**")
            } else if line.hasPrefix("- ") {
                lines.append("•  " + line.dropFirst(2))
            } else {
                lines.append(line)
            }
        }
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

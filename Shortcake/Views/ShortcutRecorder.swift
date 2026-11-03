// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit
import SwiftUI

/// A button that records the next key combination you press.
struct ShortcutRecorder: View {
    @Binding var combo: KeyCombo?
    @Environment(AppController.self) private var controller
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button {
                isRecording ? stopRecording() : startRecording()
            } label: {
                Text(isRecording ? "Press keys… (Esc to cancel)" : combo?.displayString ?? "Record Shortcut")
                    .frame(minWidth: 140)
            }
            if combo != nil, !isRecording {
                Button {
                    combo = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Remove shortcut")
                .accessibilityLabel("Remove shortcut")
            }
        }
        .onDisappear(perform: stopRecording)
    }

    private func startRecording() {
        isRecording = true
        controller.isRecordingShortcut = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = event.modifierFlags.intersection(KeyCombo.relevantModifiers)
            if event.keyCode == 53, modifiers.isEmpty { // Esc
                stopRecording()
                return nil
            }
            // Require ⌘, ⌥ or ⌃ (F-keys excepted) so a shortcut can't swallow normal typing.
            let isFunctionKey = KeyNames.functionKeys.contains(Int(event.keyCode))
            if modifiers.subtracting(.shift).isEmpty, !isFunctionKey {
                NSSound.beep()
                return nil
            }
            combo = KeyCombo(keyCode: event.keyCode, modifiers: modifiers)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if isRecording {
            isRecording = false
            controller.isRecordingShortcut = false
        }
    }
}

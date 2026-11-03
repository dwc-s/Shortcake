// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit
import Carbon.HIToolbox

/// System-wide keyboard shortcuts, via Carbon's RegisterEventHotKey. The system
/// delivers these straight to us and keeps the key press from reaching other apps.
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private var registered: [UInt32: (ref: EventHotKeyRef, action: () -> Void)] = [:]
    private var nextID: UInt32 = 1
    private var handler: EventHandlerRef?
    private let signature: OSType = 0x5368_636B // "Shck"

    private init() {}

    func install() {
        guard handler == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), hotKeyHandler, 1, &eventType, nil, &handler)
    }

    /// Returns false if the shortcut is already taken (by another app or another of ours).
    @discardableResult
    func register(_ combo: KeyCombo, action: @escaping () -> Void) -> Bool {
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(combo.keyCode), carbonModifiers(combo.modifiers),
            EventHotKeyID(signature: signature, id: id), GetEventDispatcherTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        registered[id] = (ref, action)
        return true
    }

    func unregisterAll() {
        for entry in registered.values { UnregisterEventHotKey(entry.ref) }
        registered.removeAll()
    }

    fileprivate func fire(_ id: UInt32) {
        registered[id]?.action()
    }

    private func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var result = 0
        if flags.contains(.command) { result |= cmdKey }
        if flags.contains(.option) { result |= optionKey }
        if flags.contains(.control) { result |= controlKey }
        if flags.contains(.shift) { result |= shiftKey }
        return UInt32(result)
    }
}

// Carbon calls this on the main thread.
nonisolated private func hotKeyHandler(_: EventHandlerCallRef?, event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
    guard status == noErr else { return status }
    let id = hotKeyID.id
    MainActor.assumeIsolated { HotKeyCenter.shared.fire(id) }
    return noErr
}

// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import Carbon.HIToolbox

/// Turns virtual key codes into readable names using the current keyboard layout.
enum KeyNames {
    static func name(for keyCode: UInt16) -> String {
        if let special = special[Int(keyCode)] { return special }
        return character(for: keyCode)?.uppercased() ?? "Key \(keyCode)"
    }

    static let functionKeys: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    private static let special: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_Escape: "⎋",
        kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_DownArrow: "↓",
        kVK_UpArrow: "↑", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_ANSI_KeypadEnter: "⌅",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    /// The character a key types with no modifiers, in the current layout.
    static func character(for keyCode: UInt16) -> String? {
        currentLayout().flatMap { character(for: keyCode, in: $0, command: false) }
    }

    /// The key that types `character` while ⌘ is held, in the current layout. That
    /// keeps ⌘V pasting on Dvorak, and on "Dvorak – QWERTY ⌘", which switches to
    /// QWERTY while ⌘ is down.
    static func keyCode(forCommand character: String, fallback: Int) -> CGKeyCode {
        currentLayout().flatMap { keyCode(forCommand: character, in: $0) } ?? CGKeyCode(fallback)
    }

    static func keyCode(forCommand character: String, in layout: Data) -> CGKeyCode? {
        (0..<128).first { self.character(for: UInt16($0), in: layout, command: true) == character }.map { CGKeyCode($0) }
    }

    /// A keyboard layout's key table, as `UCKeyTranslate` reads it.
    static func layoutData(of source: TISInputSource) -> Data? {
        guard let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        return Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
    }

    private static func currentLayout() -> Data? {
        TISCopyCurrentKeyboardLayoutInputSource().flatMap { layoutData(of: $0.takeRetainedValue()) }
    }

    private static func character(for keyCode: UInt16, in layoutData: Data, command: Bool) -> String? {
        var deadKeyState: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        // UCKeyTranslate takes the Carbon modifier bits shifted right by 8.
        let modifiers = command ? UInt32(cmdKey >> 8) : 0
        let status = layoutData.withUnsafeBytes { raw -> OSStatus in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return -1 }
            return UCKeyTranslate(
                layout, keyCode, UInt16(kUCKeyActionDisplay), modifiers, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeyState, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: length)
    }
}

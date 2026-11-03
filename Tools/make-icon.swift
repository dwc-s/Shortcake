// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

// Draws the app icon. Usage: swift Tools/make-icon.swift out.png ellipsis.curlybraces
// then resize into Shortcake/Assets.xcassets/AppIcon.appiconset with sips.
// Draws a full-bleed 1024px icon; macOS applies its own rounded mask.
import AppKit
let size = 1024.0
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let rect = NSRect(x: 0, y: 0, width: size, height: size)
NSGradient(colors: [NSColor(srgbRed: 0.36, green: 0.30, blue: 0.95, alpha: 1), NSColor(srgbRed: 0.12, green: 0.55, blue: 0.98, alpha: 1)])!.draw(in: rect, angle: 70)
// A key cap
let cap = NSRect(x: 212, y: 232, width: 600, height: 560)
NSColor(white: 1, alpha: 0.18).setFill()
NSBezierPath(roundedRect: cap.offsetBy(dx: 0, dy: -28), xRadius: 110, yRadius: 110).fill()
NSColor.white.setFill()
NSBezierPath(roundedRect: cap, xRadius: 110, yRadius: 110).fill()
let config = NSImage.SymbolConfiguration(pointSize: 280, weight: .semibold).applying(.init(paletteColors: [NSColor(srgbRed: 0.27, green: 0.36, blue: 0.96, alpha: 1)]))
if let symbol = NSImage(systemSymbolName: CommandLine.arguments[2], accessibilityDescription: nil)?.withSymbolConfiguration(config) {
    let s = symbol.size
    symbol.draw(in: NSRect(x: cap.midX - s.width / 2, y: cap.midY - s.height / 2, width: s.width, height: s.height))
}
image.unlockFocus()
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: CommandLine.arguments[1]))

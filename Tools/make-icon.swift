// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

// Renders the app icon into Shortcake/Assets.xcassets/AppIcon.appiconset.
// Usage, from the repository root: swift Tools/make-icon.swift
// The drawings are Tools/AppIcon.svg and, for the 16 and 32 px files, the simpler
// Tools/AppIcon-small.svg. Both are pre-rounded on Apple's 1024 grid; the margin
// around the rounded square holds the drop shadow added here.
import AppKit
let folder = URL(filePath: "Shortcake/Assets.xcassets/AppIcon.appiconset")
for size in [16, 32, 64, 128, 256, 512, 1024] {
    let source = size <= 32 ? "Tools/AppIcon-small.svg" : "Tools/AppIcon.svg"
    guard let drawing = NSImage(contentsOfFile: source) else { fatalError("Can't read \(source)") }
    // A bitmap of exactly `size` pixels; NSImage.lockFocus would follow the screen's scale.
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = Double(size) / 1024
    let shadow = NSShadow()
    shadow.shadowOffset = NSSize(width: 0, height: -12 * scale)
    shadow.shadowBlurRadius = 24 * scale
    shadow.shadowColor = NSColor(white: 0, alpha: 0.22)
    shadow.set()
    drawing.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: folder.appending(path: "icon_\(size).png"))
}

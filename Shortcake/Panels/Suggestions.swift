// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit
import ApplicationServices
import SwiftUI

/// The list that appears under the text cursor when what you've typed could be
/// several macros. It never takes keyboard focus: you keep typing in your app, and
/// the keyboard monitor feeds it ↑, ↓, Tab and Esc.
final class SuggestionController {
    private(set) var list: SuggestionList?
    private(set) var selectedIndex = 0

    private var panel: NSPanel?
    private var hostingView: NSHostingView<SuggestionListView>?
    /// Where the list was placed for the current word; it stays put while you type.
    private var anchorTop: NSPoint?

    var isVisible: Bool { list != nil }

    var selectedItem: SuggestionList.Item? {
        guard let list, list.items.indices.contains(selectedIndex) else { return nil }
        return list.items[selectedIndex]
    }

    func show(_ newList: SuggestionList) {
        let previousID = selectedItem?.id
        list = newList
        // Keep the highlighted macro if it's still listed.
        selectedIndex = newList.items.firstIndex { $0.id == previousID } ?? 0
        if anchorTop == nil { anchorTop = Self.anchorPoint() }
        render()
    }

    func hide() {
        guard list != nil || panel?.isVisible == true else { return }
        list = nil
        anchorTop = nil
        panel?.orderOut(nil)
    }

    func moveSelection(by step: Int) {
        guard let list, !list.items.isEmpty else { return }
        selectedIndex = (selectedIndex + step + list.items.count) % list.items.count
        render()
    }

    // MARK: Panel

    private func render() {
        guard let list else { return }
        let view = SuggestionListView(list: list, selectedIndex: selectedIndex)
        if let hostingView {
            hostingView.rootView = view
        } else {
            makePanel(with: view)
        }
        guard let panel, let hostingView else { return }
        let size = hostingView.fittingSize
        let top = anchorTop ?? NSEvent.mouseLocation
        var frame = NSRect(x: top.x, y: top.y - size.height, width: size.width, height: size.height)
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(top, $0.frame, false) }) ?? NSScreen.main {
            let visible = screen.visibleFrame
            if frame.minY < visible.minY { frame.origin.y = top.y + 28 } // no room below: go above the line
            frame.origin.x = min(max(frame.minX, visible.minX + 4), visible.maxX - frame.width - 4)
        }
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
    }

    private func makePanel(with view: SuggestionListView) {
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let hostingView = NSHostingView(rootView: view)
        panel.contentView = hostingView
        self.panel = panel
        self.hostingView = hostingView
    }

    /// The point just below the text cursor (screen coordinates, bottom-left origin),
    /// or below the mouse if the app doesn't report its cursor position.
    private static func anchorPoint() -> NSPoint {
        if let caret = CaretLocator.caretRect(), let primary = NSScreen.screens.first {
            // Accessibility uses a top-left origin on the main screen; AppKit uses bottom-left.
            return NSPoint(x: caret.minX - 6, y: primary.frame.maxY - caret.maxY - 4)
        }
        let mouse = NSEvent.mouseLocation
        return NSPoint(x: mouse.x + 4, y: mouse.y - 18)
    }
}

/// Finds the text cursor in whatever app is in front, through the Accessibility API.
enum CaretLocator {
    static func caretRect() -> CGRect? {
        let system = AXUIElementCreateSystemWide()
        // Don't let a busy app stall us (we're on the main thread, next to the keyboard monitor).
        AXUIElementSetMessagingTimeout(system, 0.05)
        guard let focused = copyAttribute(system, kAXFocusedUIElementAttribute) else { return nil }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.05)
        guard let rangeValue = copyAttribute(element, kAXSelectedTextRangeAttribute) else { return nil }
        var selection = CFRange()
        guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &selection) else { return nil }

        // An empty range often reports no size, so measure the character before the cursor.
        var query = selection.location > 0
            ? CFRange(location: selection.location - 1, length: 1)
            : CFRange(location: 0, length: 0)
        guard let queryValue = AXValueCreate(.cfRange, &query) else { return nil }
        var boundsValue: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element, kAXBoundsForRangeParameterizedAttribute as CFString, queryValue, &boundsValue) == .success,
            let boundsValue
        else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(boundsValue as! AXValue, .cgRect, &rect), rect.height > 0 else { return nil }
        if selection.location > 0 { rect.origin.x = rect.maxX } // the cursor sits after that character
        return rect
    }

    private static func copyAttribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}

struct SuggestionListView: View {
    let list: SuggestionList
    let selectedIndex: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 2) {
                ForEach(Array(list.items.enumerated()), id: \.element.id) { index, item in
                    SuggestionRow(item: item, typed: list.typed, isSelected: index == selectedIndex)
                }
            }
            .padding(5)
            Divider()
            Text("⇥ insert   ↑↓ choose   esc dismiss")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
        }
        .frame(width: 340, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
    }
}

private struct SuggestionRow: View {
    let item: SuggestionList.Item
    let typed: String
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            // The typed part in bold, the rest of the abbreviation regular.
            (Text(item.abbreviation.prefix(typed.count)).bold() + Text(item.abbreviation.dropFirst(typed.count)))
                .font(.body.monospaced())
                .frame(minWidth: 70, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.macro.displayName)
                    .lineLimit(1)
                Text(item.macro.text.replacingOccurrences(of: "\n", with: " ⏎ "))
                    .font(.caption)
                    .foregroundStyle(isSelected ? .white.opacity(0.85) : .secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(isSelected ? .white : .primary)
        .background(isSelected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6))
    }
}

// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit

/// What Shortcake did with the abbreviations typed lately: each expansion with its steps
/// and timings, and each near miss (one of your abbreviations typed but not expanded)
/// with the reason. For tracking down an expansion that went wrong in some app.
///
/// It holds only abbreviations, the key that ended them, the app and the steps: never
/// the text around them, what was inserted, the clipboard or {input:} answers. It lives
/// in memory only and keeps the last 100 entries.
@Observable
final class ExpansionLog {
    struct Entry: Identifiable {
        let id = UUID()
        let time = Date()
        let app: String
        var title: String
        var steps: [Step] = []
        var isProblem = false
    }

    struct Step: Identifiable {
        let id = UUID()
        let text: String
        let isProblem: Bool
    }

    /// Newest first.
    private(set) var entries: [Entry] = []
    private let limit = 100

    /// Starts an entry for the app in front; steps can be added to it by its id.
    @discardableResult
    func add(_ title: String, isProblem: Bool = false) -> UUID {
        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        let entry = Entry(app: app, title: title, isProblem: isProblem)
        entries.insert(entry, at: 0)
        if entries.count > limit { entries.removeLast(entries.count - limit) }
        return entry.id
    }

    func note(_ id: UUID?, _ text: String, isProblem: Bool = false) {
        guard let id, let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].steps.append(Step(text: text, isProblem: isProblem))
        if isProblem { entries[index].isProblem = true }
    }

    func clear() {
        entries = []
    }

    /// The log as plain text, oldest first, for copying.
    var text: String {
        entries.reversed().map { entry in
            let head = "\(entry.time.formatted(date: .omitted, time: .standard))  \(entry.app)  \(entry.isProblem ? "⚠︎ " : "")\(entry.title)"
            return ([head] + entry.steps.map { "        \($0.isProblem ? "⚠︎ " : "")\($0.text)" }).joined(separator: "\n")
        }.joined(separator: "\n")
    }

    /// How a word-ending key reads in the log: Space, Return, Tab or the character itself.
    static func describe(_ ending: WordEnd) -> String {
        switch ending {
        case .character(" "): "Space"
        case .character(let character): "“\(character)”"
        case .key(let event):
            switch Int(event.getIntegerValueField(.keyboardEventKeycode)) {
            case 48: "Tab"
            default: "Return"
            }
        case .none: "a pick from the suggestion list"
        }
    }
}

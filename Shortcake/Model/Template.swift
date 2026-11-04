// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import Foundation

/// Macro text after its fill-ins are resolved, split where {cursor} goes.
struct RenderedText: Equatable {
    var beforeCursor: String
    var afterCursor: String
    var hasCursor: Bool

    var full: String { beforeCursor + afterCursor }
}

struct TemplateContext {
    var date = Date()
    var clipboard = ""
    var inputs: [String: String] = [:]
    var dateFormat = AppSettings.defaultDateFormat
    var timeFormat = AppSettings.defaultTimeFormat
}

/// Parses and resolves fill-ins: {date}, {date:FORMAT}, {time}, {time:FORMAT},
/// {clipboard}, {cursor} and {input:Label}. Anything else in braces is left alone,
/// so code snippets like `if (x) { }` are safe. A backslash keeps a fill-in as
/// plain text: \{date} gives "{date}", and \\{date} gives a backslash and the date.
enum Template {
    struct Token {
        /// The fill-in, including any backslashes right before it.
        var range: Range<String.Index>
        var kind: String
        var argument: String?
        /// Backslashes right before the brace. Each pair stands for one backslash
        /// in the result; an odd one left over makes the fill-in plain text.
        var backslashes: Int

        var isEscaped: Bool { backslashes % 2 == 1 }
    }

    static func tokens(in text: String) -> [Token] {
        let regex = /(\\*)\{(date|time|clipboard|cursor|input)(?::([^{}]*))?\}/.ignoresCase()
        return text.matches(of: regex).map { match in
            let argument = match.output.3.map { String($0) }
            return Token(
                range: match.range, kind: match.output.2.lowercased(), argument: argument,
                backslashes: match.output.1.count)
        }
    }

    /// The distinct {input:…} labels, in the order they first appear.
    static func inputLabels(in text: String) -> [String] {
        var seen: [String] = []
        for token in tokens(in: text) where token.kind == "input" && !token.isEscaped {
            let label = inputLabel(token.argument)
            if !seen.contains(label) { seen.append(label) }
        }
        return seen
    }

    static func inputLabel(_ argument: String?) -> String {
        let trimmed = argument?.trimmingCharacters(in: .whitespaces) ?? ""
        return trimmed.isEmpty ? "Value" : trimmed
    }

    static func render(_ text: String, context: TemplateContext) -> RenderedText {
        var before = ""
        var after = ""
        var hasCursor = false
        func append(_ piece: String) {
            if hasCursor { after += piece } else { before += piece }
        }

        var index = text.startIndex
        for token in tokens(in: text) {
            append(String(text[index..<token.range.lowerBound]))
            index = token.range.upperBound
            append(String(repeating: "\\", count: token.backslashes / 2))
            let fillIn = String(text[token.range].dropFirst(token.backslashes))
            if token.isEscaped {
                append(fillIn)
                continue
            }
            switch token.kind {
            case "date":
                append(format(context.date, [token.argument, context.dateFormat, AppSettings.defaultDateFormat]))
            case "time":
                append(format(context.date, [token.argument, context.timeFormat, AppSettings.defaultTimeFormat]))
            case "clipboard":
                append(context.clipboard)
            case "cursor":
                hasCursor = true // only the first {cursor} counts; later ones are dropped
            case "input":
                append(context.inputs[inputLabel(token.argument)] ?? "")
            default:
                append(fillIn)
            }
        }
        append(String(text[index...]))
        return RenderedText(beforeCursor: before, afterCursor: after, hasCursor: hasCursor)
    }

    /// Formats `date` with the first pattern that isn't blank: the fill-in's own, then
    /// the one from Settings, then the built-in one (so a cleared setting isn't empty).
    private static func format(_ date: Date, _ patterns: [String?]) -> String {
        let formatter = DateFormatter()
        // Same language as the system, but without the 12/24-hour override in System
        // Settings, which would otherwise rewrite formats like "h:mm a".
        formatter.locale = Locale(identifier: Locale.current.identifier)
        let trimmed = patterns.lazy.compactMap { $0?.trimmingCharacters(in: .whitespaces) }
        formatter.dateFormat = trimmed.first { !$0.isEmpty } ?? ""
        return formatter.string(from: date)
    }
}

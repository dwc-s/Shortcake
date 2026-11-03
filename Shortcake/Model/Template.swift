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
/// so code snippets like `if (x) { }` are safe.
enum Template {
    struct Token {
        var range: Range<String.Index>
        var kind: String
        var argument: String?
    }

    static func tokens(in text: String) -> [Token] {
        let regex = /\{(date|time|clipboard|cursor|input)(?::([^{}]*))?\}/.ignoresCase()
        return text.matches(of: regex).map { match in
            let argument = match.output.2.map { String($0) }
            return Token(range: match.range, kind: match.output.1.lowercased(), argument: argument)
        }
    }

    /// The distinct {input:…} labels, in the order they first appear.
    static func inputLabels(in text: String) -> [String] {
        var seen: [String] = []
        for token in tokens(in: text) where token.kind == "input" {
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
            switch token.kind {
            case "date":
                append(format(context.date, token.argument, fallback: context.dateFormat))
            case "time":
                append(format(context.date, token.argument, fallback: context.timeFormat))
            case "clipboard":
                append(context.clipboard)
            case "cursor":
                hasCursor = true // only the first {cursor} counts; later ones are dropped
            case "input":
                append(context.inputs[inputLabel(token.argument)] ?? "")
            default:
                append(String(text[token.range]))
            }
            index = token.range.upperBound
        }
        append(String(text[index...]))
        return RenderedText(beforeCursor: before, afterCursor: after, hasCursor: hasCursor)
    }

    private static func format(_ date: Date, _ pattern: String?, fallback: String) -> String {
        let formatter = DateFormatter()
        // Same language as the system, but without the 12/24-hour override in System
        // Settings, which would otherwise rewrite formats like "h:mm a".
        formatter.locale = Locale(identifier: Locale.current.identifier)
        let trimmed = pattern?.trimmingCharacters(in: .whitespaces) ?? ""
        formatter.dateFormat = trimmed.isEmpty ? fallback : trimmed
        return formatter.string(from: date)
    }
}

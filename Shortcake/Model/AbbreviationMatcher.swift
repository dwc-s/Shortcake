// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import Foundation

/// One abbreviation of one macro. A macro with three abbreviations has three entries.
struct AbbreviationEntry {
    var abbreviation: String
    var macro: Macro
}

struct AbbreviationMatch {
    var macro: Macro
    /// The abbreviation exactly as the user typed it, e.g. "Btwn".
    var typed: String
    /// The saved abbreviation it matched, e.g. "btwn".
    var abbreviation: String
    /// Typed right after a backslash (\btwn), which means "don't expand this one":
    /// the backslash comes out and the abbreviation stays as typed.
    var isEscaped = false
}

/// Macros whose abbreviation starts with the word being typed, for the suggestion list.
struct SuggestionList: Equatable {
    struct Item: Equatable, Identifiable {
        var macro: Macro
        var abbreviation: String
        var id: UUID { macro.id }
    }

    /// The typed letters the suggestions start with, e.g. "ma".
    var typed: String
    var items: [Item]
}

/// How the typed abbreviation's capitalization carries over to the result.
enum CaseStyle: Equatable {
    case asSaved
    case capitalized
    case allCaps

    /// btwn → as saved, Btwn → Capitalized, BTWN → ALL CAPS.
    static func from(typed: String, saved: String) -> CaseStyle {
        if typed == saved { return .asSaved }
        let typedLetters = typed.filter(\.isLetter)
        let savedLetters = saved.filter(\.isLetter)
        guard let firstTyped = typedLetters.first, let firstSaved = savedLetters.first else { return .asSaved }
        if typedLetters.count > 1,
           typedLetters.allSatisfy(\.isUppercase),
           !savedLetters.allSatisfy(\.isUppercase) {
            return .allCaps
        }
        if firstTyped.isUppercase && firstSaved.isLowercase { return .capitalized }
        return .asSaved
    }

    func apply(to text: RenderedText) -> RenderedText {
        var result = text
        switch self {
        case .asSaved:
            break
        case .allCaps:
            result.beforeCursor = text.beforeCursor.uppercased()
            result.afterCursor = text.afterCursor.uppercased()
        case .capitalized:
            if !Self.capitalizeFirstLetter(&result.beforeCursor) {
                Self.capitalizeFirstLetter(&result.afterCursor)
            }
        }
        return result
    }

    @discardableResult
    private static func capitalizeFirstLetter(_ string: inout String) -> Bool {
        guard let i = string.firstIndex(where: \.isLetter) else { return false }
        string.replaceSubrange(i...i, with: string[i].uppercased())
        return true
    }
}

enum AbbreviationMatcher {
    /// Every active abbreviation of every macro, longest first (so "btwnx" beats "x").
    static func entries(for macros: [Macro]) -> [AbbreviationEntry] {
        macros
            .flatMap { macro in macro.activeAbbreviations.map { AbbreviationEntry(abbreviation: $0, macro: macro) } }
            .sorted { $0.abbreviation.count > $1.abbreviation.count }
    }

    /// Finds the abbreviation that `buffer` (recent typing) ends with.
    ///
    /// `entries` must be sorted longest first (see `entries(for:)`). Matching ignores
    /// case, unless the macro matches case, and an exact-case match wins a tie. An abbreviation that starts with a
    /// letter or digit only matches as a whole word; one that starts with a symbol
    /// (like ";sig") matches anywhere. A match right after a backslash is still
    /// returned, marked `isEscaped`.
    static func match(in buffer: String, entries: [AbbreviationEntry]) -> AbbreviationMatch? {
        var best: AbbreviationMatch?
        for entry in entries {
            let abbreviation = entry.abbreviation
            if let best, best.typed.count > abbreviation.count { break }
            guard !abbreviation.isEmpty, buffer.count >= abbreviation.count else { continue }

            let typed = String(buffer.suffix(abbreviation.count))
            guard entry.macro.fires(on: typed, for: abbreviation) else { continue }

            let previous = buffer.dropLast(abbreviation.count).last
            if startsWithWordCharacter(abbreviation), let previous, isWordCharacter(previous) {
                continue // part of a longer word
            }

            let match = AbbreviationMatch(
                macro: entry.macro, typed: typed, abbreviation: abbreviation, isEscaped: previous == escapeCharacter)
            if typed == abbreviation { return match }
            if best == nil { best = match }
        }
        return best
    }

    /// When `match` finds nothing but the buffer still ends with one of the abbreviations
    /// (ignoring case), what was typed and why it didn't fire, for the expansion log.
    static func nearMiss(in buffer: String, entries: [AbbreviationEntry]) -> (typed: String, reason: String)? {
        for entry in entries {
            let abbreviation = entry.abbreviation
            guard !abbreviation.isEmpty, buffer.count >= abbreviation.count else { continue }
            let typed = String(buffer.suffix(abbreviation.count))
            guard typed.compare(abbreviation, options: .caseInsensitive) == .orderedSame else { continue }
            if !entry.macro.fires(on: typed, for: abbreviation) {
                return (typed, "Match case is on for “\(abbreviation)”, and it was typed “\(typed)”.")
            }
            if startsWithWordCharacter(abbreviation), let previous = buffer.dropLast(abbreviation.count).last,
               isWordCharacter(previous) {
                return (typed, "It came right after a letter or number, so it counts as part of a longer word.")
            }
        }
        return nil
    }

    /// Macros whose abbreviation starts with the word being typed (at least
    /// `minimumLength` characters), best first. The same whole-word rule as `match`
    /// applies, and nothing is suggested right after a backslash. Returns nil when
    /// nothing matches.
    static func suggestions(
        for buffer: String, entries: [AbbreviationEntry], minimumLength: Int = 2, limit: Int = 8
    ) -> SuggestionList? {
        // The word being typed: everything since the last space or line break.
        let word = Array(buffer.split(omittingEmptySubsequences: false, whereSeparator: \.isWhitespace).last ?? "")
        // Try the whole word first, then shorter tails of it ("(ma" → "ma").
        for start in word.indices {
            let typed = String(word[start...])
            guard typed.count >= minimumLength else { break }
            if start > 0, word[start - 1] == escapeCharacter { continue }
            let startsWord = start == 0 || !isWordCharacter(word[start - 1])

            var seen = Set<UUID>()
            var items: [SuggestionList.Item] = []
            for entry in entries where entry.abbreviation.count >= typed.count {
                let startsWithTyped = entry.macro.matchCase
                    ? entry.abbreviation.hasPrefix(typed)
                    : entry.abbreviation.lowercased().hasPrefix(typed.lowercased())
                guard startsWithTyped else { continue }
                if startsWithWordCharacter(entry.abbreviation), !startsWord { continue }
                if seen.insert(entry.macro.id).inserted {
                    items.append(SuggestionList.Item(macro: entry.macro, abbreviation: entry.abbreviation))
                }
            }
            guard !items.isEmpty else { continue }
            items.sort { a, b in
                if a.abbreviation.count != b.abbreviation.count { return a.abbreviation.count < b.abbreviation.count }
                return a.abbreviation.localizedStandardCompare(b.abbreviation) == .orderedAscending
            }
            return SuggestionList(typed: typed, items: Array(items.prefix(limit)))
        }
        return nil
    }

    /// Typed before an abbreviation to keep it from expanding.
    static let escapeCharacter: Character = "\\"

    /// Characters that end a word and can fire an abbreviation.
    static func isWordEnd(_ character: Character) -> Bool {
        !isWordCharacter(character)
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    private static func startsWithWordCharacter(_ abbreviation: String) -> Bool {
        abbreviation.first.map(isWordCharacter) ?? false
    }
}

import Foundation

struct AbbreviationMatch {
    var macro: Macro
    /// The abbreviation exactly as the user typed it, e.g. "Btwn".
    var typed: String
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
    /// Finds the abbreviation that `buffer` (recent typing) ends with.
    ///
    /// `candidates` must be sorted longest abbreviation first, so "btwnx" beats "x".
    /// Matching ignores case, but an exact-case match wins a tie. An abbreviation that
    /// starts with a letter or digit only matches as a whole word; one that starts with a
    /// symbol (like ";sig") matches anywhere.
    static func match(in buffer: String, candidates: [Macro]) -> AbbreviationMatch? {
        var best: AbbreviationMatch?
        for macro in candidates {
            let abbreviation = macro.abbreviation
            if let best, best.typed.count > abbreviation.count { break }
            guard !abbreviation.isEmpty, buffer.count >= abbreviation.count else { continue }

            let typed = String(buffer.suffix(abbreviation.count))
            guard typed.compare(abbreviation, options: .caseInsensitive) == .orderedSame else { continue }

            if let first = abbreviation.first, first.isLetter || first.isNumber,
               let previous = buffer.dropLast(abbreviation.count).last,
               previous.isLetter || previous.isNumber {
                continue // part of a longer word
            }

            let match = AbbreviationMatch(macro: macro, typed: typed)
            if typed == abbreviation { return match }
            if best == nil { best = match }
        }
        return best
    }

    /// Characters that end a word and can fire an abbreviation.
    static func isWordEnd(_ character: Character) -> Bool {
        !(character.isLetter || character.isNumber)
    }
}

import Foundation

/// Removes em-dash punctuation from Stargate-authored output without prompting the model about it.
///
/// Raw dictation is deliberately never passed through this type. This deterministic safety net
/// runs at every authoring boundary (streaming partials, the final streaming result, and
/// non-streaming responses). Only characters adjacent to a dash are rewritten: numeric en dashes
/// (for example `1–2`), ordinary hyphenated words, and unrelated whitespace are left untouched.
internal enum StargateOutputPunctuation {
    /// U+2014 EM DASH, U+2015 HORIZONTAL BAR, U+2E3A TWO-EM DASH, U+2E3B THREE-EM DASH,
    /// U+FE58 SMALL EM DASH, U+FE31 PRESENTATION FORM FOR VERTICAL EM DASH.
    private static let emDashValues: Set<UInt32> = [0x2014, 0x2015, 0x2E3A, 0x2E3B, 0xFE58, 0xFE31]
    private static let dashCharacterClass = "[\\u2014\\u2015\\u2E3A\\u2E3B\\uFE58\\uFE31]"
    /// One or more dashes, including a spaced chain such as `— —`, treated as one separator.
    private static let dashChain = "(?:\(dashCharacterClass)(?:[ \\t]*\(dashCharacterClass))*)"

    private static let lineLeadingDash = try? NSRegularExpression(
        pattern: "(?m)^([ \\t]*)\(dashChain)[ \\t]*"
    )
    private static let inlineDash = try? NSRegularExpression(
        pattern: "[ \\t]*\(dashChain)[ \\t]*"
    )

    /// Punctuation after which another comma would be noisy or ungrammatical.
    private static let separatorsBefore: Set<unichar> = [
        0x2C, 0x3B, 0x3A, 0x2E, 0x21, 0x3F, 0x28, 0x5B, 0x7B, 0x2D
    ]
    /// Punctuation that already separates or closes the phrase, so no comma is inserted.
    private static let punctuationAfter: Set<unichar> = [
        0x2C, 0x3B, 0x3A, 0x2E, 0x21, 0x3F, 0x29, 0x5D, 0x7D
    ]
    private static let openingsAfter: Set<unichar> = [0x28, 0x5B, 0x7B]
    /// Curly closing quotes and guillemet: a dash directly before them ends the quoted phrase.
    private static let closingQuotes: Set<unichar> = [0x201D, 0x2019, 0x00BB]
    private static let straightQuotes: Set<unichar> = [0x22, 0x27]

    static func sanitizing(_ text: String, isFinal: Bool = false) -> String {
        guard let lineLeadingDash,
              let inlineDash,
              text.unicodeScalars.contains(where: { emDashValues.contains($0.value) }) else {
            return text
        }

        // A dash opening a line is a list marker: keep the list shape with an ordinary hyphen.
        let bulleted = replacingMatches(in: text, using: lineLeadingDash) { match, source in
            let indent = (source as NSString).substring(with: match.range(at: 1))
            return indent + "- "
        }
        let separated = replacingMatches(in: bulleted, using: inlineDash) { match, source in
            replacement(for: match, in: source as NSString, isFinal: isFinal)
        }

        guard isFinal else { return separated }
        // A streaming dash at the very end may have become a dangling comma; final copy never keeps it.
        return separated.replacingOccurrences(of: "[ \\t]*,[ \\t]*$", with: "", options: .regularExpression)
    }

    /// Chooses the least disruptive separator for one replaced dash span by inspecting only the
    /// characters immediately before and after it. No unrelated formatting is normalized.
    private static func replacement(
        for match: NSTextCheckingResult,
        in source: NSString,
        isFinal: Bool
    ) -> String {
        let start = match.range.location
        let end = NSMaxRange(match.range)
        let previous = start > 0 ? source.character(at: start - 1) : 0
        let next = end < source.length ? source.character(at: end) : 0

        if next == 0 { return isFinal ? "" : ", " }
        if next == 0x0A || next == 0x0D { return "," }
        if punctuationAfter.contains(next) { return "" }
        if isClosingQuote(at: end, in: source) { return "" }
        if openingsAfter.contains(next) { return " " }
        if separatorsBefore.contains(previous) { return " " }
        return ", "
    }

    /// `"Wait—" he said` should read `"Wait" he said`, not `"Wait, " he said`. Curly closers are
    /// unambiguous; a straight quote counts as closing only when nothing word-like follows it.
    private static func isClosingQuote(at index: Int, in source: NSString) -> Bool {
        guard index < source.length else { return false }
        let quote = source.character(at: index)
        if closingQuotes.contains(quote) { return true }
        guard straightQuotes.contains(quote) else { return false }
        let afterIndex = index + 1
        guard afterIndex < source.length else { return true }
        let after = source.character(at: afterIndex)
        return after == 0x20 || after == 0x09 || after == 0x0A || after == 0x0D
            || punctuationAfter.contains(after)
    }

    private static func replacingMatches(
        in text: String,
        using regex: NSRegularExpression,
        transform: (NSTextCheckingResult, String) -> String
    ) -> String {
        let source = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: source.length))
        guard !matches.isEmpty else { return text }

        var output = ""
        var cursor = 0
        for match in matches {
            if match.range.location > cursor {
                output += source.substring(
                    with: NSRange(location: cursor, length: match.range.location - cursor)
                )
            }
            output += transform(match, text)
            cursor = NSMaxRange(match.range)
        }
        if cursor < source.length {
            output += source.substring(from: cursor)
        }
        return output
    }
}

import Foundation

/// Deterministic, zero-latency Inverse Text Normalization (ITN) for spoken numbers.
///
/// Design guardrails (never mangles normal prose):
/// 1. Multi-digit spoken runs collapse into digits (stripping pause-commas inserted by Parakeet):
///    - "one, two, one, four" / "one two one four" -> "1214"
///    - "one oh eight zero" -> "1080"
///    - "three point one four" -> "3.14"
/// 2. Compound cardinals & numbers >= 10 convert automatically:
///    - "twenty-three" / "twenty three" -> "23", "four hundred and twelve" -> "412"
/// 3. Isolated single digits ("zero".."nine", especially "one") remain prose words
///    ("that's a good one", "give me two minutes") UNLESS preceded by an explicit technical/numeric anchor
///    ("port eight" -> "port 8", "version two" -> "version 2", "ring one" -> "ring 1", "step four" -> "step 4").
internal enum SpokenNumberNormalizer {
    private static let singleDigits: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4,
        "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9
    ]

    private static let teens: [String: Int] = [
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14,
        "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19
    ]

    private static let tens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
        "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90
    ]

    private static let magnitudes: [String: Int] = [
        "hundred": 100, "thousand": 1_000, "million": 1_000_000, "billion": 1_000_000_000
    ]

    private static let singleDigitAnchors: Set<String> = [
        "port", "version", "v", "step", "stage", "phase", "part", "chapter", "section",
        "line", "row", "column", "item", "number", "no", "ring", "rank", "node",
        "tier", "level", "layer", "pass", "round", "batch", "candidate", "option",
        "channel", "track", "slot", "spark", "m", "gb", "tb", "mb"
    ]

    private struct WordToken {
        let word: String
        let lower: String
        let range: Range<String.Index>
    }

    static func normalize(_ input: String) -> String {
        guard !input.isEmpty else { return input }
        let tokens = tokenizeWords(in: input)
        guard !tokens.isEmpty else { return input }

        var replacements: [(Range<String.Index>, String)] = []
        var i = 0

        while i < tokens.count {
            if let (endIdx, replacementRange, formatted) = matchNumberSpan(tokens: tokens, from: i, in: input) {
                replacements.append((replacementRange, formatted))
                i = endIdx
            } else {
                i += 1
            }
        }

        guard !replacements.isEmpty else { return input }
        var output = input
        for (range, replacement) in replacements.reversed() {
            output.replaceSubrange(range, with: replacement)
        }
        return output
    }

    private static func tokenizeWords(in text: String) -> [WordToken] {
        var result: [WordToken] = []
        var index = text.startIndex
        while index < text.endIndex {
            if text[index].isLetter || text[index].isNumber {
                let start = index
                index = text.index(after: index)
                while index < text.endIndex && (text[index].isLetter || text[index].isNumber || text[index] == "'") {
                    index = text.index(after: index)
                }
                let slice = String(text[start..<index])
                result.append(WordToken(word: slice, lower: slice.lowercased(), range: start..<index))
            } else {
                index = text.index(after: index)
            }
        }
        return result
    }

    /// Separator between two tokens that allows them to belong to the same spoken number span.
    private static func separatorKind(between a: WordToken, and b: WordToken, in text: String) -> SeparatorKind {
        let between = text[a.range.upperBound..<b.range.lowerBound]
        if between.allSatisfy(\.isWhitespace) {
            return .whitespace
        }
        let trimmed = between.trimmingCharacters(in: .whitespaces)
        if trimmed == "-" {
            return .hyphen
        }
        if trimmed == "," {
            return .comma
        }
        return .barrier
    }

    private enum SeparatorKind {
        case whitespace
        case hyphen
        case comma
        case barrier
    }

    private static func isDigitOrOh(_ lower: String) -> (digit: Int, isWord: Bool)? {
        if let d = singleDigits[lower] { return (d, true) }
        if lower == "oh" { return (0, true) }
        if lower.count == 1, let ch = lower.first, let d = ch.wholeNumberValue {
            return (d, false)
        }
        return nil
    }

    private static func isNumberVocabulary(_ lower: String) -> Bool {
        singleDigits[lower] != nil || teens[lower] != nil || tens[lower] != nil || magnitudes[lower] != nil
    }

    private static func matchNumberSpan(
        tokens: [WordToken],
        from start: Int,
        in text: String
    ) -> (nextIndex: Int, range: Range<String.Index>, formatted: String)? {
        let first = tokens[start]

        // 1. Check for decimal expressions starting here, or digit-by-digit runs ("one, two, one, four" / "one oh eight zero").
        // Notice: "oh" only starts a run if immediately followed by a digit (so "Oh, really?" never triggers!).
        if let firstMatch = isDigitOrOh(first.lower) {
            if first.lower == "oh" {
                guard start + 1 < tokens.count,
                      separatorKind(between: first, and: tokens[start + 1], in: text) != .barrier,
                      singleDigits[tokens[start + 1].lower] != nil else {
                    return nil
                }
            }

            // Try digit-by-digit run (2+ single digits / "oh", optionally separated by spaces, hyphens, or pause-commas,
            // and optionally containing "point" + fractional digits).
            var digits = [firstMatch.digit]
            var sawSpokenWord = firstMatch.isWord
            var cursor = start + 1
            while cursor < tokens.count {
                let sep = separatorKind(between: tokens[cursor - 1], and: tokens[cursor], in: text)
                guard sep != .barrier else { break }
                if let d = isDigitOrOh(tokens[cursor].lower) {
                    digits.append(d.digit)
                    if d.isWord { sawSpokenWord = true }
                    cursor += 1
                } else {
                    break
                }
            }

            // Check for "... point <digit(s)>" after either a single digit or a digit run,
            // excluding English time/pronoun idioms like "at one point" or "... one of them".
            let isAtOnePointIdiom = digits == [1]
                && start > 0
                && tokens[start - 1].lower == "at"
                && separatorKind(between: tokens[start - 1], and: first, in: text) == .whitespace

            if !isAtOnePointIdiom,
               cursor + 1 < tokens.count,
               tokens[cursor].lower == "point",
               separatorKind(between: tokens[cursor - 1], and: tokens[cursor], in: text) == .whitespace,
               separatorKind(between: tokens[cursor], and: tokens[cursor + 1], in: text) == .whitespace,
               let firstFrac = isDigitOrOh(tokens[cursor + 1].lower) {
                var fracDigits = [firstFrac.digit]
                var fracCursor = cursor + 2
                while fracCursor < tokens.count {
                    let sep = separatorKind(between: tokens[fracCursor - 1], and: tokens[fracCursor], in: text)
                    guard sep != .barrier, let fd = isDigitOrOh(tokens[fracCursor].lower) else { break }
                    fracDigits.append(fd.digit)
                    fracCursor += 1
                }
                let followedByOf = fracDigits.count == 1
                    && fracCursor < tokens.count
                    && tokens[fracCursor].lower == "of"
                    && separatorKind(between: tokens[fracCursor - 1], and: tokens[fracCursor], in: text) == .whitespace

                if !followedByOf {
                    let intStr = digits.map(String.init).joined()
                    let fracStr = fracDigits.map(String.init).joined()
                    let spanRange = tokens[start].range.lowerBound..<tokens[fracCursor - 1].range.upperBound
                    return (fracCursor, spanRange, "\(intStr).\(fracStr)")
                }
            }

            // If we collected 2+ consecutive single digits with at least one spoken word (and the next word isn't a magnitude like "hundred"),
            // collapse the digit run into concatenated digits ("one, two, one, four" or "one, 2, 1, four" -> "1214")!
            let followedByMagnitude: Bool = {
                guard cursor < tokens.count else { return false }
                let sep = separatorKind(between: tokens[cursor - 1], and: tokens[cursor], in: text)
                return sep != .barrier && magnitudes[tokens[cursor].lower] != nil
            }()

            if digits.count >= 2 && sawSpokenWord && !followedByMagnitude {
                let joined = digits.map(String.init).joined()
                let spanRange = tokens[start].range.lowerBound..<tokens[cursor - 1].range.upperBound
                return (cursor, spanRange, joined)
            }
        }

        // 2. Grammar-based cardinal number parser ("twenty-three", "four hundred and twelve", "ten", anchored single digits)
        guard isNumberVocabulary(first.lower) else { return nil }
        // Bare magnitude without a multiplier ("hundreds of people", "thousand thanks") stays prose
        if magnitudes[first.lower] != nil { return nil }

        var total = 0
        var current = 0
        var cursor = start
        var consumedTokens = 0
        var lastConsumedIndex = start
        var expectAfterAnd = false

        while cursor < tokens.count {
            let tok = tokens[cursor]
            if cursor > start {
                let prevTok = tokens[cursor - 1]
                let sep = separatorKind(between: prevTok, and: tok, in: text)
                // Cardinals join across whitespace or hyphens ("twenty-three"), NOT across commas ("twenty, thirty").
                if sep != .whitespace && sep != .hyphen {
                    break
                }
            }

            let w = tok.lower
            if w == "and" {
                // Only consume "and" if followed immediately by a valid number continuation after "hundred"/"thousand"
                if (current >= 100 || total >= 1000),
                   cursor + 1 < tokens.count,
                   separatorKind(between: tok, and: tokens[cursor + 1], in: text) == .whitespace,
                   (singleDigits[tokens[cursor + 1].lower] != nil ||
                    teens[tokens[cursor + 1].lower] != nil ||
                    tens[tokens[cursor + 1].lower] != nil) {
                    expectAfterAnd = true
                    cursor += 1
                    continue
                }
                break
            }

            if let d = singleDigits[w] {
                // Two single digits side-by-side would have been handled by step 1 unless followed by magnitude;
                // inside a cardinal, a single digit can follow tens ("twenty three") or "and" ("one hundred and four") or start.
                if current % 10 != 0 && !expectAfterAnd && consumedTokens > 0 {
                    break
                }
                current += d
                consumedTokens += 1
                lastConsumedIndex = cursor
                expectAfterAnd = false
                cursor += 1
            } else if let t = teens[w] {
                if current % 100 != 0 && !expectAfterAnd && consumedTokens > 0 {
                    break
                }
                current += t
                consumedTokens += 1
                lastConsumedIndex = cursor
                expectAfterAnd = false
                cursor += 1
            } else if let ty = tens[w] {
                if current % 100 != 0 && !expectAfterAnd && consumedTokens > 0 {
                    break
                }
                current += ty
                consumedTokens += 1
                lastConsumedIndex = cursor
                expectAfterAnd = false
                cursor += 1
            } else if let mag = magnitudes[w] {
                if mag == 100 {
                    if current == 0 { current = 1 }
                    current *= 100
                } else {
                    if current == 0 { current = 1 }
                    total += current * mag
                    current = 0
                }
                consumedTokens += 1
                lastConsumedIndex = cursor
                expectAfterAnd = false
                cursor += 1
            } else {
                break
            }
        }

        guard consumedTokens > 0 else { return nil }
        let value = total + current

        // Check for "... point <digit(s)>" right after a >= 10 cardinal ("twenty three point five" -> "23.5");
        // single-digit decimals ("3.14") are already handled above with idiom guards.
        let nextAfterCardinal = lastConsumedIndex + 1
        if value >= 10,
           nextAfterCardinal + 1 < tokens.count,
           tokens[nextAfterCardinal].lower == "point",
           separatorKind(between: tokens[lastConsumedIndex], and: tokens[nextAfterCardinal], in: text) == .whitespace,
           separatorKind(between: tokens[nextAfterCardinal], and: tokens[nextAfterCardinal + 1], in: text) == .whitespace,
           let firstFrac = isDigitOrOh(tokens[nextAfterCardinal + 1].lower) {
            var fracDigits = [firstFrac.digit]
            var fracCursor = nextAfterCardinal + 2
            while fracCursor < tokens.count {
                let sep = separatorKind(between: tokens[fracCursor - 1], and: tokens[fracCursor], in: text)
                guard sep != .barrier, let fd = isDigitOrOh(tokens[fracCursor].lower) else { break }
                fracDigits.append(fd.digit)
                fracCursor += 1
            }
            let fracStr = fracDigits.map(String.init).joined()
            let spanRange = tokens[start].range.lowerBound..<tokens[fracCursor - 1].range.upperBound
            return (fracCursor, spanRange, "\(value).\(fracStr)")
        }

        // Guardrail 3: An isolated single-word digit 0..9 stays a word in prose ("that's a good one")
        // unless preceded immediately by a technical/numeric anchor ("port eight", "ring two", "step one").
        if consumedTokens == 1 && value < 10 {
            guard start > 0 else { return nil }
            let prev = tokens[start - 1]
            let sep = separatorKind(between: prev, and: first, in: text)
            guard (sep == .whitespace || sep == .hyphen),
                  singleDigitAnchors.contains(prev.lower) else {
                return nil
            }
        }

        let spanRange = tokens[start].range.lowerBound..<tokens[lastConsumedIndex].range.upperBound
        return (lastConsumedIndex + 1, spanRange, String(value))
    }
}

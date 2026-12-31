import Foundation

/// Private instructions the speaker addressed to Dictator itself by saying "Dear Dictator".
///
/// - **Edit mode** — "Dear Dictator" at the *end*: everything before it is the outbound message;
///   the note tells Dictator how to improve it.
/// - **Draft mode** — "Dear Dictator" at the *start*: the whole dictation is a brief, and Dictator
///   writes the outbound message from scratch.
///
/// The note or brief is split off deterministically before anything touches the clipboard, so it
/// can never be pasted or stored as part of the message.
internal struct DictatorDirective: Equatable, Sendable {
    enum Mode: Equatable, Sendable {
        case edit
        case draft
    }

    let mode: Mode
    /// The note (edit mode) or the full brief (draft mode), without the salutation.
    let instructions: String
}

internal struct DictatorAddressSplit: Equatable, Sendable {
    /// The outbound message (edit mode / no directive) or the brief (draft mode).
    let message: String
    let directive: DictatorDirective?
}

internal enum DictatorAddressParser {
    /// "Dear Dictator" plus tolerated speech-to-text variants ("Dear dictator,", "Dear, Dictator:",
    /// "Deer Dictator."), followed by any separating punctuation.
    private static let salutation = try? NSRegularExpression(
        pattern: "\\b(?:dear|deer)[\\s,]+dictator\\b[\\s,.:;!\\-\u{2013}\u{2014}]*",
        options: [.caseInsensitive]
    )

    /// Characters that can end the preceding sentence or clause before an end-of-dictation note.
    private static let boundaryScalars: Set<Unicode.Scalar> = [".", "!", "?", ",", ";", ":", "\n", "\u{2014}", "\u{2013}", "-"]

    static func split(_ text: String) -> DictatorAddressSplit {
        let plain = DictatorAddressSplit(message: text, directive: nil)
        guard let salutation else { return plain }
        let ns = text as NSString
        let matches = salutation.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return plain }

        // Draft mode: the dictation opens with "Dear Dictator".
        if let first = matches.first, isLeadingPosition(first.range.location, in: ns) {
            let brief = clean(ns.substring(from: NSMaxRange(first.range)))
            guard !brief.isEmpty else { return plain }
            return DictatorAddressSplit(message: brief, directive: DictatorDirective(mode: .draft, instructions: brief))
        }

        // Edit mode: the last "Dear Dictator" that starts a new sentence or clause.
        for match in matches.reversed() where startsClause(at: match.range.location, in: ns) {
            let note = clean(ns.substring(from: NSMaxRange(match.range)))
            let message = trimMessageTail(ns.substring(to: match.range.location))
            guard !note.isEmpty else { return plain }
            guard !message.isEmpty else {
                return DictatorAddressSplit(message: note, directive: DictatorDirective(mode: .draft, instructions: note))
            }
            return DictatorAddressSplit(message: message, directive: DictatorDirective(mode: .edit, instructions: note))
        }
        return plain
    }

    private static func isLeadingPosition(_ location: Int, in text: NSString) -> Bool {
        text.substring(to: location).trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).isEmpty
    }

    private static func startsClause(at location: Int, in text: NSString) -> Bool {
        let before = text.substring(to: location)
        guard let last = before.unicodeScalars.reversed().first(where: { !CharacterSet.whitespaces.contains($0) }) else {
            return true
        }
        return boundaryScalars.contains(last)
    }

    private static func clean(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Drops the clause punctuation that only separated the message from the note, keeping a
    /// real sentence ending such as "." or "?".
    private static func trimMessageTail(_ value: String) -> String {
        var trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = trimmed.last, ",;:-\u{2013}\u{2014}".contains(last) {
            trimmed.removeLast()
            trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }
}

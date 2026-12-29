import AppKit
import CoreGraphics
import Foundation

internal enum StargateActiveChoice: Equatable, Sendable {
    case raw
    case upgraded
}

/// Visual "Spiciness / Edit Gravity Thermometer" telling the user at a glance how carefully
/// they need to inspect `✦ PROCESSED` before hitting `⌘V`.
internal enum StargateEditSpiciness: String, Codable, Equatable, Sendable, CaseIterable {
    case noEdits
    case modest
    case spicy

    var filledBars: Int {
        switch self {
        case .noEdits: return 0
        case .modest: return 2
        case .spicy: return 3
        }
    }

    var badgeLabel: String {
        switch self {
        case .noEdits: return "NO EDITS"
        case .modest: return "MODEST"
        case .spicy: return "SPICY"
        }
    }

    var cockpitChipLabel: String {
        switch self {
        case .noEdits: return "NO EDITS"
        case .modest: return "MODEST"
        case .spicy: return "SPICY 🔥"
        }
    }

    var mercuryFillFraction: CGFloat {
        switch self {
        case .noEdits: return 0.20
        case .modest: return 0.58
        case .spicy: return 1.00
        }
    }

    var thermometerTopTag: String {
        switch self {
        case .noEdits: return "CLEAN"
        case .modest: return "MODEST"
        case .spicy: return "SPICY"
        }
    }

    var thermometerBottomSublabel: String {
        switch self {
        case .noEdits: return "NO EDITS"
        case .modest: return "MEDIUM"
        case .spicy: return "BIG EDIT"
        }
    }

    var headerTitleWhenArmed: String {
        switch self {
        case .noEdits: return "No Edits"
        case .modest: return "Modest Edits"
        case .spicy: return "Spicy Edits — Quick Read"
        }
    }

    /// Combines the LLM's explicit Gear note with objective word/structure delta so a big rewrite
    /// can never masquerade under a mild badge (and identical text always reads `NO EDITS`).
    static func classify(
        rawText: String,
        upgradedText: String,
        note: String,
        isNoChange: Bool
    ) -> StargateEditSpiciness {
        if isNoChange { return .noEdits }
        let normRaw = normalizeWhitespace(rawText)
        let normUp = normalizeWhitespace(upgradedText)
        if normUp.isEmpty || normRaw == normUp {
            return .noEdits
        }

        let lowerNote = note.lowercased()
        if lowerNote == "no_change" || lowerNote == "no change" || lowerNote.hasPrefix("no edits needed") || lowerNote.hasPrefix("already crisp") {
            if normRaw.caseInsensitiveCompare(normUp) == .orderedSame {
                return .noEdits
            }
        }
        if lowerNote.contains("gear 3") {
            return .spicy
        }

        // Objective structural & word-delta check
        let rawBullets = bulletLineCount(in: rawText)
        let upBullets = bulletLineCount(in: upgradedText)
        if rawBullets == 0 && upBullets >= 2 {
            return .spicy
        }

        let rawWords = wordTokens(normRaw)
        let upWords = wordTokens(normUp)
        guard !rawWords.isEmpty, !upWords.isEmpty else {
            return .modest
        }

        let addedNewWords = max(0, upWords.count - rawWords.count)

        // Catch large absolute additions or newly injected clarification questions
        if addedNewWords >= 22 {
            return .spicy
        }
        if !rawText.contains("?") && upgradedText.contains("?") && addedNewWords >= 6 {
            return .spicy
        }

        // Never scream SPICY on a tiny glanceable <= 8-word phrase without bullets
        if upWords.count <= 8 && upBullets < 2 {
            return .modest
        }

        if rawWords.count >= 6,
           addedNewWords >= 14,
           Double(addedNewWords) / Double(rawWords.count) >= 0.36 {
            return .spicy
        }

        var rawBag: [String: Int] = [:]
        for w in rawWords { rawBag[w, default: 0] += 1 }
        var shared = 0
        for w in upWords {
            if let c = rawBag[w], c > 0 {
                shared += 1
                rawBag[w] = c - 1
            }
        }

        // Pure filler / stumble trimming where nearly every remaining word came from Raw is Modest, not Spicy
        if upWords.count <= rawWords.count,
           upBullets == 0,
           Double(shared) / Double(max(1, upWords.count)) >= 0.72 {
            return .modest
        }

        let overlap = Double(shared) / Double(max(rawWords.count, upWords.count))
        if overlap < 0.58 {
            return .spicy
        }

        return .modest
    }

    private static func normalizeWhitespace(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func bulletLineCount(in s: String) -> Int {
        s.components(separatedBy: .newlines).reduce(0) { count, line in
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("- ") || t.hasPrefix("• ") || t.hasPrefix("* ")
                || t.range(of: #"^\d+[\.\)]\s+"#, options: .regularExpression) != nil {
                return count + 1
            }
            return count
        }
    }

    private static func wordTokens(_ s: String) -> [String] {
        s.lowercased()
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "’", with: "")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }
}

internal enum StargateHUDPhase: Equatable, Sendable {
    case idleCanSummon(mode: StargateInvocationMode)
    case running(
        explicit: Bool,
        phase: StargateStreamPhase,
        model: String,
        note: String,
        partialText: String,
        reasoningTrace: String,
        tokensPerSecond: Double,
        visionSnapshotKB: Int?
    )
    case ready(
        model: String,
        nodeHeader: String?,
        latencySeconds: TimeInterval,
        tokensPerSecond: Double,
        promptTokens: Int,
        cachedPromptTokens: Int,
        visionSnapshotKB: Int?,
        note: String,
        upgradedText: String,
        reasoningTrace: String,
        activeChoice: StargateActiveChoice,
        flightLogID: UUID?
    )
    case noChange(model: String, latencySeconds: TimeInterval, flightLogID: UUID?)
    case failed(message: String)

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    var isUpgradedSelected: Bool {
        switch self {
        case .ready(_, _, _, _, _, _, _, _, _, _, .upgraded, _):
            return true
        case .noChange:
            return true
        default:
            return false
        }
    }

    func editSpiciness(rawReferenceText: String?) -> StargateEditSpiciness? {
        switch self {
        case .noChange:
            return .noEdits
        case .ready(_, _, _, _, _, _, _, let note, let upgradedText, _, _, _):
            return StargateEditSpiciness.classify(
                rawText: rawReferenceText ?? "",
                upgradedText: upgradedText,
                note: note,
                isNoChange: false
            )
        default:
            return nil
        }
    }

    var liveTokensPerSecond: Double {
        switch self {
        case .running(_, _, _, _, _, _, let tps, _):
            return tps
        case .ready(_, _, _, let tps, _, _, _, _, _, _, _, _):
            return tps
        default:
            return 0
        }
    }
}

internal enum StargateHUDLayoutHelper {
    static let coAuthorTargetWidth: CGFloat = 1080
    static let sideColumnWidth: CGFloat = 196
    static let centerThermometerWidth: CGFloat = 68

    /// Measures wrapped text height inside one 50/50 side-by-side card (`13.5 pt` font, `3.5 pt` line spacing,
    /// plus modest breathing slack for Markdown bullets and paragraph breaks).
    static func sideBySideCardTextHeight(_ text: String, singleCardTextWidth: CGFloat) -> CGFloat {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3.8
        let rect = (trimmed as NSString).boundingRect(
            with: CGSize(width: max(120, singleCardTextWidth), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [
                .font: NSFont.systemFont(ofSize: 13.8, weight: .medium),
                .paragraphStyle: paragraph
            ]
        )
        return ceil(rect.height) + 28
    }

    /// Computes identical `TranscriptPresentation.Layout` dimensions for both `FloatingRecorderView`
    /// and `ContentView.updateRecordingWindowSize()`.
    /// - Compact mode (`640 pt` wide, min `284 pt` tall) during listening/plain dictation.
    /// - Roomy Side-by-Side Co-Author mode (`1040 pt` wide, auto-growing up to `860 pt` tall based on the
    ///   actual single-pane wrapped height of the longer card so long rewrites are fully visible!).
    static func computeLayout(
        transcript: String,
        rawReferenceText: String? = nil,
        finalTextIsNil: Bool,
        isEditing: Bool,
        stargatePhase: StargateHUDPhase?,
        isReasoningExpanded: Bool,
        available: CGSize
    ) -> TranscriptPresentation.Layout {
        if isEditing || finalTextIsNil {
            let base = TranscriptPresentation.layout(
                text: transcript,
                live: finalTextIsNil,
                available: available,
                editing: isEditing,
                extraVerticalChrome: 24
            )
            let clampedHeight = max(284, base.size.height)
            return TranscriptPresentation.Layout(
                size: CGSize(width: base.size.width, height: clampedHeight),
                text: base.text,
                isTruncated: base.isTruncated
            )
        }

        guard let stargatePhase else {
            let base = TranscriptPresentation.layout(
                text: transcript,
                live: false,
                available: available,
                editing: false,
                extraVerticalChrome: 24
            )
            return TranscriptPresentation.Layout(
                size: CGSize(width: base.size.width, height: max(284, base.size.height)),
                text: base.text,
                isTruncated: base.isTruncated
            )
        }

        let rawCandidate = (rawReferenceText?.isEmpty == false) ? rawReferenceText! : transcript

        switch stargatePhase {
        case .idleCanSummon, .failed:
            let base = TranscriptPresentation.layout(
                text: transcript,
                live: false,
                available: available,
                editing: false,
                extraVerticalChrome: 42
            )
            return TranscriptPresentation.Layout(
                size: CGSize(width: base.size.width, height: max(292, base.size.height)),
                text: base.text,
                isTruncated: base.isTruncated
            )

        case .noChange:
            let maxWidth = max(560, min(coAuthorTargetWidth, available.width - 48))
            let maxHeight = max(360, min(860, available.height - 64))
            let rightColumnWidth = max(320, maxWidth - sideColumnWidth - 58)
            let singleCardTextWidth = max(140, (rightColumnWidth - centerThermometerWidth - 20) / 2 - 36)

            let rawH = sideBySideCardTextHeight(rawCandidate, singleCardTextWidth: singleCardTextWidth)
            let longestCardBody = max(rawH, 140)
            let desiredHeight = longestCardBody + 182
            let panelHeight = min(maxHeight, max(348, desiredHeight))
            return TranscriptPresentation.Layout(
                size: CGSize(width: maxWidth, height: panelHeight),
                text: rawCandidate,
                isTruncated: false
            )

        case .running(_, _, _, _, let partialText, _, _, _):
            let maxWidth = max(560, min(coAuthorTargetWidth, available.width - 48))
            let maxHeight = max(360, min(860, available.height - 64))
            let rightColumnWidth = max(320, maxWidth - sideColumnWidth - 58)
            let singleCardTextWidth = max(140, (rightColumnWidth - centerThermometerWidth - 20) / 2 - 36)

            // Never let thinking/streaming tokens inflate the window beyond the Raw text size;
            // the window stays locked to Raw's height while streaming and resizes once to the final
            // refined text when `.ready` completes!
            let rawH = sideBySideCardTextHeight(rawCandidate, singleCardTextWidth: singleCardTextWidth)
            let longestCardBody = max(rawH, 140)
            let desiredHeight = longestCardBody + 182
            let panelHeight = min(maxHeight, max(348, desiredHeight))
            return TranscriptPresentation.Layout(
                size: CGSize(width: maxWidth, height: panelHeight),
                text: partialText.isEmpty ? rawCandidate : partialText,
                isTruncated: false
            )

        case .ready(_, _, _, _, _, _, _, _, let upgradedText, let reasoningTrace, let activeChoice, _):
            let maxWidth = max(560, min(coAuthorTargetWidth, available.width - 48))
            let maxHeight = max(360, min(860, available.height - 64))
            let rightColumnWidth = max(320, maxWidth - sideColumnWidth - 58)
            let singleCardTextWidth = max(140, (rightColumnWidth - centerThermometerWidth - 20) / 2 - 36)

            let rawH = sideBySideCardTextHeight(rawCandidate, singleCardTextWidth: singleCardTextWidth)
            let upgradedH = sideBySideCardTextHeight(upgradedText, singleCardTextWidth: singleCardTextWidth)
            let longestCardBody = max(rawH, upgradedH, 140)
            let expandedCoTHeight: CGFloat = (isReasoningExpanded && !reasoningTrace.isEmpty) ? 138 : 0
            // Fixed chrome: top header (~46) + telemetry bar (~28) + card header (~34) + paddings/hairline (~74) = 182
            let desiredHeight = longestCardBody + 182 + expandedCoTHeight
            let panelHeight = min(maxHeight, max(348, desiredHeight))
            return TranscriptPresentation.Layout(
                size: CGSize(width: maxWidth, height: panelHeight),
                text: activeChoice == .upgraded ? upgradedText : rawCandidate,
                isTruncated: false
            )
        }
    }
}

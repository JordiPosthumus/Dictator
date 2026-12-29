import AppKit
import CoreGraphics
import Foundation

internal enum StargateActiveChoice: Equatable, Sendable {
    case raw
    case upgraded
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
        if case .ready(_, _, _, _, _, _, _, _, _, _, .upgraded, _) = self { return true }
        return false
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
    static let coAuthorTargetWidth: CGFloat = 1040
    static let sideColumnWidth: CGFloat = 196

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
        case .idleCanSummon, .noChange, .failed:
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

        case .running(_, _, _, _, let partialText, _, _, _):
            let maxWidth = max(560, min(coAuthorTargetWidth, available.width - 48))
            let maxHeight = max(360, min(860, available.height - 64))
            let rightColumnWidth = max(320, maxWidth - sideColumnWidth - 58)
            let singleCardTextWidth = max(140, (rightColumnWidth - 12) / 2 - 36)

            // Never let thinking/streaming tokens inflate the window beyond the Raw text size;
            // the window stays locked to Raw's height while streaming and resizes once to the final
            // refined text when `.ready` completes!
            let rawH = sideBySideCardTextHeight(rawCandidate, singleCardTextWidth: singleCardTextWidth)
            let longestCardBody = max(rawH, 140)
            let desiredHeight = longestCardBody + 182
            let panelHeight = min(maxHeight, max(340, desiredHeight))
            return TranscriptPresentation.Layout(
                size: CGSize(width: maxWidth, height: panelHeight),
                text: partialText.isEmpty ? rawCandidate : partialText,
                isTruncated: false
            )

        case .ready(_, _, _, _, _, _, _, _, let upgradedText, let reasoningTrace, _, _):
            let maxWidth = max(560, min(coAuthorTargetWidth, available.width - 48))
            let maxHeight = max(360, min(860, available.height - 64))
            let rightColumnWidth = max(320, maxWidth - sideColumnWidth - 58)
            let singleCardTextWidth = max(140, (rightColumnWidth - 12) / 2 - 36)

            let rawH = sideBySideCardTextHeight(rawCandidate, singleCardTextWidth: singleCardTextWidth)
            let upgradedH = sideBySideCardTextHeight(upgradedText, singleCardTextWidth: singleCardTextWidth)
            let longestCardBody = max(rawH, upgradedH, 140)
            let expandedCoTHeight: CGFloat = (isReasoningExpanded && !reasoningTrace.isEmpty) ? 138 : 0
            // Fixed chrome: top header (~46) + telemetry bar (~28) + card header (~34) + paddings/hairline (~74) = 182
            let desiredHeight = longestCardBody + 182 + expandedCoTHeight
            let panelHeight = min(maxHeight, max(348, desiredHeight))
            return TranscriptPresentation.Layout(
                size: CGSize(width: maxWidth, height: panelHeight),
                text: upgradedText,
                isTruncated: false
            )
        }
    }
}

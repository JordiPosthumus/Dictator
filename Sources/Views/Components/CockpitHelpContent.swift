import Foundation

/// The four cockpit switches, in their left-to-right visual order.
internal enum CockpitControl: String, CaseIterable, Hashable, Sendable {
    case vision
    case memory
    case auto
    case suggest

    var title: String {
        switch self {
        case .vision: return "VISION"
        case .memory: return "MEMORY"
        case .auto: return "AUTO"
        case .suggest: return "SUGGEST"
        }
    }

    var iconSystemName: String {
        switch self {
        case .vision: return "camera.aperture"
        case .memory: return "brain.head.profile"
        case .auto: return "bolt.fill"
        case .suggest: return "lightbulb.fill"
        }
    }
}

internal enum CockpitHelpTone: Equatable, Sendable {
    case active
    case inactive
    case warning
}

internal struct CockpitHelpContent: Equatable, Sendable {
    let control: CockpitControl
    let title: String
    let iconSystemName: String
    let status: String
    let tone: CockpitHelpTone
    let summary: String
    let details: [String]
    let footer: String

    /// VoiceOver gets the same explanation as the hover card, plus the click action.
    var accessibilityHint: String {
        ([summary] + details + [footer]).joined(separator: " ")
    }
}

/// Builds truthful, live-state hover copy for each cockpit switch.
internal enum CockpitHelpBuilder {
    struct State: Equatable, Sendable {
        var visionEnabled: Bool
        var visionPermissionGranted: Bool
        var visionMutedForTarget: Bool
        var memoryEnabled: Bool
        var memoryWindowMinutes: Int
        var memoryHistoryTurns: Int
        var memoryIncludesCrossApp: Bool
        var memoryIncludesFieldDraft: Bool
        var autoModeEnabled: Bool
        var autoMinimumWords: Int
        var suggestEnabled: Bool
    }

    static func content(for control: CockpitControl, state: State) -> CockpitHelpContent {
        switch control {
        case .vision:
            return visionContent(state: state)
        case .memory:
            return memoryContent(state: state)
        case .auto:
            return autoContent(state: state)
        case .suggest:
            return suggestContent(state: state)
        }
    }

    // MARK: - VISION

    private static func visionContent(state: State) -> CockpitHelpContent {
        let needsPermission = state.visionEnabled && !state.visionPermissionGranted
        let muted = state.visionEnabled && state.visionPermissionGranted && state.visionMutedForTarget

        if needsPermission {
            return CockpitHelpContent(
                control: .vision,
                title: CockpitControl.vision.title,
                iconSystemName: "exclamationmark.triangle.fill",
                status: "NEEDS PERMISSION",
                tone: .warning,
                summary: "VISION stays off until macOS Screen Recording is allowed.",
                details: [
                    "Click to request Screen Recording. Once allowed, each Stargate run gets one snapshot of the active window, held in RAM only and never written to disk.",
                    "Auto-mutes on password managers, secure fields, .env/key files, private chats, and private/incognito or unverified browser windows.",
                    "Without permission, no screenshot is captured; your words, MEMORY, and SUGGEST still work."
                ],
                footer: "Click to request Screen Recording"
            )
        }

        if muted {
            return CockpitHelpContent(
                control: .vision,
                title: CockpitControl.vision.title,
                iconSystemName: "eye.slash.fill",
                status: "AUTO-MUTED",
                tone: .warning,
                summary: "VISION is ON, but paused for this sensitive window.",
                details: [
                    "No screenshot is captured for password managers, secure fields, .env/key files, private chats, or private/incognito and unverified browser windows.",
                    "The switch stays on for normal windows. Click it to turn VISION off for every window.",
                    "While muted, Stargate works from your words, target context, MEMORY, and SUGGEST without a screenshot."
                ],
                footer: "Click to turn VISION off for every window"
            )
        }

        if state.visionEnabled {
            return CockpitHelpContent(
                control: .vision,
                title: CockpitControl.vision.title,
                iconSystemName: CockpitControl.vision.iconSystemName,
                status: "ON",
                tone: .active,
                summary: "Lets Stargate see the active window while it refines your words.",
                details: [
                    "Attaches one snapshot per Stargate run, held in RAM only. Screenshots are never written to disk; non-vision models fall back to text.",
                    "Auto-mutes on password managers, secure fields, .env/key files, private chats, and private/incognito or unverified browser windows.",
                    "Turn off to send no screenshots; text, target context, MEMORY, and SUGGEST still work."
                ],
                footer: "Click to turn off · Saved for your next dictation"
            )
        }

        return CockpitHelpContent(
            control: .vision,
            title: CockpitControl.vision.title,
            iconSystemName: CockpitControl.vision.iconSystemName,
            status: "OFF",
            tone: .inactive,
            summary: "Stargate works from your words, target app, and MEMORY without seeing the screen.",
            details: [
                "No screenshot is captured or sent. Turn on to attach one RAM-only snapshot of the active window per Stargate run.",
                "Turning on may ask for Screen Recording permission. Password managers, secure fields, .env/key files, private chats, and unverified browser windows stay auto-muted."
            ],
            footer: "Click to turn on · May ask for Screen Recording"
        )
    }

    // MARK: - MEMORY

    private static func memoryContent(state: State) -> CockpitHelpContent {
        let turns = max(1, state.memoryHistoryTurns)
        let window = durationLabel(minutes: max(1, state.memoryWindowMinutes))
        let turnLabel = turns == 1 ? "1 turn" : "\(turns) turns"
        let scope = state.memoryIncludesCrossApp
            ? "Cross-app memory is ON, so relevant history from other apps can join the thread."
            : "Scoped to this workspace and window; other apps and chats stay fenced off."

        if state.memoryEnabled {
            let summary = state.memoryIncludesCrossApp
                ? "Carries relevant recent dictations into Stargate so follow-ups keep their thread."
                : "Carries this workspace's recent dictations into Stargate so follow-ups keep their thread."
            return CockpitHelpContent(
                control: .memory,
                title: CockpitControl.memory.title,
                iconSystemName: CockpitControl.memory.iconSystemName,
                status: "ON",
                tone: .active,
                summary: summary,
                details: [
                    "Uses up to \(turnLabel) from the last \(window) or so (15-minute buckets), set in Dashboard → Tuning. \(scope)",
                    state.memoryIncludesFieldDraft
                        ? "Also adds text before your cursor when available, except in secure or sensitive fields."
                        : "Cursor-text capture is off in settings, so only earlier dictations are included.",
                    "Turn off to send no history or cursor text; your current words, target app, and window title still work."
                ],
                footer: "Click to turn off · Saved for your next dictation"
            )
        }

        let crossAppNote = state.memoryIncludesCrossApp
            ? "Cross-app memory is enabled in Tuning; turning MEMORY on can pull in other apps."
            : "When on, MEMORY is air-gapped to this workspace and window; other apps and chats stay fenced off."
        return CockpitHelpContent(
            control: .memory,
            title: CockpitControl.memory.title,
            iconSystemName: CockpitControl.memory.iconSystemName,
            status: "OFF",
            tone: .inactive,
            summary: "Stargate gets no earlier dictations and no cursor text from this workspace.",
            details: [
                "Your current words, target app, and window title still give context for this run.",
                "Turn on to include recent workspace history (currently up to \(turnLabel) / \(window) or so, with 15-minute buckets) and cursor text when available. \(crossAppNote)"
            ],
            footer: "Click to turn on · Saved for your next dictation"
        )
    }

    // MARK: - AUTO

    private static func autoContent(state: State) -> CockpitHelpContent {
        let minWords = max(2, state.autoMinimumWords)
        if state.autoModeEnabled {
            return CockpitHelpContent(
                control: .auto,
                title: CockpitControl.auto.title,
                iconSystemName: CockpitControl.auto.iconSystemName,
                status: "ON",
                tone: .active,
                summary: "Automatically refines longer dictations and streams a second option beside Raw.",
                details: [
                    "Starts at \(minWords)+ words (set in Tuning). Shorter phrases stay raw until you double-tap ⌘⌘.",
                    "For normal dictation, Raw hits your clipboard the instant you release. When refinement is ready it becomes the armed option, and ⌘⌘ swaps Raw and Processed.",
                    "Dear Dictator notes and briefs always run. A brief leaves your clipboard untouched until its draft is ready."
                ],
                footer: "Click to turn off · Saved for your next dictation"
            )
        }

        return CockpitHelpContent(
            control: .auto,
            title: CockpitControl.auto.title,
            iconSystemName: CockpitControl.auto.iconSystemName,
            status: "OFF",
            tone: .inactive,
            summary: "Manual Summon is on: Dictator will not refine automatically.",
            details: [
                "You get fast local speech by default. Double-tap ⌘⌘, or use a Dear Dictator note or brief, when you want Stargate to refine.",
                "For normal dictation, Raw is copied the instant you release; ⌘V pastes whichever option is armed. A draft brief waits until the draft is ready.",
                "Switch on to resume automatic refinement from \(minWords)+ words."
            ],
            footer: "Click to turn on · Saved for your next dictation"
        )
    }

    // MARK: - SUGGEST

    private static func suggestContent(state: State) -> CockpitHelpContent {
        if state.suggestEnabled {
            return CockpitHelpContent(
                control: .suggest,
                title: CockpitControl.suggest.title,
                iconSystemName: CockpitControl.suggest.iconSystemName,
                status: "ON",
                tone: .active,
                summary: "Lets Stargate add one genuinely useful idea or detail when it clearly improves your message.",
                details: [
                    "At most one addition, in your own voice: naming the file or error behind “that”, numbering several asks, or one detail you would obviously want.",
                    "Never filler, disclaimers, nanny checks, or invented specs. Skipped whenever nothing clears that bar.",
                    "Applies to rewrites and drafts. An explicit Dear Dictator note still steers the result."
                ],
                footer: "Click to turn off · Saved for your next dictation"
            )
        }

        return CockpitHelpContent(
            control: .suggest,
            title: CockpitControl.suggest.title,
            iconSystemName: CockpitControl.suggest.iconSystemName,
            status: "OFF",
            tone: .inactive,
            summary: "Polish-only mode: clarify your exact words without adding new ideas.",
            details: [
                "Gear 1 only: fixes speech-to-text slips, grammar, and obvious clarity while keeping your content, structure, and questions.",
                "No invented details, product pillars, extra asks, or automatic grill-me questions. Explicit Dear Dictator instructions are still followed.",
                "Turn on to let Stargate add one high-value idea or detail when it clearly improves the message."
            ],
            footer: "Click to turn on · Saved for your next dictation"
        )
    }

    static func durationLabel(minutes: Int) -> String {
        if minutes >= 60, minutes % 60 == 0 {
            let hours = minutes / 60
            return hours == 1 ? "1 hour" : "\(hours) hours"
        }
        return "\(minutes) minutes"
    }
}

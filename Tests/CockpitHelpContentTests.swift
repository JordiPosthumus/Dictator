import XCTest
@testable import Dictator

final class CockpitHelpContentTests: XCTestCase {
    private func makeState(
        visionEnabled: Bool = true,
        visionPermissionGranted: Bool = true,
        visionMutedForTarget: Bool = false,
        memoryEnabled: Bool = true,
        memoryWindowMinutes: Int = 180,
        memoryHistoryTurns: Int = 40,
        memoryIncludesCrossApp: Bool = false,
        memoryIncludesFieldDraft: Bool = true,
        autoModeEnabled: Bool = true,
        autoMinimumWords: Int = 5,
        suggestEnabled: Bool = true
    ) -> CockpitHelpBuilder.State {
        CockpitHelpBuilder.State(
            visionEnabled: visionEnabled,
            visionPermissionGranted: visionPermissionGranted,
            visionMutedForTarget: visionMutedForTarget,
            memoryEnabled: memoryEnabled,
            memoryWindowMinutes: memoryWindowMinutes,
            memoryHistoryTurns: memoryHistoryTurns,
            memoryIncludesCrossApp: memoryIncludesCrossApp,
            memoryIncludesFieldDraft: memoryIncludesFieldDraft,
            autoModeEnabled: autoModeEnabled,
            autoMinimumWords: autoMinimumWords,
            suggestEnabled: suggestEnabled
        )
    }

    private func content(_ control: CockpitControl, _ state: CockpitHelpBuilder.State) -> CockpitHelpContent {
        CockpitHelpBuilder.content(for: control, state: state)
    }

    func testVisionReportsAllFourLiveStates() {
        let needsPermission = content(.vision, makeState(visionPermissionGranted: false))
        XCTAssertEqual(needsPermission.status, "NEEDS PERMISSION")
        XCTAssertEqual(needsPermission.tone, .warning)
        XCTAssertTrue(needsPermission.footer.contains("request Screen Recording"))
        XCTAssertTrue(needsPermission.accessibilityHint.contains("Click to request Screen Recording"))

        let muted = content(.vision, makeState(visionMutedForTarget: true))
        XCTAssertEqual(muted.status, "AUTO-MUTED")
        XCTAssertEqual(muted.tone, .warning)
        XCTAssertTrue(muted.summary.contains("paused for this sensitive window"))
        XCTAssertTrue(muted.details.joined(separator: " ").contains("No screenshot is captured"))
        XCTAssertTrue(muted.footer.contains("turn VISION off for every window"))

        let on = content(.vision, makeState())
        XCTAssertEqual(on.status, "ON")
        XCTAssertEqual(on.tone, .active)
        let onDetails = on.details.joined(separator: " ")
        XCTAssertTrue(onDetails.contains("one snapshot per Stargate run"))
        XCTAssertTrue(onDetails.contains("held in RAM only"))
        XCTAssertTrue(onDetails.contains("never written to disk"))
        XCTAssertTrue(onDetails.contains("Auto-mutes"))
        XCTAssertTrue(onDetails.contains("Turn off to send no screenshots"))
        XCTAssertTrue(on.footer.contains("turn off"))

        let off = content(.vision, makeState(visionEnabled: false, visionPermissionGranted: false))
        XCTAssertEqual(off.status, "OFF")
        XCTAssertEqual(off.tone, .inactive)
        XCTAssertTrue(off.details.joined(separator: " ").contains("No screenshot is captured or sent"))
        XCTAssertTrue(off.footer.contains("turn on"))
    }

    func testVisionOffWinsOverMutedAndNeedsPermission() {
        let off = content(.vision, makeState(visionEnabled: false, visionPermissionGranted: false, visionMutedForTarget: true))
        XCTAssertEqual(off.status, "OFF")
        XCTAssertEqual(off.tone, .inactive)
    }

    func testMemoryShowsConfiguredDepthScopeAndCursorBehavior() {
        let on = content(.memory, makeState())
        XCTAssertEqual(on.status, "ON")
        XCTAssertEqual(on.tone, .active)
        let onDetails = on.details.joined(separator: " ")
        XCTAssertTrue(onDetails.contains("up to 40 turns"))
        XCTAssertTrue(onDetails.contains("last 3 hours"))
        XCTAssertTrue(onDetails.contains("15-minute buckets"))
        XCTAssertTrue(onDetails.contains("Dashboard → Tuning"))
        XCTAssertTrue(onDetails.contains("workspace and window"))
        XCTAssertTrue(onDetails.contains("other apps and chats stay fenced off"))
        XCTAssertTrue(onDetails.contains("text before your cursor"))
        XCTAssertTrue(onDetails.contains("secure or sensitive fields"))
        XCTAssertTrue(on.footer.contains("turn off"))

        let crossAppNoCursor = content(
            .memory,
            makeState(
                memoryWindowMinutes: 60,
                memoryHistoryTurns: 1,
                memoryIncludesCrossApp: true,
                memoryIncludesFieldDraft: false
            )
        )
        let customDetails = crossAppNoCursor.details.joined(separator: " ")
        XCTAssertTrue(customDetails.contains("up to 1 turn"))
        XCTAssertTrue(customDetails.contains("last 1 hour"))
        XCTAssertTrue(customDetails.contains("Cross-app memory is ON"))
        XCTAssertTrue(customDetails.contains("Cursor-text capture is off"))
        XCTAssertFalse(customDetails.contains("up to 1 turns"))
        XCTAssertTrue(crossAppNoCursor.summary.contains("relevant recent dictations"))

        let off = content(.memory, makeState(memoryEnabled: false))
        XCTAssertEqual(off.status, "OFF")
        XCTAssertEqual(off.tone, .inactive)
        XCTAssertTrue(off.summary.contains("no earlier dictations and no cursor text"))
        let offDetails = off.details.joined(separator: " ")
        XCTAssertTrue(offDetails.contains("current words, target app, and window title"))
        XCTAssertTrue(offDetails.contains("currently up to 40 turns / 3 hours"))
        XCTAssertTrue(offDetails.contains("15-minute buckets"))
        XCTAssertTrue(offDetails.contains("When on, MEMORY is air-gapped"))
        XCTAssertTrue(off.footer.contains("turn on"))

        let offCrossApp = content(.memory, makeState(memoryEnabled: false, memoryIncludesCrossApp: true))
        XCTAssertTrue(offCrossApp.details.joined(separator: " ").contains("turning MEMORY on can pull in other apps"))
    }

    func testAutoExplainsThresholdClipboardAndManualSummon() {
        let on = content(.auto, makeState(autoMinimumWords: 7))
        XCTAssertEqual(on.status, "ON")
        XCTAssertEqual(on.tone, .active)
        let onDetails = on.details.joined(separator: " ")
        XCTAssertTrue(onDetails.contains("Starts at 7+ words"))
        XCTAssertTrue(onDetails.contains("For normal dictation"))
        XCTAssertTrue(onDetails.contains("Raw hits your clipboard the instant you release"))
        XCTAssertTrue(onDetails.contains("⌘⌘ swaps Raw and Processed"))
        XCTAssertTrue(onDetails.contains("Dear Dictator notes and briefs always run"))
        XCTAssertTrue(onDetails.contains("A brief leaves your clipboard untouched"))
        XCTAssertTrue(on.footer.contains("turn off"))

        let off = content(.auto, makeState(autoModeEnabled: false, autoMinimumWords: 1))
        XCTAssertEqual(off.status, "OFF")
        XCTAssertEqual(off.tone, .inactive)
        XCTAssertTrue(off.summary.contains("Manual Summon"))
        let offDetails = off.details.joined(separator: " ")
        XCTAssertTrue(offDetails.contains("Double-tap ⌘⌘"))
        XCTAssertTrue(offDetails.contains("For normal dictation"))
        XCTAssertTrue(offDetails.contains("Raw is copied the instant you release"))
        XCTAssertTrue(offDetails.contains("A draft brief waits until the draft is ready"))
        XCTAssertTrue(offDetails.contains("from 2+ words"))
        XCTAssertTrue(off.footer.contains("turn on"))
    }

    func testSuggestExplainsOneHighValueAdditionAndPolishOnlyMode() {
        let on = content(.suggest, makeState())
        XCTAssertEqual(on.status, "ON")
        XCTAssertEqual(on.tone, .active)
        let onDetails = on.details.joined(separator: " ")
        XCTAssertTrue(onDetails.contains("At most one addition"))
        XCTAssertTrue(onDetails.contains("Never filler, disclaimers, nanny checks, or invented specs"))
        XCTAssertTrue(onDetails.contains("An explicit Dear Dictator note still steers the result"))
        XCTAssertTrue(on.footer.contains("turn off"))

        let off = content(.suggest, makeState(suggestEnabled: false))
        XCTAssertEqual(off.status, "OFF")
        XCTAssertEqual(off.tone, .inactive)
        XCTAssertTrue(off.summary.contains("Polish-only mode"))
        let offDetails = off.details.joined(separator: " ")
        XCTAssertTrue(offDetails.contains("Gear 1 only"))
        XCTAssertTrue(offDetails.contains("No invented details, product pillars, extra asks, or automatic grill-me questions"))
        XCTAssertTrue(offDetails.contains("Explicit Dear Dictator instructions are still followed"))
        XCTAssertTrue(off.footer.contains("turn on"))
    }

    func testEveryControlAndStateProducesCompleteNonEmptyCopy() {
        let states = [
            makeState(),
            makeState(visionPermissionGranted: false, memoryEnabled: false, autoModeEnabled: false, suggestEnabled: false),
            makeState(visionMutedForTarget: true, memoryIncludesCrossApp: true, memoryIncludesFieldDraft: false)
        ]
        for control in CockpitControl.allCases {
            for state in states {
                let help = content(control, state)
                XCTAssertEqual(help.control, control)
                XCTAssertEqual(help.title, control.title)
                XCTAssertFalse(help.iconSystemName.isEmpty)
                XCTAssertFalse(help.status.isEmpty)
                XCTAssertFalse(help.summary.isEmpty)
                XCTAssertFalse(help.footer.isEmpty)
                XCTAssertFalse(help.details.isEmpty)
                XCTAssertTrue(help.details.allSatisfy { !$0.isEmpty })
                XCTAssertTrue(help.accessibilityHint.contains(help.summary))
                XCTAssertTrue(help.accessibilityHint.contains(help.footer))
            }
        }
    }

    func testDurationLabelReadsNaturally() {
        XCTAssertEqual(CockpitHelpBuilder.durationLabel(minutes: 45), "45 minutes")
        XCTAssertEqual(CockpitHelpBuilder.durationLabel(minutes: 60), "1 hour")
        XCTAssertEqual(CockpitHelpBuilder.durationLabel(minutes: 180), "3 hours")
        XCTAssertEqual(CockpitHelpBuilder.durationLabel(minutes: 360), "6 hours")
    }
}

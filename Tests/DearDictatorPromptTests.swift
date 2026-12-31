import Foundation
import XCTest
@testable import Dictator

final class DearDictatorPromptTests: XCTestCase {
    private let antigravity = DictationTarget(
        appName: "Antigravity",
        bundleIdentifier: "com.google.antigravity",
        windowTitle: "Prompt eval — Antigravity",
        fieldRole: "AXTextArea",
        fieldLabel: "Ask anything..."
    )

    private let mail = DictationTarget(
        appName: "Mail",
        bundleIdentifier: "com.apple.mail",
        windowTitle: "Re: Demo timing",
        fieldRole: "AXTextArea",
        fieldLabel: "To: Max"
    )

    private func makePrompt(
        _ text: String,
        target: DictationTarget,
        suggestionsEnabled: Bool = true,
        directive: DictatorDirective? = nil
    ) -> StargatePromptPayload {
        StargateContextOrganizer.buildPrompt(
            newDictation: text,
            activeTarget: target,
            recentHistory: [],
            dictionaryTerms: ["Dictator"],
            invocationMode: .ambientAuto,
            wasExplicitlySummoned: directive != nil,
            memoryEnabled: false,
            allowCrossAppMemory: false,
            hasVisionSnapshot: false,
            suggestionsEnabled: suggestionsEnabled,
            directive: directive,
            now: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }

    func testEditNoteIsFencedSeparatelyFromTheOutboundMessage() throws {
        let message = "Can you look at the memory cap and push the branch when you're done?"
        let note = "turn this into a numbered list and keep it warm."
        let prompt = makePrompt(
            message,
            target: antigravity,
            directive: DictatorDirective(mode: .edit, instructions: note)
        )

        let transcript = try block("transcript_to_edit", in: prompt.userPrompt)
        XCTAssertEqual(transcript, message)
        XCTAssertFalse(transcript.contains(note), "The private note must not be inside the outbound message")
        XCTAssertEqual(try block("note_to_dictator", in: prompt.userPrompt), note)
        XCTAssertTrue(prompt.userPrompt.contains("Mode: SUMMONED WITH NOTE"))
        XCTAssertNil(prompt.userPrompt.range(of: "<brief_for_dictator>"))
        XCTAssertTrue(prompt.systemPrompt.contains("DEAR DICTATOR"))
        XCTAssertTrue(prompt.systemPrompt.contains("override your own gear choice"))
    }

    func testDraftBriefBecomesTheOnlySourceText() throws {
        let brief = "write Max a short email saying the demo moves to Friday at 2 and ask if that still works for him, keep it friendly"
        let prompt = makePrompt(
            brief,
            target: mail,
            directive: DictatorDirective(mode: .draft, instructions: brief)
        )

        XCTAssertEqual(try block("brief_for_dictator", in: prompt.userPrompt), brief)
        XCTAssertTrue(prompt.userPrompt.contains("Mode: DRAFT"))
        XCTAssertNil(prompt.userPrompt.range(of: "<transcript_to_edit>"))
        XCTAssertNil(prompt.userPrompt.range(of: "<note_to_dictator>"))
        XCTAssertTrue(prompt.userPrompt.contains("NEVER answered by you"))
        XCTAssertTrue(prompt.systemPrompt.contains("NEVER answer them yourself"))
        XCTAssertTrue(prompt.systemPrompt.contains("never output `NO_CHANGE` for a draft"))
        XCTAssertTrue(prompt.systemPrompt.contains("NEVER leave template placeholders"))
    }

    func testNoteSecretsAreScrubbedBeforeTheyReachTheModel() throws {
        let note = "use the key sk-proj-1234567890abcdefghijklmnop and keep it short."
        let prompt = makePrompt(
            "Please update the environment file.",
            target: antigravity,
            directive: DictatorDirective(mode: .edit, instructions: note)
        )

        let noteBlock = try block("note_to_dictator", in: prompt.userPrompt)
        XCTAssertFalse(noteBlock.contains("sk-proj-"))
        XCTAssertTrue(noteBlock.contains("[REDACTED_SECRET]"))
    }

    func testSuggestOffOverridesGearEscalationInBothPrompts() {
        let on = makePrompt("Let's design a cozy space gardening game.", target: antigravity)
        let off = makePrompt("Let's design a cozy space gardening game.", target: antigravity, suggestionsEnabled: false)

        XCTAssertTrue(on.userPrompt.contains("Suggestions: ON"))
        XCTAssertTrue(on.systemPrompt.contains("at most ONE high-value addition"))

        XCTAssertTrue(off.userPrompt.contains("Suggestions: OFF"))
        XCTAssertTrue(off.userPrompt.contains("POLISH-ONLY override"))
        XCTAssertTrue(off.systemPrompt.contains("POLISH-ONLY OVERRIDES GEAR ESCALATION"))
        XCTAssertTrue(off.systemPrompt.contains("use Gear 1 only"))
        XCTAssertTrue(off.systemPrompt.contains("Do not add Gear 2 structure, Gear 3 pillars"))
    }

    func testSuggestSwitchDefaultsOnAndPersistsOff() throws {
        let suiteName = "DictatorSuggestDefaultTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertTrue(AppDefaults.stargateSuggestEnabled(in: defaults))
        defaults.set(false, forKey: AppDefaults.Keys.stargateSuggestEnabled)
        XCTAssertFalse(AppDefaults.stargateSuggestEnabled(in: defaults))
        defaults.set(true, forKey: AppDefaults.Keys.stargateSuggestEnabled)
        XCTAssertTrue(AppDefaults.stargateSuggestEnabled(in: defaults))
    }

    private func block(_ name: String, in prompt: String) throws -> String {
        let open = "<\(name)>"
        let close = "</\(name)>"
        let start = try XCTUnwrap(prompt.range(of: open))
        let end = try XCTUnwrap(prompt.range(of: close, range: start.upperBound..<prompt.endIndex))
        return String(prompt[start.upperBound..<end.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

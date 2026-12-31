import XCTest
@testable import Dictator

final class DictatorDirectiveTests: XCTestCase {
    func testPlainDictationHasNoDirective() {
        let text = "Hey bro, push that branch and let's call it a night."
        XCTAssertEqual(DictatorAddressParser.split(text), DictatorAddressSplit(message: text, directive: nil))
    }

    func testTrailingNoteBecomesEditMode() {
        let split = DictatorAddressParser.split(
            "Can you check why the benchmark failed and clean up the old checkpoints? Dear Dictator, make this a numbered list."
        )
        XCTAssertEqual(split.message, "Can you check why the benchmark failed and clean up the old checkpoints?")
        XCTAssertEqual(split.directive, DictatorDirective(mode: .edit, instructions: "make this a numbered list."))
    }

    func testCommaSeparatedTrailingNoteDropsTheDanglingComma() {
        let split = DictatorAddressParser.split("Thanks for all the help today, dear dictator, keep it short, he's busy.")
        XCTAssertEqual(split.message, "Thanks for all the help today")
        XCTAssertEqual(split.directive?.mode, .edit)
        XCTAssertEqual(split.directive?.instructions, "keep it short, he's busy.")
    }

    func testLeadingSalutationBecomesDraftMode() {
        let split = DictatorAddressParser.split(
            "Dear Dictator, write Max a short email saying the demo moves to Friday and ask if that works."
        )
        XCTAssertEqual(split.directive?.mode, .draft)
        XCTAssertEqual(
            split.directive?.instructions,
            "write Max a short email saying the demo moves to Friday and ask if that works."
        )
        XCTAssertEqual(split.message, split.directive?.instructions)
    }

    func testSpeechToTextVariantsAreTolerated() {
        XCTAssertEqual(DictatorAddressParser.split("Deer Dictator. Draft a tweet about the launch.").directive?.mode, .draft)
        XCTAssertEqual(DictatorAddressParser.split("Dear, Dictator: draft a tweet.").directive?.mode, .draft)
        XCTAssertEqual(DictatorAddressParser.split("Ship it. DEAR DICTATOR make it warmer.").directive?.mode, .edit)
    }

    func testMidSentenceMentionIsNotADirective() {
        let text = "I told my dear Dictator app to stay quiet today."
        XCTAssertNil(DictatorAddressParser.split(text).directive)
    }

    func testEmptyNoteOrBriefIsIgnored() {
        XCTAssertNil(DictatorAddressParser.split("Ship it. Dear Dictator.").directive)
        XCTAssertNil(DictatorAddressParser.split("Dear Dictator,").directive)
    }

    func testLeadingSalutationWinsOverATrailingOne() {
        let split = DictatorAddressParser.split("Dear Dictator, draft a reply to Sam. Dear Dictator, keep it warm.")
        XCTAssertEqual(split.directive?.mode, .draft)
        XCTAssertEqual(split.directive?.instructions, "draft a reply to Sam. Dear Dictator, keep it warm.")
    }

    func testTrailingNoteKeepsTheOutboundQuestionMark() {
        let split = DictatorAddressParser.split(
            "Can you check the deploy logs? Dear Dictator, make it more direct."
        )
        XCTAssertEqual(split.message, "Can you check the deploy logs?")
        XCTAssertEqual(split.directive?.mode, .edit)
        XCTAssertEqual(split.directive?.instructions, "make it more direct.")
    }

    func testClausePunctuationBeforeANoteIsDropped() {
        let comma = DictatorAddressParser.split("Sounds good, Dear Dictator, keep it brief.")
        XCTAssertEqual(comma.message, "Sounds good")
        XCTAssertEqual(comma.directive?.instructions, "keep it brief.")

        let emDash = DictatorAddressParser.split("Sounds good — Dear Dictator, keep it brief.")
        XCTAssertEqual(emDash.message, "Sounds good")
        XCTAssertEqual(emDash.directive?.instructions, "keep it brief.")
    }

    func testNewlineBeforeANoteStartsEditMode() {
        let split = DictatorAddressParser.split("Ship the branch.\nDear Dictator, keep it warm.")
        XCTAssertEqual(split.message, "Ship the branch.")
        XCTAssertEqual(split.directive?.mode, .edit)
        XCTAssertEqual(split.directive?.instructions, "keep it warm.")
    }

    func testQuotedMidSentenceMentionIsNotADirective() {
        let text = "I told the team that “Dear Dictator, keep it short” was our codename for the editor."
        XCTAssertNil(DictatorAddressParser.split(text).directive)
    }
}

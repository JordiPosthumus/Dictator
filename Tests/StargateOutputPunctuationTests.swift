import XCTest
@testable import Dictator

final class StargateOutputPunctuationTests: XCTestCase {
    private let emDashFamily: [Unicode.Scalar] = [
        "\u{2014}", "\u{2015}", "\u{2E3A}", "\u{2E3B}", "\u{FE58}", "\u{FE31}"
    ]

    func testEmbeddedEmDashesBecomeCommas() {
        XCTAssertEqual(
            StargateOutputPunctuation.sanitizing("The result — fast and accurate — surprised us."),
            "The result, fast and accurate, surprised us."
        )
        XCTAssertEqual(
            StargateOutputPunctuation.sanitizing("The answer is clear—ship it."),
            "The answer is clear, ship it."
        )
        XCTAssertEqual(
            StargateOutputPunctuation.sanitizing("One—two—three"),
            "One, two, three"
        )
    }

    func testAllEmDashScalarsAreRemoved() {
        for scalar in emDashFamily {
            let dash = String(Character(scalar))
            let cleaned = StargateOutputPunctuation.sanitizing("Alpha \(dash) Beta", isFinal: true)
            XCTAssertEqual(cleaned, "Alpha, Beta", "Failed for U+\(String(scalar.value, radix: 16))")
            XCTAssertFalse(cleaned.unicodeScalars.contains { emDashFamily.contains($0) })
        }
    }

    func testExistingPunctuationAndLineBreaksSurvive() {
        XCTAssertEqual(
            StargateOutputPunctuation.sanitizing("Wait, — really?\n\nA — B."),
            "Wait, really?\n\nA, B."
        )
        XCTAssertEqual(
            StargateOutputPunctuation.sanitizing("First line.\n— Bullet one\n— Bullet two\nLast line."),
            "First line.\n- Bullet one\n- Bullet two\nLast line."
        )
    }

    func testReplacementAvoidsDuplicatingPunctuation() {
        XCTAssertEqual(
            StargateOutputPunctuation.sanitizing("Wait, — really?\nNote: — important\nStop —.\n— Bullet"),
            "Wait, really?\nNote: important\nStop.\n- Bullet"
        )
        XCTAssertEqual(
            StargateOutputPunctuation.sanitizing("Hello — (quietly) — and — (finally) — done."),
            "Hello (quietly), and (finally), done."
        )
        XCTAssertEqual(
            StargateOutputPunctuation.sanitizing("A — — B"),
            "A, B"
        )
        XCTAssertEqual(
            StargateOutputPunctuation.sanitizing("He said — \"hello\" — then left."),
            "He said, \"hello\", then left."
        )
    }

    func testUnrelatedFormattingIsNotNormalized() {
        let original = "First line  keeps  its  spacing.\n\n    indented code  stays  intact\nSecond\tline."
        XCTAssertEqual(StargateOutputPunctuation.sanitizing(original, isFinal: true), original)

        let withDash = "Keep  two  spaces — but only rewrite this separator.\n    indented  line"
        XCTAssertEqual(
            StargateOutputPunctuation.sanitizing(withDash, isFinal: true),
            "Keep  two  spaces, but only rewrite this separator.\n    indented  line"
        )
    }

    func testFinalOutputDoesNotEndInAReplacementComma() {
        XCTAssertEqual(
            StargateOutputPunctuation.sanitizing("A dangling thought —", isFinal: true),
            "A dangling thought"
        )
        XCTAssertEqual(
            StargateOutputPunctuation.sanitizing("A dangling thought —"),
            "A dangling thought, "
        )
    }

    func testNumericEnDashesAndHyphensStayUntouched() {
        let original = "Ask 1–2 short questions about the co-op survival loop before coding."
        XCTAssertEqual(StargateOutputPunctuation.sanitizing(original, isFinal: true), original)
    }

    func testDashBeforeClosingQuoteDoesNotLeaveADanglingComma() {
        XCTAssertEqual(
            StargateOutputPunctuation.sanitizing("\"Wait—\" he said."),
            "\"Wait\" he said."
        )
        XCTAssertEqual(
            StargateOutputPunctuation.sanitizing("“Hold on —” she said."),
            "“Hold on” she said."
        )
        // An opening straight quote still gets the ordinary comma separator.
        XCTAssertEqual(
            StargateOutputPunctuation.sanitizing("He said — \"hello\" — then left."),
            "He said, \"hello\", then left."
        )
    }

    func testSanitizerIsIdempotent() {
        let once = StargateOutputPunctuation.sanitizing("We shipped — quickly — and it worked.")
        XCTAssertEqual(StargateOutputPunctuation.sanitizing(once, isFinal: true), once)
    }
}

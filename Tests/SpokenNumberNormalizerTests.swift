import XCTest
@testable import Dictator

final class SpokenNumberNormalizerTests: XCTestCase {
    func testDigitRunsCollapseAcrossSpacesAndPauseCommas() {
        XCTAssertEqual(
            SpokenNumberNormalizer.normalize("One, two, one, four."),
            "1214."
        )
        XCTAssertEqual(
            SpokenNumberNormalizer.normalize("The code is one two one four right now"),
            "The code is 1214 right now"
        )
        XCTAssertEqual(
            SpokenNumberNormalizer.normalize("Resolution one oh eight zero at sixty frames"),
            "Resolution 1080 at 60 frames"
        )
        XCTAssertEqual(
            SpokenNumberNormalizer.normalize("Agent zero, zero, seven"),
            "Agent 007"
        )
        XCTAssertEqual(
            SpokenNumberNormalizer.normalize("Mixed run one, 2, one, 4 works while pure list 1, 2, 3 stays"),
            "Mixed run 1214 works while pure list 1, 2, 3 stays"
        )
    }

    func testDecimalsConvertCleanly() {
        XCTAssertEqual(
            SpokenNumberNormalizer.normalize("Pi is three point one four one five"),
            "Pi is 3.1415"
        )
        XCTAssertEqual(
            SpokenNumberNormalizer.normalize("Threshold zero point zero five percent"),
            "Threshold 0.05 percent"
        )
        XCTAssertEqual(
            SpokenNumberNormalizer.normalize("Latency dropped to twenty three point five milliseconds"),
            "Latency dropped to 23.5 milliseconds"
        )
    }

    func testCompoundCardinalsAndNumbersTenOrGreaterConvert() {
        XCTAssertEqual(
            SpokenNumberNormalizer.normalize("We ran twenty-three trials and twelve passed"),
            "We ran 23 trials and 12 passed"
        )
        XCTAssertEqual(
            SpokenNumberNormalizer.normalize("Four hundred and twelve tokens in ten seconds"),
            "412 tokens in 10 seconds"
        )
        XCTAssertEqual(
            SpokenNumberNormalizer.normalize("Context window is two hundred sixty two thousand one hundred forty four"),
            "Context window is 262144"
        )
    }

    func testIsolatedSingleDigitsNeverMangleNormalProse() {
        XCTAssertEqual(
            SpokenNumberNormalizer.normalize("That's a good one and I have two ideas."),
            "That's a good one and I have two ideas."
        )
        XCTAssertEqual(
            SpokenNumberNormalizer.normalize("Oh, really? At one point one of them left."),
            "Oh, really? At one point one of them left."
        )
        XCTAssertEqual(
            SpokenNumberNormalizer.normalize("Hundreds of people said thanks"),
            "Hundreds of people said thanks"
        )
    }

    func testAnchoredSingleDigitsConvertInTechnicalContexts() {
        XCTAssertEqual(
            SpokenNumberNormalizer.normalize("Check ring one and ring two on port eight"),
            "Check ring 1 and ring 2 on port 8"
        )
        XCTAssertEqual(
            SpokenNumberNormalizer.normalize("Rank one failed on step four in version two"),
            "Rank 1 failed on step 4 in version 2"
        )
    }
}

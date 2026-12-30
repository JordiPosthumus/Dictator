import XCTest
@testable import Dictator

final class FrozenBrainGlyphTests: XCTestCase {
    func testFrozenBrainGlyphIsBundled() throws {
        let image = try XCTUnwrap(Bundle.module.image(forResource: "FrozenBrainGlyph"))
        XCTAssertGreaterThan(image.size.width, 0)
        XCTAssertGreaterThan(image.size.height, 0)
    }
}

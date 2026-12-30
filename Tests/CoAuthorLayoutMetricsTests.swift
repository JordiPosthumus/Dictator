import XCTest
@testable import Dictator

final class CoAuthorLayoutMetricsTests: XCTestCase {
    func testCardTopInsetReservesThoughtBarAndOptionalTrace() {
        XCTAssertEqual(CoAuthorLayoutMetrics.cardTopInset(reasoningExpanded: false), 30)
        XCTAssertEqual(CoAuthorLayoutMetrics.cardTopInset(reasoningExpanded: true), 164)
    }

    func testVisualCardRectStripsTopChromeAndOuterPadding() throws {
        // 30pt Thought Process bar + 229pt visible card + 6pt outer padding = 265pt workspace.
        let workspace = CGRect(x: 0, y: 12, width: 512, height: 265)
        let rect = try XCTUnwrap(
            CoAuthorLayoutMetrics.visualCardRect(workspaceFrame: workspace, reasoningExpanded: false)
        )

        XCTAssertEqual(rect.minX, 3)
        XCTAssertEqual(rect.width, 506)
        XCTAssertEqual(rect.minY, 12 + 30 + 3)
        XCTAssertEqual(rect.height, 229)
    }

    func testVisualCardRectFollowsExpandedThoughtTrace() throws {
        // 22pt bar + 8pt gap + 126pt trace + 8pt gap + 229pt visible card + 6pt outer padding.
        let workspace = CGRect(x: 0, y: 0, width: 512, height: 399)
        let rect = try XCTUnwrap(
            CoAuthorLayoutMetrics.visualCardRect(workspaceFrame: workspace, reasoningExpanded: true)
        )

        XCTAssertEqual(rect.minY, 167)
        XCTAssertEqual(rect.height, 229)
    }

    func testVisualCardRectRejectsUnmeasuredFrame() {
        XCTAssertNil(
            CoAuthorLayoutMetrics.visualCardRect(workspaceFrame: .zero, reasoningExpanded: false)
        )
    }
}

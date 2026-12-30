import XCTest
@testable import Dictator

final class StargateRequestInspectionTests: XCTestCase {
    private func makeSnapshot(data: Data = Data(repeating: 0xAB, count: 2048)) -> ActiveWindowSnapshot {
        ActiveWindowSnapshot(
            jpegData: data,
            width: 1344,
            height: 840,
            windowTitle: "Gear 2 Co-Pilot"
        )
    }

    func testRetainsExactRequestPayloadAndScreenshotBytes() {
        let snapshot = makeSnapshot()
        let inspection = StargateRequestInspection(
            requestedModel: "deepseek-v4.1-flash",
            modeLabel: "Manual R⌘",
            targetBreadcrumb: "Antigravity › Gear 2 Co-Pilot",
            systemPrompt: "SYSTEM PROMPT",
            userPrompt: "USER PROMPT",
            windowSnapshot: snapshot,
            visionSwitchOn: true
        )

        XCTAssertEqual(inspection.requestedModel, "deepseek-v4.1-flash")
        XCTAssertEqual(inspection.modeLabel, "Manual R⌘")
        XCTAssertEqual(inspection.systemPrompt, "SYSTEM PROMPT")
        XCTAssertEqual(inspection.userPrompt, "USER PROMPT")
        XCTAssertEqual(inspection.screenshotJPEGData, snapshot.jpegData, "The viewer must show the exact captured JPEG bytes")
        XCTAssertEqual(inspection.screenshotWindowTitle, "Gear 2 Co-Pilot")
        XCTAssertEqual(inspection.screenshotWidth, 1344)
        XCTAssertEqual(inspection.screenshotHeight, 840)
        XCTAssertTrue(inspection.visionSwitchOn)
        XCTAssertTrue(inspection.screenshotIncluded)
        XCTAssertTrue(inspection.hasScreenshot)
        XCTAssertEqual(inspection.screenshotKB, 2)
        XCTAssertNil(inspection.logID)
        XCTAssertNil(inspection.screenshotFallbackNote)
    }

    func testNoCapturedWindowShowsNoScreenshotState() {
        let inspection = StargateRequestInspection(
            requestedModel: "deepseek-v4.1-flash",
            modeLabel: "Auto",
            targetBreadcrumb: "Notes › Draft",
            systemPrompt: "SYSTEM PROMPT",
            userPrompt: "USER PROMPT",
            windowSnapshot: nil,
            visionSwitchOn: true
        )

        XCTAssertNil(inspection.screenshotJPEGData)
        XCTAssertNil(inspection.screenshotWindowTitle)
        XCTAssertEqual(inspection.screenshotWidth, 0)
        XCTAssertEqual(inspection.screenshotHeight, 0)
        XCTAssertEqual(inspection.screenshotKB, 0)
        XCTAssertFalse(inspection.screenshotIncluded)
        XCTAssertFalse(inspection.hasScreenshot)
    }

    func testVisionFallbackMarksCapturedScreenshotAsUnused() {
        var inspection = StargateRequestInspection(
            requestedModel: "deepseek-v4.1-flash",
            modeLabel: "Auto",
            targetBreadcrumb: "Antigravity › Gear 2 Co-Pilot",
            systemPrompt: "SYSTEM PROMPT",
            userPrompt: "USER PROMPT",
            windowSnapshot: makeSnapshot(),
            visionSwitchOn: true
        )

        // Mirrors `syncInspectionVisionUsage` after Stargate silently retries text only.
        inspection.screenshotIncluded = false
        inspection.screenshotFallbackNote = "retried without image"
        inspection.logID = UUID()

        XCTAssertNotNil(inspection.screenshotJPEGData, "The captured image stays viewable so the user can see what was rejected")
        XCTAssertFalse(inspection.hasScreenshot)
        XCTAssertEqual(inspection.screenshotFallbackNote, "retried without image")
        XCTAssertNotNil(inspection.logID)
    }
}

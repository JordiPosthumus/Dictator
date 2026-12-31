import XCTest
import CoreGraphics
@testable import Dictator

final class RecorderPlacementTests: XCTestCase {
    private let primary = RecorderDisplay(
        frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
        visibleFrame: CGRect(x: 0, y: 76, width: 1920, height: 974)
    )

    func testTargetOnTheRightPutsHUDAtTheLeftVisibleEdge() throws {
        let target = CGRect(x: 1200, y: 160, width: 650, height: 760)
        let anchor = try XCTUnwrap(RecorderPlacementResolver.anchor(
            targetWindowFrame: target,
            displays: [primary]
        ))

        XCTAssertEqual(anchor.hudEdge, .left)
        let frame = anchor.frame(for: CGSize(width: 1080, height: 464))
        XCTAssertEqual(frame.minX, primary.visibleFrame.minX + anchor.edgeInset, accuracy: 0.01)
        XCTAssertEqual(frame.maxX, 1096, accuracy: 0.01)
        XCTAssertLessThanOrEqual(frame.maxX, target.minX, "A right-side window should leave the HUD clear of it")
        XCTAssertEqual(frame.midY, primary.visibleFrame.midY, accuracy: 0.01)
        XCTAssertTrue(primary.visibleFrame.contains(frame))
    }

    func testTargetOnTheLeftPutsHUDAtTheRightVisibleEdge() throws {
        let target = CGRect(x: 70, y: 140, width: 680, height: 780)
        let anchor = try XCTUnwrap(RecorderPlacementResolver.anchor(
            targetWindowFrame: target,
            displays: [primary]
        ))

        XCTAssertEqual(anchor.hudEdge, .right)
        let frame = anchor.frame(for: CGSize(width: 1080, height: 464))
        XCTAssertEqual(frame.minX, 824, accuracy: 0.01)
        XCTAssertEqual(frame.maxX, primary.visibleFrame.maxX - anchor.edgeInset, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(frame.minX, target.maxX, "A left-side window should leave the HUD clear of it")
        XCTAssertTrue(primary.visibleFrame.contains(frame))
    }

    func testCenteredOrFullWidthTargetKeepsHistoricCenteredPlacement() throws {
        for target in [
            CGRect(x: 600, y: 140, width: 720, height: 760),
            CGRect(x: 0, y: 30, width: 1920, height: 1030),
            CGRect(x: -2, y: 30, width: 1924, height: 1030),
            CGRect(x: 0, y: 30, width: 1900, height: 1030),
            CGRect(x: 12, y: 30, width: 1890, height: 1030)
        ] {
            let anchor = try XCTUnwrap(RecorderPlacementResolver.anchor(
                targetWindowFrame: target,
                displays: [primary]
            ))
            XCTAssertNil(anchor.hudEdge, "No clear opposite side for \(target)")
            let size = CGSize(width: 1080, height: 464)
            let frame = anchor.frame(for: size)
            XCTAssertEqual(frame.midX, primary.frame.midX, accuracy: 0.01)
            XCTAssertEqual(frame.midY, primary.frame.midY, accuracy: 0.01)
            XCTAssertEqual(frame.width, size.width, accuracy: 0.01)
            XCTAssertEqual(frame.height, size.height, accuracy: 0.01)
        }
    }

    func testTargetOnSecondaryDisplayPlacesHUDAroundThatDisplay() throws {
        let secondary = RecorderDisplay(
            frame: CGRect(x: -1920, y: -300, width: 1920, height: 1080),
            visibleFrame: CGRect(x: -1920, y: -276, width: 1920, height: 1000)
        )
        let target = CGRect(x: -1600, y: -200, width: 1420, height: 800)
        let anchor = try XCTUnwrap(RecorderPlacementResolver.anchor(
            targetWindowFrame: target,
            displays: [primary, secondary]
        ))

        XCTAssertEqual(anchor.display, secondary)
        XCTAssertEqual(anchor.hudEdge, .left)
        let frame = anchor.frame(for: CGSize(width: 1080, height: 464))
        XCTAssertEqual(frame.minX, secondary.visibleFrame.minX + anchor.edgeInset, accuracy: 0.01)
        XCTAssertTrue(secondary.visibleFrame.contains(frame))
        XCTAssertFalse(primary.frame.intersects(frame), "HUD must stay on the target's display")
    }

    func testTargetStraddlingDisplaysUsesDisplayWithLargerOverlap() throws {
        let left = RecorderDisplay(
            frame: CGRect(x: 0, y: 0, width: 1000, height: 900),
            visibleFrame: CGRect(x: 0, y: 60, width: 1000, height: 820)
        )
        let right = RecorderDisplay(
            frame: CGRect(x: 1000, y: 0, width: 1000, height: 900),
            visibleFrame: CGRect(x: 1000, y: 60, width: 1000, height: 820)
        )
        let target = CGRect(x: 800, y: 100, width: 600, height: 700)
        let anchor = try XCTUnwrap(RecorderPlacementResolver.anchor(
            targetWindowFrame: target,
            displays: [left, right]
        ))

        XCTAssertEqual(anchor.display, right)
        XCTAssertEqual(anchor.hudEdge, .right, "Target midpoint 1100 sits left of the right display's midpoint")
        XCTAssertTrue(right.visibleFrame.contains(anchor.frame(for: CGSize(width: 700, height: 400))))
    }

    func testHUDIsClampedFullyInsideVisibleFrameWhenNearlyFullWidth() throws {
        let smallVisible = CGRect(x: 40, y: 80, width: 1000, height: 640)
        let display = RecorderDisplay(frame: CGRect(x: 0, y: 0, width: 1024, height: 768), visibleFrame: smallVisible)
        let target = CGRect(x: 650, y: 140, width: 320, height: 420)
        let anchor = try XCTUnwrap(RecorderPlacementResolver.anchor(
            targetWindowFrame: target,
            displays: [display]
        ))

        let size = CGSize(width: 990, height: 620)
        let frame = anchor.frame(for: size)
        XCTAssertEqual(frame.minX, smallVisible.maxX - size.width, accuracy: 0.01)
        XCTAssertEqual(frame.maxX, smallVisible.maxX, accuracy: 0.01)
        XCTAssertEqual(frame.minY, smallVisible.minY + 10, accuracy: 0.01)
        XCTAssertTrue(smallVisible.contains(frame))

        let tooTall = anchor.frame(for: CGSize(width: 990, height: 700))
        XCTAssertEqual(tooTall.minY, smallVisible.minY, accuracy: 0.01)
    }

    func testNoUsableTargetFallsBackToCenteredPlacement() {
        XCTAssertNil(RecorderPlacementResolver.anchor(targetWindowFrame: nil, displays: [primary]))
        XCTAssertNil(RecorderPlacementResolver.anchor(
            targetWindowFrame: CGRect(x: 100, y: 100, width: 0, height: 300),
            displays: [primary]
        ))

        RecorderPlacementStore.beginSession(
            targetWindowFrame: CGRect(x: 1200, y: 160, width: 650, height: 760),
            displays: [primary]
        )
        XCTAssertEqual(RecorderPlacementStore.active?.hudEdge, .left)
        RecorderPlacementStore.beginSession(targetWindowFrame: nil, displays: [primary])
        XCTAssertNil(RecorderPlacementStore.active)
        RecorderPlacementStore.endSession()
    }

    func testProbeSelectsFrontmostNormalWindowAndConvertsCGCoordinates() {
        let info: [[String: Any]] = [
            windowEntry(pid: 99, layer: 0, x: 20, y: 20, width: 900, height: 700),
            windowEntry(pid: 42, layer: 1, x: 30, y: 30, width: 900, height: 700),
            windowEntry(pid: 42, layer: 0, x: 40, y: 40, width: 80, height: 60),
            windowEntry(pid: 42, layer: 0, x: 1200, y: 40, width: 700, height: 900),
            windowEntry(pid: 42, layer: 0, x: 100, y: 100, width: 900, height: 700)
        ]

        let frame = RecorderTargetWindowProbe.windowFrame(forPID: 42, in: info, primaryScreenHeight: 1080)
        XCTAssertEqual(frame, CGRect(x: 1200, y: 140, width: 700, height: 900))
    }

    func testProbeSkipsTransparentTinyAndNonNormalWindows() {
        let info: [[String: Any]] = [
            windowEntry(pid: 42, layer: 3, x: 100, y: 100, width: 900, height: 700),
            windowEntry(pid: 42, layer: 0, x: 100, y: 100, width: 900, height: 700, alpha: 0),
            windowEntry(pid: 42, layer: 0, x: 100, y: 100, width: 60, height: 40),
            windowEntry(pid: 42, layer: 0, x: 100, y: 100, width: 900, height: 40)
        ]
        XCTAssertNil(RecorderTargetWindowProbe.windowFrame(forPID: 42, in: info, primaryScreenHeight: 1080))
    }

    @MainActor
    func testWindowControllerUsesPlacementAnchorInsteadOfCentering() throws {
        defer { RecorderPlacementStore.endSession() }
        let target = CGRect(x: 1200, y: 160, width: 650, height: 760)
        RecorderPlacementStore.beginSession(targetWindowFrame: target, displays: [primary])
        let anchor = try XCTUnwrap(RecorderPlacementStore.active)

        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 1080, height: 464),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        WindowController().centerRecordingWindow(window)

        XCTAssertEqual(window.frame.minX, 16, accuracy: 0.5)
        XCTAssertEqual(window.frame.midY, anchor.display.visibleFrame.midY, accuracy: 0.5)
        XCTAssertNotEqual(window.frame.midX, primary.frame.midX, "Must not fall back to dead-center")
        window.orderOut(nil)
    }

    private func windowEntry(
        pid: Int32,
        layer: Int,
        x: CGFloat,
        y: CGFloat,
        width: CGFloat,
        height: CGFloat,
        alpha: CGFloat = 1
    ) -> [String: Any] {
        [
            kCGWindowOwnerPID as String: NSNumber(value: pid),
            kCGWindowLayer as String: NSNumber(value: layer),
            kCGWindowAlpha as String: NSNumber(value: Double(alpha)),
            kCGWindowBounds as String: [
                "X": NSNumber(value: Double(x)),
                "Y": NSNumber(value: Double(y)),
                "Width": NSNumber(value: Double(width)),
                "Height": NSNumber(value: Double(height))
            ] as [String: Any]
        ]
    }
}

import XCTest
import SwiftUI
import AppKit
@testable import Dictator

@MainActor
final class CockpitHelpWindowTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 76, width: 1920, height: 974)

    private func defaultProvider() -> (NSWindow) -> CGRect {
        { window in window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame }
    }

    func testTooltipSitsAboveSwitchAndPointsAtIt() {
        let hud = CGRect(x: 16, y: 331, width: 640, height: 284)
        let switchFrame = CGRect(x: hud.minX + 50, y: hud.minY + 88, width: 41, height: 41)
        let layout = CockpitHelpPlacement.layout(
            switchScreenFrame: switchFrame,
            hudFrame: hud,
            visibleScreenFrame: visible,
            windowSize: CGSize(width: 520, height: 220)
        )

        XCTAssertEqual(layout.arrowOffset, 50.5, accuracy: 0.01)
        XCTAssertEqual(layout.frame.minX, hud.minX, accuracy: 0.01)
        XCTAssertEqual(
            layout.frame.minY,
            switchFrame.maxY + CockpitHelpLayout.switchGap - CockpitHelpLayout.shadowPadding,
            accuracy: 0.01
        )
        XCTAssertEqual(
            layout.frame.minY + CockpitHelpLayout.shadowPadding,
            switchFrame.maxY + CockpitHelpLayout.switchGap,
            accuracy: 0.01
        )
        XCTAssertTrue(visible.contains(layout.frame))
    }

    func testTooltipIsClampedToVisibleScreenAndKeepsArrowOnCard() {
        let hudAtRight = CGRect(x: 1800, y: 600, width: 640, height: 284)
        let switchFrame = CGRect(x: hudAtRight.minX + 50, y: hudAtRight.minY + 88, width: 41, height: 41)
        let layout = CockpitHelpPlacement.layout(
            switchScreenFrame: switchFrame,
            hudFrame: hudAtRight,
            visibleScreenFrame: visible,
            windowSize: CGSize(width: 520, height: 220)
        )

        XCTAssertEqual(layout.frame.maxX, visible.maxX - CockpitHelpLayout.screenMargin, accuracy: 0.01)
        XCTAssertEqual(layout.arrowOffset, CockpitHelpLayout.cardWidth - CockpitHelpLayout.arrowEdgePadding, accuracy: 0.01)
        XCTAssertTrue(visible.contains(layout.frame))

        let hudAtTop = CGRect(x: 100, y: 880, width: 640, height: 284)
        let topLayout = CockpitHelpPlacement.layout(
            switchScreenFrame: CGRect(x: 150, y: 968, width: 41, height: 41),
            hudFrame: hudAtTop,
            visibleScreenFrame: visible,
            windowSize: CGSize(width: 520, height: 220)
        )
        XCTAssertEqual(topLayout.frame.maxY, visible.maxY - CockpitHelpLayout.screenMargin, accuracy: 0.01)
        XCTAssertTrue(visible.contains(topLayout.frame))
    }

    func testTooltipUsesNegativeOriginDisplayGeometry() {
        let secondary = CGRect(x: -1920, y: -300, width: 1920, height: 1080)
        let secondaryVisible = CGRect(x: -1920, y: -276, width: 1920, height: 1000)
        let hud = CGRect(x: -1904, y: -250, width: 640, height: 284)
        let switchFrame = CGRect(x: hud.minX + 50, y: hud.minY + 88, width: 41, height: 41)
        let layout = CockpitHelpPlacement.layout(
            switchScreenFrame: switchFrame,
            hudFrame: hud,
            visibleScreenFrame: secondaryVisible,
            windowSize: CGSize(width: 520, height: 220)
        )

        XCTAssertEqual(layout.frame.minX, -1904, accuracy: 0.01)
        XCTAssertTrue(secondaryVisible.contains(layout.frame))
        XCTAssertTrue(secondary.intersects(layout.frame))
    }

    func testPresenterShowsClickThroughTooltipAnchoredToRealSwitchFrame() async throws {
        let presenter = CockpitHelpPresenter.shared
        let parentFrame = CGRect(x: -12000, y: -12000, width: 196, height: 200)
        let syntheticVisible = CGRect(x: -12100, y: -12100, width: 1000, height: 1000)
        presenter.visibleScreenFrameProvider = { _ in syntheticVisible }
        defer {
            presenter.hideAll()
            presenter.visibleScreenFrameProvider = defaultProvider()
        }

        let window = NSWindow(
            contentRect: parentFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.level = .modalPanel
        let content = CockpitHelpBuilder.content(
            for: .suggest,
            state: CockpitHelpBuilder.State(
                visionEnabled: true,
                visionPermissionGranted: true,
                visionMutedForTarget: false,
                memoryEnabled: true,
                memoryWindowMinutes: 180,
                memoryHistoryTurns: 40,
                memoryIncludesCrossApp: false,
                memoryIncludesFieldDraft: true,
                autoModeEnabled: true,
                autoMinimumWords: 5,
                suggestEnabled: true
            )
        )
        // Local SwiftUI frame (origin top-left): x 50...90, y 20...60 inside a 196 x 200 panel.
        let localSwitchFrame = CGRect(x: 50, y: 20, width: 40, height: 40)
        let host = NSHostingView(
            rootView: HelpAnchorHarness(content: content, switchFrame: localSwitchFrame)
        )
        host.frame = CGRect(origin: .zero, size: parentFrame.size)
        window.contentView = host
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(400))

        let panel = try XCTUnwrap(NSApp.windows.first { $0 is CockpitTooltipPanel })
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(panel.ignoresMouseEvents, "Hovering/reading the tooltip must not intercept clicks")
        XCTAssertFalse(panel.canBecomeKey, "The tooltip must not take keyboard focus from dictation")
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(panel.parent === window)
        XCTAssertGreaterThanOrEqual(panel.level.rawValue, NSWindow.Level.modalPanel.rawValue)
        XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces))

        // The switch sits at AppKit screen y = -12000 + (200 - 20 - 40) = -11860, maxY -11820.
        // Preferred window x is the HUD's left edge (-12000); window bottom is switch maxY + gap - 20.
        XCTAssertEqual(panel.frame.minX, -12000, accuracy: 1)
        XCTAssertEqual(panel.frame.minY, -11832, accuracy: 1)
        XCTAssertEqual(panel.frame.width, 520, accuracy: 0.5)
        XCTAssertGreaterThan(panel.frame.height, 150)
        XCTAssertTrue(syntheticVisible.contains(panel.frame))

        // Switching to a different switch/content updates the same window and arrow placement.
        let memory = CockpitHelpBuilder.content(for: .memory, state: CockpitHelpBuilder.State(
            visionEnabled: true,
            visionPermissionGranted: true,
            visionMutedForTarget: false,
            memoryEnabled: true,
            memoryWindowMinutes: 45,
            memoryHistoryTurns: 12,
            memoryIncludesCrossApp: false,
            memoryIncludesFieldDraft: true,
            autoModeEnabled: true,
            autoMinimumWords: 5,
            suggestEnabled: true
        ))
        let updatedHost = NSHostingView(
            rootView: HelpAnchorHarness(content: memory, switchFrame: CGRect(x: 80, y: 20, width: 40, height: 40))
        )
        updatedHost.frame = CGRect(origin: .zero, size: parentFrame.size)
        window.contentView = updatedHost
        updatedHost.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        let updatedPanel = try XCTUnwrap(NSApp.windows.first { $0 is CockpitTooltipPanel })
        XCTAssertEqual(updatedPanel.frame.minX, -12000, accuracy: 1)
        XCTAssertEqual(updatedPanel.frame.minY, -11832, accuracy: 1)

        presenter.hideAll()
        XCTAssertFalse(panel.isVisible)
        window.orderOut(nil)
        window.contentView = nil
    }
}

private struct HelpAnchorHarness: View {
    let content: CockpitHelpContent?
    let switchFrame: CGRect

    var body: some View {
        Color.clear
            .frame(width: 196, height: 200)
            .background(
                CockpitHelpAnchorView(content: content, switchFrame: switchFrame)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            )
    }
}

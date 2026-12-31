import AppKit
import CoreGraphics

/// A display, captured as plain geometry so placement stays deterministic and testable.
internal struct RecorderDisplay: Equatable, Sendable {
    let frame: CGRect
    let visibleFrame: CGRect

    init(frame: CGRect, visibleFrame: CGRect) {
        self.frame = frame
        self.visibleFrame = visibleFrame
    }

    init(screen: NSScreen) {
        self.frame = screen.frame
        self.visibleFrame = screen.visibleFrame
    }
}

/// Which side of the display the HUD should hug. The HUD goes opposite the target window.
internal enum RecorderHUDEdge: Equatable, Sendable {
    case left
    case right
}

/// Resolved placement for one Dictator presentation. The target window's position is sampled once
/// when the HUD opens; later resize/stream/final states reuse this anchor instead of re-centering
/// or chasing a window that is now behind the HUD.
internal struct RecorderPlacementAnchor: Equatable, Sendable {
    let targetWindowFrame: CGRect
    let display: RecorderDisplay
    /// `nil` keeps the historical dead-center placement (target centered, spanning the whole screen,
    /// or no usable target bounds).
    let hudEdge: RecorderHUDEdge?
    let edgeInset: CGFloat

    func frame(for size: CGSize) -> CGRect {
        guard let hudEdge else {
            return RecorderWindowGeometry.centered(size: size, on: display.frame)
        }
        return RecorderWindowGeometry.edgeAlignedFrame(
            size: size,
            on: display.visibleFrame,
            edge: hudEdge,
            inset: edgeInset
        )
    }
}

internal enum RecorderPlacementResolver {
    static func anchor(
        targetWindowFrame: CGRect?,
        displays: [RecorderDisplay],
        edgeInset: CGFloat = 16
    ) -> RecorderPlacementAnchor? {
        guard let targetWindowFrame,
              targetWindowFrame.width > 0,
              targetWindowFrame.height > 0,
              let display = display(for: targetWindowFrame, among: displays) else {
            return nil
        }
        return RecorderPlacementAnchor(
            targetWindowFrame: targetWindowFrame,
            display: display,
            hudEdge: hudEdge(for: targetWindowFrame, on: display),
            edgeInset: edgeInset
        )
    }

    /// Picks the display showing most of the target window. If it straddles displays, the larger
    /// visible portion wins; if it sits outside all displays, the nearest display is used.
    static func display(for targetWindowFrame: CGRect, among displays: [RecorderDisplay]) -> RecorderDisplay? {
        guard !displays.isEmpty else { return nil }

        let intersecting = displays.compactMap { display -> (RecorderDisplay, CGFloat)? in
            let intersection = targetWindowFrame.intersection(display.frame)
            guard !intersection.isNull, !intersection.isEmpty else { return nil }
            return (display, intersection.width * intersection.height)
        }
        if let best = intersecting.max(by: { $0.1 < $1.1 }) {
            return best.0
        }

        let targetCenter = CGPoint(x: targetWindowFrame.midX, y: targetWindowFrame.midY)
        return displays.min(by: { lhs, rhs in
            squaredDistance(from: targetCenter, to: lhs.frame) < squaredDistance(from: targetCenter, to: rhs.frame)
        })
    }

    /// Target on the right half ⇒ HUD hugs the left edge. Target centered, or so wide that there is
    /// no meaningful opposite side, ⇒ keep the familiar centered placement.
    static func hudEdge(for targetWindowFrame: CGRect, on display: RecorderDisplay) -> RecorderHUDEdge? {
        guard targetWindowFrame.width < display.frame.width * 0.9 else { return nil }
        let offset = targetWindowFrame.midX - display.frame.midX
        guard abs(offset) > 1 else { return nil }
        return offset > 0 ? .left : .right
    }

    private static func squaredDistance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(max(rect.minX - point.x, 0), point.x - rect.maxX)
        let dy = max(max(rect.minY - point.y, 0), point.y - rect.maxY)
        return dx * dx + dy * dy
    }
}

extension RecorderWindowGeometry {
    /// Places the HUD flush against `edge` of the usable desktop, vertically centered and fully
    /// inside the visible frame. A small inset keeps the rounded chassis and shadow off the edge.
    static func edgeAlignedFrame(
        size: CGSize,
        on visible: CGRect,
        edge: RecorderHUDEdge,
        inset: CGFloat
    ) -> CGRect {
        let minX = visible.minX
        let maxX = max(minX, visible.maxX - size.width)
        let proposedX: CGFloat
        switch edge {
        case .left:
            proposedX = visible.minX + inset
        case .right:
            proposedX = visible.maxX - size.width - inset
        }
        let x = min(max(proposedX, minX), maxX)

        let minY = visible.minY
        let maxY = max(minY, visible.maxY - size.height)
        let y = min(max(visible.midY - size.height / 2, minY), maxY)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }
}

/// Reads the frontmost window's on-screen bounds for the app the user was dictating into.
///
/// CoreGraphics exposes window geometry without requiring a new permission; names are hidden, but
/// bounds are enough for left/right placement. This runs synchronously just before the HUD appears
/// and never feeds persisted history.
internal enum RecorderTargetWindowProbe {
    static func frontmostTargetWindowFrame() -> CGRect? {
        let myBundleID = Bundle.main.bundleIdentifier
        let targetApp: NSRunningApplication?
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.bundleIdentifier != myBundleID,
           frontmost.processIdentifier != getpid() {
            targetApp = frontmost
        } else if let stored = WindowController.storedTargetApp,
                  stored.bundleIdentifier != myBundleID,
                  stored.processIdentifier != getpid() {
            targetApp = stored
        } else {
            targetApp = nil
        }
        guard let targetApp else { return nil }

        let info = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] ?? []
        let primaryHeight = NSScreen.screens.first { $0.frame.origin == .zero }?.frame.height
            ?? NSScreen.screens.first?.frame.height
        guard let primaryHeight, primaryHeight > 0 else { return nil }
        return windowFrame(
            forPID: targetApp.processIdentifier,
            in: info,
            primaryScreenHeight: primaryHeight
        )
    }

    /// Pure parser for `CGWindowListCopyWindowInfo` output: takes the frontmost normal window of
    /// `pid` and converts CoreGraphics' top-left global coordinates to AppKit's bottom-left space.
    static func windowFrame(
        forPID pid: pid_t,
        in windowInfo: [[String: Any]],
        primaryScreenHeight: CGFloat
    ) -> CGRect? {
        for entry in windowInfo {
            guard let ownerPID = number(entry[kCGWindowOwnerPID as String]).map({ pid_t($0) }),
                  ownerPID == pid else { continue }
            let layer = number(entry[kCGWindowLayer as String]) ?? 0
            guard layer == 0 else { continue }
            if let alpha = number(entry[kCGWindowAlpha as String]), alpha <= 0.01 { continue }
            guard let bounds = entry[kCGWindowBounds as String] as? [String: Any],
                  let x = number(bounds["X"]),
                  let y = number(bounds["Y"]),
                  let width = number(bounds["Width"]),
                  let height = number(bounds["Height"]),
                  width >= 120,
                  height >= 80 else { continue }
            return CGRect(
                x: x,
                y: primaryScreenHeight - y - height,
                width: width,
                height: height
            )
        }
        return nil
    }

    private static func number(_ value: Any?) -> CGFloat? {
        if let number = value as? NSNumber { return CGFloat(number.doubleValue) }
        if let value = value as? Double { return CGFloat(value) }
        if let value = value as? Int { return CGFloat(value) }
        return nil
    }
}

/// Holds the current presentation anchor. The window lifecycle writes it on the main thread; the
/// lock keeps tests and any late SwiftUI layout update from observing a torn value.
internal enum RecorderPlacementStore {
    private static let queue = DispatchQueue(label: "com.jordiposthumus.dictator.recorderPlacement")
    private static var storedAnchor: RecorderPlacementAnchor?

    static var active: RecorderPlacementAnchor? {
        queue.sync { storedAnchor }
    }

    static func beginSessionForFrontmostTarget() {
        let targetFrame = RecorderTargetWindowProbe.frontmostTargetWindowFrame()
        beginSession(
            targetWindowFrame: targetFrame,
            displays: NSScreen.screens.map(RecorderDisplay.init(screen:))
        )
    }

    static func beginSession(targetWindowFrame: CGRect?, displays: [RecorderDisplay]) {
        let anchor = RecorderPlacementResolver.anchor(
            targetWindowFrame: targetWindowFrame,
            displays: displays
        )
        queue.sync { storedAnchor = anchor }
    }

    static func endSession() {
        queue.sync { storedAnchor = nil }
    }
}

import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

/// Ephemeral in-memory JPEG snapshot of the user's single focused window.
/// Intentionally NOT `Codable` so raw pixel bytes can never be persisted to disk or Flight Logs.
internal struct ActiveWindowSnapshot: Equatable, Sendable {
    let jpegData: Data
    let width: Int
    let height: Int
    let windowTitle: String?

    var sizeKB: Int {
        max(1, (jpegData.count + 512) / 1024)
    }

    var dataURI: String {
        "data:image/jpeg;base64,\(jpegData.base64EncodedString())"
    }
}

/// Captures only the single focused window of the active target application in RAM (`<= 1344 px` JPEG, ~120–260 KB),
/// excluding notifications, other monitors, background apps, Dictator's own HUD, and sensitive/blocked windows.
internal enum ActiveWindowSnapshotter {
    static let maxLongEdgePixels: Int = 1344
    static let jpegCompressionQuality: CGFloat = 0.72

    static func hasPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    static func requestPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    static func captureFocusedWindow(for target: DictationTarget?) async -> ActiveWindowSnapshot? {
        guard let target,
              let targetPID = target.processID,
              targetPID > 0,
              targetPID != ProcessInfo.processInfo.processIdentifier else {
            return nil
        }

        // Hard safety gate: never snapshot password fields, credential vaults, `.env` tabs, or personal chats.
        guard !SensitiveContextPolicy.shouldMuteVisualAndFieldScrape(for: target) else {
            return nil
        }

        // Never trigger a blocking system permission dialog mid-dictation; silently run text-only if ungranted.
        guard hasPermission() else {
            return nil
        }

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let candidateWindows = content.windows.filter { win in
                guard win.owningApplication?.processID == targetPID else { return false }
                guard win.isOnScreen, win.windowLayer == 0 else { return false }
                return win.frame.width >= 120 && win.frame.height >= 80
            }

            guard let chosen = selectBestWindow(
                from: candidateWindows,
                matchingWindowID: target.windowID,
                matchingTitle: target.windowTitle
            ) else {
                return nil
            }

            let dims = scaledDimensions(width: chosen.frame.width, height: chosen.frame.height, maxLongEdge: maxLongEdgePixels)
            let filter = SCContentFilter(desktopIndependentWindow: chosen)
            let config = SCStreamConfiguration()
            config.width = dims.width
            config.height = dims.height
            config.showsCursor = false
            config.scalesToFit = true

            let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            guard let jpeg = encodeJPEG(cgImage: cgImage, quality: jpegCompressionQuality) else {
                return nil
            }

            return ActiveWindowSnapshot(
                jpegData: jpeg,
                width: cgImage.width,
                height: cgImage.height,
                windowTitle: chosen.title
            )
        } catch {
            return nil
        }
    }

    static func scaledDimensions(width: CGFloat, height: CGFloat, maxLongEdge: Int = maxLongEdgePixels) -> (width: Int, height: Int) {
        let safeW = max(64.0, Double(width))
        let safeH = max(64.0, Double(height))
        let longest = max(safeW, safeH)
        let scale = min(1.0, Double(maxLongEdge) / longest)
        let outW = max(64, Int((safeW * scale).rounded()))
        let outH = max(64, Int((safeH * scale).rounded()))
        return (outW, outH)
    }

    static func encodeJPEG(cgImage: CGImage, quality: CGFloat = jpegCompressionQuality) -> Data? {
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
    }

    private static func selectBestWindow(
        from windows: [SCWindow],
        matchingWindowID: UInt32?,
        matchingTitle: String?
    ) -> SCWindow? {
        guard !windows.isEmpty else { return nil }
        if let wid = matchingWindowID, wid > 0,
           let exactWindow = windows.first(where: { $0.windowID == wid }) {
            return exactWindow
        }
        if let want = matchingTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !want.isEmpty {
            if let exact = windows.first(where: { ($0.title ?? "").caseInsensitiveCompare(want) == .orderedSame }) {
                return exact
            }
            if let prefixMatch = windows.first(where: {
                let wt = ($0.title ?? "").lowercased()
                let needle = want.lowercased().replacingOccurrences(of: "…", with: "")
                return !needle.isEmpty && (wt.contains(needle) || needle.contains(wt)) && !wt.isEmpty
            }) {
                return prefixMatch
            }
        }
        // `SCShareableContent` returns on-screen windows front-to-back; pick the frontmost normal window.
        return windows.first
    }
}

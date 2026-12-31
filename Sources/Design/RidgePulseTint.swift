import Foundation
import SwiftUI

/// A calm, cool color drift for the travelling ridge pulses.
///
/// Each pulse keeps a stable seed and sweeps gently between sea-glass aqua, glacier cyan, and
/// soft periwinkle as it moves along its route. Hue variation is kept inside a narrow cool band
/// so the cortex feels alive without turning into a rainbow. The hot core carries a hint of the
/// same hue, while the wider halo carries the stronger tint.
internal enum RidgePulseTint {
    static let hueCenter = 0.53
    static let hueAmplitude = 0.08
    static let hueCyclesPerTraversal = 0.85
    static let haloOpacitySaturation = 0.66
    static let coreSaturation = 0.16

    /// Deterministic per-pulse phase offset so simultaneous blobs do not color-sync.
    static func seed(routeIndex: Int, lane: Int) -> Double {
        let raw = Double(routeIndex) * 0.23 + Double(lane) * 0.47
        return raw - floor(raw)
    }

    static func hue(progress: Double, seed: Double) -> Double {
        let phase = progress * hueCyclesPerTraversal + seed
        return hueCenter + hueAmplitude * sin(2 * Double.pi * phase)
    }

    static func halo(progress: Double, seed: Double, opacity: Double) -> Color {
        Color(
            hue: hue(progress: progress, seed: seed),
            saturation: haloOpacitySaturation,
            brightness: 1.0,
            opacity: opacity
        )
    }

    static func core(progress: Double, seed: Double, opacity: Double) -> Color {
        Color(
            hue: hue(progress: progress, seed: seed),
            saturation: coreSaturation,
            brightness: 1.0,
            opacity: opacity
        )
    }
}

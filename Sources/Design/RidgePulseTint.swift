import Foundation
import SwiftUI

/// A compact sRGB color value used by the travelling ridge pulses.
internal struct RidgePulseColor: Equatable {
    let red: Double
    let green: Double
    let blue: Double

    static let white = RidgePulseColor(red: 1, green: 1, blue: 1)

    func mixed(with other: RidgePulseColor, amount: Double) -> RidgePulseColor {
        let t = min(1, max(0, amount))
        return RidgePulseColor(
            red: red + (other.red - red) * t,
            green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t
        )
    }

    func color(opacity: Double) -> Color {
        Color(red: red, green: green, blue: blue, opacity: opacity)
    }
}

/// Gentle color and electric shimmer for the travelling ridge pulses.
///
/// Each pulse keeps a stable seed and moves slowly around a compact five-note palette: sea-glass
/// mint, glacier cyan, soft periwinkle, warm coral, and amber gold. Warm coral and amber sit inside
/// the cool body, limited to two notes so the drift stays lively without turning into a rainbow.
/// The hot core is the current palette color mixed mostly to white, while the wider halo carries
/// the stronger tint.
internal enum RidgePulseTint {
    /// Palette stops laid out around a slow warm/cool loop.
    static let palette: [RidgePulseColor] = [
        RidgePulseColor(red: 0.33, green: 0.92, blue: 0.80), // sea-glass mint
        RidgePulseColor(red: 0.34, green: 0.84, blue: 1.00), // glacier cyan
        RidgePulseColor(red: 0.62, green: 0.71, blue: 1.00), // soft periwinkle
        RidgePulseColor(red: 1.00, green: 0.57, blue: 0.43), // warm coral
        RidgePulseColor(red: 1.00, green: 0.79, blue: 0.36)  // amber gold
    ]

    /// How far a pulse advances around the palette during one end-to-end traversal.
    static let paletteCyclesPerTraversal = 0.52
    /// White-hot core retains a faint wash of its current palette color.
    static let coreWhiteMix = 0.72
    /// Electrical halo throb, gently quickened by the integrated token clock.
    static let shimmerRadiansPerSecond = 11.0

    /// Deterministic per-pulse phase offset so simultaneous blobs do not color-sync.
    static func seed(journeyIndex: Int, lane: Int) -> Double {
        let raw = Double(journeyIndex) * 0.23 + Double(lane) * 0.47
        return raw - floor(raw)
    }

    static func phase(progress: Double, seed: Double) -> Double {
        let raw = progress * paletteCyclesPerTraversal + seed
        return raw - floor(raw)
    }

    static func tint(progress: Double, seed: Double) -> RidgePulseColor {
        let count = palette.count
        let position = phase(progress: progress, seed: seed) * Double(count)
        let lowerIndex = Int(position) % count
        let upperIndex = (lowerIndex + 1) % count
        let fraction = position - floor(position)
        return palette[lowerIndex].mixed(with: palette[upperIndex], amount: fraction)
    }

    static func coreTint(progress: Double, seed: Double) -> RidgePulseColor {
        tint(progress: progress, seed: seed).mixed(with: .white, amount: coreWhiteMix)
    }

    static func halo(progress: Double, seed: Double, opacity: Double) -> Color {
        tint(progress: progress, seed: seed).color(opacity: opacity)
    }

    static func core(progress: Double, seed: Double, opacity: Double) -> Color {
        coreTint(progress: progress, seed: seed).color(opacity: opacity)
    }

    /// A bounded 0...1 shimmer used to add a small electric throb to halo size and brightness.
    static func electricity(clock: Double, seed: Double) -> Double {
        let phase = clock * shimmerRadiansPerSecond + seed * 12.0
        return 0.5 + 0.5 * sin(phase)
    }
}

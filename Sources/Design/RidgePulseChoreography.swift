import CoreGraphics
import Foundation

/// Motion schedule for the six ridge pulse journeys.
///
/// The three full-length journeys carry one calm lane each. Each extended inner journey carries
/// two staggered lanes so its short inner curl is crossed near the start and again roughly three
/// seconds later, instead of being visited only once per long loop.
internal enum RidgePulseChoreography {
    static let impulsesPerJourney = [1, 1, 1, 2, 2, 2]
    /// Base lanes ride in mid-flight at launch; extended lanes start at their inner fold terminals.
    static let phaseOffsets: [Double] = [1.70, 3.10, 1.85, 0.0, 0.0, 0.0]
    static let travelSpeed = 160.0
    static let tailSteps = 14
    static let maximumTailFraction: CGFloat = 0.26
    static let maximumTailLength: CGFloat = 42.0
    /// Extended journeys reach full brightness while still on the inner curl and hold it around the host.
    static let extendedRampFraction = 0.08
    static let extendedFadeFraction = 0.12

    /// Journeys that were extended past their short inner curl onto a host ridge, derived from the
    /// topology instead of hard-coded indices so a regenerated glyph cannot silently mis-map.
    static let extendedJourneyIndices: Set<Int> = Set(
        BrainRidgeTopology.pulseJourneys.indices.filter { index in
            index < BrainRidgeTopology.routes.count
                && BrainRidgeTopology.pulseJourneys[index] != BrainRidgeTopology.routes[index]
        }
    )

    static func isExtendedJourney(_ index: Int) -> Bool {
        extendedJourneyIndices.contains(index)
    }

    static func impulseCount(forJourney index: Int) -> Int {
        impulsesPerJourney[index % impulsesPerJourney.count]
    }

    static func phaseOffset(forJourney index: Int) -> Double {
        phaseOffsets[index % phaseOffsets.count]
    }

    /// Base routes keep their smooth sine fade. Extended journeys ramp in quickly at the inner
    /// terminal, stay bright through the inner curl and host, then fade out at the host's end.
    static func envelope(progress: Double, journeyIndex: Int) -> Double {
        let clamped = min(1, max(0, progress))
        guard clamped > 0, clamped < 1 else { return 0 }
        if !isExtendedJourney(journeyIndex) {
            return sin(Double.pi * clamped)
        }
        let ramp = smoothstep(min(1, clamped / extendedRampFraction))
        let fade = smoothstep(min(1, (1 - clamped) / extendedFadeFraction))
        return ramp * fade
    }

    private static func smoothstep(_ value: Double) -> Double {
        value * value * (3 - 2 * value)
    }
}

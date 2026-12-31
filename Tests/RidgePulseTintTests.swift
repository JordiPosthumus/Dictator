import XCTest
@testable import Dictator

final class RidgePulseTintTests: XCTestCase {
    private var activePulses: [(journeyIndex: Int, lane: Int)] {
        RidgePulseChoreography.impulsesPerJourney.enumerated().flatMap { journeyIndex, count in
            (0..<count).map { lane in (journeyIndex: journeyIndex, lane: lane) }
        }
    }

    func testPaletteMixesWarmAndCoolShades() {
        let palette = RidgePulseTint.palette
        XCTAssertGreaterThanOrEqual(palette.count, 5)

        for color in palette {
            for channel in [color.red, color.green, color.blue] {
                XCTAssertGreaterThanOrEqual(channel, 0)
                XCTAssertLessThanOrEqual(channel, 1)
            }
        }

        let warm = palette.filter { $0.red > $0.blue + 0.25 }
        let cool = palette.filter { $0.blue > $0.red + 0.20 }
        XCTAssertGreaterThanOrEqual(warm.count, 2, "The loop should include a few warm shades")
        XCTAssertGreaterThanOrEqual(cool.count, 3, "The palette should keep a strong cool body")
    }

    func testActivePulsesAlwaysMixWarmAndCoolGlows() {
        for step in 0...100 {
            let progress = Double(step) / 100
            let colors = activePulses.map { pulse in
                RidgePulseTint.tint(
                    progress: progress,
                    seed: RidgePulseTint.seed(journeyIndex: pulse.journeyIndex, lane: pulse.lane)
                )
            }
            XCTAssertTrue(
                colors.contains { $0.red > $0.blue + 0.25 },
                "At progress \(progress) the active blobs should include a warm glow"
            )
            XCTAssertTrue(
                colors.contains { $0.blue > $0.red + 0.20 },
                "At progress \(progress) the active blobs should still include a cool glow"
            )
        }
    }

    func testPulseColorsDriftGentlyAndVisiblyAcrossTheirRoute() {
        for journeyIndex in 0..<BrainRidgeTopology.routes.count {
            for lane in 0..<2 {
                let seed = RidgePulseTint.seed(journeyIndex: journeyIndex, lane: lane)
                let samples = (0...120).map { step in
                    RidgePulseTint.tint(progress: Double(step) / 120, seed: seed)
                }
                let maxStepDelta = zip(samples, samples.dropFirst())
                    .map { channelDelta($0, $1) }
                    .max() ?? 0
                let span = samples
                    .map { channelDelta($0, samples[0]) }
                    .max() ?? 0
                let endpointDelta = channelDelta(samples[0], samples[120])

                XCTAssertLessThan(maxStepDelta, 0.02, "Color must shift smoothly frame to frame")
                XCTAssertGreaterThan(span, 0.30, "The blob should visibly change color during a traversal")
                XCTAssertGreaterThan(endpointDelta, 0.15, "A traversal should not return to its starting color")
            }
        }
    }

    func testCoreIsTintedWhiteHotWhileHaloCarriesThePalette() {
        for journeyIndex in 0..<BrainRidgeTopology.routes.count {
            let seed = RidgePulseTint.seed(journeyIndex: journeyIndex, lane: 0)
            for progress in [0.15, 0.5, 0.85] {
                let halo = RidgePulseTint.tint(progress: progress, seed: seed)
                let core = RidgePulseTint.coreTint(progress: progress, seed: seed)

                XCTAssertGreaterThanOrEqual(core.red, halo.red)
                XCTAssertGreaterThanOrEqual(core.green, halo.green)
                XCTAssertGreaterThanOrEqual(core.blue, halo.blue)
                XCTAssertGreaterThan(
                    (core.red + core.green + core.blue) / 3,
                    (halo.red + halo.green + halo.blue) / 3 + 0.15,
                    "The hot core must stay mostly white"
                )
            }
        }
    }

    func testElectricShimmerIsBoundedSmoothAndOutOfPhase() {
        var previous: Double?
        var minimum = 1.0
        var maximum = 0.0
        var maxStep = 0.0

        for step in 0...360 {
            let value = RidgePulseTint.electricity(clock: Double(step) / 120, seed: 0.37)
            minimum = min(minimum, value)
            maximum = max(maximum, value)
            if let previous {
                maxStep = max(maxStep, abs(value - previous))
            }
            previous = value
        }

        XCTAssertGreaterThanOrEqual(minimum, 0)
        XCTAssertLessThanOrEqual(maximum, 1)
        XCTAssertGreaterThan(maximum - minimum, 0.95)
        XCTAssertLessThan(maxStep, 0.06, "The electric throb must stay gentle at 120 Hz")
        XCTAssertNotEqual(
            RidgePulseTint.electricity(clock: 1.25, seed: 0.23),
            RidgePulseTint.electricity(clock: 1.25, seed: 0.70)
        )
    }

    func testSimultaneousBlobsHaveDistinctTintPhases() {
        var seeds: Set<Int> = []
        for journeyIndex in 0..<BrainRidgeTopology.routes.count {
            for lane in 0..<2 {
                let seed = RidgePulseTint.seed(journeyIndex: journeyIndex, lane: lane)
                seeds.insert(Int((seed * 100).rounded()))
            }
        }
        XCTAssertGreaterThanOrEqual(seeds.count, 6, "Blobs should not all pulse in the same color")
    }

    private func channelDelta(_ lhs: RidgePulseColor, _ rhs: RidgePulseColor) -> Double {
        max(
            abs(lhs.red - rhs.red),
            max(abs(lhs.green - rhs.green), abs(lhs.blue - rhs.blue))
        )
    }
}

import XCTest
@testable import Dictator

final class RidgePulseTintTests: XCTestCase {
    func testPulseHuesStayInsideTheCoolBand() {
        let lower = RidgePulseTint.hueCenter - RidgePulseTint.hueAmplitude
        let upper = RidgePulseTint.hueCenter + RidgePulseTint.hueAmplitude

        for routeIndex in 0..<BrainRidgeTopology.routes.count {
            for lane in 0..<2 {
                let seed = RidgePulseTint.seed(routeIndex: routeIndex, lane: lane)
                XCTAssertGreaterThanOrEqual(seed, 0)
                XCTAssertLessThan(seed, 1)

                for step in 0...100 {
                    let progress = Double(step) / 100
                    let hue = RidgePulseTint.hue(progress: progress, seed: seed)
                    XCTAssertGreaterThanOrEqual(hue, lower, "Hue fell below the calm cool band")
                    XCTAssertLessThanOrEqual(hue, upper, "Hue rose above the calm cool band")
                }
            }
        }
    }

    func testPulseHueDriftsGentlyAndVisiblyAcrossItsRoute() {
        let seed = RidgePulseTint.seed(routeIndex: 0, lane: 0)
        let samples = (0...120).map { step in
            RidgePulseTint.hue(progress: Double(step) / 120, seed: seed)
        }
        let maxStepDelta = zip(samples, samples.dropFirst())
            .map { abs($1 - $0) }
            .max() ?? 0
        let totalDrift = (samples.max() ?? 0) - (samples.min() ?? 0)

        XCTAssertLessThan(maxStepDelta, 0.006, "Color must shift smoothly frame to frame")
        XCTAssertGreaterThan(totalDrift, 0.1, "The blob should visibly change color during a traversal")
    }

    func testSimultaneousBlobsHaveDistinctTintPhases() {
        var seeds: Set<Int> = []
        for routeIndex in 0..<BrainRidgeTopology.routes.count {
            for lane in 0..<2 {
                let seed = RidgePulseTint.seed(routeIndex: routeIndex, lane: lane)
                seeds.insert(Int((seed * 100).rounded()))
            }
        }
        XCTAssertGreaterThanOrEqual(seeds.count, 6, "Blobs should not all pulse in the same color")
    }
}

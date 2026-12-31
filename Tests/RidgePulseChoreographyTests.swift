import XCTest
@testable import Dictator

final class RidgePulseChoreographyTests: XCTestCase {
    func testEveryJourneyHasAScheduledLaneAndInnerFoldsGetTwo() {
        let journeyCount = BrainRidgeTopology.pulseJourneys.count
        XCTAssertEqual(RidgePulseChoreography.impulsesPerJourney.count, journeyCount)
        XCTAssertEqual(RidgePulseChoreography.phaseOffsets.count, journeyCount)
        XCTAssertEqual(RidgePulseChoreography.impulsesPerJourney.reduce(0, +), 9)

        for index in 0..<journeyCount {
            XCTAssertGreaterThanOrEqual(RidgePulseChoreography.impulseCount(forJourney: index), 1)
            XCTAssertTrue(RidgePulseChoreography.phaseOffset(forJourney: index).isFinite)
        }
        for index in 3..<journeyCount {
            XCTAssertEqual(
                RidgePulseChoreography.impulseCount(forJourney: index),
                2,
                "Each extended inner journey should cross its curl twice per loop"
            )
        }
    }

    func testExtendedLanesAreBrightAcrossTheirInnerFold() {
        let choreography = RidgePulseChoreography.self
        for index in 3..<BrainRidgeTopology.pulseJourneys.count {
            XCTAssertEqual(choreography.envelope(progress: 0, journeyIndex: index), 0, accuracy: 0.0001)
            XCTAssertEqual(choreography.envelope(progress: 1, journeyIndex: index), 0, accuracy: 0.0001)
            XCTAssertEqual(
                choreography.envelope(progress: choreography.extendedRampFraction, journeyIndex: index),
                1,
                accuracy: 0.0001
            )
            XCTAssertEqual(
                choreography.envelope(progress: 1 - choreography.extendedFadeFraction, journeyIndex: index),
                1,
                accuracy: 0.0001
            )

            let innerFraction = Double(
                BrainRidgeTopology.routes[index].length / BrainRidgeTopology.pulseJourneys[index].length
            )
            XCTAssertGreaterThan(
                choreography.envelope(progress: innerFraction, journeyIndex: index),
                0.95,
                "The glow should be bright by the time an inner pulse reaches its junction"
            )
        }
    }

    func testBaseLanesKeepTheirCalmSineEnvelope() {
        let choreography = RidgePulseChoreography.self
        for index in 0..<3 {
            XCTAssertEqual(choreography.envelope(progress: 0, journeyIndex: index), 0, accuracy: 0.0001)
            XCTAssertEqual(choreography.envelope(progress: 1, journeyIndex: index), 0, accuracy: 0.0001)
            XCTAssertEqual(choreography.envelope(progress: 0.5, journeyIndex: index), 1, accuracy: 0.0001)
            XCTAssertGreaterThan(choreography.envelope(progress: 0.25, journeyIndex: index), 0)
        }
    }

    func testExtendedLanesStartOnTheirInnerTerminals() {
        for index in 3..<BrainRidgeTopology.pulseJourneys.count {
            XCTAssertEqual(
                RidgePulseChoreography.phaseOffset(forJourney: index),
                0,
                "An extended journey's first lane should begin at its inner terminal"
            )
            let journey = BrainRidgeTopology.pulseJourneys[index]
            let short = BrainRidgeTopology.routes[index]
            XCTAssertEqual(
                RidgePulseChoreography.impulseCount(forJourney: index),
                2,
                "The half-loop lane stagger only applies when two lanes are scheduled for \(journey.startNode)"
            )
            XCTAssertLessThan(short.length, journey.length)
        }
    }
}

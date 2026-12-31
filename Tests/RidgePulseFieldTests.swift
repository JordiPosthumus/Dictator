import XCTest
@testable import Dictator

final class RidgePulseFieldTests: XCTestCase {
    private let frame = 1.0 / 60.0

    func testArcTracksMatchJourneyGeometry() {
        for (index, track) in RidgePulseField.tracks.enumerated() {
            let journey = BrainRidgeTopology.pulseJourneys[index]
            XCTAssertEqual(track.length, Double(journey.length), accuracy: 0.6)
            XCTAssertEqual(track.point(atArc: 0), journey.points.first)
            XCTAssertEqual(track.point(atArc: track.length), journey.points.last)
            XCTAssertGreaterThanOrEqual(RidgePulseField.crossings[index].count, 2, "Each ridge should touch its end nodes")
        }
    }

    func testFirstFrameIsAlreadyAlive() {
        let field = RidgePulseField(seed: 7)
        let snapshot = field.step(clock: 100, energy: 0.2)
        XCTAssertGreaterThanOrEqual(snapshot.pulses.count, 3)
    }

    func testImpulsesGlideWithoutLeapingAndStayInsideTheGlyph() {
        let field = RidgePulseField(seed: 42)
        var clock = 1_000.0
        var previous: [Int: CGPoint] = [:]
        let bounds = CGRect(origin: .zero, size: BrainRidgeTopology.viewBoxSize)

        for frameIndex in 0..<1_800 {
            clock += frame
            let energy = frameIndex % 240 < 120 ? 0.85 : 0.15
            let snapshot = field.step(clock: clock, energy: energy)
            XCTAssertLessThanOrEqual(snapshot.pulses.count, RidgePulseField.hardPulseCap)
            XCTAssertLessThanOrEqual(snapshot.sparks.count, RidgePulseField.sparkCap)

            var current: [Int: CGPoint] = [:]
            for pulse in snapshot.pulses {
                guard let head = RidgePulseField.position(of: pulse) else { continue }
                XCTAssertTrue(bounds.contains(head))
                if let last = previous[pulse.id] {
                    XCTAssertLessThan(hypot(head.x - last.x, head.y - last.y), 6.5, "An impulse must never jump")
                }
                let envelope = RidgePulseField.envelope(of: pulse)
                XCTAssertGreaterThanOrEqual(envelope, 0)
                XCTAssertLessThanOrEqual(envelope, 1)
                current[pulse.id] = head
            }
            for charge in snapshot.nodeCharge {
                XCTAssertGreaterThanOrEqual(charge, 0)
                XCTAssertLessThanOrEqual(charge, 1.4)
            }
            previous = current
        }
    }

    func testFieldBranchesCascadesAndSparks() {
        let field = RidgePulseField(seed: 2026)
        var clock = 0.0
        var sawCascade = false
        var sawBranch = false
        var sawSpark = false
        var firedNodes = Set<Int>()

        for _ in 0..<2_400 {
            clock += frame
            let snapshot = field.step(clock: clock, energy: 0.7)
            for pulse in snapshot.pulses where pulse.generation > 0 {
                if pulse.fadesIn { sawBranch = true } else { sawCascade = true }
                XCTAssertNotNil(pulse.lead, "Children trail back along their parent ridge")
            }
            sawSpark = sawSpark || !snapshot.sparks.isEmpty
            for (index, charge) in snapshot.nodeCharge.enumerated() where charge > 0.2 {
                firedNodes.insert(index)
            }
        }

        XCTAssertTrue(sawCascade, "Impulses should sometimes flow on through a junction")
        XCTAssertTrue(sawBranch, "Impulses should sometimes split at a junction")
        XCTAssertTrue(sawSpark)
        XCTAssertGreaterThanOrEqual(firedNodes.count, 6, "Activity should spread across the brain")
    }

    func testCascadingChildEntersAtTheParentsHeadWithItsColor() {
        let field = RidgePulseField(seed: 99)
        var clock = 0.0
        var lastByID: [Int: RidgePulseField.Pulse] = [:]

        for _ in 0..<3_000 {
            clock += frame
            let snapshot = field.step(clock: clock, energy: 0.8)
            for pulse in snapshot.pulses where pulse.generation > 0 && !pulse.fadesIn && pulse.traveled < 8 {
                let lead = try? XCTUnwrap(pulse.lead)
                guard let lead else { continue }
                let parentEnd = RidgePulseField.tracks[lead.track].point(atArc: lead.arc)
                let childStart = RidgePulseField.tracks[pulse.track].point(atArc: pulse.entry)
                XCTAssertLessThan(hypot(parentEnd.x - childStart.x, parentEnd.y - childStart.y), 10)
                XCTAssertEqual(RidgePulseField.envelope(of: pulse), pow(0.86, Double(pulse.generation)), accuracy: 0.0001)
            }
            lastByID = Dictionary(uniqueKeysWithValues: snapshot.pulses.map { ($0.id, $0) })
        }
        XCTAssertFalse(lastByID.isEmpty)
    }

    func testDifferentSessionsLookDifferent() {
        func heads(seed: UInt64) -> [CGPoint] {
            let field = RidgePulseField(seed: seed)
            var clock = 0.0
            var snapshot = field.step(clock: clock, energy: 0.5)
            for _ in 0..<180 {
                clock += frame
                snapshot = field.step(clock: clock, energy: 0.5)
            }
            return snapshot.pulses.compactMap { RidgePulseField.position(of: $0) }
        }
        XCTAssertNotEqual(heads(seed: 1), heads(seed: 2))
        XCTAssertEqual(heads(seed: 5), heads(seed: 5), "A fixed seed must stay reproducible for tests")
    }
}

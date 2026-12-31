import XCTest
@testable import Dictator

final class BrainPulseJourneyTests: XCTestCase {
    func testShortInnerFoldsContinueOntoAValidatedHostRidge() throws {
        let journeys = BrainRidgeTopology.pulseJourneys
        let routes = BrainRidgeTopology.routes
        XCTAssertEqual(journeys.count, routes.count)

        for index in 0..<3 {
            XCTAssertEqual(journeys[index], routes[index], "Host journeys should remain unchanged")
        }

        for index in 3..<routes.count {
            let short = routes[index]
            let journey = journeys[index]
            let extensionPoints = Array(journey.points.dropFirst(short.points.count))

            XCTAssertEqual(journey.startNode, short.startNode)
            XCTAssertEqual(Array(journey.points.prefix(short.points.count)), short.points)
            XCTAssertGreaterThan(journey.length, short.length * 4.5)
            XCTAssertGreaterThan(extensionPoints.count, 100)
            XCTAssertGreaterThan(polylineLength(extensionPoints), 200)
            XCTAssertLessThan(journey.length, 850)

            let junction = try XCTUnwrap(short.points.last)
            let attachment = try XCTUnwrap(extensionPoints.first)
            XCTAssertLessThan(
                distance(junction, attachment),
                2.0,
                "The extended journey must connect at the short fold's junction"
            )

            let hostCandidates = routes.filter { host in
                extensionPoints.allSatisfy { host.points.contains($0) }
            }
            XCTAssertEqual(
                hostCandidates.count,
                1,
                "The continuation should follow exactly one validated host ridge"
            )
        }
    }

    func testPulseJourneysStayContinuousInsideGlyphAndEndOnNodes() throws {
        let nodesByID = Dictionary(uniqueKeysWithValues: BrainRidgeTopology.nodes.map { ($0.id, $0) })
        let bounds = CGRect(origin: .zero, size: BrainRidgeTopology.viewBoxSize)

        for journey in BrainRidgeTopology.pulseJourneys {
            XCTAssertGreaterThan(journey.points.count, 10)
            let startNode = try XCTUnwrap(nodesByID[journey.startNode])
            let endNode = try XCTUnwrap(nodesByID[journey.endNode])
            let first = try XCTUnwrap(journey.points.first)
            let last = try XCTUnwrap(journey.points.last)
            XCTAssertEqual(first.x, startNode.position.x, accuracy: 0.02)
            XCTAssertEqual(first.y, startNode.position.y, accuracy: 0.02)
            XCTAssertEqual(last.x, endNode.position.x, accuracy: 0.02)
            XCTAssertEqual(last.y, endNode.position.y, accuracy: 0.02)

            for point in journey.points {
                XCTAssertTrue(bounds.contains(point), "Pulse journey escaped the glyph viewBox")
            }

            let steps = zip(journey.points, journey.points.dropFirst()).map { distance($0, $1) }
            let maxStep = steps.max() ?? 0
            let minStep = steps.min() ?? 0
            XCTAssertLessThan(maxStep, 2.7, "A pulse must not jump across a fold")
            XCTAssertGreaterThan(minStep, 0.25, "Journeys should not contain duplicate sample points")
            XCTAssertEqual(
                journey.length,
                steps.reduce(CGFloat.zero, +),
                accuracy: 0.55,
                "Journey length must match its sampled polyline"
            )
        }
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    private func polylineLength(_ points: [CGPoint]) -> CGFloat {
        zip(points, points.dropFirst()).reduce(CGFloat.zero) { total, pair in
            total + distance(pair.0, pair.1)
        }
    }
}

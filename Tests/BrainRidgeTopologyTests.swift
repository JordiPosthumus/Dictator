import XCTest
@testable import Dictator

final class BrainRidgeTopologyTests: XCTestCase {
    func testRidgeGraphConnectsOnlyKnownNodes() throws {
        let nodesByID = Dictionary(uniqueKeysWithValues: BrainRidgeTopology.nodes.map { ($0.id, $0) })
        XCTAssertEqual(BrainRidgeTopology.routes.count, 6)
        XCTAssertEqual(nodesByID.count, 12)

        for route in BrainRidgeTopology.routes {
            XCTAssertNotNil(nodesByID[route.startNode], "Route starts at an unknown ridge node")
            XCTAssertNotNil(nodesByID[route.endNode], "Route ends at an unknown ridge node")
            let startNode = try XCTUnwrap(nodesByID[route.startNode])
            let endNode = try XCTUnwrap(nodesByID[route.endNode])
            let first = try XCTUnwrap(route.points.first)
            let last = try XCTUnwrap(route.points.last)
            XCTAssertEqual(first.x, startNode.position.x, accuracy: 0.02)
            XCTAssertEqual(first.y, startNode.position.y, accuracy: 0.02)
            XCTAssertEqual(last.x, endNode.position.x, accuracy: 0.02)
            XCTAssertEqual(last.y, endNode.position.y, accuracy: 0.02)
        }
    }

    func testEveryRoundedFoldTerminalAnchorsARoute() {
        let terminals = BrainRidgeTopology.nodes.filter(\.isTerminal)
        XCTAssertEqual(terminals.count, 5)
        for terminal in terminals {
            let nearStart = BrainRidgeTopology.routes.contains { route in
                guard let start = route.points.first else { return false }
                return hypot(start.x - terminal.position.x, start.y - terminal.position.y) < 0.05
            }
            XCTAssertTrue(nearStart, "Terminal \(terminal.id) should be the origin of a ridge impulse")
        }
    }

    func testRouteSamplesStayInsideGlyphViewBox() {
        let bounds = CGRect(origin: .zero, size: BrainRidgeTopology.viewBoxSize)
        for route in BrainRidgeTopology.routes {
            XCTAssertGreaterThan(route.points.count, 10)
            for point in route.points {
                XCTAssertTrue(bounds.contains(point), "Ridge sample \(point) escaped the glyph viewBox")
            }

            let measuredLength = zip(route.points, route.points.dropFirst()).reduce(CGFloat.zero) { total, pair in
                total + hypot(pair.1.x - pair.0.x, pair.1.y - pair.0.y)
            }
            // Export samples are rounded to 0.01 viewBox units, so allow 0.5 units of accumulated rounding.
            XCTAssertEqual(route.length, measuredLength, accuracy: 0.5, "Route length must match its sampled polyline")
        }
    }

    func testGlyphDrawnRectTracksTheRenderedImageAspect() throws {
        let container = CGSize(width: 400, height: 300)
        let rect = FrozenBrainGlyph.drawnRect(in: container, pointSize: 192)
        let frame = FrozenBrainGlyph.frameSize(for: 192)

        XCTAssertEqual(rect.midX, container.width * 0.5, accuracy: 0.001)
        XCTAssertEqual(rect.midY, container.height * 0.5, accuracy: 0.001)
        XCTAssertEqual(rect.width / rect.height, 669.0 / 562.0, accuracy: 0.001)
        XCTAssertLessThanOrEqual(rect.width, frame.width + 0.001)
        XCTAssertLessThanOrEqual(rect.height, frame.height + 0.001)
    }
}

import CoreGraphics

extension BrainRidgeTopology {
    /// Six complete visual pulse journeys used by the thinking overlay.
    ///
    /// Routes 3–5 are short inner curls that end at a junction on a longer host fold. Each journey
    /// keeps the full short curl and then continues along the host's remaining arm, so pulses from
    /// the inner folds travel around the brain instead of crawling across only a tiny stretch.
    /// The underlying `routes` remain untouched so the static ridge spines and topology stay exact.
    static let pulseJourneys: [Route] = makePulseJourneys()

    private static let shortFoldContinuations: [(short: Int, host: Int)] = [
        (short: 3, host: 2),
        (short: 4, host: 1),
        (short: 5, host: 0)
    ]

    private static func makePulseJourneys() -> [Route] {
        var journeys = routes
        for (shortIndex, hostIndex) in shortFoldContinuations {
            let short = routes[shortIndex]
            let host = routes[hostIndex]
            guard let junction = short.points.last, !host.points.isEmpty else { continue }

            let attachIndex = host.points.indices.min { lhs, rhs in
                squaredDistance(host.points[lhs], junction)
                    < squaredDistance(host.points[rhs], junction)
            } ?? host.points.count - 1

            let points = short.points + host.points[attachIndex...]
            journeys[shortIndex] = Route(
                startNode: short.startNode,
                endNode: host.endNode,
                points: points,
                length: polylineLength(points)
            )
        }
        return journeys
    }

    private static func squaredDistance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = a.x - b.x
        let dy = a.y - b.y
        return dx * dx + dy * dy
    }

    private static func polylineLength(_ points: [CGPoint]) -> CGFloat {
        zip(points, points.dropFirst()).reduce(CGFloat.zero) { total, pair in
            total + hypot(pair.1.x - pair.0.x, pair.1.y - pair.0.y)
        }
    }
}

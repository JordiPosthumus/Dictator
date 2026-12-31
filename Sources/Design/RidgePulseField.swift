import CoreGraphics
import Foundation

/// Arc-length sampler for one ridge track, so a pulse moves at a constant visual speed even where
/// the underlying sample spacing changes (for example at an extended journey's junction).
internal struct RidgeArcTrack {
    let points: [CGPoint]
    /// `cumulative[i]` is the arc length from the first point to `points[i]`.
    let cumulative: [Double]

    var length: Double { cumulative.last ?? 0 }

    init(points: [CGPoint]) {
        self.points = points
        var running: [Double] = [0]
        running.reserveCapacity(points.count)
        if points.count > 1 {
            for index in 1..<points.count {
                let a = points[index - 1]
                let b = points[index]
                running.append(running[index - 1] + Double(hypot(b.x - a.x, b.y - a.y)))
            }
        }
        cumulative = running
    }

    func point(atArc arc: Double) -> CGPoint {
        guard points.count > 1 else { return points.first ?? .zero }
        let clamped = min(length, max(0, arc))
        var lower = 0
        var upper = cumulative.count - 1
        while upper - lower > 1 {
            let mid = (lower + upper) / 2
            if cumulative[mid] <= clamped { lower = mid } else { upper = mid }
        }
        let span = cumulative[upper] - cumulative[lower]
        let fraction = span > 0 ? (clamped - cumulative[lower]) / span : 0
        let a = points[lower]
        let b = points[upper]
        return CGPoint(
            x: a.x + (b.x - a.x) * CGFloat(fraction),
            y: a.y + (b.y - a.y) * CGFloat(fraction)
        )
    }

    /// Arc position of the sample nearest `target`, and how far that sample is from it.
    func nearestArc(to target: CGPoint) -> (arc: Double, gap: Double) {
        var bestArc = 0.0
        var bestGap = Double.greatestFiniteMagnitude
        for (index, point) in points.enumerated() {
            let gap = Double(hypot(point.x - target.x, point.y - target.y))
            if gap < bestGap {
                bestGap = gap
                bestArc = cumulative[index]
            }
        }
        return (bestArc, bestGap)
    }
}

/// Small, fast, seedable generator. Seeded randomly in the app so every thinking session looks
/// different; seeded explicitly in tests so behavior is reproducible.
internal struct RidgeRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed &+ 0x9E37_79B9_7F4A_7C15
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func unit() -> Double {
        Double(next() >> 11) / Double(UInt64(1) << 53)
    }

    mutating func range(_ lower: Double, _ upper: Double) -> Double {
        lower + (upper - lower) * unit()
    }

    mutating func chance(_ probability: Double) -> Bool {
        unit() < probability
    }
}

/// A living, stochastic field of neural impulses running along the brain glyph's ridges.
///
/// Replaces the old fixed lane schedule. Impulses spawn at irregular, token-driven intervals,
/// travel either direction with an organic surge in speed, sometimes **branch** at junctions they
/// pass, and sometimes **cascade** straight through the node at the end of their ridge into a new
/// ridge, carrying their color with them. Junctions they touch charge up and decay with a soft
/// afterglow, and brief electric sparks crackle off the heads and the nodes they fire.
///
/// Motion stays C¹-continuous: positions only advance by `speed × dt`, and a cascading impulse
/// leaves its ridge at full brightness and enters the next one at full brightness, so nothing leaps.
internal final class RidgePulseField {
    struct Pulse: Equatable {
        /// Where a cascaded or branched impulse came from, so its tail can trail smoothly back
        /// along the parent ridge instead of snapping short at the junction.
        struct Lead: Equatable {
            let track: Int
            let reversed: Bool
            let arc: Double
        }

        let id: Int
        let track: Int
        let reversed: Bool
        /// Arc position on `track` where this pulse entered.
        let entry: Double
        /// Arc distance this pulse travels on `track` before ending or cascading.
        let span: Double
        var traveled: Double
        var age: Double
        let baseSpeed: Double
        let tintSeed: Double
        /// Distance already travelled by ancestors, so color keeps drifting across a cascade.
        let colorOffset: Double
        let fadesIn: Bool
        let continues: Bool
        let generation: Int
        let wobble: Double
        /// Brief brightening after the head passes through a junction.
        var flash: Double
        let endNode: Int?
        let lead: Lead?
    }

    struct Spark: Equatable {
        let origin: CGPoint
        let angle: Double
        let length: Double
        var age: Double
        let lifetime: Double
        let jag: Double
        let tintSeed: Double
    }

    struct Snapshot {
        let pulses: [Pulse]
        let sparks: [Spark]
        let nodeCharge: [Double]

        static let empty = Snapshot(pulses: [], sparks: [], nodeCharge: [])
    }

    struct Crossing: Equatable {
        let node: Int
        let arc: Double
    }

    // MARK: Static topology

    static let tracks: [RidgeArcTrack] = BrainRidgeTopology.pulseJourneys.map { RidgeArcTrack(points: $0.points) }

    /// Every node that lies on each track, ordered along the track.
    static let crossings: [[Crossing]] = tracks.map { track in
        BrainRidgeTopology.nodes.enumerated().compactMap { index, node -> Crossing? in
            let nearest = track.nearestArc(to: node.position)
            return nearest.gap <= 3.5 ? Crossing(node: index, arc: nearest.arc) : nil
        }
        .sorted { $0.arc < $1.arc }
    }

    /// For each node, every track position where an impulse could leave it.
    static let nodeExits: [[(track: Int, arc: Double)]] = BrainRidgeTopology.nodes.indices.map { node in
        crossings.enumerated().flatMap { track, list in
            list.filter { $0.node == node }.map { (track: track, arc: $0.arc) }
        }
    }

    // MARK: Tuning

    static let travelSpeed = RidgePulseChoreography.travelSpeed
    static let minimumSpan = 70.0
    static let maximumGeneration = 3
    static let hardPulseCap = 13
    static let sparkCap = 26
    static let fadeInDistance = 26.0
    static let fadeOutDistance = 34.0
    static let nodeChargeDecayPerSecond = 2.6

    // MARK: State

    private(set) var pulses: [Pulse] = []
    private(set) var sparks: [Spark] = []
    private(set) var nodeCharge: [Double]
    /// What is drawn: `nodeCharge` eased in over a few frames so a firing node swells rather than pops.
    private(set) var nodeGlow: [Double]
    private var random: RidgeRandom
    private var lastClock: Double?
    private var nextID = 0

    init(seed: UInt64 = UInt64.random(in: UInt64.min...UInt64.max)) {
        random = RidgeRandom(seed: seed)
        nodeCharge = Array(repeating: 0, count: BrainRidgeTopology.nodes.count)
        nodeGlow = Array(repeating: 0, count: BrainRidgeTopology.nodes.count)
    }

    // MARK: Simulation

    /// Advances the field to `clock` (the integrated flow clock). `energy` is the smoothed
    /// word-frequency glow (≈0.1 at rest, up to 1 during a token burst).
    @discardableResult
    func step(clock: Double, energy: Double) -> Snapshot {
        guard let previous = lastClock else {
            lastClock = clock
            prewarm(energy: energy)
            return snapshot
        }
        let dt = min(0.08, max(0, clock - previous))
        lastClock = clock
        if dt > 0 {
            advance(dt: dt, energy: min(1, max(0, energy)))
        }
        return snapshot
    }

    var snapshot: Snapshot {
        Snapshot(pulses: pulses, sparks: sparks, nodeCharge: nodeGlow)
    }

    /// Visual brightness envelope: fades in from a cold start, fades out at a dead end, and stays
    /// full through cascades. Each cascade generation is a little softer than its parent.
    static func envelope(of pulse: Pulse) -> Double {
        let fadeIn = pulse.fadesIn ? smoothstep(min(1, pulse.traveled / fadeInDistance)) : 1
        let fadeOut = pulse.continues ? 1 : smoothstep(min(1, (pulse.span - pulse.traveled) / fadeOutDistance))
        return fadeIn * fadeOut * pow(0.86, Double(pulse.generation))
    }

    /// Track arc position of a point `back` units behind the head, or nil once it would fall
    /// before the pulse's entry point.
    static func arc(of pulse: Pulse, back: Double = 0) -> Double? {
        let distance = pulse.traveled - back
        guard distance >= 0 else { return nil }
        return pulse.reversed ? pulse.entry - distance : pulse.entry + distance
    }

    static func position(of pulse: Pulse, back: Double = 0) -> CGPoint? {
        let distance = pulse.traveled - back
        if distance >= 0 {
            let arc = pulse.reversed ? pulse.entry - distance : pulse.entry + distance
            return tracks[pulse.track].point(atArc: arc)
        }
        guard let lead = pulse.lead else { return nil }
        let overshoot = -distance
        let arc = lead.reversed ? lead.arc + overshoot : lead.arc - overshoot
        return tracks[lead.track].point(atArc: arc)
    }

    private func advance(dt: Double, energy: Double) {
        let decay = exp(-dt * Self.nodeChargeDecayPerSecond)
        let ease = 1 - exp(-dt * 16)
        for index in nodeCharge.indices {
            nodeCharge[index] *= decay
            nodeGlow[index] += (nodeCharge[index] - nodeGlow[index]) * ease
        }

        sparks = sparks.compactMap { spark in
            var aged = spark
            aged.age += dt
            return aged.age < aged.lifetime ? aged : nil
        }

        var survivors: [Pulse] = []
        var spawned: [Pulse] = []
        let headSparkRate = 0.7 + 2.2 * energy

        for var pulse in pulses {
            let surge = 1
                + 0.16 * sin(pulse.age * 2.3 + pulse.wobble)
                + 0.07 * sin(pulse.age * 5.9 + 2 * pulse.wobble)
            let before = pulse.traveled
            pulse.age += dt
            pulse.traveled = min(pulse.span, pulse.traveled + pulse.baseSpeed * surge * dt)
            pulse.flash *= exp(-dt * 5.5)

            // Junctions crossed mid-ridge fire, flash the head, and sometimes split off a branch.
            for crossing in Self.crossings[pulse.track] {
                let along = pulse.reversed ? pulse.entry - crossing.arc : crossing.arc - pulse.entry
                guard along > before, along <= pulse.traveled, along > 4, along < pulse.span - 4 else { continue }
                let strength = Self.envelope(of: pulse)
                fire(node: crossing.node, strength: strength, sparks: 2, tintSeed: pulse.tintSeed)
                pulse.flash = 1
                let canBranch = pulses.count + spawned.count < Self.hardPulseCap
                    && pulse.generation < Self.maximumGeneration
                if canBranch, random.chance(0.14 + 0.22 * energy),
                   let branch = makeChild(fromNode: crossing.node, parent: pulse, energy: energy, isBranch: true) {
                    spawned.append(branch)
                }
            }

            if sparks.count < Self.sparkCap,
               random.chance(1 - exp(-dt * headSparkRate)),
               let head = Self.position(of: pulse) {
                emitSpark(at: head, tintSeed: pulse.tintSeed, scale: 0.8)
            }

            if pulse.traveled >= pulse.span {
                if let node = pulse.endNode {
                    fire(node: node, strength: Self.envelope(of: pulse) + (pulse.continues ? 0.3 : 0), sparks: 3, tintSeed: pulse.tintSeed)
                    if pulse.continues,
                       let child = makeChild(fromNode: node, parent: pulse, energy: energy, isBranch: false) {
                        spawned.append(child)
                    }
                }
                continue
            }
            survivors.append(pulse)
        }
        pulses = survivors + spawned

        // Irregular, token-driven ambient firing: busier and denser while words are streaming.
        let softCap = min(Self.hardPulseCap, Int((6 + 6 * energy).rounded()))
        let rate = 0.85 + 2.6 * energy
        if pulses.count < softCap, random.chance(1 - exp(-dt * rate)) {
            pulses.append(makeAmbientPulse(energy: energy, preTravel: 0))
        }
    }

    private func prewarm(energy: Double) {
        // Start mid-thought: a few impulses already in flight so the first frame is alive.
        for _ in 0..<4 {
            pulses.append(makeAmbientPulse(energy: energy, preTravel: random.range(0.15, 0.65)))
        }
    }

    private func fire(node: Int, strength: Double, sparks count: Int, tintSeed: Double) {
        guard nodeCharge.indices.contains(node) else { return }
        nodeCharge[node] = min(1.4, nodeCharge[node] + 0.55 * max(0, strength))
        let origin = BrainRidgeTopology.nodes[node].position
        for _ in 0..<count where sparks.count < Self.sparkCap {
            emitSpark(at: origin, tintSeed: tintSeed, scale: 1.0)
        }
    }

    private func emitSpark(at origin: CGPoint, tintSeed: Double, scale: Double) {
        sparks.append(Spark(
            origin: origin,
            angle: random.range(0, 2 * Double.pi),
            length: random.range(10, 22) * scale,
            age: 0,
            lifetime: random.range(0.09, 0.24),
            jag: random.range(-1, 1),
            tintSeed: tintSeed
        ))
    }

    private func makeAmbientPulse(energy: Double, preTravel: Double) -> Pulse {
        let track = Int(random.next() % UInt64(Self.tracks.count))
        let length = Self.tracks[track].length
        let reversed = random.chance(0.35)
        let entry = reversed ? length : 0
        let span = length
        let endArc = reversed ? 0 : length
        let endNode = Self.node(onTrack: track, nearArc: endArc)
        return makePulse(
            track: track,
            reversed: reversed,
            entry: entry,
            span: span,
            traveled: span * preTravel,
            baseSpeed: Self.travelSpeed * random.range(0.72, 1.28),
            tintSeed: random.unit(),
            colorOffset: random.range(0, 640),
            fadesIn: preTravel == 0,
            generation: 0,
            endNode: endNode,
            lead: nil,
            energy: energy
        )
    }

    /// A new impulse leaving `node` along any ridge that heads away from where `parent` came from.
    private func makeChild(fromNode node: Int, parent: Pulse, energy: Double, isBranch: Bool) -> Pulse? {
        guard let arriving = Self.heading(of: parent) else { return nil }
        var options: [(track: Int, reversed: Bool, entry: Double, span: Double)] = []
        for exit in Self.nodeExits[node] {
            let length = Self.tracks[exit.track].length
            for reversed in [false, true] {
                let span = reversed ? exit.arc : length - exit.arc
                guard span >= Self.minimumSpan else { continue }
                if exit.track == parent.track, reversed == parent.reversed, !isBranch { continue }
                let probe = Self.tracks[exit.track].point(atArc: reversed ? exit.arc - 6 : exit.arc + 6)
                let origin = Self.tracks[exit.track].point(atArc: exit.arc)
                let leaving = CGVector(dx: probe.x - origin.x, dy: probe.y - origin.y)
                let dot = Self.normalizedDot(arriving, leaving)
                // Never double back; a branch peels off sideways, a cascade keeps flowing forward.
                guard dot > (isBranch ? -0.2 : 0.1) else { continue }
                // A branch running parallel on an overlapping ridge would just look like a twin.
                if isBranch, dot > 0.9 { continue }
                if isBranch, exit.track == parent.track { continue }
                options.append((exit.track, reversed, exit.arc, span))
            }
        }
        guard !options.isEmpty else { return nil }

        let weights = options.map { sqrt($0.span) }
        var pick = random.unit() * weights.reduce(0, +)
        var chosen = options[options.count - 1]
        for (option, weight) in zip(options, weights) {
            if pick < weight {
                chosen = option
                break
            }
            pick -= weight
        }

        let endArc = chosen.reversed ? chosen.entry - chosen.span : chosen.entry + chosen.span
        let leadArc = Self.arc(of: parent) ?? parent.entry
        return makePulse(
            track: chosen.track,
            reversed: chosen.reversed,
            entry: chosen.entry,
            span: chosen.span,
            traveled: 0,
            baseSpeed: parent.baseSpeed * random.range(0.92, 1.08) * (isBranch ? 0.9 : 1),
            tintSeed: isBranch ? random.unit() : parent.tintSeed,
            colorOffset: parent.colorOffset + parent.traveled,
            fadesIn: isBranch,
            generation: parent.generation + 1,
            endNode: Self.node(onTrack: chosen.track, nearArc: endArc),
            lead: Pulse.Lead(track: parent.track, reversed: parent.reversed, arc: leadArc),
            energy: energy
        )
    }

    private func makePulse(
        track: Int,
        reversed: Bool,
        entry: Double,
        span: Double,
        traveled: Double,
        baseSpeed: Double,
        tintSeed: Double,
        colorOffset: Double,
        fadesIn: Bool,
        generation: Int,
        endNode: Int?,
        lead: Pulse.Lead?,
        energy: Double
    ) -> Pulse {
        // Decide up front whether this impulse will cascade, so it never fades out only to pop
        // back on: a cascading impulse stays bright straight through the junction.
        let canContinue = generation < Self.maximumGeneration
            && endNode.map { Self.nodeExits[$0].count > 1 } ?? false
        let continues = canContinue && random.chance(0.40 + 0.25 * energy)
        defer { nextID += 1 }
        return Pulse(
            id: nextID,
            track: track,
            reversed: reversed,
            entry: entry,
            span: span,
            traveled: traveled,
            age: 0,
            baseSpeed: baseSpeed,
            tintSeed: tintSeed,
            colorOffset: colorOffset,
            fadesIn: fadesIn,
            continues: continues,
            generation: generation,
            wobble: random.range(0, 2 * Double.pi),
            flash: 0,
            endNode: endNode,
            lead: lead
        )
    }

    private static func node(onTrack track: Int, nearArc arc: Double) -> Int? {
        crossings[track].min { abs($0.arc - arc) < abs($1.arc - arc) }
            .flatMap { abs($0.arc - arc) <= 6 ? $0.node : nil }
    }

    private static func heading(of pulse: Pulse) -> CGVector? {
        guard let head = position(of: pulse),
              let behind = position(of: pulse, back: min(6, pulse.traveled)) else { return nil }
        let vector = CGVector(dx: head.x - behind.x, dy: head.y - behind.y)
        return (vector.dx == 0 && vector.dy == 0) ? nil : vector
    }

    private static func normalizedDot(_ a: CGVector, _ b: CGVector) -> Double {
        let la = hypot(a.dx, a.dy)
        let lb = hypot(b.dx, b.dy)
        guard la > 0, lb > 0 else { return 0 }
        return Double((a.dx * b.dx + a.dy * b.dy) / (la * lb))
    }

    private static func smoothstep(_ value: Double) -> Double {
        let v = min(1, max(0, value))
        return v * v * (3 - 2 * v)
    }
}

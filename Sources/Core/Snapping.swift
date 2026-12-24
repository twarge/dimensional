// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// What a thing being dragged lines up with. A drag is always the same
// question: put the thing where the pointer asks, as far as its conditions
// allow (MateSolving.swift). The conditions here are the snaps of the
// moment: a flat face of it laid on the face under the pointer, and then,
// within the freedom that leaves, whatever of it is nearly in line with
// something that stays put: a hole over a hole, a side level with a side, a
// corner on a corner. Each is added only if it can be met along with those
// before it. All of it is arithmetic on landmarks (Landmarks.swift). See
// docs/design/assembly.md, "Snapping".

/// One way the thing in hand is lined up with something that stays put.
public struct Snap: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Flat faces together, facing one another.
        case touching
        /// Flat faces level, facing the same way.
        case flush
        /// Axes in line.
        case coaxial
        /// Points together.
        case point
        /// Flat faces turned the same way, wherever they are.
        case square
    }

    public var kind: Kind
    /// The landmark of the thing in hand, as it stood when it was pressed,
    /// and the one it is lined up with.
    public var moving: Landmark
    public var fixed: Landmark
    /// For axes, and for planes level or squared: whether the thing's runs
    /// against the other.
    public var isFlipped = false

    /// Whether this is the same lining up as `other`, whatever the numbers.
    public func isSame(as other: Snap) -> Bool {
        kind == other.kind && moving.part == other.moving.part && moving.element == other.moving.element
            && fixed.part == other.fixed.part && fixed.element == other.fixed.element
            && (moving.element != nil || moving == other.moving) && (fixed.element != nil || fixed == other.fixed)
    }

    /// What it asks of the thing's move.
    public var conditions: [PlacementCondition] {
        switch (kind, moving.shape, fixed.shape) {
        case let (.touching, .plane(at, normal), .plane(onto, facing)):
            [.direction(own: normal, onto: -facing), .pointOnPlane(own: at, at: onto, normal: facing)]
        case let (.flush, .plane(at, normal), .plane(onto, facing)):
            [.direction(own: normal, onto: isFlipped ? -facing : facing), .pointOnPlane(own: at, at: onto, normal: facing)]
        case let (.square, .plane(_, normal), .plane(_, facing)):
            [.direction(own: normal, onto: isFlipped ? -facing : facing)]
        case let (.coaxial, .axis(at, way, _, _), .axis(onto, along, _, _)):
            [.direction(own: way, onto: isFlipped ? -along : along), .pointOnLine(own: at, at: onto, way: along)]
        case let (.coaxial, .line(from, to), .line(onto, end)):
            [
                .direction(own: simd_normalize(to - from), onto: simd_normalize(end - onto) * (isFlipped ? -1 : 1)),
                .pointOnLine(own: from, at: onto, way: simd_normalize(end - onto)),
            ]
        case let (.point, .point(at), .point(onto)):
            [.pointOnPoint(own: at, at: onto)]
        default:
            []
        }
    }
}

extension Snap {
    /// The mate that keeps it, between `held` and `target`: what it is of
    /// each, by name. Which way round an axis goes is left to be read off
    /// where the thing stands when the mate is first settled.
    public func mate(held: Feature.Mate.Reference, target: Feature.Mate.Reference) -> Feature.Mate {
        let kind: Feature.Mate.Kind = switch kind {
        case .touching: .touching
        // Level and facing against one another is face to face.
        case .flush: isFlipped ? .touching : .flush
        case .coaxial: .coaxial
        case .point: .point
        case .square: .parallel
        }
        return Feature.Mate(kind: kind, held: held, target: target)
    }
}

/// What a drag asks: the thing's landmarks as they stood at the press,
/// those of what stays put, and where the pointer is.
public struct SnapQuery: Sendable {
    /// The thing's landmarks where it stood when it was pressed.
    public var moving: [Landmark]
    /// The landmarks of the solids near it that stay put.
    public var fixed: [Landmark]
    /// The point of the thing that was pressed, and about where its middle
    /// is, in the document as it stood then.
    public var grip: SIMD3<Double>
    public var center: SIMD3<Double>
    /// About how big the thing is.
    public var size: Double
    /// The move the pointer asks for with nothing to line up with.
    public var seed: Placement
    /// The pointer's line of sight.
    public var rayOrigin: SIMD3<Double>
    public var rayDirection: SIMD3<Double>
    /// The face or edge of a solid that stays put under the pointer, behind
    /// the thing.
    public var over: (part: Int, element: DimensionalElement)?
    /// What of the thing was pressed.
    public var pressed: (part: Int, element: DimensionalElement)?
    /// How near counts as nearly in line, in the document's units: a few
    /// points on screen.
    public var reach: Double
    /// The snaps the last move of the pointer had, which keep hold a
    /// little longer than a new one takes it.
    public var held: [Snap]
    /// Which of the thing's flat faces is laid on the face under the
    /// pointer: 0 for the one that faces it, if one nearly does, and each
    /// number after for the next that would take the least turn, round
    /// and round. What Tab steps through.
    public var landing = 0
    /// What its move is kept to whatever it is lined up with: its mates
    /// (`DocumentContents.kept`). A snap is taken only along with these.
    public var kept = [PlacementCondition]()

    public init(
        moving: [Landmark], fixed: [Landmark], grip: SIMD3<Double>, center: SIMD3<Double>, size: Double, seed: Placement,
        rayOrigin: SIMD3<Double>, rayDirection: SIMD3<Double>, over: (part: Int, element: DimensionalElement)? = nil,
        pressed: (part: Int, element: DimensionalElement)? = nil, reach: Double, held: [Snap] = []
    ) {
        self.moving = moving
        self.fixed = fixed
        self.grip = grip
        self.center = center
        self.size = size
        self.seed = seed
        self.rayOrigin = rayOrigin
        self.rayDirection = simd_normalize(rayDirection)
        self.over = over
        self.pressed = pressed
        self.reach = reach
        self.held = held
    }
}

/// What a handle that slides a thing lets it do: along a line, over a
/// plane, or any way, and never turn. A thing moved by such a handle lines
/// up as one dragged by hand does, as far as this allows: the conditions
/// here go before any snap (`SnapQuery.kept`), so a snap is taken only where
/// the handle can reach it.
public enum HandleSlide: Equatable, Sendable {
    case along(SIMD3<Double>)
    case over(normal: SIMD3<Double>)
    case anywhere

    /// What it asks of the thing's move: the thing turned as it is, and the
    /// point it is held by, `grip`, on the line or the plane through where
    /// that point was.
    public func conditions(holding grip: SIMD3<Double>) -> [PlacementCondition] {
        let unturned: [PlacementCondition] = [
            .direction(own: SIMD3(1, 0, 0), onto: SIMD3(1, 0, 0)), .direction(own: SIMD3(0, 1, 0), onto: SIMD3(0, 1, 0)),
        ]
        switch self {
        case let .along(way): return unturned + [.pointOnLine(own: grip, at: grip, way: simd_normalize(way))]
        case let .over(normal): return unturned + [.pointOnPlane(own: grip, at: grip, normal: simd_normalize(normal))]
        case .anywhere: return unturned
        }
    }
}

public struct SnapResult: Equatable, Sendable {
    /// The thing's move from where it stood at the press, in the document.
    public var move: Placement
    /// What it is lined up with, in the order it took hold.
    public var snaps: [Snap]
    /// What the snaps leave free.
    public var freedom: PlacementFreedom
}

public enum Snapping {
    /// How far round a flat face may have to turn to be laid on the face
    /// under the pointer, and how far anything may be out of square and
    /// still be lined up, as cosines.
    static let landingTurn = cos(15.0 * .pi / 180)
    static let liningTurn = cos(10.0 * .pi / 180)
    /// A snap that has hold keeps it until the pointer is this many times
    /// as far off as it took to catch.
    static let holdFactor = 1.5
    /// How many nearly-met pairs are tried on one move of the pointer.
    static let tries = 32

    public static func snap(_ query: SnapQuery) -> SnapResult {
        let pull = PlacementPull(own: query.grip, origin: query.rayOrigin, direction: query.rayDirection)
        var conditions = query.kept
        var snaps = [Snap]()
        func solve(_ conditions: [PlacementCondition]) -> PlacementSolution {
            PlacementSolver.solve(conditions, from: query.seed, anchor: query.grip, pull: pull, size: query.size)
        }
        var solution = solve(conditions)

        /// Takes a snap if it can be met along with those taken already
        /// and adds something to them.
        @discardableResult
        func take(_ snap: Snap) -> Bool {
            let asked = snap.conditions
            guard !asked.isEmpty else { return false }
            let trial = solve(conditions + asked)
            let new = trial.states.suffix(asked.count)
            guard !new.contains(where: \.isConflict), new.contains(.met) else { return false }
            conditions += asked
            snaps.append(snap)
            solution = trial
            return true
        }
        func isHeld(_ snap: Snap) -> Bool { query.held.contains { $0.isSame(as: snap) } }

        // Landing: a flat face of the thing laid on the flat face under the
        // pointer. Of those that face it nearly enough, the outermost that
        // way, which is the one that would touch first.
        if let over = query.over,
           let target = query.fixed.first(where: { $0.part == over.part && $0.element == over.element }),
           case let .plane(_, facing) = target.shape {
            let turn = query.seed.rotation
            // The outermost face each way the thing has one, by how nearly
            // it faces the target already.
            var ways = [(landmark: Landmark, normal: SIMD3<Double>, out: Double, facing: Double)]()
            for landmark in query.moving where !landmark.isDatum {
                guard case let .plane(at, normal) = landmark.shape else { continue }
                let out = simd_dot(at - query.center, normal)
                if let same = ways.firstIndex(where: { simd_dot($0.normal, normal) > 1 - 1e-9 }) {
                    if out > ways[same].out + 1e-9 { ways[same] = (landmark, normal, out, ways[same].facing) }
                } else {
                    ways.append((landmark, normal, out, simd_dot(turn.act(normal), -facing)))
                }
            }
            ways.sort { $0.facing > $1.facing }
            if !ways.isEmpty {
                let chosen = ways[((query.landing % ways.count) + ways.count) % ways.count]
                // Unasked, only a face that nearly faces it already.
                if query.landing != 0 || chosen.facing >= landingTurn {
                    take(Snap(kind: .touching, moving: chosen.landmark, fixed: target))
                }
            }
        }

        // What was pressed, onto what is under the pointer: a hole or a
        // shaft onto a round face, a corner onto a corner.
        if let over = query.over, let pressed = query.pressed,
           let target = query.fixed.first(where: { $0.part == over.part && $0.element == over.element && $0.isAxis }),
           let own = query.moving.first(where: { $0.part == pressed.part && $0.element == pressed.element && $0.isAxis }),
           let snap = coaxial(own, target, turn: solution.move.rotation, within: landingTurn) {
            take(snap)
        }

        // Lining up: within the freedom left, every pair that is nearly
        // met, nearest first: what is of the solids, then the one turn that
        // squares the thing up with what it is over, then origins.
        var candidates = [(snap: Snap, miss: Double, rank: Int)]()
        let move = solution.move
        let turn = move.rotation
        if solution.freedom.count > 0 {
            var squarest: (snap: Snap, off: Double)?
            for own in query.moving {
                for other in query.fixed where own.isDatum == other.isDatum {
                    if !own.isDatum, other.part == query.over?.part,
                       let found = askew(own, other, turn: turn), squarest == nil || found.off < squarest!.off {
                        squarest = found
                    }
                    guard let found = nearlyMet(own, other, move: move, turn: turn, center: query.center) else { continue }
                    let reach = query.reach * (isHeld(found.snap) ? holdFactor : 1)
                    if found.miss <= reach {
                        // One with hold already is tried before a nearer new one.
                        candidates.append((found.snap, isHeld(found.snap) ? found.miss / 4 : found.miss, own.isDatum ? 2 : 0))
                    }
                }
            }
            if let squarest { candidates.append((squarest.snap, squarest.off, 1)) }
        }
        candidates.sort { ($0.rank, $0.miss) < ($1.rank, $1.miss) }
        for candidate in candidates.prefix(tries) where solution.freedom.count > 0 {
            guard !snaps.contains(where: { $0.isSame(as: candidate.snap) }) else { continue }
            // A snap may not carry the thing off: what it lines up may move
            // only as far as it was out. One that only turns it turns it
            // about the point held, and carries nothing anywhere.
            let before = solution, kept = (conditions, snaps)
            guard take(candidate.snap) else { continue }
            let probe = candidate.snap.moving.probe
            let carried = candidate.snap.kind == .square
                ? 0 : simd_distance(solution.move.place(probe), before.move.place(probe))
            let turned = PlacementSolver.angle(
                solution.move.rotation.act(SIMD3(1, 0, 0)), before.move.rotation.act(SIMD3(1, 0, 0))
            ) + PlacementSolver.angle(solution.move.rotation.act(SIMD3(0, 1, 0)), before.move.rotation.act(SIMD3(0, 1, 0)))
            if carried > query.reach * holdFactor * 2 + 1e-9 || turned > 0.6 {
                (conditions, snaps) = kept
                solution = before
            }
        }
        return SnapResult(move: solution.move, snaps: snaps, freedom: solution.freedom)
    }

    /// Whether two flat faces are nearly turned the same way and not quite:
    /// the snap that turns the thing the rest of the way, and how far that
    /// is, in radians.
    static func askew(_ own: Landmark, _ other: Landmark, turn: simd_quatd) -> (snap: Snap, off: Double)? {
        guard case let (.plane(_, normal), .plane(_, facing)) = (own.shape, other.shape) else { return nil }
        let along = simd_dot(turn.act(normal), facing)
        guard abs(along) >= liningTurn else { return nil }
        let off = PlacementSolver.angle(turn.act(normal), along < 0 ? -facing : facing)
        guard off > 1e-9 else { return nil }
        return (Snap(kind: .square, moving: own, fixed: other, isFlipped: along < 0), off)
    }

    /// The snap that puts `own`'s axis in line with `other`'s, the way round
    /// that turns it least, if that is a turn of no more than `within`
    /// allows and one is a hole or a shaft the other fits.
    static func coaxial(_ own: Landmark, _ other: Landmark, turn: simd_quatd, within: Double) -> Snap? {
        switch (own.shape, other.shape) {
        case let (.axis(_, way, radius, isInner), .axis(_, along, otherRadius, otherInner)):
            let facing = simd_dot(turn.act(way), along)
            guard abs(facing) >= within else { return nil }
            // A shaft goes in a hole no smaller than it is; two shafts do
            // not go in one another. A hole lines up with a hole of any
            // size, and a rim with anything.
            if let isInner, let otherInner {
                if !isInner, !otherInner { return nil }
                if isInner != otherInner, let radius, let otherRadius {
                    let (shaft, hole) = isInner ? (otherRadius, radius) : (radius, otherRadius)
                    if shaft > hole + 1e-6 { return nil }
                }
            }
            return Snap(kind: .coaxial, moving: own, fixed: other, isFlipped: facing < 0)
        case let (.line(from, to), .line(onto, end)):
            let facing = simd_dot(turn.act(simd_normalize(to - from)), simd_normalize(end - onto))
            guard abs(facing) >= within else { return nil }
            return Snap(kind: .coaxial, moving: own, fixed: other, isFlipped: facing < 0)
        default:
            return nil
        }
    }

    /// Whether a landmark of the thing, moved by `move`, is the kind of
    /// thing that lines up with `other`, and how far out it is: the snap,
    /// and the distance.
    static func nearlyMet(
        _ own: Landmark, _ other: Landmark, move: Placement, turn: simd_quatd, center: SIMD3<Double>
    ) -> (snap: Snap, miss: Double)? {
        switch (own.shape, other.shape) {
        case let (.plane(at, normal), .plane(onto, facing)):
            let along = simd_dot(turn.act(normal), facing)
            guard abs(along) >= liningTurn else { return nil }
            let gap = simd_dot(move.place(at) - onto, facing)
            // An origin plane has no side that is out: level either way.
            if own.isDatum { return (Snap(kind: .flush, moving: own, fixed: other, isFlipped: along < 0), abs(gap)) }
            if along < 0 {
                // Facing one another: the thing has to be on the side the
                // other face looks out on.
                guard simd_dot(move.place(center) - onto, facing) > 0 else { return nil }
                return (Snap(kind: .touching, moving: own, fixed: other), abs(gap))
            }
            return (Snap(kind: .flush, moving: own, fixed: other), abs(gap))
        case let (.axis(at, _, radius, _), .axis(onto, along, otherRadius, _)):
            guard let snap = coaxial(own, other, turn: turn, within: liningTurn) else { return nil }
            let off = move.place(at) - onto
            var miss = simd_length(off - along * simd_dot(off, along))
            // Of two as near, the one of its own size first.
            if let radius, let otherRadius, abs(radius - otherRadius) > 1e-6 { miss *= 1.25 }
            return (snap, miss)
        case let (.point(at), .point(onto)):
            return (Snap(kind: .point, moving: own, fixed: other), simd_distance(move.place(at), onto))
        default:
            return nil
        }
    }
}

extension Landmark {
    var isAxis: Bool {
        if case .axis = shape { true } else { false }
    }

    /// A point of it, to say how far a snap carried it.
    public var probe: SIMD3<Double> {
        switch shape {
        case let .plane(at, _), let .axis(at, _, _, _), let .point(at): at
        case let .line(from, to): (from + to) / 2
        }
    }

    /// The same with a flat face's point put where the face is nearest
    /// `center`, so that how far two faces are apart is measured by the
    /// middle of the thing and not off at the plane's own origin.
    func centered(on center: SIMD3<Double>) -> Landmark {
        guard case let .plane(at, normal) = shape else { return self }
        var centered = self
        centered.shape = .plane(at: center - normal * simd_dot(center - at, normal), normal: normal)
        return centered
    }
}

extension Array where Element == Landmark {
    /// A thing's landmarks with each flat face's point where the face is
    /// nearest the thing's middle: see `Landmark.centered(on:)`.
    public func centered(on center: SIMD3<Double>) -> [Landmark] {
        map { $0.centered(on: center) }
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalKernel
import Foundation
import simd

// Where one thing has to stand to meet what is asked of it. A thing is
// rigid, so the unknown is one move of it, a turn and a slide, and every
// way of lining it up with something comes to one or both of two kinds of
// condition on that move: a direction of the thing along a direction that
// stays put, and a point of the thing on a plane, a line or a point that
// stays put. A round thing against a flat one (a tangent mate) asks two
// more: a direction of the thing only square to one that stays put, and,
// where the thing is held by its flat end, a plane of the thing through a
// point that stays put. A direction at an angle to one that stays put (an
// angle mate) is the first of those with the angle other than square. A
// point a set way from a point or a line that stay put (a distance between
// points or axes) is nothing to slide onto: it is taken after the points
// that are, along the way it is off by, as far as they leave it free to go.
//
// This is how they are said and how the answer is read. They are met by the
// kernel, with the solver that meets a sketch's constraints and moves an
// assembly under the hand (Kernel/src/placement.rs): in the order given, by
// the least turn and then the least slide. The same conditions from the same
// start give the same answer. See docs/design/assembly.md, "How the solver is built".

/// One condition on where a thing stands. What is the thing's is given in
/// its own coordinates, which are the document's as it stood when the
/// solving began; what it is held to is given in the document's.
public enum PlacementCondition: Equatable, Sendable {
    /// A direction of the thing along `onto`, the same way round.
    case direction(own: SIMD3<Double>, onto: SIMD3<Double>)
    /// A point of the thing on the plane through `at` square to `normal`.
    case pointOnPlane(own: SIMD3<Double>, at: SIMD3<Double>, normal: SIMD3<Double>)
    /// A point of the thing on the line through `at` along `way`.
    case pointOnLine(own: SIMD3<Double>, at: SIMD3<Double>, way: SIMD3<Double>)
    /// A point of the thing at `at`.
    case pointOnPoint(own: SIMD3<Double>, at: SIMD3<Double>)
    /// A direction of the thing square to `normal`: lying in the planes
    /// across it, any way round.
    case directionAcross(own: SIMD3<Double>, normal: SIMD3<Double>)
    /// The plane of the thing through its point `own` across its direction
    /// `normal`, passing through `at`.
    case planeOnPoint(own: SIMD3<Double>, normal: SIMD3<Double>, at: SIMD3<Double>)
    /// A direction of the thing at `angle`, in radians, to `onto`: on the
    /// cone about it, any way round.
    case directionAtAngle(own: SIMD3<Double>, onto: SIMD3<Double>, angle: Double)
    /// A point of the thing `distance` from `at`.
    case pointFromPoint(own: SIMD3<Double>, at: SIMD3<Double>, distance: Double)
    /// A point of the thing `distance` from the line through `at` along
    /// `way`.
    case pointBesideLine(own: SIMD3<Double>, at: SIMD3<Double>, way: SIMD3<Double>, distance: Double)
}

/// What is left free of a thing once its conditions are met.
public struct PlacementFreedom: Equatable, Sendable {
    /// How many ways it can still move: six for a thing nothing holds, none
    /// for one that is fixed.
    public var count: Int
    /// The directions it can still slide in without turning, of unit length
    /// and square to one another: none, one, two or three.
    public var slides: [SIMD3<Double>]
    /// The one direction it can turn about, where it is left only that; nil
    /// where it can turn any way, or none.
    public var turnAxis: SIMD3<Double>?
    /// How many of its freedoms turn it.
    public var turns: Int { count - slides.count }

    public static let whole = PlacementFreedom(
        count: 6, slides: [SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)], turnAxis: nil
    )

    /// What is left to it, in words: "Slides along X, turns about Z".
    public var words: String {
        guard count > 0 else { return "Held fast" }
        guard count < 6 else { return "Free" }
        func named(_ way: SIMD3<Double>) -> String? {
            for (axis, name) in [(SIMD3<Double>(1, 0, 0), "X"), (SIMD3(0, 1, 0), "Y"), (SIMD3(0, 0, 1), "Z")]
            where abs(abs(simd_dot(simd_normalize(way), axis)) - 1) < 1e-6 { return name }
            return nil
        }
        var said = [String]()
        switch slides.count {
        case 1: said.append(named(slides[0]).map { "slides along \($0)" } ?? "slides along a line")
        case 2:
            let across = simd_cross(slides[0], slides[1])
            let plane = named(across).map { ["X": "YZ", "Y": "XZ", "Z": "XY"][$0] ?? "" }
            said.append(plane.map { "slides over \($0)" } ?? "slides over a plane")
        case 3: said.append("slides any way")
        default: break
        }
        switch turns {
        case 1: said.append(turnAxis.flatMap(named).map { "turns about \($0)" } ?? "turns about an axis")
        case 2, 3: said.append("turns \(turns == 3 ? "any way" : "two ways")")
        default: break
        }
        let joined = said.joined(separator: ", ")
        return joined.prefix(1).uppercased() + joined.dropFirst()
    }
}

/// Where the thing goes, and how each condition came out.
public struct PlacementSolution: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// Met, and it took some freedom to meet.
        case met
        /// Met by what the conditions before it already require.
        case redundant
        /// Not met, and cannot be along with those before it: by this
        /// angle in radians, for a direction, or this distance.
        case conflict(angle: Double, distance: Double)

        public var isConflict: Bool {
            if case .conflict = self { true } else { false }
        }
    }

    /// The move from where the thing stood to where it stands.
    public var move: Placement
    /// How each condition came out, in the order they were given.
    public var states: [State]
    public var freedom: PlacementFreedom

    public var hasConflict: Bool { states.contains(where: \.isConflict) }
}

/// Where the pointer is asking for a point of the thing to be: on a line
/// of sight. Within what the conditions leave free to slide, the thing goes
/// where that point is nearest the line.
public struct PlacementPull: Equatable, Sendable {
    /// The point of the thing, in its own coordinates.
    public var own: SIMD3<Double>
    public var origin: SIMD3<Double>
    /// Of unit length.
    public var direction: SIMD3<Double>

    public init(own: SIMD3<Double>, origin: SIMD3<Double>, direction: SIMD3<Double>) {
        self.own = own
        self.origin = origin
        self.direction = simd_normalize(direction)
    }
}

extension PlacementCondition {
    /// As the kernel reads it (`placement::Condition`): which it is, three
    /// vectors, and the angle or the distance of one that has one.
    fileprivate var numbers: [Double] {
        func list(
            _ kind: Double, _ own: SIMD3<Double>, _ second: SIMD3<Double>, _ third: SIMD3<Double>, _ much: Double = 0
        ) -> [Double] {
            [kind, own.x, own.y, own.z, second.x, second.y, second.z, third.x, third.y, third.z, much]
        }
        return switch self {
        case let .direction(own, onto): list(0, own, onto, .zero)
        case let .pointOnPlane(own, at, normal): list(1, own, at, normal)
        case let .pointOnLine(own, at, way): list(2, own, at, way)
        case let .pointOnPoint(own, at): list(3, own, at, .zero)
        case let .directionAcross(own, normal): list(4, own, .zero, normal)
        case let .planeOnPoint(own, normal, at): list(5, own, at, normal)
        case let .directionAtAngle(own, onto, angle): list(6, own, onto, .zero, angle)
        case let .pointFromPoint(own, at, distance): list(7, own, at, .zero, distance)
        case let .pointBesideLine(own, at, way, distance): list(8, own, at, way, distance)
        }
    }
}

public enum PlacementSolver {
    /// The move that meets `conditions`, in order, as far as they can be
    /// met together, starting from `seed` and changing it no more than they
    /// require: the least turn, about `anchor` (a point of the thing, in
    /// its own coordinates, which stays where the seed put it unless a
    /// condition moves it), and then the least slide. With a `pull`, what
    /// is left free to slide is used to bring its point to the line of
    /// sight. `size` is about how big the thing is, which weighs a turn
    /// against a slide.
    public static func solve(
        _ conditions: [PlacementCondition], from seed: Placement = .identity, anchor: SIMD3<Double> = .zero,
        pull: PlacementPull? = nil, size: Double = 100
    ) -> PlacementSolution {
        func list(_ vector: SIMD3<Double>) -> [Double] { [vector.x, vector.y, vector.z] }
        let turn = seed.rotation.vector
        let pose = list(seed.position) + [turn.x, turn.y, turn.z, turn.w]
        let sight = pull.map { list($0.own) + list($0.origin) + list($0.direction) }
        var answer = [Double](repeating: 0, count: 22)
        var states = [Double](repeating: 0, count: 3 * conditions.count)
        guard dm_placement_solve(
            conditions.flatMap(\.numbers), conditions.count, pose, list(anchor), sight, size, &answer, &states
        ) == 1 else {
            // Of numbers that are none: it stays, and nothing is met.
            return PlacementSolution(
                move: seed, states: conditions.map { _ in .conflict(angle: 0, distance: 0) }, freedom: .whole
            )
        }
        func vector(_ at: Int) -> SIMD3<Double> { SIMD3(answer[at], answer[at + 1], answer[at + 2]) }
        return PlacementSolution(
            move: Placement(position: vector(0), rotation: simd_quatd(ix: answer[3], iy: answer[4], iz: answer[5], r: answer[6])),
            states: conditions.indices.map { index in
                switch states[3 * index] {
                case 0: .met
                case 1: .redundant
                default: .conflict(angle: states[3 * index + 1], distance: states[3 * index + 2])
                }
            },
            freedom: PlacementFreedom(
                count: Int(answer[7]), slides: (0..<Int(answer[8])).map { vector(9 + 3 * $0) },
                turnAxis: answer[18] == 1 ? vector(19) : nil
            )
        )
    }

    /// The angle between two directions of unit length, in radians.
    static func angle(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        atan2(simd_length(simd_cross(a, b)), simd_dot(a, b))
    }
}

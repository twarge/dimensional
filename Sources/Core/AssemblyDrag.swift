// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalKernel
import Foundation
import simd

// Mated things moved together while one of them is dragged. `settle` puts
// one thing at a time where its mates have it, each after what it is held
// to, which is right for an edit and wrong for a hand: a thing pulled the
// way its mates will not let it go has to take what it is held to along,
// and a linkage has to go round. So a drag is solved by all the things at
// once (Kernel/src/assembly.rs): every mate is kept by both its ends, either
// of which may give way, and nothing stays put but what is anchored and the
// part they are all in. See docs/design/assembly.md, "Dragging what is mated".
//
// The solver takes the shortest way there for all of them, counting a turn
// of a thing by how far its points go: a thing pulled by a corner swings
// round behind the pointer where it is free to, as one dragged over a table
// does.

/// A drag of mated things under way: begun at the press, asked where every
/// thing stands for each move of the pointer, and let go at the release.
/// Each answer starts from the last.
public final class AssemblyDrag {
    /// The thing in hand, and the things that may move with it, itself
    /// among them: those joined to it by mates, through any number of
    /// others.
    public let thing: Thing
    public let things: [Thing]
    /// Where each stood at the start, in the document.
    private let stood: [Placement]
    private let grip: Int
    private let pointer: OpaquePointer
    private var poses: [Double]

    /// Where the things that have moved now stand: each one's move in the
    /// document from where it stood. A thing that has not moved is not in
    /// it.
    public private(set) var moves = [Thing: Placement]()
    /// Whether the thing in hand is where it was last asked to be: under
    /// the pointer, or where it was brought. If not, it is as near as what
    /// holds it lets it come.
    public private(set) var reached = true

    /// What the solver was given: the things and what holds them, as JSON.
    let problemText: String

    /// How far a thing has to have gone, and how far turned, in radians, to
    /// have moved: less is what solving leaves of a thing it did not move.
    static let stillness = (distance: 1e-9, angle: 1e-11)

    init?(thing: Thing, things: [Thing], stood: [Placement], inside: Placement, held: [[String: Any]], at: SIMD3<Double>, size: Double) {
        guard let grip = things.firstIndex(of: thing) else { return nil }
        let all = [inside] + stood
        let problem: [String: Any] = [
            "things": all.map(Self.numbers),
            "held": held,
            "grip": grip + 1,
            "at": [at.x, at.y, at.z],
            "size": size,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: problem), let json = String(data: data, encoding: .utf8) else {
            return nil
        }
        var error: UnsafeMutablePointer<CChar>?
        guard let pointer = dm_assembly_drag_begin(json, &error) else {
            if let error { dm_string_free(error) }
            return nil
        }
        self.thing = thing
        self.things = things
        self.stood = stood
        self.grip = grip
        self.pointer = pointer
        problemText = json
        poses = all.flatMap(Self.numbers)
    }

    deinit { dm_assembly_drag_free(pointer) }

    /// A placement as the solver takes one: where its origin is, and how it
    /// is turned, a quaternion with its real part last.
    private static func numbers(_ placement: Placement) -> [Double] {
        let turn = placement.rotation.vector
        return [placement.position.x, placement.position.y, placement.position.z, turn.x, turn.y, turn.z, turn.w]
    }

    /// The pointer's line of sight is through `origin` along `direction`:
    /// the point taken hold of comes under it, or as near as it goes.
    /// False where the solver came to no answer, and nothing has changed.
    @discardableResult
    public func pull(origin: SIMD3<Double>, direction: SIMD3<Double>) -> Bool {
        let ray = [origin.x, origin.y, origin.z, direction.x, direction.y, direction.z]
        var short = 0.0
        let count = things.count + 1
        let told = poses.withUnsafeMutableBufferPointer { dm_assembly_drag_pull(pointer, ray, $0.baseAddress, count, &short) }
        return take(told)
    }

    /// The thing in hand is to have made `move`, in the document, from
    /// where it stood, turn and all: it is brought there, or as near as it
    /// goes.
    @discardableResult
    public func bring(to move: Placement) -> Bool {
        let pose = Self.numbers(move.then(stood[grip]))
        var short = 0.0
        let count = things.count + 1
        let told = poses.withUnsafeMutableBufferPointer { dm_assembly_drag_bring(pointer, pose, $0.baseAddress, count, &short) }
        return take(told)
    }

    private func take(_ told: Int32) -> Bool {
        reached = told == 1
        var moves = [Thing: Placement]()
        for (index, thing) in things.enumerated() {
            let pose = poses[(index + 1) * 7..<(index + 2) * 7]
            let at = pose.startIndex
            let now = Placement(
                position: SIMD3(pose[at], pose[at + 1], pose[at + 2]),
                rotation: simd_quatd(ix: pose[at + 3], iy: pose[at + 4], iz: pose[at + 5], r: pose[at + 6])
            )
            let was = stood[index]
            let turned = PlacementSolver.angle(now.xAxis, was.xAxis) + PlacementSolver.angle(now.yAxis, was.yAxis)
            guard simd_distance(now.position, was.position) > Self.stillness.distance || turned > Self.stillness.angle
            else { continue }
            moves[thing] = now.then(was.inverse)
        }
        self.moves = moves
        return told >= 0
    }
}

extension DocumentContents {
    /// A drag of `thing`, taken hold of at `grip`, a point of the document,
    /// by all the things its mates join it to at once. `size` is about how
    /// big it is. Of the mates, those that hold as things stand, by
    /// `standings`; a body begun on a face stays on it.
    ///
    /// Nil where no mate is among what joins them: a thing nothing holds,
    /// or held only by the face it was begun on, is moved as it always was.
    /// Where none of them is anchored and none held to the part itself they
    /// are adrift, and are dragged all the same: each then goes as little as
    /// brings the thing in hand under the pointer, and none of them is sure
    /// to stay.
    public func assemblyDrag(
        of thing: Thing, at grip: SIMD3<Double>, size: Double, with geometry: MateGeometry, standings: [UUID: MateStanding]
    ) -> AssemblyDrag? {
        guard !geometry.isEmpty else { return nil }
        let known = things
        let scope = known.scope(of: thing)
        let partOf = self.partOf

        // What holds a thing of this part to another, or to the part: the
        // mates that hold, and the faces bodies were begun on.
        struct Link {
            var mate: Feature.Mate?
            var ends: MateEnds
        }
        var links = [Link]()
        for feature in features where !feature.isSuppressed {
            guard let ends = geometry[feature.id], partOf[feature.id] == scope, self.feature(ends.held.id) != nil,
                  known.scope(of: ends.held) == scope else { continue }
            if let target = ends.target {
                guard self.feature(target.id) != nil, known.scope(of: target) == scope, target != ends.held else { continue }
            }
            // The thing a mirror's plane is of, likewise.
            if let about = ends.aboutThing {
                guard self.feature(about.id) != nil, known.scope(of: about) == scope, about != ends.held else { continue }
            }
            if case let .mate(mate) = feature.kind {
                guard standings[feature.id]?.isHolding == true else { continue }
                links.append(Link(mate: mate, ends: ends))
            } else if feature.isSketch, self.feature(ends.held.id)?.inputs.first == feature.id, case .plane = ends.onto {
                links.append(Link(mate: nil, ends: ends))
            }
        }

        // The things joined to this one, through any number of others. The
        // part itself joins nothing: it does not move.
        var joined: Set<Thing> = [thing]
        var frontier = [thing]
        while let next = frontier.popLast() {
            for link in links {
                // What it is held to, and what the plane it is mirrored
                // in is of.
                for other in link.ends.after {
                    if link.ends.held == next, joined.insert(other).inserted { frontier.append(other) }
                    if other == next, joined.insert(link.ends.held).inserted { frontier.append(link.ends.held) }
                }
            }
        }
        links = links.filter { joined.contains($0.ends.held) }
        guard links.contains(where: { $0.mate != nil }) else { return nil }

        let bodies = known.things(in: scope).filter(joined.contains)
        let stood = bodies.map(known.standing(of:))
        let inside = known.interior(of: scope)
        var place = [Thing: Int]()
        for (index, body) in bodies.enumerated() { place[body] = index + 1 }

        func list(_ vector: SIMD3<Double>) -> [Double] { [vector.x, vector.y, vector.z] }
        var held = [[String: Any]]()
        for link in links {
            let ends = link.ends
            guard let a = place[ends.held] else { continue }
            let b = ends.target.flatMap { place[$0] } ?? 0
            let own = stood[a - 1]
            let onto = b == 0 ? inside : stood[b - 1]
            guard let mate = link.mate else {
                // The face it was begun on: its foot stays in the face, as
                // settling keeps it, and it leans to the face as it does
                // now. Without the second it would be free to tumble about
                // its foot, which no drag of a body on a face ever did.
                guard case let .plane(origin, normal) = ends.onto, case let .point(foot) = ends.own else { continue }
                let along = simd_normalize(normal)
                held.append([
                    "t": "planes", "a": a, "b": b, "at": list(foot),
                    "way": list(own.rotation.inverse.act(onto.rotation.act(along))),
                    "onto": list(origin), "along": list(along), "same": true,
                ])
                continue
            }
            if mate.kind == .anchored {
                held.append(["t": "fixed", "a": a])
                continue
            }
            if mate.kind == .tangent {
                // The round one's axis in the plane a radius off the flat
                // one, by two points of it: each is of the round one's
                // thing, and the plane of the flat one's.
                guard let found = Feature.Mate.tangency(own: ends.own, onto: ends.onto, flipped: mate.isFlipped ?? false) else { continue }
                let (round, flat) = found.ownIsRound ? (a, b) : (b, a)
                for point in [found.round.at, found.round.at + found.round.way * Swift.max(ends.size, 1)] {
                    held.append([
                        "t": "point_plane", "a": round, "b": flat, "at": list(point), "onto": list(found.level),
                        "along": list(found.normal),
                    ])
                }
                continue
            }
            if mate.kind == .locked {
                // As the two stand, which is as the lock has them.
                guard b != 0 else { continue }
                let relative = onto.inverse.then(own)
                let turn = relative.rotation.vector
                held.append(["t": "locked", "a": a, "b": b, "at": list(relative.position), "turn": [turn.x, turn.y, turn.z, turn.w]])
                continue
            }
            if mate.kind == .symmetric {
                // Three things: the two, and the one the plane is of.
                guard let plane = ends.about.flatMap(Feature.Mate.plane(of:)) else { continue }
                let c = ends.aboutThing.flatMap { place[$0] } ?? 0
                let mirror = c == 0 ? inside : stood[c - 1]
                let shown = ends.onto.placed(by: onto).reflected(at: mirror.place(plane.at), normal: mirror.rotation.act(plane.normal))
                let against = mate.isFlipped ?? mate.nearerFlip(own: ends.own.placed(by: own), onto: shown) ?? false
                func item(_ what: String, _ at: SIMD3<Double>, _ way: SIMD3<Double>, _ on: SIMD3<Double>, _ along: SIMD3<Double>) -> [String: Any] {
                    [
                        "t": "mirror", "a": a, "b": b, "c": c, "what": what, "at": list(at), "way": list(way), "onto": list(on),
                        "along": list(along), "about": list(plane.at), "across": list(plane.normal),
                    ]
                }
                if let x = Feature.Mate.plane(of: ends.own), let y = Feature.Mate.plane(of: ends.onto) {
                    held.append(item("planes", x.at, x.normal, y.at, y.normal))
                } else if case let .point(x) = ends.own, case let .point(y) = ends.onto {
                    held.append(item("points", x, .zero, y, .zero))
                } else if let x = Feature.Mate.axis(of: ends.own), let y = Feature.Mate.axis(of: ends.onto) {
                    held.append(item("axes", x.at, against ? -x.way : x.way, y.at, y.way))
                    // Two round edges are center to center as well.
                    if case let .circle(center, _, _, _, _) = ends.own, case let .circle(other, _, _, _, _) = ends.onto {
                        held.append(item("points", center, .zero, other, .zero))
                    }
                }
                continue
            }
            // Which way round, where it has not been said: as it stands.
            let flipped = mate.isFlipped ?? mate.nearerFlip(own: ends.own.placed(by: own), onto: ends.onto.placed(by: onto)) ?? false
            // Each end is in its own thing's coordinates, and what is asked
            // comes out so: what is the held thing's in its own, the rest in
            // the other's.
            guard let asked = try? mate.conditions(own: ends.own, onto: ends.onto, flipped: flipped) else { continue }
            var rest = asked[...]
            // A line that only lies in a plane, by two points of it: of an
            // axis a set way off a face, or midway between two.
            let reach = Swift.max(ends.size, 1)
            if case let .directionAcross(way, _)? = asked.first, asked.count == 2 {
                switch asked[1] {
                case let .pointOnPlane(at, on, normal):
                    for point in [at, at + simd_normalize(way) * reach] {
                        held.append(["t": "point_plane", "a": a, "b": b, "at": list(point), "onto": list(on), "along": list(normal)])
                    }
                    rest = []
                case let .planeOnPoint(level, normal, at):
                    // The plane is the held thing's, and the line the
                    // other's.
                    guard case let .directionAcross(_, along)? = asked.first else { break }
                    for point in [at, at + simd_normalize(along) * reach] {
                        held.append(["t": "point_plane", "a": b, "b": a, "at": list(point), "onto": list(level), "along": list(normal)])
                    }
                    rest = []
                default:
                    break
                }
            }
            if case let .direction(way, facing)? = asked.first, asked.count == 2 {
                switch asked[1] {
                case let .pointOnPlane(at, on, normal) where abs(simd_dot(facing, normal)) > 0.999:
                    held.append([
                        "t": "planes", "a": a, "b": b, "at": list(at), "way": list(way), "onto": list(on),
                        "along": list(normal), "same": simd_dot(facing, normal) > 0,
                    ])
                    rest = []
                case let .pointOnLine(at, on, along) where abs(simd_dot(facing, along)) > 0.999:
                    held.append([
                        "t": "axes", "a": a, "b": b, "at": list(at), "way": list(way), "onto": list(on),
                        "along": list(along), "same": simd_dot(facing, along) > 0,
                    ])
                    rest = []
                case let .pointOnPoint(at, on):
                    held.append([
                        "t": "axes", "a": a, "b": b, "at": list(at), "way": list(way), "onto": list(on),
                        "along": list(facing), "same": true,
                    ])
                    rest = asked[1...]
                default:
                    break
                }
            }
            for condition in rest {
                switch condition {
                case let .direction(way, along):
                    held.append(["t": "direction", "a": a, "b": b, "way": list(way), "along": list(along)])
                case let .pointOnPlane(at, on, normal):
                    held.append(["t": "point_plane", "a": a, "b": b, "at": list(at), "onto": list(on), "along": list(normal)])
                case let .pointOnLine(at, on, along):
                    held.append(["t": "point_line", "a": a, "b": b, "at": list(at), "onto": list(on), "along": list(along)])
                case let .pointOnPoint(at, on):
                    held.append(["t": "points", "a": a, "b": b, "at": list(at), "onto": list(on)])
                case let .planeOnPoint(level, normal, at):
                    held.append(["t": "point_plane", "a": b, "b": a, "at": list(at), "onto": list(level), "along": list(normal)])
                case let .directionAtAngle(way, along, angle):
                    held.append(["t": "angle", "a": a, "b": b, "way": list(way), "along": list(along), "angle": angle])
                case let .pointFromPoint(at, on, distance):
                    held.append(["t": "apart", "a": a, "b": b, "at": list(at), "onto": list(on), "far": distance])
                case let .pointBesideLine(at, on, along, distance):
                    held.append(["t": "beside", "a": a, "b": b, "at": list(at), "onto": list(on), "along": list(along), "far": distance])
                case .directionAcross:
                    // With the point it goes with, which is said above.
                    break
                }
            }
        }
        guard let index = place[thing] else { return nil }
        return AssemblyDrag(
            thing: thing, things: bodies, stood: stood, inside: inside, held: held,
            at: stood[index - 1].inverse.place(grip), size: size
        )
    }

    /// The document with every thing a drag has moved where the drag has it.
    public func placing(_ moves: [Thing: Placement], known: Things? = nil) -> DocumentContents {
        let known = known ?? things
        var contents = self
        for (thing, move) in moves {
            let frame = known.frame(of: thing)
            contents.place(thing, at: frame.inverse.then(move).then(frame).then(known.placement(of: thing)), known: known)
        }
        return contents
    }
}

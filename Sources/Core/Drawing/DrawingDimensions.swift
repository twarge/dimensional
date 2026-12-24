// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CoreText
import Foundation
import simd

// Dimensions on a drawing: what each one measures, read from its view; how
// it is drawn; and how a view is dimensioned without being told how.
//
// A dimension is between things the view shows, so the first step is to
// say what the view's lines are. `ViewShape` is an edge of a solid as its
// view has it: a straight line, a circle or part of one, or neither. That is
// read back out of the facets' corners, which lie on the true edge, so a
// circle's radius is the circle's and not a polygon's.
//
// Dimensioning a drawing automatically gives first what drives its bodies:
// the driving dimensions of their sketches and the lengths of their sweeps,
// each once, on the view that shows it true (see DrawingDrivers.swift).
// Nothing more is added for a body with a history. A body with none, an
// imported solid, is dimensioned from its lines instead, following what a
// draftsman is taught, as far as it can be told from the lines alone:
//
// - Every size is given once on the sheet, on the view that shows it best,
//   and not again on another view of the same thing. Views are taken in
//   order, Front first, and a size already given is passed over.
// - Nothing is measured to a hidden line.
// - A hole is sized where it is seen as a circle, by its diameter, and
//   placed by its center. Holes alike on a view are sized once, "4×".
// - A rounded corner is given by its radius, and those alike once.
// - What is round and seen only from the side, a shaft's steps, is sized
//   by the rim that shows as a line across it, as a diameter.
// - An edge at a slant, a chamfer's, is given by how far it runs each way.
// - Lengths run from one side of the part, the left and the bottom, so that
//   an error in one does not add to the next: baseline dimensioning. A
//   drawing can ask instead for a chain, each from the one before with the
//   last link left out, or for ordinates, each a figure counted from zero.
//   The overall size is the last and outermost.
// - A ball is sized by its outline, "S⌀", and a fillet round a rim by the
//   arc it shows from the side, though neither has an edge there.
// - Dimensions stand outside the view, the shortest nearest it, 10 mm from
//   the outline and 7 mm apart, on whichever side has the more room.
// - Views move apart to make room for them, and where the sheet has not the
//   room the drawing is made to the next smaller scale that has.
//
// What cannot be told from lines is which sizes matter to whoever makes the
// part, which is why a history is asked first. Either way this is a first
// draft for a person to prune, and each dimension it makes is an ordinary
// one that can be moved or taken off.

/// An edge of a solid as a view has it.
public struct ViewShape: Sendable {
    public enum Form: Sendable {
        case line(SIMD2<Double>, SIMD2<Double>)
        /// A circle or part of one: from the angle `start`, `sweep` round
        /// counterclockwise. A whole circle sweeps all the way.
        case circle(center: SIMD2<Double>, radius: Double, start: Double, sweep: Double)
        /// Something else: a spline, or a circle seen at a slant.
        case other
    }

    public var form: Form
    /// Which of the view's solids it is on, and the edge it is, as
    /// `ProjectedLine` has them.
    public var source: Int
    public var edge: Int
    /// No part of it is seen.
    public var isHidden: Bool
    public var low: SIMD2<Double>
    public var high: SIMD2<Double>
    /// What a dimension calls it, where the solid's faces have names that
    /// single it out.
    public var reference: EdgeReference?

    /// The round face it is the outline of, as the solid numbers its faces
    /// from 1, when it is one and not an edge: a ball's, or a ring's seen
    /// along its axis. Then `edge` is 0.
    public var face = 0
    /// That face's name, where it has one that singles it out.
    public var faceName: FaceReference?
    /// The outline of a ball, whose diameter is written "S⌀".
    public var isBall = false
    /// Which of a round face's outlines on this view it is, from 0: a
    /// ring has two, its outer and inner circles or its tube's two ends.
    public var part = 0
    /// It says nothing another outline of its face does not: a ring's
    /// inner circle, or the other end of its tube. It can be measured by
    /// hand, and is passed over when a view is dimensioned for it.
    public var isEcho = false

    /// A line that is a circle seen edge on: the rim of a shaft or of a
    /// hole, whose length on the sheet is a diameter.
    public var isRim = false
    /// A corner of the body and no edge: the faces that meet there. Then
    /// it is a line of no length at the corner's place, and `edge` is 0.
    public var corner: VertexReference?
    /// A bend line of a flat view, by the bend's number, and no edge.
    public var bend = 0

    public var isWholeCircle: Bool {
        if case let .circle(_, _, _, sweep) = form { sweep >= 2 * .pi - 1e-6 } else { false }
    }

    /// The edges of `view`, each as what it is.
    static func shapes(
        of view: ProjectedView, frame: DrawingFrame, origin: SIMD3<Double>,
        named: [(faces: [FaceReference?], edges: [EdgeReference?])],
        unique: Set<String>, rings: [[Int: Ring]], rounds: [[Round]] = []
    ) -> [ViewShape] {
        struct Key: Hashable {
            var source: Int
            var edge: Int
        }
        var order = [Key]()
        var points = [Key: [SIMD2<Double>]]()
        var seen = Set<Key>()
        for line in view.lines where line.kind == .edge && line.edge != 0 {
            let key = Key(source: line.source, edge: line.edge)
            if points[key] == nil { order.append(key) }
            points[key, default: []].append(contentsOf: line.points)
            if !line.isHidden { seen.insert(key) }
        }
        var shapes = [ViewShape]()
        for key in order {
            guard let all = points[key], let first = all.first else { continue }
            var low = first, high = first
            for point in all {
                low = simd_min(low, point)
                high = simd_max(high, point)
            }
            let size = simd_reduce_max(high - low)
            // An edge seen end on is a point, and nothing to measure.
            guard size > 1e-6 else { continue }
            // The corners are single precision, which is what the slack
            // has to cover.
            let slack = Swift.max(1e-4, size * 1e-4)
            var reference: EdgeReference?
            if named.indices.contains(key.source), named[key.source].edges.indices.contains(key.edge - 1),
               let called = named[key.source].edges[key.edge - 1], unique.contains(pair(called)) {
                reference = called
            }
            let form = form(of: all, slack: slack)
            var shape = ViewShape(
                form: form, source: key.source, edge: key.edge, isHidden: !seen.contains(key),
                low: low, high: high, reference: reference
            )
            // A circle of the model that is a line here is seen edge on,
            // and reaches its whole width either side of its middle.
            if case let .line(from, to) = form, rings.indices.contains(key.source), let ring = rings[key.source][key.edge],
               // All of it, and not what a section's plane left of it.
               simd_distance(from, to) >= ring.radius * 1.9 {
                let middle = frame.project(ring.center, from: origin)
                let along = simd_normalize(to - from)
                let ends = (SIMD2(middle.x, middle.y) - along * ring.radius, SIMD2(middle.x, middle.y) + along * ring.radius)
                shape.isRim = true
                shape.form = .line(ends.0, ends.1)
                shape.low = simd_min(ends.0, ends.1)
                shape.high = simd_max(ends.0, ends.1)
            }
            shapes.append(shape)
        }
        shapes = joined(shapes)
        // The round faces that have an outline from here, though no edge
        // of theirs is one: a ball from anywhere, a ring from along its
        // axis and from the side, and as much as there is of either.
        for (source, found) in rounds.enumerated() {
            for round in found {
                for var shape in round.outlines(frame: frame, origin: origin, source: source) {
                    guard case let .circle(center, radius, _, _) = shape.form else { continue }
                    // Where a dome ends on a cylinder, or a fillet on a
                    // flat, an edge draws the same circle, and is the one
                    // to hold on to.
                    let slack = Swift.max(1e-3, radius * 1e-3)
                    let drawn = shapes.firstIndex { other in
                        guard other.source == source, !other.isHidden, other.face == 0 || other.isWholeCircle,
                              case let .circle(middle, size, _, _) = other.form
                        else { return false }
                        return simd_distance(middle, center) <= slack && abs(size - radius) <= slack
                    }
                    if let drawn {
                        // Unless the edge shows less of the circle than
                        // the face has: an edge right on the outline is
                        // drawn in pieces, some of them behind the face.
                        guard case let .circle(_, _, _, sweep) = shape.form,
                              case let .circle(_, _, _, edged) = shapes[drawn].form, edged < sweep - 0.2
                        else { continue }
                        shapes.remove(at: drawn)
                    }
                    if named.indices.contains(source), named[source].faces.indices.contains(round.face - 1),
                       let name = named[source].faces[round.face - 1], unique.contains("face:" + name.key) {
                        shape.faceName = name
                    }
                    shapes.append(shape)
                }
            }
        }
        return shapes
    }

    /// A round face of a solid that has an outline and no edge to show
    /// for it: a ball or part of one, or a ring about one of the model's
    /// axes or part of one, which is what a fillet round a rim is.
    struct Round: Sendable {
        enum Kind: Sendable {
            case ball(radius: Double)
            /// About `axis`, 0 to 2: the radius of the ring, and of its
            /// tube. The tube's is less than nothing where the face is the
            /// hollow side of it, as a fillet in a corner is.
            case ring(axis: Int, major: Double, minor: Double)
        }

        var face: Int
        var center: SIMD3<Double>
        var kind: Kind
        /// The whole of a ball or of a ring, and not a part.
        var isWhole: Bool
        /// A ring that goes all the way round its axis.
        var goesRound = false
        /// The corners of the face's facets, and the surface's normal at each.
        var corners: [(SIMD3<Double>, SIMD3<Double>)]

        /// How far it reaches either side of its center, along each axis,
        /// when it is whole.
        var reach: SIMD3<Double> {
            switch kind {
            case let .ball(radius):
                return SIMD3(repeating: radius)
            case let .ring(axis, major, minor):
                var reach = SIMD3<Double>(repeating: major + minor)
                reach[axis] = minor
                return reach
            }
        }

        /// How near to side on a normal has to be for its corner to be on
        /// the outline: about eight degrees, which is half the widest step
        /// a round face is usually cut into.
        private static let edgeOn = 0.14

        /// How far round a circle the outline goes, from where on it the
        /// corners that are on it lie: all the way, unless there is a gap
        /// wider than facets leave.
        private static func arc(through offsets: [SIMD2<Double>]) -> (start: Double, sweep: Double)? {
            var angles = offsets.map { atan2($0.y, $0.x) }.sorted()
            guard let first = angles.first else { return nil }
            angles.append(first + 2 * .pi)
            var widest = (after: 0.0, width: 0.0)
            for index in 1..<angles.count where angles[index] - angles[index - 1] > widest.width {
                widest = (angles[index], angles[index] - angles[index - 1])
            }
            if widest.width < 50 * .pi / 180 { return (0, 2 * .pi) }
            let sweep = 2 * .pi - widest.width
            // Less than this is a corner of the face, and no arc.
            guard offsets.count >= 3, sweep > 20 * .pi / 180 else { return nil }
            return (widest.after, sweep)
        }

        /// The circles and arcs it is the outline of on a view.
        ///
        /// A ball is one from anywhere. A ring seen along its axis is its
        /// outer circle and its inner one; seen from the side it is the
        /// round ends of its tube, one each side of the axis. The second of
        /// each pair says nothing the first does not, and is marked so.
        func outlines(frame: DrawingFrame, origin: SIMD3<Double>, source: Int) -> [ViewShape] {
            func shape(
                _ middle: SIMD3<Double>, _ radius: Double, _ arc: (start: Double, sweep: Double), part: Int
            ) -> ViewShape {
                let flat = frame.project(middle, from: origin)
                let center = SIMD2(flat.x, flat.y)
                var low = center - SIMD2(repeating: radius), high = center + SIMD2(repeating: radius)
                if arc.sweep < 2 * .pi - 1e-6 {
                    // Part of a circle reaches as far as its ends and the
                    // places between them where it turns back.
                    var turns = [arc.start, arc.start + arc.sweep]
                    for quarter in -4...8 {
                        let turn = Double(quarter) * .pi / 2
                        if turn > arc.start, turn < arc.start + arc.sweep { turns.append(turn) }
                    }
                    let points = turns.map { center + SIMD2(cos($0), sin($0)) * radius }
                    low = points.reduce(points[0]) { simd_min($0, $1) }
                    high = points.reduce(points[0]) { simd_max($0, $1) }
                }
                var shape = ViewShape(
                    form: .circle(center: center, radius: radius, start: arc.start, sweep: arc.sweep), source: source,
                    edge: 0, isHidden: false, low: low, high: high
                )
                shape.face = face
                shape.part = part
                shape.isEcho = part != 0
                return shape
            }
            /// A direction of the model as the view has it, flat.
            func flat(_ way: SIMD3<Double>) -> SIMD2<Double> { SIMD2(simd_dot(way, frame.right), simd_dot(way, frame.up)) }
            let whole = (start: 0.0, sweep: 2 * Double.pi)

            switch kind {
            case let .ball(radius):
                let rim = corners.filter { abs(simd_dot($0.1, frame.toward)) <= Self.edgeOn }.map { flat($0.1) }
                guard let arc = isWhole ? whole : Self.arc(through: rim) else { return [] }
                var ball = shape(center, radius, arc, part: 0)
                ball.isBall = true
                return [ball]

            case let .ring(axis, major, minor):
                var along = SIMD3<Double>.zero
                along[axis] = 1
                /// Which way out from the axis a corner is, by where on
                /// the ring's own circle its part of the tube is centered.
                func outward(_ corner: (SIMD3<Double>, SIMD3<Double>)) -> SIMD3<Double> {
                    var out = corner.0 - corner.1 * minor - center
                    out[axis] = 0
                    return simd_length(out) > 1e-12 ? simd_normalize(out) : .zero
                }
                var found = [ViewShape]()
                if abs(frame.toward[axis]) > 0.5 {
                    // Along the axis: where the tube is widest and
                    // narrowest, if the face gets that far.
                    guard goesRound else { return [] }
                    for (part, side) in [(0, 1.0), (1, -1.0)] {
                        let radius = major + side * minor
                        guard radius > 1e-6, corners.contains(where: { simd_dot($0.1, outward($0)) * side > 0.995 })
                        else { continue }
                        var circle = shape(center, radius, whole, part: part)
                        // The smaller of the two follows from the larger
                        // and the tube, whichever of them this face has.
                        circle.isEcho = side * minor < 0
                        found.append(circle)
                    }
                } else {
                    // From the side: the tube's own section, at each end.
                    let across = simd_normalize(simd_cross(along, frame.toward))
                    for (part, side) in [(0, -1.0), (1, 1.0)] {
                        let rim = corners.filter { corner in
                            let out = outward(corner)
                            return abs(simd_dot(corner.1, frame.toward)) <= Self.edgeOn
                                && abs(simd_dot(out, frame.toward)) <= Self.edgeOn && simd_dot(out, across) * side > 0
                                // What faces the axis is behind the near
                                // side of the ring, and is not seen.
                                && simd_dot(corner.1, out) > -0.1
                        }
                        // A whole ring's tube is a whole circle, said as
                        // one though the half of it nearer the axis is
                        // behind the rest.
                        let arc = isWhole ? whole : Self.arc(through: rim.map { flat($0.1) * (minor < 0 ? -1 : 1) })
                        guard let arc, isWhole || !rim.isEmpty else { continue }
                        found.append(shape(center + across * major * side, abs(minor), arc, part: part))
                    }
                    // With one end only, that one is the first.
                    if found.count == 1 { found[0].isEcho = false }
                }
                return found
            }
        }
    }

    /// The circle nearest some points, by least squares on
    /// x² + y² + ax + by + c = 0, about the points' middle so that the
    /// sums stay small. Nil where they are in a line or all in one place.
    static func circle(nearest points: [SIMD2<Double>]) -> (center: SIMD2<Double>, radius: Double)? {
        guard points.count >= 3 else { return nil }
        let middle = points.reduce(.zero, +) / Double(points.count)
        var sums = simd_double3x3(0)
        var right = SIMD3<Double>.zero
        var spread = 0.0
        for point in points {
            let p = point - middle
            let row = SIMD3(p.x, p.y, 1)
            sums += simd_double3x3(rows: [row * p.x, row * p.y, row])
            right -= row * simd_length_squared(p)
            spread = Swift.max(spread, simd_length_squared(p))
        }
        // Sized by how far apart the points are, so that it means the
        // same for something small as for something large.
        let count = Double(points.count)
        guard spread > 0, abs(sums.determinant) > 1e-9 * spread * spread * count * count * count else { return nil }
        let solved = sums.inverse * right
        let center = SIMD2(-solved.x / 2, -solved.y / 2)
        let squared = simd_length_squared(center) - solved.z
        guard squared > 0 else { return nil }
        return (center + middle, squared.squareRoot())
    }

    /// The balls and rings among a solid's faces, whole or in part.
    ///
    /// Told from the corners of each face's facets and the surface's own
    /// normal at each, which the mesh carries. On a ball, stepping back
    /// along the normal by the radius lands on the center from every
    /// corner; on a ring, stepping back by the tube's radius lands on a
    /// circle about the axis. Both are exact where an outline taken from
    /// the facets stops a little short.
    static func rounds(of mesh: DimensionalMesh) -> [Round] {
        var corners = [Int: [(SIMD3<Double>, SIMD3<Double>)]]()
        for vertex in mesh.vertices where vertex.faceID != 0 {
            corners[Int(vertex.faceID), default: []].append((SIMD3(vertex.position), simd_normalize(SIMD3(vertex.normal))))
        }
        var rounds = [Round]()
        for face in corners.keys.sorted() {
            guard let found = corners[face], found.count >= 9 else { continue }
            let count = Double(found.count)
            let middle = found.reduce(SIMD3<Double>.zero) { $0 + $1.0 } / count
            let facing = found.reduce(SIMD3<Double>.zero) { $0 + $1.1 } / count
            var size = 0.0
            for (point, _) in found { size = Swift.max(size, simd_reduce_max(abs(point - middle))) }
            // Normals are single precision, and are stepped back along by
            // about the size of the thing.
            let slack = Swift.max(1e-3, size * 2e-4)
            /// Whether the normals face every way along `axis`, and so
            /// the face goes all the way over.
            func turnsOver(_ axis: Int) -> Bool {
                found.contains { $0.1[axis] > 0.9 } && found.contains { $0.1[axis] < -0.9 }
            }

            // A ball: the radius that brings every corner back to one place.
            var above = 0.0, below = 0.0
            for (point, normal) in found {
                above += simd_dot(point - middle, normal - facing)
                below += simd_length_squared(normal - facing)
            }
            guard below > 1e-3 * count else { continue }
            let radius = above / below
            let center = middle - facing * radius
            if radius > slack, found.allSatisfy({ simd_distance($0.0 - $0.1 * radius, center) <= slack }) {
                rounds.append(Round(
                    face: face, center: center, kind: .ball(radius: radius), isWhole: (0...2).allSatisfy(turnsOver),
                    corners: found
                ))
                continue
            }

            // A ring about one of the axes: the tube's radius is what
            // brings every corner back to one level along the axis.
            for axis in 0...2 {
                let a = (axis + 1) % 3, b = (axis + 2) % 3
                var above = 0.0, below = 0.0
                for (point, normal) in found {
                    above += (point[axis] - middle[axis]) * (normal[axis] - facing[axis])
                    below += (normal[axis] - facing[axis]) * (normal[axis] - facing[axis])
                }
                guard below > 1e-3 * count else { continue }
                let minor = above / below
                guard abs(minor) > slack else { continue }
                let spine = found.map { $0.0 - $0.1 * minor }
                let level = spine.reduce(0) { $0 + $1[axis] } / count
                guard spine.allSatisfy({ abs($0[axis] - level) <= slack }) else { continue }
                // And there they lie on a circle about the axis.
                let flat = spine.map { SIMD2($0[a], $0[b]) }
                guard let circle = circle(nearest: flat), circle.radius > slack, circle.radius < size * 100,
                      flat.allSatisfy({
                          abs(simd_distance($0, circle.center) - circle.radius) <= Swift.max(slack * 4, circle.radius * 5e-3)
                      })
                else { continue }
                // All the way round the axis, if no gap is wider than
                // facets leave.
                var angles = flat.map { atan2($0.y - circle.center.y, $0.x - circle.center.x) }.sorted()
                angles.append(angles[0] + 2 * .pi)
                let goesRound = (1..<angles.count).allSatisfy { angles[$0] - angles[$0 - 1] < 50 * .pi / 180 }
                var center = SIMD3<Double>.zero
                center[axis] = level
                center[a] = circle.center.x
                center[b] = circle.center.y
                rounds.append(Round(
                    face: face, center: center, kind: .ring(axis: axis, major: circle.radius, minor: minor),
                    isWhole: goesRound && minor > 0 && circle.radius > minor && turnsOver(axis), goesRound: goesRound,
                    corners: found
                ))
                break
            }
        }
        return rounds
    }

    /// How far a solid reaches on a view: the box round its facets'
    /// corners, widened where the surface goes on past the outermost of
    /// them before it turns back.
    ///
    /// The outermost corner of something round is seldom its very widest
    /// place. The surface's own normal there says how far short it is:
    /// where the normal is not quite along the way measured, the surface
    /// is still rising, and how fast the normal turns between that corner
    /// and those about it says how tightly it curves, and so how much
    /// higher it gets. That is exact for a cylinder and a ball, and near
    /// enough for a ring or a spline, whose curve hardly changes in one
    /// facet.
    static func crest(of mesh: DimensionalMesh, frame: DrawingFrame, origin: SIMD3<Double>) -> SheetDrawing.Extent? {
        guard !mesh.vertices.isEmpty else { return nil }
        var reached = [Double]()
        for way in [frame.right, -frame.right, frame.up, -frame.up] {
            let along = SIMD3<Float>(way)
            // The outermost corner of all, and of those on a face: the
            // points along an edge are among the vertices too, and have
            // no normal to go by.
            var farthest = -Float.greatestFiniteMagnitude, best = farthest
            for vertex in mesh.vertices {
                let out = simd_dot(vertex.position, along)
                farthest = Swift.max(farthest, out)
                if vertex.faceID != 0 { best = Swift.max(best, out) }
            }
            // The corners out there, on a face that is still rising.
            let near = best - Swift.max(1e-5, abs(best) * 1e-5)
            var outermost = Set<UInt32>()
            for (index, vertex) in mesh.vertices.enumerated()
            where vertex.faceID != 0 && simd_dot(vertex.position, along) >= near {
                let facing = simd_dot(simd_normalize(vertex.normal), along)
                if facing > 0.9, facing < 1 - 1e-6, outermost.count < 256 { outermost.insert(UInt32(index)) }
            }
            var rise = 0.0
            if !outermost.isEmpty {
                // The corners each is joined to on its own face: past the
                // face's edge the surface is another.
                var joined = [UInt32: [UInt32]]()
                for triangle in stride(from: 0, to: mesh.indices.count - 2, by: 3) {
                    for corner in 0..<3 where outermost.contains(mesh.indices[triangle + corner]) {
                        let index = mesh.indices[triangle + corner]
                        for other in 0..<3 where other != corner {
                            let next = mesh.indices[triangle + other]
                            if mesh.vertices[Int(next)].faceID == mesh.vertices[Int(index)].faceID {
                                joined[index, default: []].append(next)
                            }
                        }
                    }
                }
                for (index, others) in joined {
                    let here = mesh.vertices[Int(index)]
                    let normal = simd_normalize(SIMD3<Double>(here.normal))
                    let facing = simd_dot(normal, way)
                    // Across the surface: the way it rises, and square to that.
                    let uphill = simd_normalize(way - normal * facing)
                    let level = simd_cross(normal, uphill)
                    // How the normal turns for a step each way across it,
                    // as near as the steps to its neighbors all say: the
                    // curve of the surface, which is the same whichever
                    // of the two ways is taken first.
                    var sums = simd_double3x3(0)
                    var right = SIMD3<Double>.zero
                    var goesOn = false
                    var longest = 0.0
                    for other in others {
                        let there = mesh.vertices[Int(other)]
                        let step = SIMD3<Double>(there.position) - SIMD3<Double>(here.position)
                        let turn = simd_normalize(SIMD3<Double>(there.normal)) - normal
                        let a = SIMD2(simd_dot(step, uphill), simd_dot(step, level))
                        let b = SIMD2(simd_dot(turn, uphill), simd_dot(turn, level))
                        for (row, value) in [(SIMD3(a.x, a.y, 0), b.x), (SIMD3(0, a.x, a.y), b.y)] {
                            sums += simd_double3x3(rows: [row * row.x, row * row.y, row * row.z])
                            right += row * value
                        }
                        longest = Swift.max(longest, simd_length(step))
                        // The face has to go on past here the way it rises.
                        if a.x > 0.1 * simd_length(step) { goesOn = true }
                    }
                    guard goesOn, longest > 1e-9, abs(sums.determinant) > 1e-12 * pow(longest, 6) else { continue }
                    let curve = sums.inverse * right
                    // Flat or hollow the way it rises: it gets no higher.
                    guard curve.x > 1e-9 / longest else { continue }
                    // Curved one way only, as a cylinder is, the other way
                    // does not come into it.
                    let both = curve.x * curve.z - curve.y * curve.y
                    let give = curve.z > 0 && both > 1e-6 * curve.x * curve.x ? curve.z / both : 1 / curve.x
                    rise = Swift.max(rise, Swift.min((1 - facing) * give, longest / 4))
                }
            }
            reached.append(Swift.max(Double(farthest), Double(best) + rise) - simd_dot(origin, way))
        }
        return SheetDrawing.Extent(low: SIMD2(-reached[1], -reached[3]), high: SIMD2(reached[0], reached[2]))
    }

    /// The two names of an edge, whichever way round they were said.
    static func pair(_ reference: EdgeReference) -> String {
        reference.a.key < reference.b.key
            ? "\(reference.a.key)|\(reference.b.key)" : "\(reference.b.key)|\(reference.a.key)"
    }

    /// The edges that two names say one of: the others cannot be told
    /// apart by name, and a dimension has to say where they are instead.
    static func uniqueNames(_ named: [(faces: [FaceReference?], edges: [EdgeReference?])]) -> Set<String> {
        var counts = [String: Int]()
        for names in named {
            for reference in names.edges.compactMap({ $0 }) { counts[pair(reference), default: 0] += 1 }
            // And the faces one name says one of, kept apart from the pairs.
            for name in names.faces.compactMap({ $0 }) { counts["face:" + name.key, default: 0] += 1 }
        }
        return Set(counts.filter { $0.value == 1 }.keys)
    }

    /// A circle in the model: where its middle is and how big it is.
    struct Ring: Sendable {
        var center: SIMD3<Double>
        var radius: Double
    }

    /// The edges of a solid that are whole circles, by their numbers.
    ///
    /// Read from the lines the kernel gives for the solid's edges, in the
    /// model and not on a view, because a circle seen edge on is a line
    /// like any other there, and one whose ends fall between the facets'
    /// corners and so read a little short.
    static func rings(of mesh: DimensionalMesh) -> [Int: Ring] {
        var corners = [Int: [SIMD3<Double>]]()
        var lengths = [Int: Double]()
        for segment in 0..<Swift.min(mesh.edgeCount, mesh.edgeIDs.count) {
            let a = Int(mesh.edgeIndices[segment * 2]), b = Int(mesh.edgeIndices[segment * 2 + 1])
            guard mesh.vertices.indices.contains(a), mesh.vertices.indices.contains(b) else { continue }
            let from = SIMD3<Double>(mesh.vertices[a].position), to = SIMD3<Double>(mesh.vertices[b].position)
            let id = Int(mesh.edgeIDs[segment])
            corners[id, default: []].append(from)
            lengths[id, default: 0] += simd_distance(from, to)
        }
        var rings = [Int: Ring]()
        for (id, points) in corners where points.count >= 6 {
            // The circle through three corners well apart, which the rest
            // must then lie on.
            let a = points[0], b = points[points.count / 3], c = points[points.count * 2 / 3]
            let ab = b - a, ac = c - a
            let normal = simd_cross(ab, ac)
            let area = simd_length_squared(normal)
            guard area > 1e-12 else { continue }
            let center = a + (simd_cross(normal, ab) * simd_length_squared(ac)
                + simd_cross(ac, normal) * simd_length_squared(ab)) / (2 * area)
            let radius = simd_distance(a, center)
            let slack = Swift.max(1e-4, radius * 1e-4)
            let flat = simd_normalize(normal)
            guard points.allSatisfy({
                abs(simd_distance($0, center) - radius) <= slack && abs(simd_dot($0 - center, flat)) <= slack
            }) else { continue }
            // All the way round: an arc is no rim.
            guard (lengths[id] ?? 0) >= 0.97 * 2 * .pi * radius else { continue }
            rings[id] = Ring(center: center, radius: radius)
        }
        return rings
    }

    private static func form(of points: [SIMD2<Double>], slack: Double) -> Form {
        // The two corners farthest apart are a line's ends, if it is one.
        func farthest(from point: SIMD2<Double>) -> SIMD2<Double> {
            points.max { simd_distance_squared($0, point) < simd_distance_squared($1, point) } ?? point
        }
        let from = farthest(from: points[0])
        let to = farthest(from: from)
        let along = simd_normalize(to - from)
        let across = SIMD2(-along.y, along.x)
        if points.allSatisfy({ abs(simd_dot($0 - from, across)) <= slack }) { return .line(from, to) }

        guard let circle = circle(nearest: points) else { return .other }
        let radius = circle.radius, middle = circle.center, center = SIMD2<Double>.zero
        guard points.allSatisfy({ abs(simd_length($0 - middle) - radius) <= slack }) else { return .other }

        // How far round it goes: all the way, unless there is a gap between
        // corners wider than the facets are.
        var angles = points.map { point -> Double in
            let offset = point - middle - center
            return atan2(offset.y, offset.x)
        }
        angles.sort()
        var gaps = [(after: Double, width: Double)]()
        for (index, angle) in angles.enumerated() {
            let next = index + 1 < angles.count ? angles[index + 1] : angles[0] + 2 * .pi
            // Pieces meet at corners, which are then there twice.
            if next - angle > 1e-9 { gaps.append((next, next - angle)) }
        }
        guard gaps.count >= 3, let widest = gaps.max(by: { $0.width < $1.width }) else { return .other }
        let typical = gaps.map(\.width).sorted()[gaps.count / 2]
        if widest.width <= typical * 1.6 {
            return .circle(center: center + middle, radius: radius, start: 0, sweep: 2 * .pi)
        }
        return .circle(center: center + middle, radius: radius, start: widest.after, sweep: 2 * .pi - widest.width)
    }

    /// A circle the solid has as two halves, or more pieces, is one circle
    /// on the sheet: the pieces that make a whole one become it.
    private static func joined(_ shapes: [ViewShape]) -> [ViewShape] {
        struct Round: Hashable {
            var source: Int
            var x: Int64, y: Int64, radius: Int64
        }
        var swept = [Round: Double]()
        func round(_ shape: ViewShape) -> Round? {
            guard case let .circle(center, radius, _, sweep) = shape.form, sweep < 2 * .pi - 1e-6 else { return nil }
            let grain = Swift.max(1e-4, radius * 1e-3)
            return Round(
                source: shape.source, x: Int64((center.x / grain).rounded()), y: Int64((center.y / grain).rounded()),
                radius: Int64((radius / grain).rounded())
            )
        }
        for shape in shapes {
            if let key = round(shape), case let .circle(_, _, _, sweep) = shape.form { swept[key, default: 0] += sweep }
        }
        var out = [ViewShape]()
        var whole = [Round: Int]()
        for shape in shapes {
            guard let key = round(shape), (swept[key] ?? 0) >= 2 * .pi - 0.05,
                  case let .circle(center, radius, _, _) = shape.form
            else {
                out.append(shape)
                continue
            }
            if let index = whole[key] {
                out[index].low = simd_min(out[index].low, shape.low)
                out[index].high = simd_max(out[index].high, shape.high)
                out[index].isHidden = out[index].isHidden && shape.isHidden
                if out[index].reference == nil { out[index].reference = shape.reference }
            } else {
                whole[key] = out.count
                var circle = shape
                circle.form = .circle(center: center, radius: radius, start: 0, sweep: 2 * .pi)
                out.append(circle)
            }
        }
        return out
    }
}

/// What a dimension measures, in its view's own plane: millimeters of the
/// model from the point the views share.
public enum DimensionMeasure: Sendable {
    /// One end of a length across or up the sheet: where it is along the
    /// way measured, and how far the thing it is on reaches the other way,
    /// which is where the line out to the dimension starts.
    public struct End: Sendable {
        public var at: Double
        public var low: Double
        public var high: Double
    }

    /// Along `axis` of the sheet, 0 across and 1 up.
    case linear(axis: Int, from: End, to: End)
    case aligned(SIMD2<Double>, SIMD2<Double>)
    /// `isBall` for the outline of a ball, whose size is said "S⌀".
    case radial(center: SIMD2<Double>, radius: Double, start: Double, sweep: Double, isDiameter: Bool, isBall: Bool = false)
    /// Between two lines, each given by its ends, that meet at `vertex`.
    case angular(vertex: SIMD2<Double>, a: (SIMD2<Double>, SIMD2<Double>), b: (SIMD2<Double>, SIMD2<Double>))

    /// The size itself: millimeters, or radians for an angle.
    public var value: Double {
        switch self {
        case let .linear(_, from, to): return abs(to.at - from.at)
        case let .aligned(from, to): return simd_distance(from, to)
        case let .radial(_, radius, _, _, isDiameter, _): return isDiameter ? radius * 2 : radius
        case let .angular(_, a, b):
            let first = simd_normalize(a.1 - a.0), second = simd_normalize(b.1 - b.0)
            // Two lines make two angles; the one they are drawn at is
            // chosen by where the number sits. Here, the smaller.
            return acos(Swift.min(1, abs(simd_dot(first, second))))
        }
    }
}

extension DrawingGeometry {
    /// The box round what a view shows, as dimensions take its sides to
    /// be. The view's lines are the facets', which at the widest of
    /// something round stop a little short of it; a circle and the rim of
    /// one are known exactly, and the box is widened to hold them.
    /// What the picture of the part on `drawing` covers about its place,
    /// in the model's units, once its lines are known: what the views are
    /// put back by (`Drawing.rearrange`), as a new sheet's are put by the
    /// same thing measured from the meshes.
    public func picture(of drawing: Drawing) -> SheetDrawing.Extent? {
        guard let view = drawing.view(showing: .isometric), let bounds = bounds(of: view.id) else { return nil }
        return SheetDrawing.Extent(low: bounds.low, high: bounds.high)
    }

    public func bounds(of view: UUID) -> (low: SIMD2<Double>, high: SIMD2<Double>)? {
        guard let projected = views[view], !projected.isEmpty else { return nil }
        var low = projected.low, high = projected.high
        for shape in shapes[view] ?? [] where !shape.isHidden {
            if case let .circle(center, radius, _, _) = shape.form, shape.isWholeCircle {
                low = simd_min(low, center - SIMD2(repeating: radius))
                high = simd_max(high, center + SIMD2(repeating: radius))
            } else if shape.isRim {
                low = simd_min(low, shape.low)
                high = simd_max(high, shape.high)
            }
        }
        if let reach = reach[view] {
            low = simd_min(low, reach.low)
            high = simd_max(high, reach.high)
        }
        return (low, high)
    }

    /// Where a shape is, as one place: the middle of a line, and of a
    /// circle the middle of as much of it as there is, on the circle and
    /// not at its center, so that two circles about one center are in two
    /// places.
    static func spot(of shape: ViewShape) -> SIMD2<Double> {
        switch shape.form {
        case let .line(from, to):
            return (from + to) / 2
        case let .circle(center, radius, start, sweep):
            let turn = shape.isWholeCircle ? 0 : start + sweep / 2
            return center + SIMD2(cos(turn), sin(turn)) * radius
        case .other:
            return (shape.low + shape.high) / 2
        }
    }

    /// The shape on a view that is the edge `reference` means: the one
    /// edge, of all the bodies drawn, where the faces it names meet. Nil
    /// when there is none, and when there are several, since a dimension
    /// measures to one.
    func bound(_ reference: EdgeReference, among shapes: [ViewShape]) -> ViewShape? {
        var found = [(source: Int, edge: Int)]()
        for (source, topology) in topologies.enumerated() {
            found += topology.resolve(reference).numbers.map { (source, $0) }
            if found.count > 1 { return nil }
        }
        guard let only = found.first else { return nil }
        if let shape = shapes.first(where: { $0.source == only.source && $0.edge == only.edge && $0.face == 0 }) {
            return shape
        }
        // A circle drawn as arcs is one shape under the number of one of
        // them, which knows what it is called.
        guard let named = topologies[only.source].edgeReference(only.edge) else { return nil }
        let wanted = ViewShape.pair(named)
        return shapes.first { $0.source == only.source && $0.reference.map(ViewShape.pair) == wanted }
    }

    /// The shape on a view that is an outline of the round face `face`
    /// means, where it means one face.
    func bound(_ face: FaceReference, part: Int, among shapes: [ViewShape]) -> ViewShape? {
        var found = [(source: Int, face: Int)]()
        for (source, topology) in topologies.enumerated() {
            found += topology.resolve(face).numbers.map { (source, $0) }
            if found.count > 1 { return nil }
        }
        guard let only = found.first else { return nil }
        return shapes.first { $0.source == only.source && $0.face == only.face && $0.part == part }
    }

    /// Where in the model the corner `reference` means is, where it means
    /// one corner of one of the bodies drawn.
    func place(of reference: VertexReference) -> SIMD3<Double>? {
        var found = [SIMD3<Double>]()
        for (source, topology) in topologies.enumerated() {
            for number in topology.resolve(reference).numbers {
                guard let at = topology.place(ofVertex: number) else { continue }
                let placement = placements.indices.contains(source) ? placements[source] : nil
                found.append(placement?.place(at) ?? at)
            }
            if found.count > 1 { return nil }
        }
        return found.first
    }

    /// The corner of a body drawn nearest a place on `view`, within `reach`
    /// of it: what a press on the sheet picks, before the edges that end
    /// there. `point` and `reach` are in the view's own millimeters. Of
    /// corners one behind another it is the one nearest the eye. Only a
    /// corner its faces say is one: three named faces meet there, and
    /// nowhere else on what is drawn. A section's view has none to pick,
    /// since what it shows is cut.
    public func corner(near point: SIMD2<Double>, on view: Drawing.View, within reach: Double) -> ViewShape? {
        guard view.section == nil, !view.isIsometric else { return nil }
        let frame = frame(of: view)
        var near = [(source: Int, number: Int, flat: SIMD3<Double>, distance: Double)]()
        for (source, topology) in topologies.enumerated() {
            let placement = placements.indices.contains(source) ? placements[source] : nil
            for (index, vertex) in topology.vertices.enumerated() where Set(vertex.faces).count >= 3 {
                let flat = frame.project(placement?.place(vertex.at) ?? vertex.at, from: origin)
                let distance = simd_distance(SIMD2(flat.x, flat.y), point)
                if distance <= reach { near.append((source, index + 1, flat, distance)) }
            }
        }
        // The nearest first, and of those in one place the one in front.
        near.sort { abs($0.distance - $1.distance) > 1e-6 ? $0.distance < $1.distance : $0.flat.z > $1.flat.z }
        for found in near {
            guard let reference = topologies[found.source].reference(toVertex: found.number),
                  place(of: reference) != nil
            else { continue }
            let at = SIMD2(found.flat.x, found.flat.y)
            var shape = ViewShape(
                form: .line(at, at), source: found.source, edge: 0, isHidden: false, low: at, high: at, reference: nil
            )
            shape.corner = reference
            return shape
        }
        return nil
    }

    /// What a dimension calls the corner of a body drawn that is at
    /// `point` on `view`: the faces that meet there. Nil where no corner
    /// is, or where one is that its faces do not say.
    public func vertexAnchor(at point: SIMD2<Double>, on view: Drawing.View) -> Drawing.Dimension.Anchor? {
        var size = 1.0
        if let projected = views[view.id] { size = simd_reduce_max(projected.high - projected.low) }
        return corner(near: point, on: view, within: Swift.max(1e-3, size * 1e-3))?.corner.map { .vertex($0) }
    }

    /// The shape an anchor by number means.
    ///
    /// The one with that number, unless it is no longer where the anchor
    /// was made and one other of the body's is: then the body's edges have
    /// been numbered anew, and what is in the place is what is meant. Where
    /// nothing of the body's is in the place there is none: the number
    /// alone would be whatever edge has it now, and a size read from that
    /// is a wrong one that looks right. Only an anchor that was never
    /// given a place, one written by hand, goes by its number.
    func held(_ anchor: Drawing.Dimension.Anchor, among shapes: [ViewShape], on view: Drawing.View) -> ViewShape? {
        var mine = [ViewShape]()
        var numbered: ViewShape?
        var place: SIMD3<Double>?
        /// The body drawn that `feature` is of, whichever it now ends with.
        func drawn(_ feature: UUID) -> Int? {
            features.firstIndex(of: feature) ?? members.firstIndex { $0.contains(feature) }
        }
        switch anchor {
        case let .numbered(feature, edge, at):
            guard let source = drawn(feature) else { return nil }
            mine = shapes.filter { $0.source == source && $0.face == 0 }
            numbered = mine.first { $0.edge == edge }
            place = at
        case let .numberedOutline(feature, face, part, at):
            guard let source = drawn(feature) else { return nil }
            mine = shapes.filter { $0.source == source && $0.face != 0 }
            numbered = mine.first { $0.face == face && $0.part == part }
            place = at
        default:
            return nil
        }
        guard let place else { return numbered }
        let flat = frame(of: view).project(place, from: origin)
        var size = 1.0
        if let projected = views[view.id] { size = simd_reduce_max(projected.high - projected.low) }
        let slack = Swift.max(1e-3, size * 1e-3)
        func isThere(_ shape: ViewShape) -> Bool { simd_distance(Self.spot(of: shape), SIMD2(flat.x, flat.y)) <= slack }
        if let numbered, isThere(numbered) { return numbered }
        // Edges one behind another are in one place on a view, and
        // measure the same: the one seen, of those.
        let there = mine.filter(isThere)
        return there.first { !$0.isHidden } ?? there.first
    }

    /// What a dimension measures as the model now is, or nil if what it
    /// was between is no longer on its view.
    public func measure(_ dimension: Drawing.Dimension, on view: Drawing.View) -> DimensionMeasure? {
        guard let projected = bounds(of: view.id) else { return nil }
        let shapes = self.shapes[view.id] ?? []
        enum Mark {
            case shape(ViewShape)
            case point(SIMD2<Double>)
            case side(Drawing.Dimension.Side)
        }
        var marks = [Mark]()
        for anchor in dimension.anchors {
            switch anchor {
            case let .edge(reference):
                guard let shape = bound(reference, among: shapes) else { return nil }
                marks.append(.shape(shape))
            case let .side(side):
                marks.append(.side(side))
            case let .outline(face, part):
                guard let shape = bound(face, part: part, among: shapes) else { return nil }
                marks.append(.shape(shape))
            case .numbered, .numberedOutline:
                guard let shape = held(anchor, among: shapes, on: view) else { return nil }
                marks.append(.shape(shape))
            case let .vertex(reference):
                guard let point = place(of: reference) else { return nil }
                let flat = frame(of: view).project(point, from: origin)
                marks.append(.point(SIMD2(flat.x, flat.y)))
            case let .point(point):
                let flat = frame(of: view).project(point, from: origin)
                marks.append(.point(SIMD2(flat.x, flat.y)))
            case .origin:
                let flat = frame(of: view).project(objectOrigin, from: origin)
                marks.append(.point(SIMD2(flat.x, flat.y)))
            case let .bend(number):
                guard let shape = shapes.first(where: { $0.bend == number }) else { return nil }
                marks.append(.shape(shape))
            }
        }

        func linear(_ axis: Int) -> DimensionMeasure? {
            let other = 1 - axis
            func end(_ mark: Mark) -> DimensionMeasure.End? {
                switch mark {
                case let .side(side):
                    let sides: [Drawing.Dimension.Side] = axis == 0 ? [.left, .right] : [.bottom, .top]
                    guard let index = sides.firstIndex(of: side) else { return nil }
                    return .init(
                        at: index == 0 ? projected.low[axis] : projected.high[axis],
                        low: projected.low[other], high: projected.high[other]
                    )
                case let .point(point):
                    return .init(at: point[axis], low: point[other], high: point[other])
                case let .shape(shape):
                    switch shape.form {
                    case let .circle(center, _, _, _):
                        return .init(at: center[axis], low: center[other], high: center[other])
                    case let .line(from, to) where abs(from[axis] - to[axis]) <= 1e-4 + 1e-4 * abs(from[other] - to[other]):
                        return .init(
                            at: (from[axis] + to[axis]) / 2, low: Swift.min(from[other], to[other]),
                            high: Swift.max(from[other], to[other])
                        )
                    default:
                        // Not a place along the way measured, so its middle
                        // stands for it.
                        let middle = (shape.low + shape.high) / 2
                        return .init(at: middle[axis], low: middle[other], high: middle[other])
                    }
                }
            }
            if marks.count == 2, let first = end(marks[0]), let second = end(marks[1]) {
                // An ordinate counts from its first to its second,
                // whichever side that is.
                return first.at <= second.at || dimension.isOrdinate
                    ? .linear(axis: axis, from: first, to: second) : .linear(axis: axis, from: second, to: first)
            }
            // One edge alone is measured from its one end to its other.
            if marks.count == 1, case let .shape(shape) = marks[0] {
                var ends = [(shape.low[axis], (shape.low[other] + shape.high[other]) / 2),
                            (shape.high[axis], (shape.low[other] + shape.high[other]) / 2)]
                if case let .line(from, to) = shape.form {
                    ends = from[axis] <= to[axis] ? [(from[axis], from[other]), (to[axis], to[other])]
                        : [(to[axis], to[other]), (from[axis], from[other])]
                }
                return .linear(
                    axis: axis, from: .init(at: ends[0].0, low: ends[0].1, high: ends[0].1),
                    to: .init(at: ends[1].0, low: ends[1].1, high: ends[1].1)
                )
            }
            return nil
        }

        switch dimension.kind {
        case .horizontal:
            return linear(0)
        case .vertical:
            return linear(1)
        case .distance:
            func place(_ mark: Mark) -> SIMD2<Double>? {
                switch mark {
                case .side: return nil
                case let .point(point): return point
                case let .shape(shape):
                    if case let .circle(center, _, _, _) = shape.form { return center }
                    return (shape.low + shape.high) / 2
                }
            }
            if marks.count == 2, let from = place(marks[0]), let to = place(marks[1]) { return .aligned(from, to) }
            if marks.count == 1, case let .shape(shape) = marks[0], case let .line(from, to) = shape.form {
                return .aligned(from, to)
            }
            return nil
        case .hole where marks.count == 2:
            // In a section, across the bore between its two sides, which
            // are the places at its mouth either side of the axis.
            if case let .point(a) = marks[0], case let .point(b) = marks[1] {
                return abs(a.x - b.x) >= abs(a.y - b.y) ? linear(0) : linear(1)
            }
            guard case let .shape(first) = marks[0], case let .line(from, to) = first.form else { return nil }
            return abs(from.x - to.x) <= abs(from.y - to.y) ? linear(0) : linear(1)
        case .radius, .diameter, .hole:
            let isDiameter = dimension.kind != .radius
            if marks.count == 1, case let .shape(shape) = marks[0],
               case let .circle(center, radius, start, sweep) = shape.form {
                return .radial(
                    center: center, radius: radius, start: start, sweep: sweep, isDiameter: isDiameter, isBall: shape.isBall
                )
            }
            // A circle seen edge on is a line as long as it is wide.
            if isDiameter, marks.count == 1, case let .shape(shape) = marks[0], case let .line(from, to) = shape.form {
                let run = abs(to - from), slack = 1e-4 + 1e-4 * simd_reduce_max(run)
                return run.y <= slack ? linear(0) : run.x <= slack ? linear(1) : .aligned(from, to)
            }
            // Where there is no edge to name: its center and a point on it.
            if marks.count == 2, case let .point(center) = marks[0], case let .point(rim) = marks[1] {
                return .radial(
                    center: center, radius: simd_distance(center, rim), start: 0, sweep: 2 * .pi, isDiameter: isDiameter
                )
            }
            return nil
        case .angle:
            guard marks.count == 2, case let .shape(first) = marks[0], case let .shape(second) = marks[1],
                  case let .line(a0, a1) = first.form, case let .line(b0, b1) = second.form
            else { return nil }
            let da = a1 - a0, db = b1 - b0
            let cross = da.x * db.y - da.y * db.x
            // Parallel lines make no angle.
            guard abs(cross) > 1e-9 * simd_length(da) * simd_length(db) else { return nil }
            let offset = b0 - a0
            let along = (offset.x * db.y - offset.y * db.x) / cross
            return .angular(vertex: a0 + da * along, a: (a0, a1), b: (b0, b1))
        }
    }
}

extension SheetDrawing {
    /// How wide `text` is drawn with capitals `height` high, in the same
    /// units.
    public static func width(of text: String, height: Double) -> Double {
        let font = font(capitals: height)
        // A symbol drawn as strokes takes a figure's room.
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: symbolRuns(text).set, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
        ))
        return CTLineGetTypographicBounds(line, nil, nil, nil)
    }
}

extension Drawing {
    /// The height of a dimension's figures, on the sheet.
    static let figureHeight = 3.0
    /// How long an arrowhead is.
    static let arrow = 3.0
    /// How far the first dimension stands from the outline of its view,
    /// and each one after from the one before.
    static let firstStand = 10.0
    static let nextStand = 7.0

    /// A length as a dimension writes it: to the hundredth of a millimeter,
    /// and no zeros after it.
    public static func lengthText(_ value: Double) -> String {
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    /// What a dimension says, its lengths written as `figures` has them.
    public static func text(of dimension: Dimension, measuring measure: DimensionMeasure, figures: Figures = Figures()) -> String {
        switch measure {
        case .linear, .aligned:
            // A diameter measured along a line is still said as one.
            // And a chamfer's distance back with its angle after it.
            return text(
                of: dimension,
                size: (dimension.kind == .diameter || dimension.kind == .hole ? "⌀" : "") + figures.length(measure.value)
                    + (dimension.chamferAngle.map { " × " + figures.angle($0) + "°" } ?? ""),
                figures: figures
            )
        case let .radial(_, _, _, _, isDiameter, isBall):
            return text(of: dimension, size: (isBall ? "S" : "") + (isDiameter ? "⌀" : "R") + figures.length(measure.value), figures: figures)
        case .angular:
            return text(of: dimension, size: figures.angle(measure.value * 180 / .pi) + "°", figures: figures, isAngle: true)
        }
    }

    /// The size with what goes round it: how many alike before, and after
    /// it what it may be out by and its class of fit. A reference
    /// dimension is in brackets, and says neither: nothing is made to it.
    static func text(of dimension: Dimension, size: String, figures: Figures = Figures(), isAngle: Bool = false) -> String {
        var text = (dimension.count > 1 ? "\(dimension.count)× " : "") + size
        if dimension.isReference { return "(\(text))" }
        if let tolerance = dimension.tolerance {
            // An angle's in degrees, a length's as the drawing's lengths.
            let figure: (Double) -> String = isAngle ? { figures.angle($0) + "°" } : { figures.length($0) }
            text += tolerance.upper == tolerance.lower
                ? " ±\(figure(tolerance.upper))"
                : " +\(figure(tolerance.upper))/−\(figure(tolerance.lower))"
        }
        if !dimension.fit.isEmpty { text += " " + dimension.fit }
        return text
    }

    /// The same in the pieces a sheet sets it in, where what it may be
    /// over differs from what it may be under: the size, then the two
    /// limits small and one above the other, then the fit. Nil where it is
    /// all one line.
    static func pieces(
        of dimension: Dimension, size: String, figures: Figures = Figures()
    ) -> (size: String, over: String, under: String, fit: String)? {
        guard !dimension.isReference, let tolerance = dimension.tolerance, tolerance.upper != tolerance.lower
        else { return nil }
        return (
            (dimension.count > 1 ? "\(dimension.count)× " : "") + size,
            "+" + figures.length(tolerance.upper), "−" + figures.length(tolerance.lower), dimension.fit
        )
    }

    public func dimension(_ id: UUID?) -> Dimension? {
        guard let id else { return nil }
        return dimensions.first { $0.id == id }
    }

    /// Draws every dimension, and on each view that has any the center of
    /// each of its circles, which is what a hole is placed by, and the
    /// bolt circles its holes are set round.
    func drawDimensions(_ geometry: DrawingGeometry, into out: inout SheetDrawing) {
        let measured = Set(dimensions.map(\.view))
        for view in views where measured.contains(view.id) {
            let scale = self.scale(of: view)
            let maps = breakMaps(of: view, in: geometry)
            var marked = Set<SIMD2<Int64>>()
            let circles = (geometry.shapes[view.id] ?? []).filter { $0.isWholeCircle && !$0.isHidden }
            // The holes of a bolt circle are marked along the way out from
            // its middle, with the circle itself (DrawingBoltCircles.swift).
            let onCircles = drawBoltCircles(on: view, in: geometry, broken: maps, into: &out)
            let near = Swift.max(1e-3, (geometry.views[view.id].map { simd_reduce_max($0.high - $0.low) } ?? 1) * 1e-4)
            // The widest first, so that circles about one center share the
            // mark of the widest.
            let widest = circles.sorted { $0.high.x - $0.low.x > $1.high.x - $1.low.x }
            for shape in widest {
                guard case let .circle(center, radius, _, _) = shape.form,
                      !onCircles.contains(where: { simd_distance($0, center) <= near }),
                      // Not one a break has left out.
                      let center = maps.forward(center)
                else { continue }
                let key = SIMD2(Int64((center.x * 1e3).rounded()), Int64((center.y * 1e3).rounded()))
                guard marked.insert(key).inserted else { continue }
                let middle = view.position + center * scale
                let reach = radius * scale + 2
                // A small cross at the center and, past a gap, a line out
                // beyond the circle each way.
                for way in [SIMD2<Double>(1, 0), SIMD2(0, 1)] {
                    out.strokes.append(.init(points: [middle - way * 1.2, middle + way * 1.2], weight: .thin, view: view.id, layer: .center))
                    guard reach > 3.2 else { continue }
                    for side in [-1.0, 1.0] {
                        out.strokes.append(.init(
                            points: [middle + way * side * 2.2, middle + way * side * reach], weight: .thin, view: view.id,
                            layer: .center
                        ))
                    }
                }
            }
        }
        for dimension in dimensions {
            guard let view = self.view(dimension.view) else { continue }
            guard let measure = geometry.measure(dimension, on: view) else {
                drawLost(dimension, on: view, into: &out)
                continue
            }
            draw(
                dimension, measure, on: view, broken: breakMaps(of: view, in: geometry),
                callout: callout(of: dimension, measure, on: view, in: geometry),
                saying: calloutFigures(of: dimension, measure, on: view, in: geometry), into: &out
            )
        }
    }

    /// What a dimension says on the sheet once what it measured between is
    /// no longer on its view.
    public static let lostText = "Lost"

    /// A dimension with nothing left to measure: the word where its figures
    /// were, in a box of dashes, so that the sheet does not go out a size
    /// short with nothing to show for it. It takes the room its figures
    /// did, and is picked and removed there as they were.
    private func drawLost(_ dimension: Dimension, on view: View, into out: inout SheetDrawing) {
        let id = dimension.id
        let height = Self.figureHeight
        let middle = view.position + dimension.labelOffset
        let half = SIMD2(SheetDrawing.width(of: Self.lostText, height: height) / 2 + 1.5, height / 2 + 1.5)
        out.labels.append(.init(
            text: Self.lostText, position: middle - SIMD2(0, height / 2), height: height, anchor: .middle, view: id
        ))
        let low = middle - half, high = middle + half
        out.strokes.append(.init(
            points: [low, SIMD2(high.x, low.y), high, SIMD2(low.x, high.y), low], weight: .hidden, view: id
        ))
        out.dimensions[id] = .init(low: low, high: high)
    }

    /// `maps` are the breaks of its view: what is measured is the model
    /// whole, and is drawn where the breaks have moved it to.
    private func draw(
        _ dimension: Dimension, _ measure: DimensionMeasure, on view: View, broken maps: [BreakMap] = [],
        callout: [String]? = nil, saying parts: [CalloutFigure] = [], into out: inout SheetDrawing
    ) {
        let scale = self.scale(of: view)
        let id = dimension.id
        if let callout, !callout.isEmpty {
            drawCallout(callout, saying: parts, dimension, measure, on: view, broken: maps, into: &out)
            return
        }
        let height = Self.figureHeight
        // Limits that differ are set small, one over the other.
        let small = height * 0.62
        // The named value it gives, said in place of the figures or small
        // under them.
        let named = valueNames == .none ? nil : dimension.valueName
        let text = named.flatMap { name in
            valueNames == .only ? Self.text(of: dimension, size: name, figures: self.figures) : nil
        } ?? Self.text(of: dimension, measuring: measure, figures: self.figures)
        let note = valueNames == .under ? named : nil
        var pieces: (size: String, over: String, under: String, fit: String)?
        if case .angular = measure {} else if named == nil || valueNames == .under {
            var plain = dimension
            plain.tolerance = nil
            plain.fit = ""
            plain.count = 1
            pieces = Self.pieces(of: dimension, size: Self.text(of: plain, measuring: measure, figures: self.figures), figures: self.figures)
        }
        let widths = pieces.map { pieces in
            (
                size: SheetDrawing.width(of: pieces.size, height: height),
                limits: Swift.max(
                    SheetDrawing.width(of: pieces.over, height: small), SheetDrawing.width(of: pieces.under, height: small)
                ),
                fit: pieces.fit.isEmpty ? 0 : SheetDrawing.width(of: pieces.fit, height: height) + 0.8
            )
        }
        let width = widths.map { $0.size + 0.8 + $0.limits + $0.fit } ?? SheetDrawing.width(of: text, height: height)
        let label = view.position + dimension.labelOffset
        func place(_ point: SIMD2<Double>) -> SIMD2<Double> { view.position + maps.clamped(point) * scale }
        /// A place along one way across the view, as the breaks move it.
        func moved(_ value: Double, _ axis: Int) -> Double {
            maps.first { $0.axis == axis }?.clamped(value) ?? value
        }
        func stroke(_ points: [SIMD2<Double>]) {
            out.strokes.append(.init(points: points, weight: .dimension, view: id))
        }
        /// An arrowhead with its point at `tip`, pointing along `way`.
        func head(at tip: SIMD2<Double>, pointing way: SIMD2<Double>) {
            let back = tip - way * Self.arrow, side = SIMD2(-way.y, way.x) * 0.5
            out.fills.append(.init(points: [tip, back + side, back - side], view: id))
        }
        /// The figures, their middle at `middle`, turned to read along
        /// `along`, and the room they take, which is where a press finds
        /// the dimension.
        func figures(middle: SIMD2<Double>, along: SIMD2<Double>) {
            let up = SIMD2(-along.y, along.x)
            let angle = atan2(along.y, along.x)
            if let pieces, let widths {
                let start = middle - along * width / 2 - up * height / 2
                let limits = start + along * (widths.size + 0.8)
                out.labels.append(.init(text: pieces.size, position: start, height: height, view: id, angle: angle))
                out.labels.append(.init(
                    text: pieces.over, position: limits + up * height * 0.62, height: small, view: id, angle: angle
                ))
                out.labels.append(.init(
                    text: pieces.under, position: limits - up * height * 0.2, height: small, view: id, angle: angle
                ))
                if !pieces.fit.isEmpty {
                    out.labels.append(.init(
                        text: pieces.fit, position: limits + along * (widths.limits + 0.8), height: height, view: id, angle: angle
                    ))
                }
            } else {
                out.labels.append(.init(
                    text: text, position: middle - up * height / 2, height: height, anchor: .middle, view: id, angle: angle
                ))
            }
            // The name small under the dimension's line, across it from the
            // figures, which stand 1 clear of the line.
            var below = 0.0
            if let note {
                below = 1 + small + 0.8
                out.labels.append(.init(
                    text: note, position: middle - up * (height / 2 + below), height: small, anchor: .middle,
                    view: id, angle: angle
                ))
            }
            var low = middle, high = middle
            // Stacked limits stand a little above and below the figures.
            let tall = pieces == nil ? height / 2 + 1 : height * 0.75 + 1
            let noteWidth = note.map { SheetDrawing.width(of: $0, height: small) } ?? 0
            for corner in [SIMD2<Double>(-1, -1), SIMD2(1, -1), SIMD2(1, 1), SIMD2(-1, 1)] {
                let point = middle + along * corner.x * (Swift.max(width, noteWidth) / 2 + 1)
                    + up * corner.y * tall - up * (corner.y < 0 ? below : 0)
                low = simd_min(low, point)
                high = simd_max(high, point)
            }
            out.dimensions[id] = .init(low: low, high: high)
        }
        /// A dimension between two points, on a line through the label
        /// that runs along `along`. `stand` is the side of that line the
        /// figures sit on.
        /// `gaps` are where breaks the dimension crosses are, as places
        /// along `along` on the sheet: its line wears a small S at each.
        func span(
            _ first: SIMD2<Double>, _ second: SIMD2<Double>, along: SIMD2<Double>, stand: SIMD2<Double>, gaps: [Double] = []
        ) {
            let level = simd_dot(label, stand)
            var ends = [SIMD2<Double>]()
            for foot in [first, second] {
                let rise = level - simd_dot(foot, stand)
                ends.append(foot + stand * rise)
                // From just clear of what is measured to just past the
                // dimension's own line.
                guard abs(rise) > 1.5 else { continue }
                let way = stand * (rise > 0 ? 1 : -1)
                stroke([foot + way, foot + stand * rise + way * 2])
            }
            if simd_dot(ends[1] - ends[0], along) < 0 { ends.swapAt(0, 1) }
            let length = simd_dot(ends[1] - ends[0], along)
            let center = simd_dot(label - ends[0], along)
            // With no room between the two for both arrows, they point in
            // from outside.
            let inside = length >= 2 * Self.arrow + 1
            var from = inside ? 0 : -2 * Self.arrow, to = inside ? length : length + 2 * Self.arrow
            // And the line reaches under the figures, wherever they are.
            if center < 0 || center > length || width + 1 > length {
                from = Swift.min(from, center - width / 2 - 1)
                to = Swift.max(to, center + width / 2 + 1)
            }
            // Where the line crosses a break, it is broken as the view is:
            // two small S's standing across it a little apart, the line
            // ending at each. Not under the figures, nor on an arrow:
            // beside the figures where the gap is under them, and not at
            // all where there is no room.
            var marks = [Double]()
            let half = Self.breakMarkReach
            let under = (center - width / 2 - 1)...(center + width / 2 + 1)
            for gap in gaps {
                var at = gap - simd_dot(ends[0], along)
                if under.contains(at - half) || under.contains(at + half) || (at - half...at + half).contains(center) {
                    at = at < center ? under.lowerBound - half - 1 : under.upperBound + half + 1
                }
                guard at - half > Self.arrow + 1, at + half < length - Self.arrow - 1,
                      !marks.contains(where: { abs($0 - at) < 2 * half + 1 })
                else { continue }
                marks.append(at)
            }
            marks.sort()
            var start = from
            let pair = Self.breakMarks()
            for at in marks {
                // Each S crosses the line at its middle.
                stroke([ends[0] + along * start, ends[0] + along * (at - Self.breakMarkGap / 2)])
                for mark in pair { stroke(mark.map { ends[0] + along * (at + $0.x) + stand * $0.y }) }
                start = at + Self.breakMarkGap / 2
            }
            stroke([ends[0] + along * start, ends[0] + along * to])
            head(at: ends[0], pointing: inside ? -along : along)
            head(at: ends[1], pointing: inside ? along : -along)
            figures(middle: ends[0] + along * center + stand * (1 + height / 2), along: along)
        }

        switch measure {
        case let .linear(axis, from, to):
            let other = 1 - axis
            var along = SIMD2<Double>.zero
            along[axis] = 1
            // Figures sit above a level line, and to the left of an
            // upright one, where they read from the right of the sheet.
            let stand = axis == 0 ? SIMD2<Double>(0, 1) : SIMD2(-1, 0)
            func foot(_ end: DimensionMeasure.End) -> SIMD2<Double> {
                var point = SIMD2<Double>.zero
                point[axis] = view.position[axis] + moved(end.at, axis) * scale
                // From the part of the thing nearest the dimension's line.
                point[other] = Swift.min(
                    Swift.max(label[other], view.position[other] + moved(end.low, other) * scale),
                    view.position[other] + moved(end.high, other) * scale
                )
                return point
            }
            guard dimension.isOrdinate else {
                // The breaks between its two ends, at the middle of each gap.
                var gaps = [Double]()
                if marksBrokenDimensions, let map = maps.first(where: { $0.axis == axis }) {
                    let low = Swift.min(from.at, to.at), high = Swift.max(from.at, to.at)
                    for line in map.lines where line.cut.a >= low - 1e-9 && line.cut.b <= high + 1e-9 {
                        gaps.append(view.position[axis] + (line.low + line.high) / 2 * scale)
                    }
                }
                span(foot(from), foot(to), along: along, stand: stand, gaps: gaps)
                break
            }
            // A line straight out from what is measured to the level the
            // figures are at, stepping aside near its end where the
            // figures were moved clear of their neighbors', and the
            // figure beyond it, reading along it.
            let start = foot(to)
            var out = SIMD2<Double>.zero
            out[other] = label[other] >= start[other] ? 1 : -1
            let reach = abs(label[other] - start[other])
            var turned = start + out * Swift.max(reach - 6, 1)
            var landed = turned + out * 4
            landed[axis] = label[axis]
            if reach < 7 { turned = landed }
            var end = landed
            end[other] = label[other]
            stroke([start + out, turned, landed, end])
            figures(middle: end + out * (1.5 + width / 2), along: axis == 0 ? SIMD2(0, 1) : SIMD2(1, 0))

        case let .aligned(from, to):
            var along = simd_normalize(to - from)
            guard along.x.isFinite else { return }
            // Read from the bottom of the sheet or from its right.
            if along.x < -1e-9 || (abs(along.x) <= 1e-9 && along.y < 0) { along = -along }
            span(place(from), place(to), along: along, stand: SIMD2(-along.y, along.x))

        case let .radial(center, radius, start, sweep, isDiameter, _):
            let middle = place(center), reach = radius * scale
            var ray = label - middle
            let distance = simd_length(ray)
            ray = distance > 1e-6 ? ray / distance : SIMD2(0.5.squareRoot(), 0.5.squareRoot())
            // On part of a circle, the arrow touches the part there is.
            if sweep < 2 * .pi - 1e-6 {
                var turn = (atan2(ray.y, ray.x) - start).truncatingRemainder(dividingBy: 2 * .pi)
                if turn < 0 { turn += 2 * .pi }
                if turn > sweep { turn = turn - sweep < 2 * .pi - turn ? sweep : 0 }
                ray = SIMD2(cos(start + turn), sin(start + turn))
            }
            let rim = middle + ray * reach
            if distance > reach {
                // From the figures in to the circle, pointing at its center.
                let way = simd_normalize(rim - label)
                stroke([label, rim])
                head(at: rim, pointing: way.x.isFinite ? way : -ray)
                // And a short level line for the figures to stand at the
                // end of, on the side away from the circle.
                let side: Double = label.x >= rim.x ? 1 : -1
                stroke([label, label + SIMD2(side * 2, 0)])
                figures(middle: label + SIMD2(side * (3 + width / 2), 0), along: SIMD2(1, 0))
            } else {
                // Inside it: a diameter right across, a radius out from
                // the center, and the figures over the line.
                stroke([isDiameter ? middle - ray * reach : middle, rim])
                head(at: rim, pointing: ray)
                if isDiameter { head(at: middle - ray * reach, pointing: -ray) }
                figures(middle: label + SIMD2(0, 1 + height / 2), along: SIMD2(1, 0))
            }

        case let .angular(vertex, a, b):
            let corner = place(vertex)
            let reach = Swift.max(simd_length(label - corner), 4)
            let toward = label - corner
            /// The way along a line that the figures are on the side of.
            func way(_ line: (SIMD2<Double>, SIMD2<Double>)) -> SIMD2<Double> {
                let along = simd_normalize(line.1 - line.0)
                return simd_dot(along, toward) >= 0 ? along : -along
            }
            let first = way(a), second = way(b)
            let from = atan2(first.y, first.x)
            var turn = atan2(second.y, second.x) - from
            if turn > .pi { turn -= 2 * .pi }
            if turn < -.pi { turn += 2 * .pi }
            let steps = Swift.max(8, Int(abs(turn) * reach / 1.5))
            stroke((0...steps).map { step in
                let angle = from + turn * Double(step) / Double(steps)
                return corner + SIMD2(cos(angle), sin(angle)) * reach
            })
            let spin: Double = turn >= 0 ? 1 : -1
            head(at: corner + first * reach, pointing: SIMD2(first.y, -first.x) * spin)
            head(at: corner + second * reach, pointing: SIMD2(-second.y, second.x) * spin)
            // Each line carried on out to the arc, where it stops short.
            for (line, along) in [(a, first), (b, second)] {
                let far = Swift.max(simd_dot(place(line.0) - corner, along), simd_dot(place(line.1) - corner, along))
                if far < reach - 1 { stroke([corner + along * (far + 1), corner + along * (reach + 2)]) }
            }
            let between = from + turn / 2
            // The angle drawn is the one the figures are in, which is the
            // one written.
            let said = Self.text(of: dimension, size: self.figures.angle(abs(turn) * 180 / .pi) + "°", figures: self.figures, isAngle: true)
            let room = SheetDrawing.width(of: said, height: height)
            let spot = corner + SIMD2(cos(between), sin(between)) * (reach + 2 + height / 2)
            out.labels.append(.init(
                text: said, position: spot - SIMD2(0, height / 2), height: height, anchor: .middle, view: id
            ))
            out.dimensions[id] = .init(
                low: spot - SIMD2(room / 2 + 1, height / 2 + 1), high: spot + SIMD2(room / 2 + 1, height / 2 + 1)
            )
        }
    }
}

// MARK: Placing dimensions

extension Drawing {
    /// The room on the sheet between a view's outline and the nearest
    /// thing on each side of it: another view, the title block or the frame.
    private func clearance(of view: View, in geometry: DrawingGeometry) -> [Dimension.Side: Double] {
        guard let own = outline(of: view, in: geometry) else { return [:] }
        let margin = DrawingSheet.margin
        let others = neighbors(of: view, in: geometry)
        var room: [Dimension.Side: Double] = [
            .left: own.low.x - margin, .right: sheet.extent.x - margin - own.high.x,
            .bottom: own.low.y - margin, .top: sheet.extent.y - margin - own.high.y,
        ]
        for other in others {
            let level = other.low.y < own.high.y && other.high.y > own.low.y
            let inLine = other.low.x < own.high.x && other.high.x > own.low.x
            if level, other.low.x >= own.high.x { room[.right] = Swift.min(room[.right] ?? 0, other.low.x - own.high.x) }
            if level, other.high.x <= own.low.x { room[.left] = Swift.min(room[.left] ?? 0, own.low.x - other.high.x) }
            if inLine, other.low.y >= own.high.y { room[.top] = Swift.min(room[.top] ?? 0, other.low.y - own.high.y) }
            if inLine, other.high.y <= own.low.y { room[.bottom] = Swift.min(room[.bottom] ?? 0, own.low.y - other.high.y) }
        }
        return room
    }

    /// The room a view's lines take on the sheet, as its breaks leave it.
    private func outline(of view: View, in geometry: DrawingGeometry) -> SheetDrawing.Extent? {
        guard let projected = shown(view, in: geometry), !projected.isEmpty else { return nil }
        let scale = self.scale(of: view)
        return .init(low: view.position + projected.low * scale, high: view.position + projected.high * scale)
    }

    /// What else is on the sheet that a view's dimensions keep off: the
    /// other views, and the title block.
    private func neighbors(of view: View, in geometry: DrawingGeometry) -> [SheetDrawing.Extent] {
        let margin = DrawingSheet.margin
        return views.filter { $0.id != view.id }.compactMap { outline(of: $0, in: geometry) } + [.init(
            low: SIMD2(sheet.extent.x - margin - Self.titleBlockWidth, margin),
            high: SIMD2(sheet.extent.x - margin, margin + titleBlockHeight)
        )]
    }

    /// What stands beside a view already, on each side, that dimensions
    /// have to start beyond: the ends of the cutting lines of sections cut
    /// on it, with their arrows and letters, and a section's own name
    /// under it.
    private func taken(beside view: View) -> [Dimension.Side: Double] {
        var taken: [Dimension.Side: Double] = [:]
        if view.section != nil { taken[.bottom] = 12 }
        for other in views {
            guard let section = other.section, section.parent == view.id else { continue }
            var axis = SIMD3<Double>.zero
            axis[section.axis.index] = 1
            // A plane square to what runs across the view is a line up it,
            // and sticks out above and below.
            if abs(simd_dot(baseFrame(of: view).right, axis)) > 0.5 {
                taken[.top] = 14
                taken[.bottom] = Swift.max(taken[.bottom] ?? 0, 14)
            } else if abs(simd_dot(baseFrame(of: view).up, axis)) > 0.5 {
                taken[.left] = 14
                taken[.right] = 14
            }
        }
        return taken
    }

    /// Puts the dimensions of a view where they go by default. Lengths
    /// stand outside it on the side with the more room, in rows: each in
    /// the nearest row it does not overlap another in, the shortest first,
    /// so that those from one side stack outward and those end to end
    /// share a row. A radius, a diameter and a hole's callout stand outside
    /// it too, a leader in to the circle from the nearest side that has
    /// the room: nothing is written over the part. A straight distance or
    /// an angle stays where it was put.
    public mutating func arrangeDimensions(on id: UUID, in geometry: DrawingGeometry) {
        guard let view = self.view(id), let projected = geometry.bounds(of: id) else { return }
        let scale = self.scale(of: view)
        // What is measured is of the view whole; where it is drawn is
        // where the view's breaks have moved it to.
        let maps = breakMaps(of: view, in: geometry)
        func at(_ point: SIMD2<Double>) -> SIMD2<Double> { maps.clamped(point) * scale }
        func moved(_ value: Double, _ axis: Int) -> Double { (maps.first { $0.axis == axis }?.clamped(value) ?? value) * scale }
        let room = clearance(of: view, in: geometry)
        let beside = taken(beside: view)
        var measures = [(index: Int, measure: DimensionMeasure)]()
        for index in dimensions.indices where dimensions[index].view == id {
            if let measure = geometry.measure(dimensions[index], on: view) { measures.append((index, measure)) }
        }
        let low = at(projected.low), high = at(projected.high)
        /// How far out the lengths reach on each side they are on.
        var stacked: [Dimension.Side: Double] = [:]
        /// The room the figures already placed take, about the view's middle.
        var figures = [SheetDrawing.Extent]()

        for axis in 0...1 {
            let other = 1 - axis
            struct Length {
                var index: Int
                var from: Double
                var to: Double
                var width: Double
            }
            var lengths = [Length](), ordinates = [Length]()
            for (index, measure) in measures {
                guard case let .linear(along, from, to) = measure, along == axis else { continue }
                let width = SheetDrawing.width(
                    of: Self.text(of: dimensions[index], measuring: measure, figures: self.figures), height: Self.figureHeight
                )
                let length = Length(index: index, from: moved(from.at, axis), to: moved(to.at, axis), width: width)
                if dimensions[index].isOrdinate { ordinates.append(length) } else { lengths.append(length) }
            }
            guard !lengths.isEmpty || !ordinates.isEmpty else { continue }
            let sides: (Dimension.Side, Dimension.Side) = axis == 0 ? (.bottom, .top) : (.left, .right)
            // The room left once what is beside the view already is taken off.
            let before = (room[sides.0] ?? 0) - (beside[sides.0] ?? 0) >= (room[sides.1] ?? 0) - (beside[sides.1] ?? 0)
            let side = before ? sides.0 : sides.1
            var stand = Self.firstStand + (beside[side] ?? 0)
            func level(_ stand: Double) -> Double { before ? low[other] - stand : high[other] + stand }
            // The other side takes the rows this one has not the room for,
            // where it has: a row that ran on would be written over the
            // view beside, or off the sheet.
            let opposite = before ? sides.1 : sides.0
            let oppositeStand = Self.firstStand + (beside[opposite] ?? 0)
            /// Whether a row standing `stand` out on `side` is clear of
            /// what is beside the view there: its line, and its figures,
            /// which are over the line or on its left.
            func isClear(_ stand: Double, on side: Dimension.Side) -> Bool {
                stand + (side == .top || side == .left ? Self.figureHeight + 2 : 1) <= (room[side] ?? 0) - 1
            }
            func keep(_ offset: SIMD2<Double>, _ width: Double, upright: Bool) {
                var half = SIMD2(width / 2 + 1, Self.figureHeight / 2 + 2)
                if upright { half = SIMD2(half.y, half.x) }
                figures.append(.init(low: offset - half, high: offset + half))
            }

            // Ordinates first, all at one level, each at its own place
            // along; one too near the last is moved along clear of it.
            if !ordinates.isEmpty {
                ordinates.sort { $0.to < $1.to }
                // Where a run of them would push one far from what it
                // measures, it goes to a second level further out instead,
                // where it can stand nearer: every leader stays short.
                let widest = ordinates.map(\.width).max() ?? 0
                let levels = [stand, stand + widest + 7]
                var last = [-Double.greatestFiniteMagnitude, -Double.greatestFiniteMagnitude]
                var staggered = false
                for ordinate in ordinates {
                    let step = Self.figureHeight + 1.5
                    var lane = 0
                    var place = Swift.max(ordinate.to, last[0] + step)
                    if place - ordinate.to > 3 * Self.figureHeight {
                        let further = Swift.max(ordinate.to, last[1] + step)
                        if further < place {
                            lane = 1
                            place = further
                            staggered = true
                        }
                    }
                    last[lane] = place
                    var offset = SIMD2<Double>.zero
                    offset[axis] = place
                    offset[other] = level(levels[lane])
                    dimensions[ordinate.index].labelOffset = offset
                    var middle = offset
                    middle[other] += (before ? -1 : 1) * (1.5 + ordinate.width / 2)
                    keep(middle, ordinate.width, upright: axis == 0)
                }
                stand = (staggered ? levels[1] : levels[0]) + widest + 3 + Self.nextStand
            }

            lengths.sort { ($0.to - $0.from, $0.from) < ($1.to - $1.from, $1.from) }
            /// What each row holds: the stretch along it that each
            /// dimension takes with its figures, and where each ends.
            var rows = [(spans: [ClosedRange<Double>], ends: [Double])]()
            for length in lengths {
                let span = length.to - length.from
                let fits = span >= length.width + 2
                // Between the two where there is room for the figures, and
                // otherwise past the far one, beyond its arrow.
                var center = fits ? (length.from + length.to) / 2 : length.to + 2 * Self.arrow + 1 + length.width / 2
                let reach = Swift.min(length.from, center - length.width / 2)...Swift.max(length.to, center + length.width / 2)
                var row = 0
                while row < rows.count, rows[row].spans.contains(where: {
                    $0.lowerBound < reach.upperBound - 0.01 && $0.upperBound > reach.lowerBound + 0.01
                }) { row += 1 }
                if row == rows.count { rows.append(([], [])) }
                rows[row].spans.append(reach)
                rows[row].ends += [length.from, length.to]
                // The lines out to the row below end just past it, where
                // these figures are. So the figures go in the widest
                // stretch between those lines, where one has the room.
                if fits, row > 0 {
                    let cuts = [length.from] + rows[row - 1].ends.filter { $0 > length.from + 0.01 && $0 < length.to - 0.01 }.sorted()
                        + [length.to]
                    var widest = (from: length.from, to: length.from)
                    for (from, to) in zip(cuts, cuts.dropFirst()) where to - from > widest.to - widest.from { widest = (from, to) }
                    if widest.to - widest.from >= length.width + 2 { center = (widest.from + widest.to) / 2 }
                }
                var offset = SIMD2<Double>.zero
                offset[axis] = center
                var out = stand + Self.nextStand * Double(row)
                var isBefore = before
                if !isClear(out, on: side) {
                    // Counted from the first row this side cannot take.
                    var held = 0
                    while held < row, isClear(stand + Self.nextStand * Double(held), on: side) { held += 1 }
                    let across = oppositeStand + Self.nextStand * Double(row - held)
                    if isClear(across, on: opposite) {
                        out = across
                        isBefore = !before
                    }
                }
                offset[other] = isBefore ? low[other] - out : high[other] + out
                let taken = isBefore == before ? side : opposite
                stacked[taken] = Swift.max(stacked[taken] ?? 0, out)
                dimensions[length.index].labelOffset = offset
                var middle = offset
                middle[other] += axis == 0 ? 1 + Self.figureHeight / 2 : -(1 + Self.figureHeight / 2)
                keep(middle, length.width, upright: axis == 1)
            }
            stacked[side] = Swift.max(stacked[side] ?? 0, stand)
        }

        // Radii, diameters and holes' callouts: their figures stand off
        // the part as the lengths do, outside the view, with a leader in
        // to the circle. Each goes out by the slant that makes its leader
        // shortest, of those that leave its figures clear of the frame, of
        // the other views and of the figures already there, and its leader
        // clear of those, crossing no other leader. The room the lengths
        // stand in beside the view is theirs: figures go past it or off the
        // view's corner, which the lengths leave free, and a leader
        // through it is the last choice. Where no slant leaves them clear,
        // they go on out past the figures in their way.
        /// Whether a line from `a` to `b` goes through `box`.
        func crosses(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ box: SheetDrawing.Extent) -> Bool {
            var enter = 0.0, leave = 1.0
            for axis in 0...1 {
                let run = b[axis] - a[axis]
                if abs(run) < 1e-12 {
                    if a[axis] < box.low[axis] || a[axis] > box.high[axis] { return false }
                    continue
                }
                let first = (box.low[axis] - a[axis]) / run, second = (box.high[axis] - a[axis]) / run
                enter = Swift.max(enter, Swift.min(first, second))
                leave = Swift.min(leave, Swift.max(first, second))
            }
            return enter <= leave
        }
        func meets(_ a: SheetDrawing.Extent, _ b: SheetDrawing.Extent, within pad: Double = 0) -> Bool {
            a.low.x < b.high.x + pad && a.high.x > b.low.x - pad && a.low.y < b.high.y + pad && a.high.y > b.low.y - pad
        }
        /// Whether two leaders cross.
        func cross(_ a: (SIMD2<Double>, SIMD2<Double>), _ b: (SIMD2<Double>, SIMD2<Double>)) -> Bool {
            func side(_ p: SIMD2<Double>, _ q: SIMD2<Double>, _ r: SIMD2<Double>) -> Double {
                (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)
            }
            return side(a.0, a.1, b.0) * side(a.0, a.1, b.1) < 0 && side(b.0, b.1, a.0) * side(b.0, b.1, a.1) < 0
        }
        /// The leaders already drawn, from their figures to their circles.
        var leaders = [(SIMD2<Double>, SIMD2<Double>)]()
        let own = SheetDrawing.Extent(low: low, high: high)
        // About this view's middle, as everything here is.
        let others = neighbors(of: view, in: geometry).map {
            SheetDrawing.Extent(low: $0.low - view.position, high: $0.high - view.position)
        }
        let inset = SIMD2(repeating: DrawingSheet.margin + 1)
        let frame = SheetDrawing.Extent(low: inset - view.position, high: sheet.extent - inset - view.position)
        /// How far past the view's edge figures begin on a side: past
        /// what stands beside it already.
        func begins(_ side: Dimension.Side) -> Double { 5 + (beside[side] ?? 0) }
        // The room the lengths have taken on each side: as long as the
        // view, and as deep as their rows with the figures on the last.
        let bands: [SheetDrawing.Extent] = stacked.map { side, depth in
            let deep = depth + Self.figureHeight + 3
            switch side {
            case .left: return .init(low: SIMD2(low.x - deep, low.y - 3), high: SIMD2(low.x, high.y + 3))
            case .right: return .init(low: SIMD2(high.x, low.y - 3), high: SIMD2(high.x + deep, high.y + 3))
            case .bottom: return .init(low: SIMD2(low.x - 3, low.y - deep), high: SIMD2(high.x + 3, low.y))
            case .top: return .init(low: SIMD2(low.x - 3, high.y), high: SIMD2(high.x + 3, high.y + deep))
            }
        }
        for (index, measure) in measures {
            guard case let .radial(center, radius, from, sweep, _, _) = measure else { continue }
            // A hole's callout is lines one under another.
            let lines = callout(of: dimensions[index], measure, on: view, in: geometry)
                ?? [Self.text(of: dimensions[index], measuring: measure, figures: self.figures)]
            let width = lines.map { SheetDrawing.width(of: $0, height: Self.figureHeight) }.max() ?? 0
            let below = Self.calloutStep * Double(lines.count - 1)
            let whole = sweep >= 2 * .pi - 1e-6
            let middle = at(center), rim = radius * scale
            // A rounded corner is pointed at from outside the corner,
            // which is the middle of its arc.
            let slants: [Double] = whole
                ? [45, 135, -45, -135, 30, 60, 120, 150, -30, -60, -120, -150, 15, 75, 105, 165, -15, -75, -105, -165]
                    .map { $0 * .pi / 180 }
                : [from + sweep / 2, from + sweep / 4, from + sweep * 3 / 4]
            var best: (cost: Double, offset: SIMD2<Double>, box: SheetDrawing.Extent, edge: SIMD2<Double>)?
            // Where nothing is clear of everything: off the part and off the
            // other figures, at least.
            var least: (cost: Double, offset: SIMD2<Double>, box: SheetDrawing.Extent, edge: SIMD2<Double>)?
            // Again, going on out, where none of them is clear: a corner by
            // the ways between its three too, since another about the same
            // center has the same three.
            let between = whole ? [] : [1, 3, 5, 7].map { from + sweep * $0 / 8 }
            for (tried, slant) in (slants + slants + between).enumerated() {
                let goesOn = tried >= slants.count
                if tried == slants.count, best != nil { break }
                let way = SIMD2(cos(slant), sin(slant))
                // Where this way leaves the view, and by which side.
                var leaves = Double.greatestFiniteMagnitude, side = Dimension.Side.right, across = 0
                for axis in 0...1 where abs(way[axis]) > 1e-9 {
                    let distance = ((way[axis] > 0 ? high[axis] : low[axis]) - middle[axis]) / way[axis]
                    if distance < leaves {
                        leaves = distance
                        across = axis
                        side = axis == 0 ? (way.x > 0 ? .right : .left) : (way.y > 0 ? .top : .bottom)
                    }
                }
                let turn: Double = way.x >= 0 ? 1 : -1
                var reach = Swift.max(leaves + begins(side) / abs(way[across]), rim + 7)
                var offset = middle + way * reach
                var box = SheetDrawing.Extent(low: offset, high: offset)
                // Out until the figures are off the part and off the
                // lengths beside it: lines under the first, and figures
                // set back toward it, reach in a little.
                func isOff() -> Bool {
                    !meets(box, own, within: 2) && !bands.contains { meets(box, $0, within: 1) }
                        && !(goesOn && figures.contains { meets(box, $0) })
                }
                for _ in 0..<40 {
                    offset = middle + way * reach
                    let near = offset + SIMD2(turn * 2, -Self.figureHeight / 2 - 1 - below)
                    let far = offset + SIMD2(turn * (4 + width), Self.figureHeight / 2 + 1)
                    box = SheetDrawing.Extent(low: simd_min(near, far), high: simd_max(near, far))
                    if isOff() { break }
                    reach += 2
                }
                guard isOff() else { continue }
                let through = bands.contains { crosses(offset, middle + way * rim, $0) }
                let cost = reach - rim + (through ? 40 : 0)
                let edge = middle + way * rim
                if goesOn, least == nil || cost < (least?.cost ?? 0) { least = (cost, offset, box, edge) }
                let isClear = box.low.x >= frame.low.x && box.low.y >= frame.low.y
                    && box.high.x <= frame.high.x && box.high.y <= frame.high.y
                    && !others.contains { meets(box, $0, within: 3) || crosses(offset, edge, $0) }
                    && !figures.contains { meets(box, $0) || crosses(offset, edge, $0) }
                    && !leaders.contains { cross($0, (offset, edge)) || crosses($0.0, $0.1, box) }
                    // Nor past the end of another leader: two along one
                    // line are read as one.
                    && !(goesOn && leaders.contains { crosses(offset, edge, .init(low: $0.0 - 1, high: $0.0 + 1)) })
                if isClear, best == nil || cost < (best?.cost ?? 0) { best = (cost, offset, box, edge) }
            }
            if let chosen = best ?? least {
                dimensions[index].labelOffset = chosen.offset
                figures.append(chosen.box)
                leaders.append((chosen.offset, chosen.edge))
            }
        }
    }

    /// Puts every dimension back where it goes by default: after a change
    /// of scale, which moves what they stand clear of.
    public mutating func arrangeDimensions(in geometry: DrawingGeometry) {
        for view in Set(dimensions.map(\.view)) { arrangeDimensions(on: view, in: geometry) }
    }

    /// Takes a dimension off the sheet.
    public mutating func remove(dimension id: UUID) {
        dimensions.removeAll { $0.id == id }
    }

    func freeDimensionName(_ base: String) -> String {
        let taken = Set(dimensions.map(\.name)).union(views.map(\.name))
        if !taken.contains(base) { return base }
        var number = 2
        while taken.contains("\(base)\(number)") { number += 1 }
        return "\(base)\(number)"
    }
}

// MARK: Naming what is measured

extension DrawingGeometry {
    /// A place on a view as a place in the model: on the plane through
    /// the middle of what is drawn, which is as good as any other the
    /// view cannot tell from it.
    func model(_ point: SIMD2<Double>, on view: Drawing.View) -> SIMD3<Double> {
        let frame = frame(of: view)
        return origin + frame.right * point.x + frame.up * point.y
    }

    /// The frame a view's model is seen through: a sloped section's is
    /// turned with its plane.
    func frame(of view: Drawing.View) -> DrawingFrame {
        frames[view.id] ?? view.frame
    }

    /// What a dimension calls a shape: its edge or its round face by
    /// name, or where there is no name by its number on its body.
    func anchor(of shape: ViewShape, on view: Drawing.View) -> Drawing.Dimension.Anchor {
        if shape.bend > 0 { return .bend(shape.bend) }
        if let corner = shape.corner { return .vertex(corner) }
        if let reference = shape.reference { return .edge(reference) }
        if let name = shape.faceName { return .outline(name, part: shape.part) }
        if features.indices.contains(shape.source) {
            let feature = features[shape.source]
            let at = model(Self.spot(of: shape), on: view)
            return shape.face != 0 ? .numberedOutline(feature: feature, face: shape.face, part: shape.part, at: at)
                : .numbered(feature: feature, edge: shape.edge, at: at)
        }
        if case let .circle(center, _, _, _) = shape.form { return .point(model(center, on: view)) }
        return .point(model((shape.low + shape.high) / 2, on: view))
    }

    /// What a dimension of a shape alone is between: the shape itself.
    func anchors(of shape: ViewShape, on view: Drawing.View) -> [Drawing.Dimension.Anchor] {
        [anchor(of: shape, on: view)]
    }

    /// The line or circle of `view` nearest a place on it, within `reach`
    /// of it: what a press on the sheet picks. `point` and `reach` are in
    /// the view's own millimeters. Lines that are seen come before hidden
    /// ones as near.
    public func shape(near point: SIMD2<Double>, on view: UUID, within reach: Double) -> ViewShape? {
        var best: (shape: ViewShape, distance: Double)?
        for shape in shapes[view] ?? [] {
            var distance: Double
            switch shape.form {
            case let .line(from, to):
                let run = to - from
                let along = Swift.min(1, Swift.max(0, simd_dot(point - from, run) / simd_length_squared(run)))
                distance = simd_distance(point, from + run * along)
            case let .circle(center, radius, start, sweep):
                let offset = point - center
                var turn = (atan2(offset.y, offset.x) - start).truncatingRemainder(dividingBy: 2 * .pi)
                if turn < 0 { turn += 2 * .pi }
                guard turn <= sweep + 1e-9 else { continue }
                distance = abs(simd_length(offset) - radius)
            case .other:
                continue
            }
            if shape.isHidden { distance += reach * 0.25 }
            if distance <= reach, distance < best?.distance ?? .greatestFiniteMagnitude { best = (shape, distance) }
        }
        return best?.shape
    }
}

// MARK: Dimensioning by hand

extension Drawing {
    /// Adds a dimension of one shape of a view, or between two, with its
    /// figures at `place` on the sheet. What kind it is follows from what
    /// was picked and, where that leaves a choice, from where the figures
    /// were put, as it does in any drawing program:
    ///
    /// - A circle alone is its diameter, part of one its radius, the rim
    ///   of a shaft seen edge on its diameter, a straight edge its length.
    /// - Two edges that are not parallel are the angle between them.
    /// - Otherwise it is how far apart the two are: across the sheet if
    ///   the figures are put above or below both, up it if beside both,
    ///   and straight from one to the other if between them. An edge
    ///   square to the sheet's sides settles it alone.
    ///
    /// Nil where the two cannot be measured between.
    @discardableResult
    public mutating func addDimension(
        of shapes: [ViewShape], on id: UUID, at place: SIMD2<Double>, in geometry: DrawingGeometry
    ) -> Dimension? {
        guard let view = self.view(id), !view.isIsometric, let first = shapes.first else { return nil }
        let scale = self.scale(of: view)
        let point = (place - view.position) / scale
        /// Which way a length between `low` and `high` is meant, from
        /// where the figures are.
        /// The rule a sketch's Dimension tool follows too (`DimensionWay`).
        func way(_ low: SIMD2<Double>, _ high: SIMD2<Double>) -> Dimension.Kind {
            switch DimensionWay.placed(point, low: low, high: high) {
            case .horizontal: .horizontal
            case .vertical: .vertical
            case .straight: .distance
            }
        }
        var kind: Dimension.Kind
        var anchors: [Dimension.Anchor]
        if shapes.prefix(2).contains(where: { $0.corner != nil }) {
            // To a corner: from another corner or a circle's middle, the
            // way the figures say; from a straight edge square to the
            // sheet's sides, across to it. A corner alone measures nothing.
            guard shapes.count > 1 else { return nil }
            let second = shapes[1]
            anchors = [geometry.anchor(of: first, on: view), geometry.anchor(of: second, on: view)]
            func spot(_ shape: ViewShape) -> SIMD2<Double> {
                if case let .circle(center, _, _, _) = shape.form { return center }
                return (shape.low + shape.high) / 2
            }
            let edge = [first, second].first { $0.corner == nil }
            if let edge, case let .line(from, to) = edge.form,
               case let run = abs(to - from), case let slack = 1e-4 + 1e-4 * simd_reduce_max(run),
               run.x <= slack || run.y <= slack {
                kind = run.x <= slack ? .horizontal : .vertical
            } else {
                kind = way(simd_min(spot(first), spot(second)), simd_max(spot(first), spot(second)))
            }
        } else if shapes.count == 1 {
            anchors = geometry.anchors(of: first, on: view)
            switch first.form {
            case .circle:
                kind = first.isWholeCircle ? .diameter : .radius
            case let .line(from, to):
                kind = way(simd_min(from, to), simd_max(from, to))
                if first.isRim, kind != .distance { kind = .diameter }
            case .other:
                kind = way(first.low, first.high)
            }
        } else {
            let second = shapes[1]
            anchors = [geometry.anchor(of: first, on: view), geometry.anchor(of: second, on: view)]
            /// Where a shape is, as a length between two runs to it.
            func spot(_ shape: ViewShape) -> SIMD2<Double> {
                if case let .circle(center, _, _, _) = shape.form { return center }
                return (shape.low + shape.high) / 2
            }
            /// The way a straight edge square to the sheet's sides runs.
            func square(_ shape: ViewShape) -> Int? {
                guard case let .line(from, to) = shape.form else { return nil }
                let run = abs(to - from), slack = 1e-4 + 1e-4 * simd_reduce_max(run)
                return run.x <= slack ? 1 : run.y <= slack ? 0 : nil
            }
            if case let .line(a0, a1) = first.form, case let .line(b0, b1) = second.form {
                let a = simd_normalize(a1 - a0), b = simd_normalize(b1 - b0)
                if abs(a.x * b.y - a.y * b.x) > 1e-6 {
                    kind = .angle
                } else if let runs = square(first) {
                    // Parallel and square on: how far apart, the other way.
                    kind = runs == 1 ? .horizontal : .vertical
                } else {
                    // Parallel at a slant: from the one straight across to
                    // the other, between the two places nearest each other.
                    let across = SIMD2(-a.y, a.x)
                    let foot = a0 + across * simd_dot(b0 - a0, across)
                    anchors = [.point(geometry.model(a0, on: view)), .point(geometry.model(foot, on: view))]
                    kind = .distance
                }
            } else if let runs = square(first) ?? square(second) {
                kind = runs == 1 ? .horizontal : .vertical
            } else {
                kind = way(simd_min(spot(first), spot(second)), simd_max(spot(first), spot(second)))
            }
        }
        var dimension = Dimension(
            name: freeDimensionName(kind.rawValue), kind: kind, view: id, anchors: anchors,
            labelOffset: place - view.position
        )
        guard geometry.measure(dimension, on: view) != nil else { return nil }
        // An angle's figures say which of the two angles is meant, and are
        // kept clear of the corner.
        if kind == .angle, simd_length(dimension.labelOffset) < 1e-9 { dimension.labelOffset = SIMD2(8, 8) }
        dimensions.append(dimension)
        return dimension
    }

    /// The dimension `addDimension` would add with its figures at `place`,
    /// drawn alone on a sheet with nothing else on it: what is shown under
    /// the pointer, once something is picked, before the press that sets
    /// it down. It is the kind that press would make, so it changes as
    /// the pointer goes from above what is picked to beside it. Nil where
    /// there would be no dimension.
    public func dimensionPreview(
        of shapes: [ViewShape], on id: UUID, at place: SIMD2<Double>, in geometry: DrawingGeometry
    ) -> SheetDrawing? {
        var with = self
        guard let dimension = with.addDimension(of: shapes, on: id, at: place, in: geometry),
              let view = with.view(id), let measure = geometry.measure(dimension, on: view)
        else { return nil }
        var out = SheetDrawing(size: sheet.extent)
        with.draw(
            dimension, measure, on: view, broken: with.breakMaps(of: view, in: geometry),
            callout: with.callout(of: dimension, measure, on: view, in: geometry),
            saying: with.calloutFigures(of: dimension, measure, on: view, in: geometry), into: &out
        )
        return out
    }
}

// MARK: Dimensioning as a mode

extension Drawing {
    /// The drawing with the dimensions it shows: its own, or while it
    /// dimensions itself the ones its views call for as the model now is.
    ///
    /// Those are made afresh each time, and each is known by the same id
    /// as the time before so long as it has the same name on the same
    /// view, so that one picked on the sheet stays picked.
    ///
    /// What it lays out for itself is laid out first, as the model now is
    /// (`arrange`), and still says that it is.
    public func resolved(in geometry: DrawingGeometry) -> Drawing {
        var made = self
        made.arrange(in: geometry)
        guard isAutomatic else { return made.toleranced(in: geometry) }
        made.isAutomatic = false
        made.dimensions = []
        made.dimensionAutomatically(in: geometry, makingRoom: false)
        for index in made.dimensions.indices {
            let dimension = made.dimensions[index]
            made.dimensions[index].id = Self.steadyID(id, dimension.view, dimension.driver ?? dimension.name)
        }
        made.isAutomatic = true
        return made
    }

    /// An id that is the same for the same drawing, view and name.
    private static func steadyID(_ drawing: UUID, _ view: UUID, _ name: String) -> UUID {
        // FNV-1a, twice over from two starts, for the sixteen bytes.
        func hash(_ start: UInt64) -> UInt64 {
            var hash = start
            for byte in "\(drawing.uuidString)|\(view.uuidString)|\(name)".utf8 {
                hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3
            }
            return hash
        }
        let high = hash(0xcbf2_9ce4_8422_2325), low = hash(0x8422_2325_cbf2_9ce4)
        var bytes = [UInt8]()
        for shift in stride(from: 56, through: 0, by: -8) { bytes.append(UInt8(truncatingIfNeeded: high >> UInt64(shift))) }
        for shift in stride(from: 56, through: 0, by: -8) { bytes.append(UInt8(truncatingIfNeeded: low >> UInt64(shift))) }
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    /// Has the drawing dimension itself from now on, or stop.
    ///
    /// Starting wipes out whatever dimensions it had, and makes room on
    /// the sheet for the ones it will have: views move apart, and the scale
    /// comes down if it must. Stopping keeps the dimensions it was showing
    /// as its own, each where it was.
    public mutating func setAutomatic(_ isOn: Bool, in geometry: DrawingGeometry) {
        if isOn {
            isAutomatic = false
            dimensionAutomatically(in: geometry)
            dimensions = []
            isAutomatic = true
        } else {
            ownDimensions(in: geometry)
        }
    }

    /// Makes the dimensions the drawing is showing its own, to be changed
    /// one by one: what every change to a dimension by hand begins with.
    /// Nothing, for a drawing that is not dimensioning itself.
    public mutating func ownDimensions(in geometry: DrawingGeometry) {
        guard isAutomatic else { return }
        self = resolved(in: geometry)
        isAutomatic = false
    }
}

// MARK: What a size may be out by

extension Drawing {
    /// The drawing with each of its dimensions saying what the model says
    /// its size may be out by.
    ///
    /// A tolerance is the model's: it is written there after the number
    /// that gives the size, `60 ± 0.1`, or comes of the named value the
    /// number follows, and a drawing has none of its own to say. So a
    /// dimension the drawing keeps is given its tolerance each time the
    /// sheet is drawn, as one it makes for itself is given it when it is
    /// made, and a tolerance changed in the model is changed on every
    /// sheet that says the size.
    public func toleranced(in geometry: DrawingGeometry) -> Drawing {
        guard !dimensions.isEmpty else { return self }
        var made = self
        let drivers = geometry.allSizes
        for index in made.dimensions.indices {
            made.dimensions[index].tolerance = tolerance(of: made.dimensions[index], by: drivers, in: geometry)
        }
        return made
    }

    /// What the model says the size `dimension` shows may be out by: the
    /// tolerance of the number of the history that gives the size, which
    /// is the driver the dimension was made from or, for one set down by
    /// hand or read from a file, the driver that gives the size it
    /// measures where it measures it (as `DocumentContents.figures` finds
    /// the number a size typed over changes). None where no number that
    /// gives the size says what it may be out by, or where two that do say
    /// different amounts; and none for a reference dimension, which
    /// nothing is made to.
    func tolerance(of dimension: Dimension, by drivers: [DrawingDriver], in geometry: DrawingGeometry) -> Dimension.Tolerance? {
        guard !dimension.isReference, let view = view(dimension.view), let measure = geometry.measure(dimension, on: view)
        else { return nil }
        if dimension.kind == .hole, let spec = geometry.hole(measured: measure, on: view) {
            return geometry.tolerance(of: spec)
        }
        // The driver it was made from says the size as the sheet does.
        if let id = dimension.driver, let driver = drivers.first(where: { $0.id == id }) {
            return driver.tolerance?.stated
        }
        guard let key = placeKey(of: measure, on: view, in: geometry) else { return nil }
        var said: Dimension.Tolerance?
        for driver in drivers where Self.givenKey(of: driver, grain: Self.grain) == key {
            guard var tolerance = driver.tolerance?.stated else { continue }
            // What the sheet says of the number: itself, or a diameter of
            // a radius, or a radius of a diameter.
            let shown = measure.value, kept = driver.value
            if Self.isClose(shown, 2 * kept) {
                tolerance = tolerance.scaled(by: 2).stated
            } else if Self.isClose(2 * shown, kept) {
                tolerance = tolerance.scaled(by: 0.5).stated
            } else if !Self.isClose(shown, kept) {
                continue
            }
            if let said, !Self.isClose(said.upper, tolerance.upper) || !Self.isClose(said.lower, tolerance.lower) { return nil }
            said = tolerance
        }
        return said
    }

    /// Whether a size measured from a view's lines is a number of the
    /// history: lines are as good as the kernel draws them, and no better.
    private static func isClose(_ measured: Double, _ kept: Double) -> Bool {
        abs(measured - kept) <= 1e-4 * Swift.max(1e-3, abs(measured), abs(kept))
    }
}

// MARK: Dimensioning a view automatically

extension Drawing {
    /// The views that can be dimensioned, in the order they are: Front
    /// first, as the view chosen to show the most, then the others it is
    /// laid out with, then the sections.
    public func dimensionable(_ only: Set<UUID>? = nil) -> [View] {
        let order: [DrawingProjection] = [.front, .top, .right, .left, .bottom, .rear]
        var found = order.compactMap { view(showing: $0) }
        found += views.filter { $0.section != nil }
        return found.filter { only?.contains($0.id) ?? true }
    }

    /// Dimensions views from what they show, in place of whatever
    /// dimensions they had: see the top of this file for the rules. `only`
    /// are the views to do, all of them if nil. Lengths are set out as the
    /// drawing's `scheme` says. Gives how many it made.
    @discardableResult
    public mutating func dimensionAutomatically(
        views only: Set<UUID>? = nil, in geometry: DrawingGeometry, makingRoom: Bool = true
    ) -> Int {
        // Made here they are the drawing's own, to be kept and changed;
        // `setAutomatic` is what has it go on making them for itself.
        isAutomatic = false
        let targets = dimensionable(only).filter { geometry.views[$0.id]?.isEmpty == false }
        let ids = Set(targets.map(\.id))
        dimensions.removeAll { ids.contains($0.view) }
        // What has been given already, as places in the model, so that a
        // later view does not give it again.
        var given = Set<String>()
        func grain(_ value: Double) -> Int64 { Int64((value * 1e3).rounded()) }
        var made = 0
        // The bodies with no history to give their sizes, an import's, are
        // dimensioned from their lines; the rest by what drives them.
        let unDriven = Set(geometry.features.indices.filter { dimensionsFrom == .shapes || !geometry.isDriven($0) })
        // The sizes of those made of boxes, cylinders and balls, for what
        // the model says each may be out by.
        let outlines = geometry.outlineSizes.flatMap { $0 }
        // The circles some view shows whole are sized there, and not where
        // they are seen edge on: each is given beforehand as the rim it
        // would be from either side, and so is the other end of its cylinder.
        for view in dimensionable() {
            let frame = baseFrame(of: view)
            for shape in geometry.shapes[view.id] ?? []
            where shape.isWholeCircle && !shape.isHidden && !shape.isEcho && unDriven.contains(shape.source) {
                guard case let .circle(center, radius, _, _) = shape.form else { continue }
                for (way, at) in [(frame.right, center.x), (frame.up, center.y)] {
                    let index = abs(way.x) > 0.5 ? 0 : abs(way.y) > 0.5 ? 1 : 2
                    let middle = geometry.origin[index] + way[index] * at
                    given.insert("d\(index):\(grain(middle)):\(grain(radius * 2))")
                    // Nor is how wide it is given again as a length, on
                    // this view or another.
                    given.insert("l\(index):\(grain(middle - radius)):\(grain(middle + radius))")
                }
            }
        }

        // Holes first, each group alike called out once: what a callout
        // says is not given again below (DrawingHoles.swift). A drawing
        // dimensioned from its lines alone says sizes as it always has.
        let every = dimensionable()
        if dimensionsFrom == .history { made += calloutHoles(in: geometry, among: every, on: ids, given: &given) }

        // What the history drives, each once, on the view that shows it
        // true; a driver that no view does is left off (`driversNotShown`).
        //
        // Then the sketches' reference dimensions, in brackets, where the
        // part has an edge the view sees at each end (`place`) and nothing
        // before has said the size: they add to what drives and take the
        // place of none of it. One no view can show is no loss.
        let drivers = dimensionsFrom == .shapes ? [] : geometry.allDrivers + geometry.allReferences
        // Sizes alike on one view, holes from two sketches or a sketch's
        // circles and a pattern's, are said once, with how many there are.
        var alike = [String: Int]()
        // The radii and diameters a view has been given, whatever they
        // may be out by.
        var rounds = Set<String>()
        for driver in drivers {
            guard let place = geometry.place(driver, among: every), ids.contains(place.view),
                  given.insert(Self.givenKey(of: driver, grain: grain)).inserted
            else { continue }
            let count = Swift.max(place.count ?? driver.count, 1)
            // Alike only where they may be out by as much, too.
            let toleranceKey = driver.tolerance.map { "\(grain($0.upper))/\(grain($0.lower))" } ?? ""
            let roundKey = "\(place.view):\(place.kind):\(grain(driver.value))"
            let sameKey = "\(roundKey):\(toleranceKey)\(driver.isReference ? ":reference" : "")"
            let isRound = place.kind == .radius || place.kind == .diameter
            if isRound, case .radial = driver.measure {
                // A size the view already has from what drives is not
                // said again in brackets, of another arc as big.
                if driver.isReference, rounds.contains(roundKey) { continue }
                if !driver.isReference { rounds.insert(roundKey) }
                if let index = alike[sameKey] {
                    dimensions[index].count += count
                    dimensions[index].alike = (dimensions[index].alike ?? []) + [driver.id]
                    continue
                }
            }
            var dimension = Dimension(
                name: freeDimensionName(Self.dimensionName(of: driver, kind: place.kind)), kind: place.kind,
                view: place.view, anchors: place.anchors, count: count
            )
            dimension.driver = driver.id
            dimension.isReference = driver.isReference
            dimension.valueName = driver.valueName
            // And what the history says it may be out by, written after
            // the number or come to by the number's calculation.
            dimension.tolerance = driver.tolerance?.stated
            // A chamfer as far back on both faces, shown where it runs as
            // far across as up, is at 45°.
            if case .blend(_, true) = driver.measure { dimension.chamferAngle = 45 }
            if case .radial = driver.measure { alike[sameKey] = dimensions.count }
            dimensions.append(dimension)
            made += 1
        }

        for view in targets {
            guard let projected = geometry.bounds(of: view.id) else { continue }
            let frame = baseFrame(of: view)
            // Nothing a break leaves out is there to measure.
            let maps = breakMaps(of: view, in: geometry)
            let seen = (geometry.shapes[view.id] ?? []).filter { shape in
                !shape.isHidden && unDriven.contains(shape.source) && !maps.contains { map in
                    map.cuts.contains { shape.low[map.axis] >= $0.a - 1e-9 && shape.high[map.axis] <= $0.b + 1e-9 }
                }
            }
            guard !seen.isEmpty else {
                arrangeDimensions(on: view.id, in: geometry)
                continue
            }
            /// A place across or up the view as the model has it: which of
            /// the model's axes that is, and how far along it.
            func station(_ axis: Int, _ value: Double) -> (Int, Int64) {
                let way = axis == 0 ? frame.right : frame.up
                let index = abs(way.x) > 0.5 ? 0 : abs(way.y) > 0.5 ? 1 : 2
                return (index, grain(geometry.origin[index] + way[index] * value))
            }
            /// Whether the length from `a` to `b` along a way of the view
            /// has been given; and it has been now.
            func isGiven(_ axis: Int, _ a: Double, _ b: Double) -> Bool {
                let (index, first) = station(axis, a), second = station(axis, b).1
                return !given.insert("l\(index):\(Swift.min(first, second)):\(Swift.max(first, second))").inserted
            }
            /// A circle as the model has it: the line it is about, and how big.
            func hole(_ center: SIMD2<Double>, _ radius: Double) -> String {
                let (a, x) = station(0, center.x), (b, y) = station(1, center.y)
                return a < b ? "o\(a)\(b):\(x):\(y):\(grain(radius))" : "o\(b)\(a):\(y):\(x):\(grain(radius))"
            }
            func add(
                _ kind: Dimension.Kind, _ base: String, _ anchors: [Dimension.Anchor], count: Int = 1, isOrdinate: Bool = false
            ) {
                var dimension = Dimension(
                    name: freeDimensionName(base), kind: kind, view: view.id, anchors: anchors, count: count
                )
                dimension.isOrdinate = isOrdinate
                // Read from the lines, it still says what the model says
                // the size may be out by, where a number of it gives the
                // size: a box's length.
                if !isOrdinate, !outlines.isEmpty {
                    dimension.tolerance = tolerance(of: dimension, by: outlines, in: geometry)
                }
                dimensions.append(dimension)
                made += 1
            }

            // Holes and rounded corners: those of a size together.
            for isWhole in [true, false] {
                var sizes = [Int64]()
                var alike = [Int64: [ViewShape]]()
                for shape in seen {
                    guard case let .circle(center, radius, _, sweep) = shape.form, shape.isWholeCircle == isWhole, !shape.isEcho,
                          // More than most of a circle is not a corner.
                          isWhole || sweep < 4, !given.contains(hole(center, radius)),
                          // A ball is the same circle from every side.
                          !shape.isBall || !given.contains("b\(shape.source):\(shape.face)")
                    else { continue }
                    let size = grain(radius)
                    if alike[size] == nil { sizes.append(size) }
                    alike[size, default: []].append(shape)
                }
                for size in sizes {
                    guard let shapes = alike[size] else { continue }
                    // The one named, if any is; and of those the one
                    // highest and farthest right, where its figures are
                    // most likely to be clear of the rest.
                    let best = shapes.max { first, second in
                        let a = (first.reference != nil ? 1 : 0, first.high.x + first.high.y)
                        let b = (second.reference != nil ? 1 : 0, second.high.x + second.high.y)
                        return a < b
                    }
                    guard let best else { continue }
                    for shape in shapes {
                        if case let .circle(center, radius, _, _) = shape.form { given.insert(hole(center, radius)) }
                        if shape.isBall { given.insert("b\(shape.source):\(shape.face)") }
                    }
                    add(
                        isWhole ? .diameter : .radius, isWhole ? "hole" : "radius", geometry.anchors(of: best, on: view),
                        count: shapes.count
                    )
                }
            }

            // What is round and seen from the side, a shaft's steps and a
            // boss: each by the rim that shows as a line across it, unless
            // some view shows that rim as the circle it is.
            for shape in seen where shape.isRim {
                guard case let .line(from, to) = shape.form else { continue }
                let run = abs(to - from), slack = 1e-4 + 1e-4 * simd_reduce_max(run)
                guard run.x <= slack || run.y <= slack else { continue }
                let axis = run.y <= slack ? 0 : 1
                // The two ends of one cylinder are the one size, and so is
                // the same rim on another view.
                let (index, middle) = station(axis, (from[axis] + to[axis]) / 2)
                guard given.insert("d\(index):\(middle):\(grain(simd_distance(from, to)))").inserted,
                      // Nor is it given again as a length across the view.
                      !isGiven(axis, from[axis], to[axis])
                else { continue }
                add(.diameter, "diameter", geometry.anchors(of: shape, on: view))
            }

            // Edges at a slant, a chamfer's: each by how far it runs
            // across and how far up, and those alike once. A view full of
            // them, a hexagon's, is left to whoever knows what it is.
            var slants = [SIMD2<Int64>: [ViewShape]]()
            var slantOrder = [SIMD2<Int64>]()
            for shape in seen {
                guard case let .line(from, to) = shape.form else { continue }
                let run = abs(to - from), slack = 1e-4 + 1e-4 * simd_reduce_max(run)
                guard run.x > slack, run.y > slack else { continue }
                let key = SIMD2(grain(run.x), grain(run.y))
                if slants[key] == nil { slantOrder.append(key) }
                slants[key, default: []].append(shape)
            }
            if slantOrder.count <= 6 {
                for key in slantOrder {
                    guard let shapes = slants[key], let best = shapes.first(where: { $0.reference != nil }) ?? shapes.first,
                          case .line = best.form
                    else { continue }
                    // Every one alike has been given, both ways, by the one.
                    var fresh = [false, false]
                    for shape in shapes {
                        guard case let .line(from, to) = shape.form else { continue }
                        for axis in 0...1 where !isGiven(axis, from[axis], to[axis]) { fresh[axis] = true }
                    }
                    for axis in 0...1 where fresh[axis] {
                        add(axis == 0 ? .horizontal : .vertical, "chamfer", geometry.anchors(of: best, on: view), count: shapes.count)
                    }
                }
            }

            // Lengths: to each place a hole is centered or an edge stands
            // square to the way measured.
            for axis in 0...1 {
                let other = 1 - axis
                let size = projected.high[axis] - projected.low[axis]
                let slack = Swift.max(1e-4, size * 1e-4)
                guard size > slack else { continue }
                struct Place {
                    var at: Double
                    var anchor: Dimension.Anchor
                    /// Holes before edges, when two are in one place or
                    /// there are too many to give them all.
                    var rank: Int
                }
                var places = [Place]()
                for shape in seen {
                    switch shape.form {
                    case let .circle(center, radius, _, _) where shape.isWholeCircle:
                        // One as wide as the view is in the middle of it,
                        // which need not be said.
                        if center[axis] - radius - projected.low[axis] <= slack,
                           projected.high[axis] - center[axis] - radius <= slack { continue }
                        // Where a ring's tube is centered follows from how
                        // wide the ring is and how thick.
                        if shape.face != 0, !shape.isBall { continue }
                        places.append(Place(at: center[axis], anchor: geometry.anchor(of: shape, on: view), rank: 1))
                    case let .line(from, to) where abs(from[axis] - to[axis]) <= slack && abs(from[other] - to[other]) > slack:
                        places.append(Place(
                            at: (from[axis] + to[axis]) / 2, anchor: geometry.anchor(of: shape, on: view), rank: 2
                        ))
                    default:
                        break
                    }
                }
                places.sort { ($0.at, $0.rank) < ($1.at, $1.rank) }
                var distinct = [Place]()
                for place in places {
                    // The sides themselves are the datum and the overall
                    // size, which are given in any case.
                    if place.at - projected.low[axis] <= slack || projected.high[axis] - place.at <= slack { continue }
                    if let last = distinct.last, place.at - last.at <= slack { continue }
                    distinct.append(place)
                }
                // More than a sheet can carry: the holes, then the edges.
                if distinct.count > 8 {
                    distinct = Array(distinct.sorted { ($0.rank, $0.at) < ($1.rank, $1.at) }.prefix(8)).sorted { $0.at < $1.at }
                }
                let sides: (Dimension.Side, Dimension.Side) = axis == 0 ? (.left, .right) : (.bottom, .top)
                let kind: Dimension.Kind = axis == 0 ? .horizontal : .vertical
                let low = projected.low[axis], high = projected.high[axis]
                // Named for the way it runs in the model, as a box's sizes are.
                let name = ["length", "width", "height"][station(axis, low).0]
                switch scheme {
                case .baseline:
                    // Each from the one side, and the overall size last.
                    for place in distinct where !isGiven(axis, low, place.at) {
                        add(kind, "\(name)To", [.side(sides.0), place.anchor])
                    }
                    if !isGiven(axis, low, high) { add(kind, name, [.side(sides.0), .side(sides.1)]) }
                case .chain:
                    // Each from the one before. The last link is left out:
                    // with the overall size given it is what is left over,
                    // and to give it too would be to give one size twice.
                    var last = (at: low, anchor: Dimension.Anchor.side(sides.0))
                    for place in distinct {
                        if !isGiven(axis, last.at, place.at) { add(kind, "\(name)To", [last.anchor, place.anchor]) }
                        last = (place.at, place.anchor)
                    }
                    if !isGiven(axis, low, high) { add(kind, name, [.side(sides.0), .side(sides.1)]) }
                case .ordinate:
                    // Each a figure counted from zero at the one side.
                    var marks = distinct.filter { !isGiven(axis, low, $0.at) }.map(\.anchor)
                    if !isGiven(axis, low, high) { marks.append(.side(sides.1)) }
                    guard !marks.isEmpty else { break }
                    add(kind, "\(name)From", [.side(sides.0), .side(sides.0)], isOrdinate: true)
                    for mark in marks { add(kind, "\(name)To", [.side(sides.0), mark], isOrdinate: true) }
                }
            }
            arrangeDimensions(on: view.id, in: geometry)
        }
        // Each flat pattern as a blank is dimensioned.
        made += dimensionFlats(only, in: geometry)
        // Then, where asked for, ordinates for whatever of the bodies with
        // a history their dimensions leave unplaced.
        made += addOrdinates(on: targets, in: geometry, sources: Set(geometry.features.indices).subtracting(unDriven))
        // Views are moved and the scale changed only when asked: a drawing
        // that dimensions itself each time it is drawn stays as it is put.
        guard makingRoom else { return made }
        makeRoomForDimensions(in: geometry)
        // Where the sheet has not the room for it all at this scale, the
        // next smaller that has: the views go back where they are put by
        // default, nearer together as they now are, and their dimensions
        // are set out again about them.
        for _ in 0..<6 {
            guard made > 0, !dimensionsFit(in: geometry), let smaller = Self.standardScales.first(where: { $0 < scale * (1 - 1e-9) })
            else { break }
            let shrink = smaller / scale
            let middle = view(showing: .front)?.position ?? sheet.extent / 2
            scale = smaller
            let picture = geometry.picture(of: self)
            rearrange(extents: geometry.extents, inFrame: false, picture: picture)
            // A section keeps its place among them.
            for index in views.indices where views[index].projection == nil {
                views[index].position = middle + (views[index].position - middle) * shrink
            }
            // Smaller, they have the room to be in the middle of the
            // sheet again, as a new drawing's are, wherever the larger
            // ones were pushed to.
            center(extents: geometry.extents, picture: picture)
            rearrange(extents: geometry.extents, picture: picture)
            arrangeDimensions(in: geometry)
            makeRoomForDimensions(in: geometry)
        }
        return made
    }

    /// What `given` calls the size a driver gives, as the model has it: so
    /// that two drivers of one size, or a driver and a size read from the
    /// lines, give it once.
    static func givenKey(of driver: DrawingDriver, grain: (Double) -> Int64) -> String {
        func axis(_ way: SIMD3<Double>) -> Int? { (0..<3).first { abs(way[$0]) > 1 - 1e-6 } }
        switch driver.measure {
        case let .length(along):
            guard let index = axis(along), driver.ends.count == 2 else { return "driver:" + driver.id }
            let a = grain(driver.ends[0].at[index]), b = grain(driver.ends[1].at[index])
            return "l\(index):\(Swift.min(a, b)):\(Swift.max(a, b))"
        case let .radial(about, radius, _):
            guard let index = axis(about), let center = driver.ends.first?.at else { return "driver:" + driver.id }
            let others = (0..<3).filter { $0 != index }
            return "o\(others[0])\(others[1]):\(grain(center[others[0]])):\(grain(center[others[1]])):\(grain(radius))"
        case .angle, .blend:
            return "driver:" + driver.id
        }
    }

    /// What a dimension made from a driver is called, before it is made
    /// unique: its own name, the value it follows, or what kind it is.
    static func dimensionName(of driver: DrawingDriver, kind: Dimension.Kind) -> String {
        let said = driver.name ?? driver.valueName
        if let said {
            let words = said.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            let joined = words.enumerated().map { index, word in
                index == 0 ? word.lowercased() : word.prefix(1).uppercased() + word.dropFirst().lowercased()
            }.joined()
            if let first = joined.first, first.isLetter { return joined }
        }
        if case let .blend(_, isChamfer) = driver.measure { return isChamfer ? "chamfer" : "fillet" }
        switch kind {
        case .radius: return "radius"
        case .diameter: return "diameter"
        case .hole: return "hole"
        case .angle: return "angle"
        case .horizontal, .vertical, .distance: return "length"
        }
    }

    /// The drivers of the bodies drawn that no view of the drawing shows
    /// true, so that no dimension gives: each wants another view, or a
    /// section, to be seen.
    public func driversNotShown(in geometry: DrawingGeometry) -> [DrawingDriver] {
        guard dimensionsFrom == .history else { return [] }
        let every = dimensionable()
        return geometry.allDrivers.filter { geometry.place($0, among: every) == nil }
    }

    /// The room each view takes with its dimensions, on the sheet.
    private func claims(in geometry: DrawingGeometry) -> [UUID: SheetDrawing.Extent] {
        let sheet = rendered(geometry)
        var claims = sheet.extents
        for dimension in dimensions {
            guard let box = sheet.dimensions[dimension.id], var claim = claims[dimension.view] else { continue }
            // The figures, and the lines they stand on, which reach a
            // little past them.
            claim.low = simd_min(claim.low, box.low - SIMD2(repeating: 3))
            claim.high = simd_max(claim.high, box.high + SIMD2(repeating: 3))
            claims[dimension.view] = claim
        }
        return claims
    }

    /// The title block's corner of the sheet.
    var titleBlockExtent: SheetDrawing.Extent {
        let margin = DrawingSheet.margin
        return .init(
            low: SIMD2(sheet.extent.x - margin - Self.titleBlockWidth, margin),
            high: SIMD2(sheet.extent.x - margin, margin + titleBlockHeight)
        )
    }

    /// Whether every view, with its dimensions, is inside the frame, off
    /// the title block and off every other view.
    public func dimensionsFit(in geometry: DrawingGeometry) -> Bool {
        let claimed = Array(claims(in: geometry).values)
        let margin = DrawingSheet.margin
        let block = titleBlockExtent
        func overlap(_ a: SheetDrawing.Extent, _ b: SheetDrawing.Extent) -> Bool {
            a.low.x < b.high.x - 0.5 && a.high.x > b.low.x + 0.5 && a.low.y < b.high.y - 0.5 && a.high.y > b.low.y + 0.5
        }
        for (index, claim) in claimed.enumerated() {
            if claim.low.x < margin || claim.low.y < margin || claim.high.x > sheet.extent.x - margin
                || claim.high.y > sheet.extent.y - margin || overlap(claim, block) { return false }
            for other in claimed[(index + 1)...] where overlap(claim, other) { return false }
        }
        return true
    }

    /// Moves views apart where the dimensions of one would lie on another,
    /// and the whole back inside the frame where that has pushed it out.
    ///
    /// The views about Front stay in line with it and only move away from
    /// it; a section or an isometric view, which goes anywhere, is moved
    /// the shortest way clear. Where the sheet has not the room for it all
    /// they are left in the middle of it, and `dimensionAutomatically`
    /// then draws to a smaller scale.
    public mutating func makeRoomForDimensions(in geometry: DrawingGeometry) {
        guard !dimensions.isEmpty else { return }
        let space = 6.0
        func claims() -> [UUID: SheetDrawing.Extent] { self.claims(in: geometry) }
        func move(_ id: UUID, by shift: SIMD2<Double>) {
            if let index = views.firstIndex(where: { $0.id == id }) { views[index].position += shift }
        }

        // The views in line with Front: each as far from the one inside
        // it as both their dimensions need.
        if let front = view(showing: .front) {
            let order: [DrawingProjection] = [.top, .bottom, .right, .left, .rear]
            for projection in order {
                guard let view = view(showing: projection) else { continue }
                let claimed = claims()
                let step = projection.step(angle)
                // The rear view lies past the side view on its side.
                let side = step.x > 0 ? angle == .third ? DrawingProjection.right : .left
                    : angle == .third ? DrawingProjection.left : .right
                let inner = projection == .rear ? self.view(showing: side) ?? front : front
                guard let own = claimed[view.id], let other = claimed[inner.id] else { continue }
                var shift = SIMD2<Double>.zero
                if step.x > 0 { shift.x = Swift.max(0, other.high.x + space - own.low.x) }
                if step.x < 0 { shift.x = Swift.min(0, other.low.x - space - own.high.x) }
                if step.y > 0 { shift.y = Swift.max(0, other.high.y + space - own.low.y) }
                if step.y < 0 { shift.y = Swift.min(0, other.low.y - space - own.high.y) }
                if shift != .zero { move(view.id, by: shift) }
            }
        }

        // The views that go anywhere: clear of the rest, the shortest way.
        let loose = views.filter { $0.isIsometric || $0.section != nil || $0.detail != nil }
        for view in loose {
            for _ in 0..<8 {
                let claimed = claims()
                guard let own = claimed[view.id] else { break }
                let blocker = claimed.first { id, other in
                    id != view.id && other.low.x < own.high.x + space && other.high.x > own.low.x - space
                        && other.low.y < own.high.y + space && other.high.y > own.low.y - space
                }?.value
                guard let blocker else { break }
                let ways = [
                    SIMD2(blocker.high.x + space - own.low.x, 0), SIMD2(blocker.low.x - space - own.high.x, 0),
                    SIMD2(0, blocker.high.y + space - own.low.y), SIMD2(0, blocker.low.y - space - own.high.y),
                ]
                guard var shortest = ways.min(by: { simd_length($0) < simd_length($1) }) else { break }
                // A section stays level with the view it was cut on, as it
                // was put, unless going sideways is much the longer way.
                if view.section != nil, let sideways = ways.prefix(2).min(by: { simd_length($0) < simd_length($1) }),
                   simd_length(sideways) <= simd_length(shortest) * 4 {
                    shortest = sideways
                }
                move(view.id, by: shortest)
            }
        }

        // And all of it inside the frame, where it fits there.
        let claimed = claims()
        guard let first = claimed.values.first else { return }
        var low = first.low, high = first.high
        for claim in claimed.values {
            low = simd_min(low, claim.low)
            high = simd_max(high, claim.high)
        }
        let inside = (low: SIMD2(repeating: DrawingSheet.margin + 4), high: sheet.extent - SIMD2(repeating: DrawingSheet.margin + 4))
        var shift = SIMD2<Double>.zero
        for axis in 0...1 {
            if high[axis] - low[axis] > inside.high[axis] - inside.low[axis] {
                // Too big for the frame: in the middle of it, at least.
                shift[axis] = (inside.low[axis] + inside.high[axis]) / 2 - (low[axis] + high[axis]) / 2
            } else if low[axis] < inside.low[axis] {
                shift[axis] = inside.low[axis] - low[axis]
            } else if high[axis] > inside.high[axis] {
                shift[axis] = inside.high[axis] - high[axis]
            }
        }
        // And off the title block, up or to the left, whichever is the
        // less and leaves it all inside the frame.
        let block = titleBlockExtent
        var over = SIMD2<Double>.zero
        for claim in claimed.values {
            let moved = SheetDrawing.Extent(low: claim.low + shift, high: claim.high + shift)
            guard moved.low.x < block.high.x, moved.high.x > block.low.x, moved.low.y < block.high.y, moved.high.y > block.low.y
            else { continue }
            over = simd_max(over, SIMD2(moved.high.x - block.low.x, block.high.y - moved.low.y) + SIMD2(repeating: space))
        }
        if over != .zero {
            let left = low.x + shift.x - over.x >= inside.low.x, up = high.y + shift.y + over.y <= inside.high.y
            if left, !up || over.x <= over.y {
                shift.x -= over.x
            } else if up {
                shift.y += over.y
            }
        }
        if shift != .zero {
            for index in views.indices { views[index].position += shift }
        }
    }
}

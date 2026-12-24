// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// An edge or a corner of the model taken into a sketch.
//
// The piece it makes is ordinary construction geometry that other pieces
// can be constrained to. What makes it a projection is that it says what
// it is the shadow of: each time the history is built, the edge is looked
// for on the solid as it is by then, laid flat onto the sketch's plane and
// the piece put there, and the sketch solved again round it. So whatever
// is drawn against the edge follows the model, as FreeCAD's external
// geometry does. The solver holds it where it is put; nothing in the
// sketch moves it.

/// What a sketch's piece is the projection of.
public enum SketchProjection: Codable, Hashable, Sendable {
    /// An edge, by the faces it joins, as a fillet names its edges.
    case edge(EdgeReference)
    /// A corner, by the faces that meet at it.
    case vertex(VertexReference)

    /// What it is called where it is shown.
    public var title: String {
        switch self {
        case let .edge(edge): edge.title
        case let .vertex(corner): corner.title
        }
    }

    /// The faces that say which it is.
    var faces: [FaceReference] {
        switch self {
        case let .edge(edge): [edge.a, edge.b]
        case let .vertex(corner): corner.faces
        }
    }

    /// The feature whose solid it is looked for on, before the solid goes
    /// on through the features after it: the one a binder's face is of
    /// (`Binder.bound`), where a face is one, or else the one its first
    /// face is named after.
    var source: String {
        for face in faces {
            if let bound = face.names.first(where: { $0.hasSuffix("." + Feature.Binder.face) }) {
                return String(bound.prefix { $0 != "." })
            }
        }
        return faces.first?.source ?? ""
    }

    /// Every face in it, put through `fix`.
    func mapFaces(_ fix: (FaceReference) -> FaceReference) -> SketchProjection {
        switch self {
        case let .edge(edge):
            return .edge(EdgeReference(a: fix(edge.a), b: fix(edge.b), exact: edge.exact))
        case let .vertex(corner):
            return .vertex(VertexReference(faces: corner.faces.map(fix), near: corner.near))
        }
    }
}

extension SketchGeometry {
    /// What `curve` comes to laid flat onto `plane`, in the plane's own
    /// coordinates: a line, or a point where it is seen end on; a circle or
    /// an arc where it lies square to the plane, and an ellipse where a
    /// whole circle is tilted; the smooth curve through it for anything
    /// else. Nil where it comes to nothing a sketch can hold: a circle seen
    /// edge on, or a piece of one tilted.
    public static func projecting(_ curve: Kernel.EdgeCurve, onto plane: Placement) -> SketchGeometry? {
        let back = plane.inverse
        func flat(_ point: SIMD3<Double>) -> SIMD2<Double> {
            let local = back.place(point)
            return SIMD2(local.x, local.y)
        }
        switch curve {
        case let .line(start, end):
            let (a, b) = (flat(start), flat(end))
            let size = max(simd_length(end - start), 1)
            return simd_distance(a, b) < 1e-9 * size ? .point(a, construction: true) : .line(from: a, to: b, construction: true)
        case let .circle(center, axis, radius, start, end):
            let normal = plane.zAxis
            let along = simd_dot(simd_normalize(axis), normal)
            let whole = simd_distance(start, end) < 1e-9 * max(radius, 1)
            let middle = flat(center)
            if abs(abs(along) - 1) < 1e-9 {
                if whole { return .circle(center: middle, radius: radius, construction: true) }
                // Counter-clockwise about its axis; seen from the other
                // side, that runs the other way round.
                let (from, to) = along > 0 ? (flat(start), flat(end)) : (flat(end), flat(start))
                let first = atan2(from.y - middle.y, from.x - middle.x)
                let last = atan2(to.y - middle.y, to.x - middle.x)
                return .arc(
                    center: middle, radius: radius, from: first,
                    to: first + SketchAngles.counterClockwise(from: first, to: last), construction: true
                )
            }
            guard whole, abs(along) > 1e-9 else { return nil }
            // Its long axis lies across the way the axis leans.
            let leaning = back.rotation.act(axis)
            let rotation = atan2(leaning.x, -leaning.y)
            return .ellipse(
                center: middle, majorRadius: radius, minorRadius: radius * abs(along), rotation: rotation,
                construction: true
            )
        case let .other(points):
            let flattened = points.map(flat)
            guard flattened.count >= 2 else { return nil }
            let closed = simd_distance(flattened[0], flattened[flattened.count - 1]) < 1e-9
            return .spline(through: closed ? Array(flattened.dropLast()) : flattened, closed: closed, construction: true)
        }
    }

    /// A corner laid onto `plane`.
    public static func projecting(_ point: SIMD3<Double>, onto plane: Placement) -> SketchGeometry {
        let local = plane.inverse.place(point)
        return .point(SIMD2(local.x, local.y), construction: true)
    }
}

extension Feature.Sketch {
    /// Whether any of it is the projection of something in the model.
    public var projects: Bool { geometry.contains { $0.projection != nil } }

    /// The sketch with what it projects of the model put where `built`,
    /// the same sketch as the history last built it, has it, so that it is
    /// drawn and solved round where the model is now, not where it was
    /// when the sketch was last written. A piece is only taken across
    /// where the built sketch still projects the same thing at the same
    /// position: a build of an older sketch moves nothing else.
    public func caughtUp(with built: Feature.Sketch?) -> Feature.Sketch {
        guard projects, let built else { return self }
        var found = [Int: SketchGeometry]()
        for (position, piece) in geometry.enumerated() {
            guard let projection = piece.projection, built.geometry.indices.contains(position),
                  built.geometry[position].projection == projection else { continue }
            found[position] = built.geometry[position]
        }
        var caught = self
        _ = caught.reproject(found)
        return caught
    }

    /// Puts each projected piece where `found` says it now is, by its
    /// position in the sketch, and solves the sketch again round them.
    /// Pieces it does not give stay where they were. Returns the
    /// positions of those whose projection is no longer the same kind of
    /// thing (a line now seen end on), which are left where they were too,
    /// and whether the constraints still hold.
    public mutating func reproject(_ found: [Int: SketchGeometry]) -> (changed: [Int], holds: Bool) {
        var changed = [Int]()
        var moved = false
        for (position, now) in found where geometry.indices.contains(position) {
            let piece = geometry[position]
            guard now.kind == piece.kind else {
                changed.append(position)
                continue
            }
            var placed = now.keeping(piece)
            placed.projection = piece.projection
            // A line keeps running the way it ran: its ends are what the
            // sketch's constraints name, and an edge has no way of its own.
            if placed.kind == .line,
               simd_distance(placed.start, piece.end) + simd_distance(placed.end, piece.start)
                   < simd_distance(placed.start, piece.start) + simd_distance(placed.end, piece.end) {
                swap(&placed.start, &placed.end)
            }
            if placed != piece {
                geometry[position] = placed
                moved = true
            }
        }
        guard moved else { return (changed.sorted(), true) }
        // The constraints are solved with the projected pieces held; where
        // they no longer hold, the rest of the sketch stays where it was.
        let holds = (try? solve(analyze: false)).map { !$0.hasConflicts } ?? false
        return (changed.sorted(), holds)
    }

    /// Adds a piece that is the projection of `projection`, put where
    /// `piece` says it is, and returns its position.
    @discardableResult
    public mutating func add(projection: SketchProjection, at piece: SketchGeometry) -> Int {
        var piece = piece
        piece.isConstruction = true
        piece.projection = projection
        return add(piece)
    }
}

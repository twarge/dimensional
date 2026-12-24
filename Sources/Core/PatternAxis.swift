// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// What a polar pattern turns its copies about, where that is something of
// the model rather than a line given by numbers: a round face, about its
// axis; an edge, along it where it is straight and about its axis where it
// is round; or a piece of a sketch, along a line, or about the center of an
// arc or a circle, square to the sketch. It is looked for each time the
// history is built, as a fillet's edges are, so it follows what it names
// through the edits before it; the pattern's own `origin` and `axis` are
// then what it was last found to be.

extension Feature.PolarPattern {
    /// Something of the model a polar pattern turns about.
    public enum AxisReference: Codable, Hashable, Sendable {
        /// A round face — a cylinder, a cone or a torus — about its axis.
        case face(FaceReference)
        /// A straight edge, along it, or a round one, about its axis.
        case edge(EdgeReference)
        /// A piece of a sketch, by the sketch and the piece's name
        /// (`Sketch.e3`, `Sketch.spindle`): along a line, or square to the
        /// sketch through the center of an arc or a circle.
        case sketch(UUID, piece: String)

        /// The feature whose solid a face or an edge is looked for on, by
        /// name; nil for a piece of a sketch.
        public var source: String? {
            switch self {
            case let .face(face): face.source
            case let .edge(edge): edge.a.source
            case .sketch: nil
            }
        }

        /// What it is called where it is shown, a sketch by `label`.
        public func title(label: (UUID) -> String) -> String {
            switch self {
            case let .face(face): face.title
            case let .edge(edge): edge.title
            case let .sketch(sketch, piece): "\(label(sketch)).\(piece)"
            }
        }

        /// The same with every face name in it put through `fix`.
        func mapFaces(_ fix: (FaceReference) -> FaceReference) -> Self {
            switch self {
            case let .face(face): .face(fix(face))
            case let .edge(edge): .edge(EdgeReference(a: fix(edge.a), b: fix(edge.b), exact: edge.exact))
            case .sketch: self
            }
        }
    }

    /// Turns about `line`, or the other way about it where it is reversed:
    /// what the pattern found, written into its own numbers.
    mutating func take(_ line: AxisLine) {
        origin = line.origin
        axis = isReversed ? -line.direction : line.direction
    }

    /// The line it turns about as its numbers say, the way it turns.
    public var line: AxisLine? {
        simd_length(axis) > 1e-12 ? AxisLine(origin: origin, direction: simd_normalize(axis)) : nil
    }
}

/// A line something turns about: through `origin`, along `direction`, which
/// is of length one.
public struct AxisLine: Hashable, Sendable {
    public var origin: SIMD3<Double>
    public var direction: SIMD3<Double>

    public init(origin: SIMD3<Double>, direction: SIMD3<Double>) {
        self.origin = origin
        self.direction = simd_normalize(direction)
    }

    /// The same in other coordinates: where `placement` puts it.
    public func placed(by placement: Placement) -> AxisLine {
        placement.isIdentity ? self : AxisLine(origin: placement.place(origin), direction: placement.rotation.act(direction))
    }

    /// Whether `other` is the same line, either way along it.
    func isSame(as other: AxisLine) -> Bool {
        guard abs(simd_dot(direction, other.direction)) > 1 - 1e-9 else { return false }
        let apart = other.origin - origin
        let across = apart - simd_dot(apart, direction) * direction
        return simd_length(across) <= 1e-6 * max(1, simd_length(origin), simd_length(other.origin))
    }
}

extension SolidLandmarks.Face {
    /// The line it turns about: a cylinder's, a cone's or a torus's axis.
    /// Nil for one that turns about none: flat, a sphere, or anything else.
    public var axisLine: AxisLine? {
        switch self {
        case let .cylinder(at, axis, _, _), let .cone(at, axis, _), let .torus(at, axis):
            simd_length(axis) > 1e-12 ? AxisLine(origin: at, direction: axis) : nil
        case .plane, .sphere, .other:
            nil
        }
    }
}

extension SolidLandmarks.Edge {
    /// The line it gives: along it where it is straight, about its axis
    /// where it is a circle or a piece of one. Nil for any other curve.
    public var axisLine: AxisLine? {
        switch self {
        case let .line(from, to):
            simd_distance(from, to) > 1e-12 ? AxisLine(origin: (from + to) / 2, direction: to - from) : nil
        case let .circle(at, axis, _, _):
            simd_length(axis) > 1e-12 ? AxisLine(origin: at, direction: axis) : nil
        case .other:
            nil
        }
    }
}

extension SolidLandmarks {
    /// Whether the face or the edge the canvas numbers `element` has a line
    /// to turn about: what may be picked as a polar pattern's axis.
    public func hasAxis(_ element: DimensionalElement) -> Bool {
        switch element {
        case let .face(number): faces.indices.contains(number - 1) && faces[number - 1].axisLine != nil
        case let .edge(number): edges.indices.contains(number - 1) && edges[number - 1].axisLine != nil
        }
    }
}

extension Feature.PolarPattern.AxisReference {
    /// The line a face or an edge comes to on `solid`, the solid of the
    /// feature it is named after as it stands by then, in that solid's
    /// coordinates, and how the reference stood there. Throws, saying why,
    /// where it is lost or turns about nothing. A face or an edge now in
    /// pieces is still one line where the pieces all lie on it.
    public func line(on solid: KernelSolid, called title: String) throws -> (line: AxisLine, status: ReferenceStatus) {
        try line(topology: try Kernel.topology(solid), landmarks: try Kernel.landmarks(solid), called: title)
    }

    func line(
        topology: SolidTopology, landmarks: SolidLandmarks, called title: String
    ) throws -> (line: AxisLine, status: ReferenceStatus) {
        let resolution: ReferenceResolution
        let lines: [AxisLine?]
        let what: String
        switch self {
        case let .face(face):
            resolution = topology.resolve(face)
            lines = resolution.numbers.map { landmarks.faces.indices.contains($0 - 1) ? landmarks.faces[$0 - 1].axisLine : nil }
            what = "faces"
        case let .edge(edge):
            resolution = topology.resolve(edge)
            lines = resolution.numbers.map { landmarks.edges.indices.contains($0 - 1) ? landmarks.edges[$0 - 1].axisLine : nil }
            what = "edges"
        case .sketch:
            throw KernelError("\(title) is a piece of a sketch, not of a solid.")
        }
        guard !resolution.isLost else { throw KernelError("\(title) is no longer there to turn about.") }
        guard let first = lines.first ?? nil else {
            throw KernelError(
                self.isFace
                    ? "\(title) is not round, so it has no axis to turn about. Pick a round face, an edge, or a datum axis."
                    : "\(title) is neither straight nor round, so it has no axis to turn about. Pick a straight or a round edge."
            )
        }
        guard lines.allSatisfy({ $0.map(first.isSame) == true }) else {
            throw KernelError("\(title) now matches \(lines.count) \(what) that do not turn about one line. Pick it again.")
        }
        return (first, lines.count > 1 ? .found : ReferenceStatus(resolution))
    }

    private var isFace: Bool {
        if case .face = self { true } else { false }
    }

    /// The line the piece `piece` of `sketch` gives, where the sketch lies:
    /// along a line, from its start to its end, or square to the sketch
    /// through the center of an arc or a circle. Construction lines count.
    public static func line(ofPiece piece: String, in sketch: Feature.Sketch, called title: String) throws -> AxisLine {
        guard let found = sketch.geometry.first(where: { $0.name == piece }) else {
            throw KernelError("\(title) is no longer in its sketch.")
        }
        let plane = sketch.plane
        func place(_ point: SIMD2<Double>) -> SIMD3<Double> { plane.place(SIMD3(point.x, point.y, 0)) }
        switch found.kind {
        case .line:
            let along = found.end - found.start
            guard simd_length(along) > 1e-12 else { throw KernelError("\(title) has no length, so it goes no way.") }
            return AxisLine(origin: place(found.start), direction: plane.rotation.act(SIMD3(along.x, along.y, 0)))
        case .arc, .circle:
            return AxisLine(origin: place(found.center), direction: plane.zAxis)
        default:
            throw KernelError("\(title) is neither a line nor round, so it has no axis to turn about.")
        }
    }
}

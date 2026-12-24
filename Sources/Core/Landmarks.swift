// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalKernel
import Foundation
import simd

// What of a solid another can be lined up with: its flat faces, the axes
// of its round ones, its straight edges and its corners. The kernel says
// what every face and edge is in one answer (Kernel/src/landmarks.rs), in
// the solid's own coordinates and in the order the drawn mesh numbers them;
// everything a drag does with them after that is arithmetic. See
// docs/design/assembly.md.

/// What every face, edge and corner of a solid is, where the solid was
/// built: faces and edges in the order `SolidTopology` has them, so that the
/// face the canvas calls 3 is `faces[2]`.
public struct SolidLandmarks: Decodable, Equatable, Sendable {
    public enum Face: Equatable, Sendable {
        /// A flat face: a point of its plane, and its normal out of the solid.
        case plane(at: SIMD3<Double>, normal: SIMD3<Double>)
        /// A round face about an axis through `at`. `isInner` is true of
        /// the wall of a hole, which has the material outside it, and false
        /// of the side of a shaft.
        case cylinder(at: SIMD3<Double>, axis: SIMD3<Double>, radius: Double, isInner: Bool)
        case cone(at: SIMD3<Double>, axis: SIMD3<Double>, isInner: Bool)
        case sphere(at: SIMD3<Double>, radius: Double, isInner: Bool)
        case torus(at: SIMD3<Double>, axis: SIMD3<Double>)
        case other
    }

    public enum Edge: Equatable, Sendable {
        case line(from: SIMD3<Double>, to: SIMD3<Double>)
        /// A circle or a piece of one, about `axis` through `at`.
        case circle(at: SIMD3<Double>, axis: SIMD3<Double>, radius: Double, isFull: Bool)
        case other
    }

    public var faces: [Face]
    public var edges: [Edge]
    public var corners: [SIMD3<Double>]

    public init(faces: [Face] = [], edges: [Edge] = [], corners: [SIMD3<Double>] = []) {
        self.faces = faces
        self.edges = edges
        self.corners = corners
    }

    /// The same where `placement` stands the solid.
    public func placed(by placement: Placement) -> SolidLandmarks {
        guard !placement.isIdentity else { return self }
        let turn = placement.rotation
        func point(_ p: SIMD3<Double>) -> SIMD3<Double> { placement.place(p) }
        func way(_ v: SIMD3<Double>) -> SIMD3<Double> { turn.act(v) }
        return SolidLandmarks(
            faces: faces.map { face in
                switch face {
                case let .plane(at, normal): .plane(at: point(at), normal: way(normal))
                case let .cylinder(at, axis, radius, isInner):
                    .cylinder(at: point(at), axis: way(axis), radius: radius, isInner: isInner)
                case let .cone(at, axis, isInner): .cone(at: point(at), axis: way(axis), isInner: isInner)
                case let .sphere(at, radius, isInner): .sphere(at: point(at), radius: radius, isInner: isInner)
                case let .torus(at, axis): .torus(at: point(at), axis: way(axis))
                case .other: .other
                }
            },
            edges: edges.map { edge in
                switch edge {
                case let .line(from, to): .line(from: point(from), to: point(to))
                case let .circle(at, axis, radius, isFull):
                    .circle(at: point(at), axis: way(axis), radius: radius, isFull: isFull)
                case .other: .other
                }
            },
            corners: corners.map(point)
        )
    }
}

extension SolidLandmarks.Face: Decodable {
    private enum Key: String, CodingKey { case kind = "is", at, way, radius, inner }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        func unit(_ key: Key) throws -> SIMD3<Double> {
            let v = try values.decode(SIMD3<Double>.self, forKey: key)
            let length = simd_length(v)
            return length > 1e-12 ? v / length : v
        }
        switch try values.decode(String.self, forKey: .kind) {
        case "plane":
            self = .plane(at: try values.decode(SIMD3<Double>.self, forKey: .at), normal: try unit(.way))
        case "cylinder":
            self = .cylinder(
                at: try values.decode(SIMD3<Double>.self, forKey: .at), axis: try unit(.way),
                radius: try values.decode(Double.self, forKey: .radius), isInner: try values.decode(Bool.self, forKey: .inner)
            )
        case "cone":
            self = .cone(
                at: try values.decode(SIMD3<Double>.self, forKey: .at), axis: try unit(.way),
                isInner: try values.decode(Bool.self, forKey: .inner)
            )
        case "sphere":
            self = .sphere(
                at: try values.decode(SIMD3<Double>.self, forKey: .at),
                radius: try values.decode(Double.self, forKey: .radius), isInner: try values.decode(Bool.self, forKey: .inner)
            )
        case "torus":
            self = .torus(at: try values.decode(SIMD3<Double>.self, forKey: .at), axis: try unit(.way))
        default:
            self = .other
        }
    }
}

extension SolidLandmarks.Edge: Decodable {
    private enum Key: String, CodingKey { case kind = "is", at, way, radius, full, from, to }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        switch try values.decode(String.self, forKey: .kind) {
        case "line":
            self = .line(
                from: try values.decode(SIMD3<Double>.self, forKey: .from), to: try values.decode(SIMD3<Double>.self, forKey: .to)
            )
        case "circle":
            let axis = try values.decode(SIMD3<Double>.self, forKey: .way)
            let length = simd_length(axis)
            self = .circle(
                at: try values.decode(SIMD3<Double>.self, forKey: .at), axis: length > 1e-12 ? axis / length : axis,
                radius: try values.decode(Double.self, forKey: .radius), isFull: try values.decode(Bool.self, forKey: .full)
            )
        default:
            self = .other
        }
    }
}

extension Kernel {
    /// What every face, edge and corner of `solid` is, where it was built.
    /// Read once and kept with the solid, which never changes.
    public static func landmarks(_ solid: KernelSolid) throws -> SolidLandmarks {
        try solid.landmarks.withLock { kept in
            if let kept { return kept }
            var error: UnsafeMutablePointer<CChar>?
            guard let pointer = dm_solid_landmarks(solid.pointer, &error) else {
                let message = error.map { String(cString: $0) }
                if let error { dm_string_free(error) }
                throw KernelError(message ?? "the kernel could not say what the faces are")
            }
            defer { dm_string_free(pointer) }
            let read = try JSONDecoder().decode(SolidLandmarks.self, from: Data(String(cString: pointer).utf8))
            kept = read
            return read
        }
    }
}

/// One thing to line up with, where it stands in the document: a flat
/// face, an axis, a straight edge or a point, and the solid on the canvas,
/// and the face or edge of it, that it is.
public struct Landmark: Equatable, Sendable {
    public enum Shape: Equatable, Sendable {
        /// A flat face: a point of it, and its normal out of the solid.
        case plane(at: SIMD3<Double>, normal: SIMD3<Double>)
        /// The axis of a round face or edge, through `at`. `radius` where it
        /// has one; `isInner` true of a hole, false of a shaft, nil of an
        /// edge, which is on both.
        case axis(at: SIMD3<Double>, way: SIMD3<Double>, radius: Double?, isInner: Bool?)
        /// A straight edge.
        case line(from: SIMD3<Double>, to: SIMD3<Double>)
        /// A corner, or the center of a round edge or a sphere.
        case point(SIMD3<Double>)
    }

    public var shape: Shape
    /// The solid's part number on the canvas; 0 for what is no solid's.
    public var part: Int
    /// The face or edge of it, by the canvas's number; nil for a corner.
    public var element: DimensionalElement?
    /// Whether it is one of a thing's own planes, axes or its origin, and
    /// not anything of a solid: those line up with one another only.
    public var isDatum = false
    /// For one of those: which, and the thing whose it is, by its feature,
    /// or nil for those of the part being worked in.
    public var origin: Feature.Datum.Origin?
    public var owner: UUID?

    public init(_ shape: Shape, part: Int, element: DimensionalElement? = nil) {
        self.shape = shape
        self.part = part
        self.element = element
    }

    /// The planes, the axes and the origin of coordinates that stand at
    /// `standing` in the document: a thing's own, or those of the part
    /// being worked in. Three planes, by the axis each is square to, three
    /// axes and a point.
    public static func origin(at standing: Placement, of owner: UUID? = nil) -> [Landmark] {
        let turn = standing.rotation, at = standing.position
        var found = [Landmark]()
        // Each as a datum or a mate has it, normal and all.
        for origin in [Feature.Datum.Origin.yz, .xz, .xy, .x, .y, .z, .origin] {
            var landmark: Landmark
            switch origin.primitive {
            case let .plane(_, normal): landmark = Landmark(.plane(at: at, normal: turn.act(normal)), part: 0)
            case let .line(_, direction, _):
                landmark = Landmark(.axis(at: at, way: turn.act(direction), radius: nil, isInner: nil), part: 0)
            default: landmark = Landmark(.point(at), part: 0)
            }
            landmark.isDatum = true
            landmark.origin = origin
            landmark.owner = owner
            found.append(landmark)
        }
        return found
    }

    /// The same once the solid has been moved by `move`, in the document.
    public func moved(by move: Placement) -> Landmark {
        guard !move.isIdentity else { return self }
        let turn = move.rotation
        var moved = self
        switch shape {
        case let .plane(at, normal): moved.shape = .plane(at: move.place(at), normal: turn.act(normal))
        case let .axis(at, way, radius, isInner):
            moved.shape = .axis(at: move.place(at), way: turn.act(way), radius: radius, isInner: isInner)
        case let .line(from, to): moved.shape = .line(from: move.place(from), to: move.place(to))
        case let .point(at): moved.shape = .point(move.place(at))
        }
        return moved
    }
}

extension SolidLandmarks {
    /// Whether a corner is only where a whole round edge closes on itself:
    /// a place the kernel needs and nobody sees.
    private func isSeam(_ corner: SIMD3<Double>) -> Bool {
        edges.contains { edge in
            guard case let .circle(at, axis, radius, isFull) = edge, isFull else { return false }
            let off = corner - at
            return abs(simd_length(off) - radius) < 1e-6 && abs(simd_dot(off, axis)) < 1e-6
        }
    }

    /// Every landmark of the solid drawn as `part`, which these were read
    /// where it stands: a plane for each flat face; an axis for each round
    /// face and each round edge, those that lie along one another given
    /// once, the faces first; a line for each straight edge; and a point
    /// for each corner and each round edge's center. Where a whole circle
    /// closes on itself is no corner.
    public func landmarks(part: Int) -> [Landmark] {
        var found = [Landmark]()
        var axes = [(at: SIMD3<Double>, way: SIMD3<Double>, radius: Double?)]()
        /// Whether an axis along this one, of this radius, is listed already.
        func isListed(_ at: SIMD3<Double>, _ way: SIMD3<Double>, _ radius: Double?) -> Bool {
            axes.contains { other in
                guard abs(abs(simd_dot(other.way, way)) - 1) < 1e-9 else { return false }
                let off = at - other.at
                guard simd_length(off - other.way * simd_dot(off, other.way)) < 1e-6 else { return false }
                guard let radius, let listed = other.radius else { return radius == nil && other.radius == nil }
                return abs(radius - listed) < 1e-6
            }
        }
        for (index, face) in faces.enumerated() {
            let element = DimensionalElement.face(index + 1)
            switch face {
            case let .plane(at, normal):
                found.append(Landmark(.plane(at: at, normal: normal), part: part, element: element))
            case let .cylinder(at, axis, radius, isInner):
                // A hole drilled in two halves is one hole.
                guard !isListed(at, axis, radius) else { continue }
                axes.append((at, axis, radius))
                found.append(Landmark(.axis(at: at, way: axis, radius: radius, isInner: isInner), part: part, element: element))
            case let .cone(at, axis, isInner):
                guard !isListed(at, axis, nil) else { continue }
                axes.append((at, axis, nil))
                found.append(Landmark(.axis(at: at, way: axis, radius: nil, isInner: isInner), part: part, element: element))
            case let .torus(at, axis):
                guard !isListed(at, axis, nil) else { continue }
                axes.append((at, axis, nil))
                found.append(Landmark(.axis(at: at, way: axis, radius: nil, isInner: nil), part: part, element: element))
            case let .sphere(at, _, _):
                found.append(Landmark(.point(at), part: part, element: element))
            case .other:
                break
            }
        }
        for (index, edge) in edges.enumerated() {
            let element = DimensionalElement.edge(index + 1)
            switch edge {
            case let .line(from, to):
                found.append(Landmark(.line(from: from, to: to), part: part, element: element))
            case let .circle(at, axis, radius, _):
                found.append(Landmark(.point(at), part: part, element: element))
                // The rim of a hole is on the hole's axis, which is listed.
                guard !axes.contains(where: { other in
                    let off = at - other.at
                    return abs(abs(simd_dot(other.way, axis)) - 1) < 1e-9
                        && simd_length(off - other.way * simd_dot(off, other.way)) < 1e-6
                }) else { continue }
                axes.append((at, axis, radius))
                found.append(Landmark(.axis(at: at, way: axis, radius: radius, isInner: nil), part: part, element: element))
            case .other:
                break
            }
        }
        for corner in corners where !isSeam(corner) { found.append(Landmark(.point(corner), part: part)) }
        return found
    }
}

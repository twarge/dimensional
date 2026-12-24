// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// Taking hold of a decal on the canvas. The pointer is a line of sight; where
// that line strikes the decal's face, in the face's own across and up, is all
// that moving, sizing and turning it need to know, and none of it needs the
// canvas. The window finds the line and draws the handles; what the handles
// are, which one is under the pointer and what a drag makes of the decal are
// worked out here, where they can be tested.

/// Where a decal is on its face: the face as a sheet, and the decal's
/// rectangle on it.
public struct DecalPlacement: Equatable, Sendable {
    public var frame: DecalFrame
    /// Where its middle is from the middle of the face, across and up.
    public var offset: SIMD2<Double>
    public var width: Double
    /// Its height over its width, which sizing it keeps.
    public var aspect: Double
    /// Degrees, counter-clockwise as the face is looked at.
    public var rotation: Double

    /// What of a decal can be taken hold of.
    public enum Handle: Hashable, Sendable {
        /// The picture itself, which moves it.
        case body
        /// A corner, counted round from the bottom left the way the
        /// rotation turns, which sizes it.
        case corner(Int)
        /// The knob above its top edge, which turns it.
        case turn
    }

    public init(frame: DecalFrame, offset: SIMD2<Double>, width: Double, aspect: Double, rotation: Double) {
        self.frame = frame
        self.offset = offset
        self.width = width
        self.aspect = aspect
        self.rotation = rotation
    }

    public init(_ decal: Feature.Decal, on frame: DecalFrame) {
        self.init(
            frame: frame, offset: decal.offset, width: decal.width, aspect: decal.image.aspect,
            rotation: decal.rotation
        )
    }

    public var height: Double { width * aspect }

    /// The decal's own across and up, in the face's.
    var axes: (across: SIMD2<Double>, up: SIMD2<Double>) {
        let turn = rotation * .pi / 180
        return (SIMD2(cos(turn), sin(turn)), SIMD2(-sin(turn), cos(turn)))
    }

    /// Which side of the middle a corner is on, across and up.
    static func side(ofCorner corner: Int) -> SIMD2<Double> {
        [SIMD2(-1, -1), SIMD2(1, -1), SIMD2(1, 1), SIMD2(-1, 1)][corner & 3]
    }

    /// Its four corners on the face, from the bottom left round the way the
    /// rotation turns.
    public var corners: [SIMD2<Double>] {
        let (across, up) = axes
        return (0..<4).map { corner in
            let side = Self.side(ofCorner: corner)
            return offset + across * (side.x * width / 2) + up * (side.y * height / 2)
        }
    }

    /// Where the knob that turns it is: `stem` above the middle of its top
    /// edge.
    public func turnHandle(stem: Double) -> SIMD2<Double> {
        offset + axes.up * (height / 2 + stem)
    }

    /// Whether a place on the face is under the picture.
    public func contains(_ place: SIMD2<Double>) -> Bool {
        let (across, up) = axes
        let from = place - offset
        return abs(simd_dot(from, across)) <= width / 2 && abs(simd_dot(from, up)) <= height / 2
    }

    /// The point of the face at a place on it, lifted `lift` off it.
    public func point(at place: SIMD2<Double>, lift: Double = 0) -> SIMD3<Double> {
        let (position, normal) = frame.point(at: place)
        return position + normal * lift
    }

    /// Its edge, as points on the face to join up, each with the way the
    /// face looks there: the four corners of a flat one, and on a cylinder
    /// enough between them to follow it round.
    public func outline(lift: Double = 0) -> [(position: SIMD3<Double>, normal: SIMD3<Double>)] {
        let corners = corners
        let steps = frame.radius.map { radius in
            // A point every few degrees of the way round.
            Swift.max(1, Swift.min(48, Int((Swift.max(width, height) / abs(radius) / 0.1).rounded(.up))))
        } ?? 1
        var points = [(position: SIMD3<Double>, normal: SIMD3<Double>)]()
        for (index, corner) in corners.enumerated() {
            let next = corners[(index + 1) % 4]
            for step in 0..<steps {
                let (position, normal) = frame.point(
                    at: simd_mix(corner, next, SIMD2(repeating: Double(step) / Double(steps)))
                )
                points.append((position + normal * lift, normal))
            }
        }
        return points
    }

    /// The corner or the knob within `reach` of the pointer on screen, the
    /// nearest of them; nil when it is on none. `project` is where a point
    /// of the face lands on screen, given which way the face looks there,
    /// and nil for one that is not seen: round the back of a cylinder, say.
    /// `stem` is how far above the top edge the knob is.
    public func handle(
        under pointer: SIMD2<Float>, reach: Float, stem: Double,
        project: (_ position: SIMD3<Double>, _ normal: SIMD3<Double>) -> SIMD2<Float>?
    ) -> Handle? {
        var best: (handle: Handle, distance: Float)?
        let places = corners.enumerated().map { (Handle.corner($0), $1) } + [(Handle.turn, turnHandle(stem: stem))]
        for (handle, place) in places {
            let (position, normal) = frame.point(at: place)
            guard let onScreen = project(position, normal) else { continue }
            let distance = simd_distance(onScreen, pointer)
            if distance <= reach, distance < best?.distance ?? .infinity { best = (handle, distance) }
        }
        return best?.handle
    }
}

extension DecalFrame {
    /// Where a line of sight strikes the face's sheet — the plane a flat
    /// face lies in, the whole cylinder a round one is part of — across and
    /// up from the face's middle. Nil when it misses, or strikes it from
    /// behind.
    public func place(under ray: DimensionalRay) -> SIMD2<Double>? {
        let from = SIMD3<Double>(ray.origin), sight = simd_normalize(SIMD3<Double>(ray.direction))
        guard let radius else {
            let facing = simd_dot(sight, normal)
            guard facing < -1e-6 else { return nil }
            let distance = simd_dot(origin - from, normal) / facing
            guard distance > 0 else { return nil }
            return place(of: from + sight * distance, normal: normal)
        }
        // Looked at along the axis the cylinder is a circle and the line of
        // sight a line across it.
        let start = from - origin
        let flatStart = start - simd_dot(start, y) * y
        let flatSight = sight - simd_dot(sight, y) * y
        let a = simd_dot(flatSight, flatSight)
        guard a > 1e-12 else { return nil }
        let b = simd_dot(flatStart, flatSight)
        let c = simd_dot(flatStart, flatStart) - radius * radius
        let inside = b * b - a * c
        guard inside >= 0 else { return nil }
        // The outside of a cylinder is seen where the line goes in, and the
        // wall of a hole where it comes out.
        let distance = (-b + (radius > 0 ? -1 : 1) * inside.squareRoot()) / a
        guard distance > 0 else { return nil }
        let point = from + sight * distance
        let out = point - origin - simd_dot(point - origin, y) * y
        return place(of: point, normal: out / radius)
    }
}

/// A decal being moved, sized or turned by the pointer, from the press to
/// the release.
public struct DecalDrag: Sendable {
    public let handle: DecalPlacement.Handle
    /// The decal as it was taken hold of.
    public let start: DecalPlacement
    /// Where on the face the pointer took hold.
    let grip: SIMD2<Double>
    /// Where the pointer last was, to follow it round a cylinder past the
    /// line where across starts again.
    var last: SIMD2<Double>
    /// Whether the middle of the face has it, across and up.
    var onMiddle = [false, false]

    /// Takes hold of `placement` by `handle`, with the pointer over `place`
    /// on its face.
    public init(_ handle: DecalPlacement.Handle, of placement: DecalPlacement, at place: SIMD2<Double>) {
        self.handle = handle
        start = placement
        var grip = place
        if let round = placement.frame.circumference {
            grip.x -= round * ((grip.x - placement.offset.x) / round).rounded()
        }
        self.grip = grip
        last = grip
    }

    /// The decal with the pointer now over `place` on its face.
    ///
    /// Snapping, unless `snaps` is off: a move stops on the middle of the
    /// face, across or up, from within `reach` of it, stays there to half
    /// as far again, and otherwise stops on tenths; a size comes out in
    /// tenths; a turn in steps of fifteen degrees.
    public mutating func moved(to place: SIMD2<Double>, snaps: Bool, reach: Double) -> DecalPlacement {
        var place = place
        if let round = start.frame.circumference {
            place.x -= round * ((place.x - last.x) / round).rounded()
        }
        last = place
        var moved = start
        switch handle {
        case .body:
            var offset = start.offset + place - grip
            if snaps {
                for axis in 0..<2 {
                    // The middle keeps hold of it half as far again as it
                    // took to catch it, so that it does not flicker between
                    // the two at the edge.
                    onMiddle[axis] = abs(offset[axis]) <= reach * (onMiddle[axis] ? 1.5 : 1)
                    offset[axis] = onMiddle[axis] ? 0 : (offset[axis] * 10).rounded() / 10
                }
            } else {
                onMiddle = [false, false]
            }
            moved.offset = offset
        case let .corner(corner):
            // The corner across from it stays where it is.
            let side = DecalPlacement.side(ofCorner: corner)
            let (across, up) = start.axes
            let held = start.offset + across * (side.x * start.width / 2) + up * (side.y * start.height / 2)
            let anchor = start.offset * 2 - held
            let reachOut = place - (grip - held) - anchor
            // How far along its own diagonal the corner has been taken.
            let diagonal = SIMD2(side.x * start.width, side.y * start.height)
            let along = simd_dot(SIMD2(simd_dot(reachOut, across), simd_dot(reachOut, up)), diagonal)
                / simd_dot(diagonal, diagonal)
            var width = Swift.max(along, 0.02) * start.width
            if snaps, width >= 1 { width = (width * 10).rounded() / 10 }
            moved.width = width
            moved.offset = anchor + across * (side.x * width / 2) + up * (side.y * width * start.aspect / 2)
        case .turn:
            let from = grip - start.offset, to = place - start.offset
            guard simd_length(from) > 1e-9, simd_length(to) > 1e-9 else { break }
            var rotation = start.rotation + (atan2(to.y, to.x) - atan2(from.y, from.x)) * 180 / .pi
            if snaps { rotation = (rotation / 15).rounded() * 15 }
            // Between half a turn one way and half a turn the other.
            rotation -= 360 * (rotation / 360).rounded()
            if rotation <= -180 { rotation += 360 }
            moved.rotation = rotation
        }
        return moved
    }
}

extension DecalPatch {
    /// How far along a line of sight the picture is struck, if it is.
    public func distance(along ray: DimensionalRay) -> Float? {
        var nearest: Float?
        for triangle in stride(from: 0, to: indices.count - 2, by: 3) {
            let a = vertices[Int(indices[triangle])].position
            let edge1 = vertices[Int(indices[triangle + 1])].position - a
            let edge2 = vertices[Int(indices[triangle + 2])].position - a
            let across = simd_cross(ray.direction, edge2)
            let determinant = simd_dot(edge1, across)
            guard abs(determinant) > 1e-12 else { continue }
            let from = ray.origin - a
            let u = simd_dot(from, across) / determinant
            guard u >= 0, u <= 1 else { continue }
            let other = simd_cross(from, edge1)
            let v = simd_dot(ray.direction, other) / determinant
            guard v >= 0, u + v <= 1 else { continue }
            let distance = simd_dot(edge2, other) / determinant
            if distance > 1e-6, distance < nearest ?? .infinity { nearest = distance }
        }
        return nearest
    }
}

extension DimensionalModel {
    /// The decal a line of sight strikes before it strikes anything else:
    /// the one under the pointer, where no solid is in front of it.
    public func decal(hitBy ray: DimensionalRay) -> UUID? {
        var best: (id: UUID, distance: Float)?
        for part in parts {
            for patch in part.decals {
                guard let distance = patch.distance(along: ray), distance < best?.distance ?? .infinity else { continue }
                best = (patch.id, distance)
            }
        }
        guard let best else { return nil }
        // A decal is a hair off its own face, and so nearer than it.
        if let solid = firstFace(hitBy: ray), solid.distance < best.distance - Swift.max(1e-4, best.distance * 1e-5) {
            return nil
        }
        return best.id
    }
}

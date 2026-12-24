// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// A drawn solid cut at a plane: its triangles and edge lines clipped there,
/// and the opening filled.
///
/// This works on the tessellation, not on the solid, which is why it can keep
/// up with a slider: a few thousand triangles are clipped in a millisecond,
/// where asking the kernel to cut a threaded screw lengthwise takes half a
/// second. The cut is as exact as the tessellation is. Faces and edges keep
/// their numbers, so whatever was selected stays selected.
///
/// The plane may face any way. One square to an axis — the section bar's —
/// is worked out in that axis's own coordinate, so that the points it puts
/// on the plane are on it to the last bit; any other, as a sketch's plane
/// is, in coordinates of the plane's own.
enum MeshSection {
    struct Result {
        /// What is left of the solid's own faces and edges, with the outline
        /// of the cut added to the edges.
        var mesh: DimensionalMesh
        /// The cut face, when the plane went through material.
        var cap: DimensionalMesh?
    }

    /// Keeps what lies behind the plane of the points whose distance along
    /// `normal`, a unit vector, is `offset`: every point `p` with
    /// `dot(p, normal) <= offset`. The cut face looks along `normal`, out
    /// of what is kept.
    static func cut(
        _ mesh: DimensionalMesh, normal: SIMD3<Float>, offset: Float, capColor: SIMD3<Float>
    ) -> Result {
        let plane = Plane(normal: normal, offset: offset)
        // Kept where this is not positive.
        let distances = mesh.vertices.map { simd_dot($0.position, normal) - offset }

        var out = DimensionalMesh(vertices: [], indices: [])
        out.vertices.reserveCapacity(mesh.vertices.count)
        out.indices.reserveCapacity(mesh.indices.count)
        var moved = [UInt32](repeating: .max, count: mesh.vertices.count)
        func kept(_ index: UInt32) -> UInt32 {
            if moved[Int(index)] == .max {
                moved[Int(index)] = UInt32(out.vertices.count)
                out.vertices.append(mesh.vertices[Int(index)])
            }
            return moved[Int(index)]
        }

        /// The point where the edge between two vertices meets the plane, as
        /// a vertex like them. One per edge within a face, so that the cut
        /// triangles still share it.
        var crossings = [UInt64: UInt32]()
        func crossing(_ a: UInt32, _ b: UInt32) -> UInt32 {
            // Always worked out from the same end, so that both triangles on
            // an edge get the same point to the last bit.
            let (low, high) = a < b ? (a, b) : (b, a)
            let key = UInt64(low) << 32 | UInt64(high)
            if let known = crossings[key] { return known }
            let from = mesh.vertices[Int(low)], to = mesh.vertices[Int(high)]
            let t = distances[Int(low)] / (distances[Int(low)] - distances[Int(high)])
            var vertex = from
            vertex.position = plane.onto(simd_mix(from.position, to.position, SIMD3(repeating: t)))
            let normal = simd_mix(from.normal, to.normal, SIMD3(repeating: t))
            let length = simd_length(normal)
            vertex.normal = length > 1e-12 ? normal / length : from.normal
            let index = UInt32(out.vertices.count)
            out.vertices.append(vertex)
            crossings[key] = index
            return index
        }

        // The outline of the cut, as loose pieces in the plane's own two
        // coordinates: one from every triangle the plane went through.
        var outline = [(SIMD2<Double>, SIMD2<Double>)]()

        for triangle in stride(from: 0, to: mesh.indices.count - 2, by: 3) {
            let corners = [mesh.indices[triangle], mesh.indices[triangle + 1], mesh.indices[triangle + 2]]
            let inside = corners.map { distances[Int($0)] <= 0 }
            if inside == [true, true, true] {
                out.indices.append(contentsOf: corners.map(kept))
                continue
            }
            if inside == [false, false, false] { continue }
            // What is left of it is a triangle or a quadrilateral.
            var polygon = [UInt32]()
            var ends = [UInt32]()
            for corner in 0..<3 {
                let a = corners[corner], b = corners[(corner + 1) % 3]
                if inside[corner] { polygon.append(kept(a)) }
                if inside[corner] != inside[(corner + 1) % 3] {
                    let point = crossing(a, b)
                    polygon.append(point)
                    ends.append(point)
                }
            }
            for third in 2..<polygon.count {
                out.indices.append(contentsOf: [polygon[0], polygon[third - 1], polygon[third]])
            }
            if ends.count == 2 {
                outline.append((
                    plane.flat(out.vertices[Int(ends[0])].position), plane.flat(out.vertices[Int(ends[1])].position)
                ))
            }
        }

        // The edge lines, each a pair of points of its own.
        for segment in 0..<(mesh.edgeIndices.count / 2) {
            let a = mesh.edgeIndices[segment * 2], b = mesh.edgeIndices[segment * 2 + 1]
            let insideA = distances[Int(a)] <= 0, insideB = distances[Int(b)] <= 0
            guard insideA || insideB else { continue }
            var ends = [mesh.vertices[Int(a)], mesh.vertices[Int(b)]]
            if insideA != insideB {
                let t = distances[Int(a)] / (distances[Int(a)] - distances[Int(b)])
                ends[insideA ? 1 : 0].position = plane.onto(simd_mix(ends[0].position, ends[1].position, SIMD3(repeating: t)))
            }
            out.edgeIndices.append(UInt32(out.vertices.count))
            out.edgeIndices.append(UInt32(out.vertices.count + 1))
            out.vertices.append(contentsOf: ends)
            if segment < mesh.edgeIDs.count { out.edgeIDs.append(mesh.edgeIDs[segment]) }
        }

        guard !outline.isEmpty else { return Result(mesh: out, cap: nil) }

        var cap = DimensionalMesh(vertices: [], indices: [])
        for quad in fill(outline) {
            let first = UInt32(cap.vertices.count)
            for corner in quad {
                cap.vertices.append(DimensionalVertex(position: plane.placed(corner), normal: normal, color: capColor))
            }
            cap.indices.append(contentsOf: [first, first + 1, first + 2, first, first + 2, first + 3])
        }
        // The outline is drawn with the cut rather than with the solid: its
        // lines have no numbers, and so are not edges anyone can pick.
        for (p, q) in outline {
            cap.edgeIndices.append(UInt32(cap.vertices.count))
            cap.edgeIndices.append(UInt32(cap.vertices.count + 1))
            cap.vertices.append(DimensionalVertex(position: plane.placed(p), normal: .zero, color: capColor))
            cap.vertices.append(DimensionalVertex(position: plane.placed(q), normal: .zero, color: capColor))
        }
        return Result(mesh: out, cap: cap.indices.isEmpty ? nil : cap)
    }

    /// The plane a cut is made at, with two directions along it that the
    /// outline is laid out in.
    private struct Plane {
        let normal: SIMD3<Float>
        let offset: Float
        /// The axis it is square to, when it is: when the normal is along
        /// it and nothing of it along the other two.
        let axis: Int?
        /// A point of it, and the two directions along it, square to each
        /// other and to the normal: `u` across `v` is the normal. For a
        /// plane square to an axis, the next two axes round.
        let origin: SIMD3<Double>
        let u: SIMD3<Double>
        let v: SIMD3<Double>

        init(normal: SIMD3<Float>, offset: Float) {
            self.normal = normal
            self.offset = offset
            axis = (0..<3).first { normal[($0 + 1) % 3] == 0 && normal[($0 + 2) % 3] == 0 }
            let along = SIMD3<Double>(normal)
            origin = along * Double(offset)
            if let axis {
                var u = SIMD3<Double>.zero, v = SIMD3<Double>.zero
                u[(axis + 1) % 3] = 1
                v[(axis + 2) % 3] = 1
                (self.u, self.v) = (u, v)
            } else {
                // Across from the axis the normal is least along.
                let least = (0..<3).min { abs(along[$0]) < abs(along[$1]) } ?? 0
                var other = SIMD3<Double>.zero
                other[least] = 1
                let u = simd_normalize(simd_cross(other, along))
                (self.u, self.v) = (u, simd_cross(along, u))
            }
        }

        /// A point a hair off the plane, put on it.
        func onto(_ point: SIMD3<Float>) -> SIMD3<Float> {
            guard let axis else { return point - normal * (simd_dot(point, normal) - offset) }
            var point = point
            point[axis] = offset / normal[axis]
            return point
        }

        /// A point of the plane in its own two coordinates.
        func flat(_ point: SIMD3<Float>) -> SIMD2<Double> {
            guard axis == nil else {
                let point = SIMD3<Double>(point)
                return SIMD2(simd_dot(point, u), simd_dot(point, v))
            }
            let along = SIMD3<Double>(point) - origin
            return SIMD2(simd_dot(along, u), simd_dot(along, v))
        }

        /// The point of the plane at those two coordinates.
        func placed(_ point: SIMD2<Double>) -> SIMD3<Float> {
            guard let axis else { return SIMD3<Float>(origin + u * point.x + v * point.y) }
            var placed = SIMD3<Float>.zero
            placed[axis] = offset / normal[axis]
            placed[(axis + 1) % 3] = Float(point.x)
            placed[(axis + 2) % 3] = Float(point.y)
            return placed
        }
    }

    /// The area an outline encloses, as quadrilaterals.
    ///
    /// The outline comes as loose pieces in no order, and may be several
    /// loops, some of them holes. Rather than join the pieces up and work
    /// out which loop is inside which, this sweeps across them: between one
    /// corner's height and the next no piece starts or ends, so the pieces
    /// that span the strip, taken left to right, are alternately where
    /// material begins and where it stops, and each such pair bounds a
    /// trapezoid. A gap in the outline costs a strip, not the whole face.
    static func fill(_ outline: [(SIMD2<Double>, SIMD2<Double>)]) -> [[SIMD2<Double>]] {
        // Each piece from its lower end to its upper; level ones bound nothing.
        var pieces = outline.map { $0.y <= $1.y ? (low: $0, high: $1) : (low: $1, high: $0) }
        pieces.removeAll { $0.high.y - $0.low.y <= 0 }
        pieces.sort { $0.low.y < $1.low.y }
        let heights = Set(pieces.flatMap { [$0.low.y, $0.high.y] }).sorted()
        guard let lowest = heights.first, let highest = heights.last, highest > lowest else { return [] }
        let sliver = (highest - lowest) * 1e-9

        var quads = [[SIMD2<Double>]]()
        var active = [(low: SIMD2<Double>, high: SIMD2<Double>)]()
        var next = 0
        for (bottom, top) in zip(heights, heights.dropFirst()) {
            active.removeAll { $0.high.y <= bottom }
            while next < pieces.count, pieces[next].low.y <= bottom {
                active.append(pieces[next])
                next += 1
            }
            guard top - bottom > sliver else { continue }
            func across(_ piece: (low: SIMD2<Double>, high: SIMD2<Double>), at height: Double) -> Double {
                let t = (height - piece.low.y) / (piece.high.y - piece.low.y)
                return piece.low.x + (piece.high.x - piece.low.x) * t
            }
            let middle = (bottom + top) / 2
            let spans = active.filter { $0.high.y > bottom }
                .map { (at: across($0, at: middle), bottom: across($0, at: bottom), top: across($0, at: top)) }
                .sorted { $0.at < $1.at }
            for pair in stride(from: 0, to: spans.count - 1, by: 2) {
                let left = spans[pair], right = spans[pair + 1]
                guard right.at - left.at > 0 else { continue }
                quads.append([
                    SIMD2(left.bottom, bottom), SIMD2(right.bottom, bottom),
                    SIMD2(right.top, top), SIMD2(left.top, top),
                ])
            }
        }
        return quads
    }
}

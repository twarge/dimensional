// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// The outline of a solid's curved faces as seen from somewhere: the lines
// where a face turns from facing the eye to facing away, which are not edges
// of the solid and move as the view does. A cylinder's two sides are such
// lines; without them a wireframe draws its two end circles and nothing
// between.
//
// Found on the tessellation, as the drawing's are (see `HiddenLine`): at each
// vertex the surface's own normal says how squarely it faces the eye, and
// across a triangle where that passes through zero runs a piece of the
// outline. Only triangles whose corners' normals differ can have one, so a
// solid of flat faces costs nothing, and those triangles are found once.

/// Where a view is seen from.
public struct Sight: Equatable, Sendable {
    /// The eye.
    public var position: SIMD3<Float>
    /// From the model towards the eye: the one direction everything is seen
    /// along when the view is parallel.
    public var toward: SIMD3<Float>
    public var isParallel: Bool

    public init(position: SIMD3<Float>, toward: SIMD3<Float>, isParallel: Bool) {
        self.position = position
        self.toward = simd_normalize(toward)
        self.isParallel = isParallel
    }
}

public struct MeshOutline: Sendable {
    /// The triangles that can have an outline across them, by their place
    /// among the mesh's.
    public let curved: [Int32]
    /// The vertices of those triangles.
    private let corners: [Int32]

    public var isEmpty: Bool { curved.isEmpty }

    public init(_ mesh: DimensionalMesh) {
        var curved = [Int32]()
        var isCorner = [Bool](repeating: false, count: mesh.vertices.count)
        mesh.vertices.withUnsafeBufferPointer { vertices in
            mesh.indices.withUnsafeBufferPointer { indices in
                for triangle in 0..<indices.count / 3 {
                    let i = Int(indices[triangle * 3]), j = Int(indices[triangle * 3 + 1])
                    let k = Int(indices[triangle * 3 + 2])
                    let a = vertices[i].normal, b = vertices[j].normal, c = vertices[k].normal
                    guard simd_dot(a, b) < 0.999999 || simd_dot(b, c) < 0.999999 || simd_dot(c, a) < 0.999999
                    else { continue }
                    curved.append(Int32(triangle))
                    isCorner[i] = true
                    isCorner[j] = true
                    isCorner[k] = true
                }
            }
        }
        self.curved = curved
        corners = isCorner.indices.filter { isCorner[$0] }.map(Int32.init)
    }

    /// The outline of `mesh`, which must be the one this was made for, as
    /// lines of points that run on from one to the next.
    ///
    /// Each point is on the surface itself, not on the facets: stepped
    /// from the facet's side, along the surface's normal there, which on
    /// the outline lies across the line of sight, by as far as the surface
    /// bulges from that side there. The edges the canvas draws are the
    /// kernel's, on the surface, so the outline meets them where it ends
    /// rather than a little outside or inside them. The facets are inside
    /// a surface that bends away from its normal, as a cylinder's outside
    /// does, so the outline is beside them, not behind the last that faces
    /// the eye; and of one that bends towards it, as a bore's wall does, the
    /// step is the other way, into the solid, which is in front of the
    /// outline there all along, as the end of the solid round a bore's
    /// mouth is: stepped into the hole, a stretch of the outline below the
    /// rim showed through it.
    public func lines(of mesh: DimensionalMesh, from sight: Sight) -> [[SIMD3<Float>]] {
        facedLines(of: mesh, from: sight).map(\.points)
    }

    /// A line of the outline, and the face it is the outline of.
    public struct Line: Sendable {
        /// The face's number, as its vertices have it; zero for none.
        public var face: UInt32
        public var points: [SIMD3<Float>]
        /// The surface's normal at each point, a unit long: across the
        /// line of sight there, and towards the side of the line on which
        /// nothing of the surface is in front of it. Away from a cylinder,
        /// and into a bore, whose far wall is all that is seen that side.
        public var normals: [SIMD3<Float>]
    }

    /// The same lines, each with the face it is on: a line runs from facet
    /// to facet by the corners they share, and a corner is one face's, so
    /// no line goes from one face on to the next. What lights a face's
    /// outline with the face goes by it.
    public func facedLines(of mesh: DimensionalMesh, from sight: Sight) -> [Line] {
        guard !curved.isEmpty else { return [] }
        var facing = [Float](repeating: 0, count: mesh.vertices.count)
        struct Piece {
            var from: UInt64
            var to: UInt64
        }
        var pieces = [Piece]()
        var points = [UInt64: SIMD3<Float>]()
        var normals = [UInt64: SIMD3<Float>]()
        mesh.vertices.withUnsafeBufferPointer { vertices in
            for corner in corners {
                let vertex = vertices[Int(corner)]
                let toward = sight.isParallel ? sight.toward : simd_normalize(sight.position - vertex.position)
                // Zero itself counts as facing away, as in a drawing: a
                // flat stretch seen edge on has no outline.
                facing[Int(corner)] = simd_dot(vertex.normal, toward) - 1e-6
            }
            mesh.indices.withUnsafeBufferPointer { indices in
                for triangle in curved {
                    let around = (
                        Int(indices[Int(triangle) * 3]), Int(indices[Int(triangle) * 3 + 1]),
                        Int(indices[Int(triangle) * 3 + 2])
                    )
                    let up = (facing[around.0] > 0, facing[around.1] > 0, facing[around.2] > 0)
                    guard up.0 != up.1 || up.1 != up.2 else { continue }
                    var ends = [UInt64]()
                    for (a, b) in [(around.0, around.1), (around.1, around.2), (around.2, around.0)]
                    where (facing[a] > 0) != (facing[b] > 0) {
                        // The same point whichever triangle comes to this
                        // side, and from whichever end.
                        let (low, high) = a < b ? (a, b) : (b, a)
                        let key = UInt64(low) << 32 | UInt64(high)
                        if points[key] == nil {
                            let t = facing[low] / (facing[low] - facing[high])
                            let normal = simd_mix(vertices[low].normal, vertices[high].normal, SIMD3(repeating: t))
                            var point = simd_mix(vertices[low].position, vertices[high].position, SIMD3(repeating: t))
                            // The surface's radius of curvature across
                            // this side: as far as the side runs across
                            // the bend, over the bend. Not its whole
                            // length: the long side of a facet of a
                            // cylinder runs mostly along it. Under zero
                            // where the surface bends towards its normal.
                            let turn = vertices[high].normal - vertices[low].normal
                            let bent = simd_length_squared(turn)
                            let across = simd_length(normal)
                            if bent > 1e-12, across > 0 {
                                let radius = simd_dot(vertices[high].position - vertices[low].position, turn) / bent
                                // A side of a circle of that radius is in
                                // from it, at `t`, by the radius times how
                                // much shorter than a unit the mixed normal
                                // is: on a circle, exactly.
                                point += normal / across * (radius * (1 - across))
                            }
                            points[key] = point
                            normals[key] = across > 0 ? normal / across : normal
                        }
                        ends.append(key)
                    }
                    if ends.count == 2 { pieces.append(Piece(from: ends[0], to: ends[1])) }
                }
            }
        }

        // End to end, so that dashes can be measured out along a line and
        // not a facet at a time.
        var meeting = [UInt64: [Int32]]()
        for (index, piece) in pieces.enumerated() {
            meeting[piece.from, default: []].append(Int32(index))
            meeting[piece.to, default: []].append(Int32(index))
        }
        var used = [Bool](repeating: false, count: pieces.count)
        var lines = [Line]()
        func follow(from start: UInt64, into line: inout Line) {
            var end = start
            while let next = meeting[end], next.count == 2, let index = next.first(where: { !used[Int($0)] }) {
                used[Int(index)] = true
                end = pieces[Int(index)].from == end ? pieces[Int(index)].to : pieces[Int(index)].from
                if let point = points[end] {
                    line.points.append(point)
                    line.normals.append(normals[end] ?? .zero)
                }
            }
        }
        // Open lines from their ends first; what is left is closed rings.
        for pass in 0..<2 {
            for (index, piece) in pieces.enumerated() where !used[index] {
                let startsHere = meeting[piece.from]?.count != 2
                let endsHere = meeting[piece.to]?.count != 2
                if pass == 0, !startsHere, !endsHere { continue }
                used[index] = true
                let (first, second) = startsHere || pass == 1 ? (piece.from, piece.to) : (piece.to, piece.from)
                guard let a = points[first], let b = points[second] else { continue }
                // The low half of a point's key is a corner of its facet.
                var line = Line(
                    face: mesh.vertices[Int(first >> 32)].faceID, points: [a, b],
                    normals: [normals[first] ?? .zero, normals[second] ?? .zero]
                )
                follow(from: second, into: &line)
                lines.append(line)
            }
        }
        return lines
    }
}

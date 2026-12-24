// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A cheaper mesh of a shape, to draw while the view is turning: a model of
// millions of triangles turns at half the frame rate, and nobody can see
// the triangles go by. It is never what is picked, measured, cut or saved,
// and it is not a stand-in in the sense an import has them (a stored shape
// standing for a feature that could not be built again): it is the same
// solid, drawn more roughly for a moment. See docs/design/canvas.md.

extension DimensionalMesh {
    /// The mesh with fewer triangles, at most about `target`, by gathering
    /// the vertices that fall in one cell of a grid into one: or nil when
    /// it has no more than that already, or gathering would not make it
    /// fewer.
    ///
    /// Each face keeps its own vertices, with their own normal, so that a
    /// sharp edge stays sharp and a picked face is still lit; but a vertex
    /// takes the place all the faces' vertices in its cell share, so that
    /// faces still meet and no crack opens between them. The edges are
    /// gathered the same way, and keep the edge each traces.
    public func coarsened(toward target: Int) -> DimensionalMesh? {
        guard triangleCount > target, target > 0, !vertices.isEmpty else { return nil }
        let bounds = DimensionalBounds(of: self)
        let diagonal = simd_length(bounds.extents)
        guard diagonal > 0, diagonal.isFinite else { return nil }
        // About two triangles a cell on a surface that crosses the grid:
        // cells enough along the diagonal for the target, and fewer each
        // time that still makes too many.
        var resolution = Float(max(4, Double(target).squareRoot() * 1.2))
        var made = clustered(cell: diagonal / resolution, origin: bounds.min)
        var tries = 0
        while made.triangleCount > target, resolution > 4, tries < 8 {
            resolution *= 0.75
            made = clustered(cell: diagonal / resolution, origin: bounds.min)
            tries += 1
        }
        return made.triangleCount < triangleCount ? made : nil
    }

    /// The mesh with the vertices in each cell of a grid `cell` wide, from
    /// `origin`, gathered into one for each face they are on.
    func clustered(cell: Float, origin: SIMD3<Float>) -> DimensionalMesh {
        struct Cell: Hashable {
            var x: Int32, y: Int32, z: Int32
        }
        struct Slot: Hashable {
            var cell: Cell
            var face: UInt32
        }
        func cellOf(_ position: SIMD3<Float>) -> Cell {
            let at = (position - origin) / cell
            return Cell(x: Int32(at.x.rounded(.down)), y: Int32(at.y.rounded(.down)), z: Int32(at.z.rounded(.down)))
        }
        // Where each cell's vertices are, between them.
        var places = [Cell: (sum: SIMD3<Float>, count: Float)]()
        places.reserveCapacity(vertices.count / 4)
        var cells = [Cell]()
        cells.reserveCapacity(vertices.count)
        for vertex in vertices {
            let at = cellOf(vertex.position)
            cells.append(at)
            places[at, default: (.zero, 0)].sum += vertex.position
            places[at, default: (.zero, 0)].count += 1
        }
        // One vertex for each face in each cell.
        var slots = [Slot: UInt32]()
        slots.reserveCapacity(vertices.count / 4)
        var normals = [SIMD3<Float>]()
        var made = [DimensionalVertex]()
        var remap = [UInt32](repeating: 0, count: vertices.count)
        for (index, vertex) in vertices.enumerated() {
            let slot = Slot(cell: cells[index], face: vertex.faceID)
            if let number = slots[slot] {
                remap[index] = number
                normals[Int(number)] += vertex.normal
            } else {
                let number = UInt32(made.count)
                slots[slot] = number
                remap[index] = number
                let place = places[slot.cell].map { $0.sum / $0.count } ?? vertex.position
                made.append(DimensionalVertex(
                    position: place, normal: vertex.normal, color: vertex.color, faceID: vertex.faceID
                ))
                normals.append(vertex.normal)
            }
        }
        for index in made.indices {
            let length = simd_length(normals[index])
            if length > 1e-12 { made[index].normal = normals[index] / length }
        }
        // The triangles whose corners are still three, each once.
        var triangles = [UInt32]()
        triangles.reserveCapacity(indices.count / 4)
        var seen = Set<SIMD3<UInt32>>()
        var corner = 0
        while corner + 2 < indices.count {
            let a = remap[Int(indices[corner])], b = remap[Int(indices[corner + 1])], c = remap[Int(indices[corner + 2])]
            corner += 3
            guard a != b, b != c, a != c else { continue }
            // Known by its corners from the least, turning the same way,
            // so that one met twice is drawn once and its back is not lost.
            let key: SIMD3<UInt32> = a < b && a < c ? SIMD3(a, b, c) : b < c ? SIMD3(b, c, a) : SIMD3(c, a, b)
            guard seen.insert(key).inserted else { continue }
            triangles += [a, b, c]
        }
        // The edges likewise, each segment once.
        var edges = [UInt32]()
        var edgeNumbers = [UInt32]()
        var seenSegments = Set<SIMD2<UInt32>>()
        var end = 0
        while end + 1 < edgeIndices.count {
            let a = remap[Int(edgeIndices[end])], b = remap[Int(edgeIndices[end + 1])]
            let segment = end / 2
            end += 2
            // Two vertices of one cell on different faces are one place.
            guard a != b, made[Int(a)].position != made[Int(b)].position else { continue }
            guard seenSegments.insert(SIMD2(min(a, b), max(a, b))).inserted else { continue }
            edges += [a, b]
            if let number = edgeID(ofSegment: segment) { edgeNumbers.append(number) }
        }
        return DimensionalMesh(
            vertices: made, indices: triangles, edgeIndices: edges,
            edgeIDs: edgeNumbers.count == edges.count / 2 ? edgeNumbers : []
        )
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// A shape a FreeCAD document keeps, as an OpenCascade BREP made from the
/// tessellation the canvas draws: what is written for a solid the kernel
/// cannot write as the surfaces it has. The document itself, its bodies,
/// sketches and features, is `FCStdExport.featured` (FCStdFeatures.swift):
/// a shape is what FreeCAD shows until it has worked the features out for
/// itself, and what stands for a feature it has no like of.
///
/// A shape is the solid's own surfaces and curves wherever OpenCascade has
/// a form for each of them (`Kernel.brep`), which is nearly always. Where
/// it has not, the shape is faceted here: each flat face of the model is
/// one flat face, bounded by the polygon its edges come to, and each
/// curved face is its triangles. That is a solid FreeCAD measures and
/// draws as it would any other, a little small where it was round.
///
/// Every face is a plane, and an edge on a plane needs no curve in its
/// parameters for OpenCascade to know where it is: they are written all the
/// same, for what does not work them out.
public enum FCStdExport {
    public struct Solid: Sendable {
        /// What FreeCAD calls the object, made fit to be a name there.
        public var name: String
        public var label: String
        /// The tessellation, as the canvas draws it: corners and triangles.
        public var positions: [SIMD3<Double>]
        public var triangles: [UInt32]
        /// The face of the model each triangle is part of, by triangle.
        public var faces: [UInt32]

        public init(name: String, label: String, positions: [SIMD3<Double>], triangles: [UInt32], faces: [UInt32]) {
            self.name = name
            self.label = label
            self.positions = positions
            self.triangles = triangles
            self.faces = faces
        }
    }

    /// A name FreeCAD takes for an object: letters, digits and `_`, not
    /// starting with a digit.
    static func objectName(_ name: String) -> String {
        var made = String(name.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" })
        if made.isEmpty { made = "Solid" }
        if made.first!.isNumber { made = "_" + made }
        return made
    }

    // MARK: The shape

    /// A face of the shape: a plane, and the loops of corners that bound
    /// it, the first going round its normal and any others, its holes,
    /// the other way.
    struct Face {
        var normal: SIMD3<Double>
        var loops: [[Int]]
    }

    /// Faces to bound a solid with: the triangles, with those that lie
    /// flat on one face of the model together as one.
    static func faces(_ solid: Solid) -> (points: [SIMD3<Double>], faces: [Face], closed: Bool) {
        // Corners in one place are one corner: the tessellation repeats
        // those along an edge for each face beside it.
        var points = [SIMD3<Double>]()
        var welded = [SIMD3<Double>: Int]()
        let corner = solid.positions.map { p -> Int in
            if let found = welded[p] { return found }
            welded[p] = points.count
            points.append(p)
            return points.count - 1
        }
        var triangles = [(a: Int, b: Int, c: Int, face: UInt32, normal: SIMD3<Double>)]()
        for t in 0..<solid.triangles.count / 3 {
            let a = corner[Int(solid.triangles[t * 3])]
            let b = corner[Int(solid.triangles[t * 3 + 1])]
            let c = corner[Int(solid.triangles[t * 3 + 2])]
            guard a != b, b != c, a != c else { continue }
            let cross = simd_cross(points[b] - points[a], points[c] - points[a])
            let length = simd_length(cross)
            guard length > 1e-12 else { continue }
            triangles.append((a, b, c, t < solid.faces.count ? solid.faces[t] : 0, cross / length))
        }
        // Closed when every edge has a triangle on each side.
        var uses = [SIMD2<Int>: Int]()
        for t in triangles {
            for (p, q) in [(t.a, t.b), (t.b, t.c), (t.c, t.a)] { uses[SIMD2(p, q), default: 0] += 1 }
        }
        let closed = uses.allSatisfy { uses[SIMD2($0.key.y, $0.key.x)] == $0.value }

        var faces = [Face]()
        var groups = [UInt32: [Int]]()
        var order = [UInt32]()
        for (index, t) in triangles.enumerated() {
            if groups[t.face] == nil { order.append(t.face) }
            groups[t.face, default: []].append(index)
        }
        for id in order {
            let members = groups[id]!.map { triangles[$0] }
            let normal = members[0].normal
            let origin = points[members[0].a]
            let flat = id != 0 && members.allSatisfy { t in
                simd_dot(t.normal, normal) > 1 - 1e-9
                    && [t.a, t.b, t.c].allSatisfy { abs(simd_dot(points[$0] - origin, normal)) < 1e-6 }
            }
            if flat, members.count > 1, let loops = boundary(members.map { ($0.a, $0.b, $0.c) }, points: points, normal: normal) {
                faces.append(Face(normal: normal, loops: loops))
            } else {
                for t in members { faces.append(Face(normal: t.normal, loops: [[t.a, t.b, t.c]])) }
            }
        }
        return (points, faces, closed)
    }

    /// The loops round triangles that lie flat together, the outer one
    /// first; nil where they are not one piece with holes in it, or meet
    /// themselves at a corner, and are to be left as triangles.
    static func boundary(_ triangles: [(Int, Int, Int)], points: [SIMD3<Double>], normal: SIMD3<Double>) -> [[Int]]? {
        var inside = [SIMD2<Int>: Int]()
        for (a, b, c) in triangles {
            for (p, q) in [(a, b), (b, c), (c, a)] { inside[SIMD2(p, q), default: 0] += 1 }
        }
        var next = [Int: Int]()
        for (edge, count) in inside {
            let back = inside[SIMD2(edge.y, edge.x)] ?? 0
            guard count > back else { continue }
            guard count - back == 1, next[edge.x] == nil else { return nil }
            next[edge.x] = edge.y
        }
        var loops = [[Int]]()
        var left = next
        while let start = left.keys.min() {
            var loop = [start]
            var at = left.removeValue(forKey: start)!
            while at != start {
                loop.append(at)
                guard let after = left.removeValue(forKey: at) else { return nil }
                at = after
            }
            guard loop.count >= 3 else { return nil }
            loops.append(loop)
        }
        // The area each loop goes round, signed by which way about the normal.
        func area(_ loop: [Int]) -> Double {
            var sum = SIMD3<Double>()
            for i in loop.indices {
                sum += simd_cross(points[loop[i]], points[loop[(i + 1) % loop.count]])
            }
            return simd_dot(sum, normal) / 2
        }
        let outer = loops.filter { area($0) > 0 }
        guard outer.count == 1 else { return nil }
        return outer + loops.filter { area($0) <= 0 }
    }

    /// OpenCascade's BREP text, version 1, of a solid made of `faces`,
    /// placed by `location`: the shape is as `solid` gives it, and stands
    /// where that puts it.
    public static func brep(_ solid: Solid, at location: Placement = .identity) -> String {
        let (points, faces, _) = faces(solid)
        let tolerance = "1e-05"
        func n(_ x: Double) -> String { String(format: "%.17g", x == 0 ? 0 : x) }
        func v(_ p: SIMD3<Double>) -> String { "\(n(p.x)) \(n(p.y)) \(n(p.z))" }
        func uv(_ p: SIMD2<Double>) -> String { "\(n(p.x)) \(n(p.y))" }

        // Each edge once, from its lower corner to its higher, with the
        // faces it bounds.
        var edges = [SIMD2<Int>]()
        var edgeIndex = [SIMD2<Int>: Int]()
        var edgeFaces = [[Int]]()
        for (f, face) in faces.enumerated() {
            for loop in face.loops {
                for i in loop.indices {
                    let p = loop[i], q = loop[(i + 1) % loop.count]
                    let key = SIMD2(min(p, q), max(p, q))
                    if let found = edgeIndex[key] {
                        if !edgeFaces[found].contains(f) { edgeFaces[found].append(f) }
                    } else {
                        edgeIndex[key] = edges.count
                        edges.append(key)
                        edgeFaces.append([f])
                    }
                }
            }
        }
        // Each face's plane: through its first corner, X along its first edge.
        let frames = faces.map { face -> (origin: SIMD3<Double>, x: SIMD3<Double>, y: SIMD3<Double>) in
            let loop = face.loops[0]
            let origin = points[loop[0]]
            var x = points[loop[1]] - origin
            x -= face.normal * simd_dot(x, face.normal)
            x = simd_normalize(x)
            return (origin, x, simd_cross(face.normal, x))
        }

        var curves2d = [String]()
        var edgeLines = [String]()
        var curves3d = [String]()
        for (e, edge) in edges.enumerated() {
            let p = points[edge.x], q = points[edge.y]
            let length = simd_length(q - p)
            let direction = (q - p) / length
            curves3d.append("1 \(v(p)) \(v(direction))")
            var record = "Ed\n \(tolerance) 1 1 0\n1  \(e + 1) 0 0 \(n(length))\n"
            for f in edgeFaces[e] {
                let frame = frames[f]
                let start = SIMD2(simd_dot(p - frame.origin, frame.x), simd_dot(p - frame.origin, frame.y))
                let along = SIMD2(simd_dot(direction, frame.x), simd_dot(direction, frame.y))
                let unit = simd_length(along) > 0 ? simd_normalize(along) : SIMD2(1, 0)
                curves2d.append("1 \(uv(start)) \(uv(unit))")
                record += "2  \(curves2d.count) \(f + 1) 0 0 \(n(length))\n"
            }
            edgeLines.append(record)
        }

        // The pieces the faces make, joined at their edges: a shell each,
        // and a solid each that is closed. A tessellation may come in more
        // than one piece, and one shell of two is no shell OpenCascade takes.
        var root = Array(faces.indices)
        func find(_ f: Int) -> Int {
            var f = f
            while root[f] != f { root[f] = root[root[f]]; f = root[f] }
            return f
        }
        for shared in edgeFaces where shared.count > 1 {
            for f in shared.dropFirst() { root[find(f)] = find(shared[0]) }
        }
        var pieces = [[Int]]()
        var pieceOf = [Int: Int]()
        for f in faces.indices {
            let r = find(f)
            if let p = pieceOf[r] { pieces[p].append(f) } else { pieceOf[r] = pieces.count; pieces.append([f]) }
        }
        // Closed when each of its edges bounds two of its faces.
        let closedPieces = pieces.map { piece -> Bool in
            let members = Set(piece)
            return edgeFaces.allSatisfy { shared in
                !members.contains(shared[0]) || shared.count == 2
            }
        }

        // Shapes are listed from the corners up and referred to by how far
        // from the end of the list they stand.
        let wireCount = faces.reduce(0) { $0 + $1.loops.count }
        let total = points.count + edges.count + wireCount + faces.count + pieces.count
            + closedPieces.filter { $0 }.count + (pieces.count > 1 ? 1 : 0)
        func ref(_ position: Int) -> Int { total - position + 1 }
        let vertexAt = { (i: Int) in i + 1 }
        let edgeAt = { (i: Int) in points.count + i + 1 }

        var out = "CASCADE Topology V1, (c) Matra-Datavision\n"
        if location.isIdentity {
            out += "Locations 0\n"
        } else {
            // One location: the rows of its rotation, each with its shift.
            let turn = simd_double3x3(simd_normalize(location.rotation))
            out += "Locations 1\n1\n"
            for row in 0..<3 {
                out += (0..<3).map { n(turn[$0][row]) + " " }.joined() + n(location.position[row]) + " \n"
            }
        }
        out += "Curve2ds \(curves2d.count)\n" + curves2d.map { $0 + "\n" }.joined()
        out += "Curves \(curves3d.count)\n" + curves3d.map { $0 + "\n" }.joined()
        out += "Polygon3D 0\nPolygonOnTriangulations 0\n"
        out += "Surfaces \(faces.count)\n"
        for (face, frame) in zip(faces, frames) {
            out += "1 \(v(frame.origin)) \(v(face.normal)) \(v(frame.x)) \(v(frame.y))\n"
        }
        out += "Triangulations 0\n\nTShapes \(total)\n"
        for p in points {
            out += "Ve\n\(tolerance)\n\(v(p))\n0 0\n\n0101101\n*\n"
        }
        for (e, edge) in edges.enumerated() {
            out += edgeLines[e] + "0\n\n0101000\n+\(ref(vertexAt(edge.x))) 0 -\(ref(vertexAt(edge.y))) 0 *\n"
        }
        var position = points.count + edges.count
        var wiresOfFace = [[Int]]()
        for face in faces {
            var wires = [Int]()
            for loop in face.loops {
                out += "Wi\n\n0101100\n"
                for i in loop.indices {
                    let p = loop[i], q = loop[(i + 1) % loop.count]
                    let e = edgeIndex[SIMD2(min(p, q), max(p, q))]!
                    out += "\(p < q ? "+" : "-")\(ref(edgeAt(e))) 0 "
                }
                out += "*\n"
                position += 1
                wires.append(position)
            }
            wiresOfFace.append(wires)
        }
        var facePositions = [Int]()
        for (f, wires) in wiresOfFace.enumerated() {
            out += "Fa\n0  \(tolerance) \(f + 1) 0\n\n0111000\n"
            out += wires.map { "+\(ref($0)) 0 " }.joined() + "*\n"
            position += 1
            facePositions.append(position)
        }
        var tops = [Int]()
        for (piece, closed) in zip(pieces, closedPieces) {
            out += "Sh\n\n\(closed ? "0101100" : "0101000")\n" + piece.map { "+\(ref(facePositions[$0])) 0 " }.joined() + "*\n"
            position += 1
            if closed {
                out += "So\n\n1100000\n+\(ref(position)) 0 *\n"
                position += 1
            }
            tops.append(position)
        }
        if tops.count > 1 {
            out += "Co\n\n1100000\n" + tops.map { "+\(ref($0)) 0 " }.joined() + "*\n"
            position += 1
            tops = [position]
        }
        out += "\n+\(ref(tops[0])) \(location.isIdentity ? 0 : 1)\n"
        return out
    }
}

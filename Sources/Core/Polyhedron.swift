// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// The regular solids a box is not. Of the five Platonic solids the cube is a
// box with its three sizes alike; the other four are here, each by the
// length of its edge and about its placement as every primitive is. FreeCAD
// has none of them.
//
// The kernel is given the corners and the corners round each face
// (`polyhedron` in Kernel/src/polyhedron.rs); which they are is worked out
// here, so that the faces are named the same for as long as the solid is
// the same one.

extension Feature {
    /// A tetrahedron, an octahedron, a dodecahedron or an icosahedron with
    /// every edge `edge` long, its middle at its placement.
    ///
    /// A tetrahedron stands on a face square to the placement's Z, a corner
    /// of that face towards X and its fourth corner up. The others have
    /// their corners where they are usually written, which puts an axis
    /// they turn half round about along each of the placement's X, Y and Z:
    /// an octahedron's corners are on the axes, and a dodecahedron and an
    /// icosahedron have an edge across the top, so that each is the same
    /// either side of all three of the placement's planes.
    public struct Polyhedron: Codable, Hashable, Sendable {
        public enum Shape: String, Codable, CaseIterable, Hashable, Sendable {
            case tetrahedron, octahedron, dodecahedron, icosahedron

            public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

            /// How many faces it has, which is what it is named for.
            public var faceCount: Int {
                switch self {
                case .tetrahedron: 4
                case .octahedron: 8
                case .dodecahedron: 12
                case .icosahedron: 20
                }
            }
        }

        public var placement = Placement.identity
        public var shape: Shape
        public var edge = 10.0

        public init(_ shape: Shape) { self.shape = shape }

        /// Its corners about its middle, in the placement's coordinates.
        public var corners: [SIMD3<Double>] {
            let golden = (1 + 5.0.squareRoot()) / 2
            /// (0, ±a, ±b) and the same with the axes moved round twice.
            func rectangles(_ a: Double, _ b: Double) -> [SIMD3<Double>] {
                var found = [SIMD3<Double>]()
                for turn in 0..<3 {
                    for (y, z) in [(a, b), (a, -b), (-a, b), (-a, -b)] {
                        var corner = SIMD3<Double>.zero
                        corner[(turn + 1) % 3] = y
                        corner[(turn + 2) % 3] = z
                        found.append(corner)
                    }
                }
                return found
            }
            switch shape {
            case .tetrahedron:
                // Its base an edge over √3 from its middle to each corner,
                // its height √(2/3) of an edge, a quarter of it under the
                // middle of the solid.
                let round = edge / 3.0.squareRoot(), height = edge * (2.0 / 3).squareRoot()
                let base = (0..<3).map { corner -> SIMD3<Double> in
                    let angle = Double(corner) * 2 * .pi / 3
                    return SIMD3(round * cos(angle), round * sin(angle), -height / 4)
                }
                return base + [SIMD3(0, 0, height * 3 / 4)]
            case .octahedron:
                let reach = edge / 2.0.squareRoot()
                return [
                    SIMD3(reach, 0, 0), SIMD3(-reach, 0, 0), SIMD3(0, reach, 0), SIMD3(0, -reach, 0),
                    SIMD3(0, 0, reach), SIMD3(0, 0, -reach),
                ]
            case .dodecahedron:
                // A cube's corners and a rectangle across each pair of its
                // faces, for an edge of 2/φ.
                let scale = edge * golden / 2
                var found = [SIMD3<Double>]()
                for x in [1.0, -1.0] { for y in [1.0, -1.0] { for z in [1.0, -1.0] { found.append(SIMD3(x, y, z) * scale) } } }
                return found + rectangles(scale / golden, scale * golden)
            case .icosahedron:
                // Three golden rectangles square to one another, for an
                // edge of 2.
                return rectangles(edge / 2, edge * golden / 2)
            }
        }

        /// Its faces, each the corners round it by their place in
        /// `corners`, counterclockwise seen from outside and from its corner
        /// of least number. They are in order from the top down, and round
        /// from the placement's X among those that face as far up: the
        /// kernel names them `f1`, `f2` and so on in this order.
        public var faces: [[Int]] {
            let corners = self.corners
            // Nothing here depends on the size, so the faces are found on
            // the solid with an edge of one and are the same at any.
            let scale = edge > 0 ? 1 / edge : 1
            let points = corners.map { $0 * scale }
            var found = [(normal: SIMD3<Double>, ring: [Int])]()
            var seen = Set<[Int]>()
            for a in points.indices {
                for b in points.indices where b > a {
                    for c in points.indices where c > b {
                        var normal = simd_cross(points[b] - points[a], points[c] - points[a])
                        guard simd_length(normal) > 1e-9 else { continue }
                        normal = simd_normalize(normal)
                        // Its middle is inside it: the plane of a face is
                        // away from there, and no corner is beyond it.
                        var height = simd_dot(normal, points[a])
                        if height < 0 { (normal, height) = (-normal, -height) }
                        guard points.allSatisfy({ simd_dot(normal, $0) < height + 1e-9 }) else { continue }
                        let on = points.indices.filter { abs(simd_dot(normal, points[$0]) - height) < 1e-9 }
                        guard seen.insert(on).inserted else { continue }
                        // Round its middle, counterclockwise from outside.
                        let middle = on.reduce(SIMD3<Double>.zero) { $0 + points[$1] } / Double(on.count)
                        let across = simd_normalize(points[on[0]] - middle), up = simd_cross(normal, across)
                        var ring = on.sorted { first, second in
                            func angle(_ corner: Int) -> Double {
                                let from = points[corner] - middle
                                let turned = atan2(simd_dot(from, up), simd_dot(from, across))
                                return turned < -1e-9 ? turned + 2 * .pi : turned
                            }
                            return angle(first) < angle(second)
                        }
                        let least = ring.firstIndex(of: on[0]) ?? 0
                        ring = Array(ring[least...] + ring[..<least])
                        found.append((normal, ring))
                    }
                }
            }
            /// A number to the nearest millionth, so that two that should
            /// be the same are.
            func rounded(_ value: Double) -> Double { (value * 1e6).rounded() / 1e6 }
            func bearing(_ normal: SIMD3<Double>) -> Double {
                guard abs(normal.x) > 1e-9 || abs(normal.y) > 1e-9 else { return 0 }
                let turned = atan2(normal.y, normal.x)
                return rounded(turned < -1e-9 ? turned + 2 * .pi : turned)
            }
            return found.sorted { first, second in
                let (high, low) = (rounded(first.normal.z), rounded(second.normal.z))
                return high != low ? high > low : bearing(first.normal) < bearing(second.normal)
            }.map(\.ring)
        }

        /// What it measures: the volume its edge gives it.
        public var volume: Double {
            let cube = edge * edge * edge, root5 = 5.0.squareRoot()
            switch shape {
            case .tetrahedron: return cube / (6 * 2.0.squareRoot())
            case .octahedron: return cube * 2.0.squareRoot() / 3
            case .dodecahedron: return cube * (15 + 7 * root5) / 4
            case .icosahedron: return cube * 5 * (3 + root5) / 12
            }
        }
    }
}

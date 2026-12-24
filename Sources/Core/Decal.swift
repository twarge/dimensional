// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import ImageIO
import simd

// A decal is a picture laid on a face: a logo, a label, a rating plate. It
// is no part of the solid. The kernel never hears of it, the solid's volume,
// faces and edges are what they were, and what is drawn of it is a patch of
// the face's own triangles, cut to the picture's rectangle and lifted a hair
// off the face (see `DecalPatch`).
//
// Where it is on the face is said in the face's own two directions, from
// the middle of the face, so that it stays put when the solid is moved and
// stays in the middle when the face grows. A flat face has its up as near
// to the document's Z as it can be, and Y where the face is level; a
// cylinder's is along its axis, and across is round it, measured along the
// surface, so that a label wraps without stretching.

/// The picture a decal shows: a PNG or a JPEG, as the bytes of its file, so
/// that it is saved as the very file it was read from.
public struct DecalImage: Codable, Hashable, Sendable {
    public let data: Data
    /// In pixels, the way up it is shown.
    public let width: Int
    public let height: Int
    public let isPNG: Bool
    /// The bytes boiled down, to tell one picture from another by without
    /// going through them all.
    let digest: UInt64

    /// Nil for anything that is not a PNG or a JPEG.
    public init?(data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              type == "public.png" || type == "public.jpeg",
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else { return nil }
        // A camera's picture may be stored on its side and say so.
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        self.data = data
        self.width = orientation >= 5 ? height : width
        self.height = orientation >= 5 ? width : height
        isPNG = type == "public.png"
        digest = data.withUnsafeBytes { bytes in
            var digest: UInt64 = 0xcbf2_9ce4_8422_2325 ^ UInt64(bytes.count)
            let words = bytes.count / 8
            for index in 0..<words {
                digest = (digest ^ bytes.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self)) &* 0x100_0000_01b3
            }
            for index in (words * 8)..<bytes.count {
                digest = (digest ^ UInt64(bytes[index])) &* 0x100_0000_01b3
            }
            return digest
        }
    }

    /// Its height over its width, which a decal keeps.
    public var aspect: Double { Double(height) / Double(width) }
    /// What its file is called after the dot.
    public var fileExtension: String { isPNG ? "png" : "jpg" }

    public static func == (a: DecalImage, b: DecalImage) -> Bool {
        a.digest == b.digest && a.data == b.data
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(digest)
    }
}

extension Feature {
    /// A picture on a face of a solid. It makes no solid and changes none.
    public struct Decal: Codable, Hashable, Sendable {
        /// The feature that names the solid: the decal is on whatever that
        /// feature's solid has become by the end of the history.
        public var on: UUID
        /// The face, by its name (`Pad.end`), as a shell names the faces it
        /// opens: it is still that face after an edit upstream.
        public var face: FaceReference
        public var image: DecalImage
        /// Where its middle is from the middle of the face, across and up.
        public var offset = SIMD2<Double>.zero
        /// How wide it is. Its height follows from the picture's shape.
        public var width = 20.0
        /// Degrees, counter-clockwise as the face is looked at.
        public var rotation = 0.0
        /// From 0, not there, to 1, hiding the face under it wherever the
        /// picture itself is not clear.
        public var opacity = 1.0

        public init(on: UUID, face: FaceReference, image: DecalImage) {
            self.on = on
            self.face = face
            self.image = image
        }

        /// On the faces carrying one name.
        public init(on: UUID, face: String, image: DecalImage) {
            self.init(on: on, face: FaceReference(face), image: image)
        }

        public var height: Double { width * image.aspect }
    }

    /// A decal: something to look at on a solid, and no solid.
    public var isDecal: Bool {
        if case .decal = kind { true } else { false }
    }
}

/// A face as a decal sees it: a flat sheet, or one rolled into a cylinder,
/// with a middle, a way across and a way up.
public struct DecalFrame: Equatable, Sendable {
    /// The middle of a flat face; for a cylinder the point of its axis
    /// level with the middle of the face.
    public var origin: SIMD3<Double>
    /// Across, up and out of the face at its middle. For a cylinder up is
    /// along the axis.
    public var x: SIMD3<Double>
    public var y: SIMD3<Double>
    public var normal: SIMD3<Double>
    /// For a cylinder, its radius: negative for the wall of a hole, whose
    /// face looks in at the axis. Nil for a flat face.
    public var radius: Double?

    /// The frame of the faces numbered `faces` in a drawn solid: one face,
    /// or the pieces one has been cut into.
    public init(of mesh: DimensionalMesh, faces: Set<Int>) throws {
        var positions = [SIMD3<Double>]()
        var normals = [SIMD3<Double>]()
        for vertex in mesh.vertices where faces.contains(Int(vertex.faceID)) {
            let length = simd_length(vertex.normal)
            guard length > 1e-6 else { continue }
            positions.append(SIMD3<Double>(vertex.position))
            normals.append(SIMD3<Double>(vertex.normal / length))
        }
        guard let first = normals.first else { throw KernelError("Its face is not drawn.") }

        // The normal furthest from the first says whether the face is flat.
        var across = first
        for normal in normals where abs(simd_dot(normal, first)) < abs(simd_dot(across, first)) { across = normal }
        if simd_dot(across, first) > 0.9999 {
            let normal = simd_normalize(normals.reduce(.zero, +))
            // Up is as near the document's as the face allows.
            let up = abs(normal.z) < 0.999
                ? simd_normalize(SIMD3(0, 0, 1) - normal.z * normal) : SIMD3<Double>(0, 1, 0)
            let x = simd_normalize(simd_cross(up, normal))
            let y = simd_cross(normal, x)
            var low = SIMD2<Double>(repeating: .greatestFiniteMagnitude), high = -low
            for position in positions {
                let place = SIMD2(simd_dot(position - positions[0], x), simd_dot(position - positions[0], y))
                low = simd_min(low, place)
                high = simd_max(high, place)
            }
            let middle = (low + high) / 2
            origin = positions[0] + middle.x * x + middle.y * y
            self.x = x
            self.y = y
            self.normal = normal
            return
        }

        // Not flat: a cylinder's normals are all square to its axis.
        var axis = simd_normalize(simd_cross(first, across))
        guard normals.allSatisfy({ abs(simd_dot($0, axis)) < 2e-3 }) else {
            throw KernelError("Its face is neither flat nor a cylinder.")
        }
        // Up the document's Z where the axis has any of it, then Y, then X.
        for part in [axis.z, axis.y, axis.x] where abs(part) > 1e-6 {
            if part < 0 { axis = -axis }
            break
        }
        // Looking out of the front of an upright cylinder, or the top of
        // one lying down, until the face says where its own middle is.
        var out = abs(axis.z) > 0.999
            ? SIMD3<Double>(0, -1, 0) : simd_normalize(SIMD3(0, 0, 1) - axis.z * axis)
        var side = simd_cross(axis, out)
        // The directions the axis is found in, whichever way `out` ends up.
        let around = (out: out, side: side)

        // Each point is the axis, plus the radius along its normal. The
        // least squares of that, in the plane square to the axis.
        let count = Double(positions.count)
        var sumN = SIMD2<Double>.zero, sumP = SIMD2<Double>.zero, sumNN = 0.0, sumPN = 0.0
        var flat = [(p: SIMD2<Double>, n: SIMD2<Double>)]()
        for (position, normal) in zip(positions, normals) {
            let p = SIMD2(simd_dot(position - positions[0], out), simd_dot(position - positions[0], side))
            let n = SIMD2(simd_dot(normal, out), simd_dot(normal, side))
            flat.append((p, n))
            sumN += n
            sumP += p
            sumNN += simd_dot(n, n)
            sumPN += simd_dot(p, n)
        }
        let spread = sumNN - simd_dot(sumN, sumN) / count
        guard spread > 1e-9 else { throw KernelError("Its face is neither flat nor a cylinder.") }
        let radius = (sumPN - simd_dot(sumP, sumN) / count) / spread
        let center = (sumP - radius * sumN) / count
        let slack = Swift.max(1e-3, abs(radius) * 2e-3)
        guard abs(radius) > 1e-6, flat.allSatisfy({ simd_length($0.p - center - radius * $0.n) < slack }) else {
            throw KernelError("Its face is neither flat nor a cylinder.")
        }

        // The widest stretch of the way round that the face leaves empty.
        // On a whole cylinder it is one step of the tessellation, like all
        // the others; on part of one it is the part that is missing, and
        // the face's middle is opposite the middle of it.
        var angles = flat.map { atan2($0.n.y, $0.n.x) }.sorted()
        angles = angles.enumerated().compactMap { index, angle in
            index > 0 && angle - angles[index - 1] < 1e-6 ? nil : angle
        }
        if angles.count > 1 {
            var gaps = zip(angles, angles.dropFirst()).map { $1 - $0 }
            gaps.append(angles[0] + 2 * .pi - angles[angles.count - 1])
            let widest = gaps.indices.max { gaps[$0] < gaps[$1] } ?? 0
            let usual = gaps.sorted()[gaps.count / 2]
            if gaps.count == 2 || gaps[widest] > Swift.max(2.5 * usual, 1e-3) {
                let from = angles[(widest + 1) % angles.count]
                let to = angles[widest] + (widest + 1 < angles.count ? 2 * .pi : 0)
                let middle = (from + to) / 2
                out = simd_normalize(cos(middle) * out + sin(middle) * side)
                side = simd_cross(axis, out)
            }
        }

        var low = Double.greatestFiniteMagnitude, high = -low
        for position in positions {
            let along = simd_dot(position - positions[0], axis)
            low = Swift.min(low, along)
            high = Swift.max(high, along)
        }
        origin = positions[0] + center.x * around.out + center.y * around.side + (low + high) / 2 * axis
        x = side
        y = axis
        normal = out
        self.radius = radius
    }
}

extension DecalFrame {
    /// How far round a cylinder is, along its surface; nil for a flat face.
    public var circumference: Double? { radius.map { 2 * .pi * abs($0) } }

    /// Where a point of the face is on it, across and up from its middle.
    /// On a cylinder it is found from which way the face looks there, and
    /// across is no more than half-way round either way.
    public func place(of position: SIMD3<Double>, normal: SIMD3<Double>) -> SIMD2<Double> {
        guard let radius else {
            return SIMD2(simd_dot(position - origin, x), simd_dot(position - origin, y))
        }
        let angle = atan2(simd_dot(normal, x), simd_dot(normal, self.normal))
        return SIMD2(radius * angle, simd_dot(position - origin, y))
    }

    /// How far the faces numbered `faces` reach across and up: what a
    /// decal has to fit in.
    public func extent(of mesh: DimensionalMesh, faces: Set<Int>) -> SIMD2<Double> {
        var low = SIMD2<Double>(repeating: .greatestFiniteMagnitude), high = -low
        for vertex in mesh.vertices where faces.contains(Int(vertex.faceID)) {
            let place = place(of: SIMD3<Double>(vertex.position), normal: SIMD3<Double>(vertex.normal))
            low = simd_min(low, place)
            high = simd_max(high, place)
        }
        return low.x > high.x ? .zero : high - low
    }

    /// The point of the face at a place on it, and which way the face looks
    /// there.
    public func point(at place: SIMD2<Double>) -> (position: SIMD3<Double>, normal: SIMD3<Double>) {
        guard let radius else { return (origin + place.x * x + place.y * y, normal) }
        let angle = place.x / radius
        let out = cos(angle) * normal + sin(angle) * x
        return (origin + radius * out + place.y * y, out)
    }
}

/// What is drawn of a decal: the triangles of its face that the picture
/// covers, cut to its rectangle, each corner knowing where in the picture
/// it is.
public struct DecalPatch: Identifiable, Sendable {
    public struct Vertex: Sendable {
        public var position: SIMD3<Float>
        public var normal: SIMD3<Float>
        /// From (0, 0) at the picture's bottom left to (1, 1) at its top
        /// right.
        public var uv: SIMD2<Float>
    }

    /// The decal's feature.
    public var id: UUID
    public var image: DecalImage
    public var opacity: Float
    public var vertices: [Vertex] = []
    public var indices: [UInt32] = []
    /// Changes whenever anything drawn of it does.
    public var revision = 0
    /// Where on its face it is, for taking hold of it on the canvas.
    public var placement: DecalPlacement
    /// The numbers, in its solid as drawn, of the faces it is on: one face,
    /// or the pieces one has been cut into.
    public var faces: Set<Int>
    /// How far off its face it is drawn.
    public var lift: Float

    /// Cuts the patch of `decal` out of the faces numbered `faces` of a
    /// drawn solid. `frame` is where the face's middle is and which way is
    /// up on it: the whole face's, where `mesh` is the solid as a section
    /// plane left it, so that the decal stays where it is as the plane
    /// moves. `lift` is how far off the face it is drawn, so that the two
    /// do not share a depth and flicker through each other.
    public init(
        _ decal: Feature.Decal, id: UUID, frame: DecalFrame, on mesh: DimensionalMesh, faces: Set<Int>, lift: Float
    ) throws {
        self.id = id
        image = decal.image
        opacity = Float(Swift.max(0, Swift.min(1, decal.opacity)))
        placement = DecalPlacement(decal, on: frame)
        self.faces = faces
        self.lift = lift
        let size = SIMD2(decal.width, decal.height)
        guard size.x > 1e-9, size.y > 1e-9 else { throw KernelError("It has no width.") }
        let turn = decal.rotation * .pi / 180
        let across = SIMD2(cos(turn), sin(turn)), up = SIMD2(-sin(turn), cos(turn))
        // Round a cylinder the same triangle comes by again a turn later,
        // and a decal over the line where across starts again needs it.
        let turns: [Double] = frame.circumference.map { [-$0, 0, $0] } ?? [0]

        /// A corner of a triangle, and of what clipping leaves of it.
        struct Corner {
            var position: SIMD3<Float>
            var normal: SIMD3<Float>
            /// Across and up from the decal's own middle, in its own turn.
            var place: SIMD2<Double>
        }
        for triangle in stride(from: 0, to: mesh.indices.count - 2, by: 3) {
            let corners = (0..<3).map { mesh.vertices[Int(mesh.indices[triangle + $0])] }
            guard faces.contains(Int(corners[0].faceID)) else { continue }
            var places = corners.map { frame.place(of: SIMD3<Double>($0.position), normal: SIMD3<Double>($0.normal)) }
            if let round = frame.circumference {
                // A triangle's corners are near each other, not a turn apart.
                for index in 1..<3 {
                    places[index].x -= round * ((places[index].x - places[0].x) / round).rounded()
                }
            }
            for turn in turns {
                var polygon = zip(corners, places).map { corner, place -> Corner in
                    let from = place + SIMD2(turn, 0) - decal.offset
                    return Corner(
                        position: corner.position, normal: corner.normal,
                        place: SIMD2(simd_dot(from, across), simd_dot(from, up))
                    )
                }
                // Against each side of the rectangle in turn.
                for (axis, sign) in [(0, 1.0), (0, -1.0), (1, 1.0), (1, -1.0)] where !polygon.isEmpty {
                    let limit = size[axis] / 2
                    func distance(_ corner: Corner) -> Double { sign * corner.place[axis] - limit }
                    var kept = [Corner]()
                    for (index, corner) in polygon.enumerated() {
                        let next = polygon[(index + 1) % polygon.count]
                        let a = distance(corner), b = distance(next)
                        if a <= 0 { kept.append(corner) }
                        if (a < 0 && b > 0) || (a > 0 && b < 0) {
                            let t = a / (a - b)
                            kept.append(Corner(
                                position: simd_mix(corner.position, next.position, SIMD3(repeating: Float(t))),
                                normal: simd_mix(corner.normal, next.normal, SIMD3(repeating: Float(t))),
                                place: simd_mix(corner.place, next.place, SIMD2(repeating: t))
                            ))
                        }
                    }
                    polygon = kept
                }
                guard polygon.count >= 3 else { continue }
                let first = UInt32(vertices.count)
                for corner in polygon {
                    let length = simd_length(corner.normal)
                    let normal = length > 1e-6 ? corner.normal / length : corner.normal
                    vertices.append(Vertex(
                        position: corner.position + normal * lift, normal: normal,
                        uv: SIMD2(Float(corner.place.x / size.x + 0.5), Float(corner.place.y / size.y + 0.5))
                    ))
                }
                for index in 1..<(polygon.count - 1) {
                    indices += [first, first + UInt32(index), first + UInt32(index + 1)]
                }
            }
        }
    }

    /// How much of the face the patch covers, in the model's units squared.
    public var area: Double {
        var area = 0.0
        for triangle in stride(from: 0, to: indices.count - 2, by: 3) {
            let a = vertices[Int(indices[triangle])].position
            let b = vertices[Int(indices[triangle + 1])].position
            let c = vertices[Int(indices[triangle + 2])].position
            area += Double(simd_length(simd_cross(b - a, c - a))) / 2
        }
        return area
    }
}

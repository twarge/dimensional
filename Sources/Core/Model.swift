// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// One tessellated vertex, laid out for direct upload to the GPU.
public struct DimensionalVertex: Sendable {
    public var position: SIMD3<Float>
    public var normal: SIMD3<Float>
    public var color: SIMD3<Float>
    /// The face this vertex came from. Every vertex of a tessellated face
    /// shares one id, which is what makes face-level selection possible
    /// without re-deriving topology on the GPU side.
    ///
    /// It is FreeCAD's own number for the face — N in "FaceN", see
    /// `DimensionalElement` — from either reader, and zero for a vertex on no
    /// face, such as one sampled along a sketch's curve.
    public var faceID: UInt32

    public init(
        position: SIMD3<Float>,
        normal: SIMD3<Float>,
        color: SIMD3<Float> = SIMD3(repeating: 0.8),
        faceID: UInt32 = 0
    ) {
        self.position = position
        self.normal = normal
        self.color = color
        self.faceID = faceID
    }
}

public struct DimensionalMesh: Sendable {
    public var vertices: [DimensionalVertex] { didSet { reshaped() } }
    public var indices: [UInt32] { didSet { reshaped() } }
    /// Index pairs, one pair per line segment, tracing the shape's real edges —
    /// the boundaries between faces, which is what a drawing shows. Empty when
    /// the source had none to give.
    public var edgeIndices: [UInt32] = [] { didSet { reshaped() } }
    /// What a pick looks through first (`MeshPickIndex`): made the first time
    /// the mesh is picked and shared by every copy of it, so that it is made
    /// once for as long as the mesh is kept, and made again after the mesh's
    /// vertices, triangles or edges are changed.
    var pickIndex = MeshPickIndex()

    /// A copy changed is given an index of its own, unless it has one that is
    /// its own and not yet made, as it has from the first change on: a loop
    /// changing every vertex makes no more than one.
    private mutating func reshaped() {
        if !isKnownUniquelyReferenced(&pickIndex) || pickIndex.isMadeWhileUnshared {
            pickIndex = MeshPickIndex()
        }
    }
    /// One per segment in `edgeIndices`: the edge it traces, as FreeCAD
    /// numbers edges (N in "EdgeN"). Empty when the source does not name its
    /// edges, in which case none can be picked.
    public var edgeIDs: [UInt32] = []

    public var triangleCount: Int { indices.count / 3 }
    public var edgeCount: Int { edgeIndices.count / 2 }

    public init(
        vertices: [DimensionalVertex],
        indices: [UInt32],
        edgeIndices: [UInt32] = [],
        edgeIDs: [UInt32] = []
    ) {
        self.vertices = vertices
        self.indices = indices
        self.edgeIndices = edgeIndices
        self.edgeIDs = edgeIDs
    }

    /// The edge a segment traces, or nil when the mesh does not say.
    public func edgeID(ofSegment segment: Int) -> UInt32? {
        segment < edgeIDs.count ? edgeIDs[segment] : nil
    }
}

extension DimensionalMesh {
    /// The same surface and the same edges in pieces no longer than `edge`:
    /// each triangle side and each edge segment longer than that is halved
    /// until none is, the new vertices lying on the old triangles and
    /// carrying their face. A tessellation made to draw a shape has a flat
    /// face in as few triangles as cover it, which says nothing of what
    /// varies across the face: a study's colors, or how it bends.
    ///
    /// A side is halved or not by its length alone, so the two triangles it
    /// lies between halve it alike and no gap opens. It stops short of
    /// `limit` triangles, with what it has.
    public func refined(toEdge edge: Float, limit: Int = 150_000) -> DimensionalMesh {
        guard edge > 0, indices.count >= 3 else { return self }
        var vertices = self.vertices
        var triangles = indices
        let longest = edge * edge
        for _ in 0..<16 where triangles.count / 3 < limit {
            var middles = [UInt64: UInt32]()
            var next = [UInt32]()
            next.reserveCapacity(triangles.count * 2)
            func middle(_ a: UInt32, _ b: UInt32) -> UInt32? {
                let (p, q) = (vertices[Int(a)], vertices[Int(b)])
                guard simd_distance_squared(p.position, q.position) > longest else { return nil }
                let key = UInt64(Swift.min(a, b)) << 32 | UInt64(Swift.max(a, b))
                if let made = middles[key] { return made }
                let normal = p.normal + q.normal
                vertices.append(DimensionalVertex(
                    position: (p.position + q.position) / 2,
                    normal: simd_length_squared(normal) > 1e-12 ? simd_normalize(normal) : p.normal,
                    color: (p.color + q.color) / 2, faceID: p.faceID
                ))
                let made = UInt32(vertices.count - 1)
                middles[key] = made
                return made
            }
            for start in stride(from: 0, to: triangles.count - 2, by: 3) {
                let (a, b, c) = (triangles[start], triangles[start + 1], triangles[start + 2])
                switch (middle(a, b), middle(b, c), middle(c, a)) {
                case (nil, nil, nil): next += [a, b, c]
                case let (m?, nil, nil): next += [a, m, c, m, b, c]
                case let (nil, m?, nil): next += [a, b, m, a, m, c]
                case let (nil, nil, m?): next += [a, b, m, m, b, c]
                case let (m?, n?, nil): next += [m, b, n, a, m, n, a, n, c]
                case let (nil, n?, o?): next += [o, n, c, a, b, n, a, n, o]
                case let (m?, nil, o?): next += [a, m, o, m, b, c, m, c, o]
                case let (m?, n?, o?): next += [a, m, o, m, b, n, o, n, c, m, n, o]
                }
            }
            triangles = next
            if middles.isEmpty { break }
        }
        // The edges, each segment in as many equal pieces as bring it under.
        var lines = [UInt32](), ids = [UInt32]()
        lines.reserveCapacity(edgeIndices.count)
        for segment in 0..<edgeIndices.count / 2 {
            let (a, b) = (edgeIndices[2 * segment], edgeIndices[2 * segment + 1])
            let (p, q) = (vertices[Int(a)], vertices[Int(b)])
            let pieces = Swift.min(Swift.max(Int((simd_distance(p.position, q.position) / edge).rounded(.up)), 1), 4096)
            var last = a
            for piece in 1..<Swift.max(pieces, 1) {
                let along = Float(piece) / Float(pieces)
                var made = p
                made.position = simd_mix(p.position, q.position, SIMD3(repeating: along))
                vertices.append(made)
                lines += [last, UInt32(vertices.count - 1)]
                last = UInt32(vertices.count - 1)
                if segment < edgeIDs.count { ids.append(edgeIDs[segment]) }
            }
            lines += [last, b]
            if segment < edgeIDs.count { ids.append(edgeIDs[segment]) }
        }
        return DimensionalMesh(vertices: vertices, indices: triangles, edgeIndices: lines, edgeIDs: ids)
    }
}

/// A face or an edge of one object's shape, named the way FreeCAD names it.
///
/// "Face3" and "Edge7" are 1-based positions in `TopExp::MapShapes` order over
/// the object's shape. That is what a PartDesign feature takes as a reference —
/// the faces a pocket starts from, the edges a fillet rounds — so these are
/// exactly the names the core will be handed, not a numbering of Dimensional' own.
public enum DimensionalElement: Hashable, Sendable, CustomStringConvertible {
    case face(Int)
    case edge(Int)

    /// "Face3", "Edge7".
    public var name: String {
        switch self {
        case let .face(index): "Face\(index)"
        case let .edge(index): "Edge\(index)"
        }
    }

    public var description: String { name }
}

extension SolidTopology {
    /// Why no later feature can take a face or an edge picked on the
    /// canvas, or nil when one can.
    ///
    /// A feature refers to a face by a name its history gave it, and to an
    /// edge by the names of the two faces it joins (`edgeReference`). One
    /// with no such name can be picked, and is left out of what is made
    /// from the pick: said here, so that it is not dropped without a word.
    public func unusable(_ element: DimensionalElement) -> String? {
        switch element {
        case let .face(number):
            guard names(ofFace: number).isEmpty else { return nil }
            return "Face \(number) has no name, so a shell, a draft, a finish or a decal cannot take it."
        case let .edge(number):
            guard edgeReference(number) == nil else { return nil }
            let joined = edges.indices.contains(number - 1) ? edges[number - 1].faces : []
            if joined.count == 1 || (joined.count == 2 && joined[0] == joined[1]) {
                return "Edge \(number) is the seam of one face and not where two meet, so a fillet or a chamfer cannot take it."
            }
            return "Edge \(number) is between faces with no names, so a fillet or a chamfer cannot take it."
        }
    }
}

/// A face or edge of a particular object: the pair FreeCAD's selection and a
/// feature's reference both consist of.
public struct DimensionalSubElement: Hashable, Sendable, CustomStringConvertible {
    /// The core object id of the object whose shape it belongs to.
    public var objectID: Int
    public var element: DimensionalElement

    public init(objectID: Int, element: DimensionalElement) {
        self.objectID = objectID
        self.element = element
    }

    public var description: String { "\(objectID).\(element.name)" }
}

public struct DimensionalBounds: Sendable {
    public var min = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
    public var max = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)

    public var isEmpty: Bool { min.x > max.x }
    public var center: SIMD3<Float> { isEmpty ? .zero : (min + max) / 2 }
    public var extents: SIMD3<Float> { isEmpty ? .zero : max - min }
    /// Longest edge of the bounding box — the natural unit for framing a camera.
    public var radius: Float { isEmpty ? 1 : simd_length(extents) / 2 }

    public init() {}

    /// The box that contains every vertex of a mesh — what framing a single part
    /// needs, as Fit Selection does.
    public init(of mesh: DimensionalMesh) {
        for vertex in mesh.vertices {
            expand(to: vertex.position)
        }
    }

    public mutating func expand(to point: SIMD3<Float>) {
        min = simd_min(min, point)
        max = simd_max(max, point)
    }
}

/// One object's geometry, kept separate so the renderer can address objects
/// individually — selection, visibility, and per-feature recompute all need
/// that, and a merged mesh forecloses them.
public struct DimensionalPart: Identifiable, Sendable {
    /// The FreeCAD object id it was drawn from — the same id the outline and
    /// the selection use. The standalone reader, which has no document to take
    /// ids from, numbers its parts from 1 in file order. The canvas gives the
    /// one merged mesh of a model with no parts -1, which neither uses.
    public var id: Int
    public var object: DimensionalObject
    /// The mesh as drawn, in the document's coordinates: `localMesh` where
    /// `placement` puts it, worked out the first time it is asked for and
    /// kept with the part. Set, it is the mesh as it stands, and nothing
    /// places it.
    public var mesh: DimensionalMesh {
        get {
            guard let placement else { return localMesh }
            return placedMesh.mesh(of: localMesh, by: placement)
        }
        set {
            localMesh = newValue
            placement = nil
            placedMesh = PlacedMesh()
        }
    }
    /// The mesh as its solid was built, in its part's own coordinates, and
    /// where the parts it is in put it: nil where that is where it was
    /// built. The canvas draws the one moved by the other and picks in the
    /// part's own coordinates, so a part that moves keeps its mesh, its GPU
    /// buffers and its `revision`, and only its placement changes.
    public private(set) var localMesh: DimensionalMesh
    public private(set) var placement: simd_float4x4?
    private var placedMesh = PlacedMesh()
    /// The revision of the solid it was drawn from, and where that solid
    /// stands, however it is drawn there — by `placement`, or with its mesh
    /// moved, cut or colored: what the part is of, for what is worked out
    /// from the parts and asks whether they have changed since.
    public var solidRevision: UInt64 = 0
    public var standing: simd_float4x4?
    /// Changes exactly when the geometry does, so whatever was built from the
    /// mesh — GPU buffers, say — can be kept until then. The core's shape
    /// revision for a live document; zero from a source that cannot tell, in
    /// which case a part with the same id and revision must be assumed to have
    /// the same geometry only within one model.
    public var revision: UInt64
    /// The face a section plane cut through a solid, drawn hatched rather
    /// than shaded.
    public var isSectionCap = false
    /// A sketch nothing has swept yet: lines, and a tint over what they
    /// close, rather than a lit surface.
    public var isSketch = false
    /// How its faces are finished, by face number, for those that say.
    public var finishes: [Int: SurfaceFinish] = [:]
    /// How warm each vertex is, from 0 for the coolest of a thermal study
    /// to 1 for the warmest, and -1 where the study does not say. Empty for
    /// a part not drawn by its temperature.
    public var warmth: [Float] = []
    /// For a part drawn by a structural study that marks where it yields:
    /// the von Mises stress at each vertex as a part of the yield strength
    /// of what the part is made of, so that more than one is past yield.
    /// Between vertices it runs evenly, which is what puts the edge of what
    /// is marked where the stress crosses the yield and not at the nearest
    /// vertex. Empty where nothing is marked.
    public var yielding: [Float] = []
    /// For a part drawn by a structural study's stress: the stress at each
    /// vertex over where the most stressed tenth of the parts begins, so
    /// that one or more is in it; ringed where it crosses one, and running
    /// evenly between vertices for the ring to fall where the stress does.
    /// Empty where nothing is ringed.
    public var highest: [Float] = []
    /// A sheet through a thermal study's temperatures: something to look
    /// at, and no part of the model.
    public var isThermalSlice = false
    /// A fixture's or a load's mark, or where a study's largest is: drawn
    /// to look at, and no part of the model.
    public var isStudyGlyph = false
    /// Looked at and never picked: the ghost of the parts as they were
    /// before a stress study's loads moved them, and its isosurfaces.
    public var isUnpicked = false
    /// The pictures laid on its faces: drawn over it, and no part of its
    /// mesh, so that its faces and edges are numbered and picked as they
    /// would be without.
    public var decals: [DecalPatch] = []
    /// A box standing in for a solid a first build has not drawn yet: drawn
    /// faintly while the build runs, and no part of any model a build
    /// returns, so never picked, measured or exported.
    public var isPlaceholder = false
    /// For a part drawn by a study of how the parts move, while it plays:
    /// how its mesh moves, over and over (`PartMotion`).
    public var motion: PartMotion?
    /// For a part drawn by a study of how the parts move that is asked not
    /// to play: its mesh is where its motion rests (`PartMotion.rest`), so
    /// that a part that was playing is played on to there, and held.
    public var holdsMotion = false

    public init(id: Int, object: DimensionalObject, mesh: DimensionalMesh, revision: UInt64 = 0) {
        self.id = id
        self.object = object
        self.localMesh = mesh
        self.revision = revision
    }

    /// Stands it where `placement`, a turn and a shift, puts `localMesh`.
    public mutating func place(by placement: simd_float4x4?) {
        self.placement = placement == matrix_identity_float4x4 ? nil : placement
        placedMesh = PlacedMesh()
    }

    /// The box it fills where it stands, found without moving its mesh.
    public var bounds: DimensionalBounds {
        guard let placement else { return DimensionalBounds(of: localMesh) }
        var bounds = DimensionalBounds()
        guard !localMesh.vertices.isEmpty else { return bounds }
        let box = localMesh.box(placedBy: placement)
        bounds.expand(to: box.low)
        bounds.expand(to: box.high)
        return bounds
    }

    /// A ray in the document as it is in the part's own coordinates. The
    /// placement neither stretches nor shears, so distances along it are
    /// the same.
    func local(_ ray: DimensionalRay) -> DimensionalRay {
        guard let placement else { return ray }
        let inverse = placement.inverse
        let origin = inverse * SIMD4(ray.origin, 1), direction = inverse * SIMD4(ray.direction, 0)
        return DimensionalRay(origin: SIMD3(origin.x, origin.y, origin.z), direction: SIMD3(direction.x, direction.y, direction.z))
    }

    /// A point of `localMesh` where the part stands.
    public func placed(_ point: SIMD3<Float>) -> SIMD3<Float> {
        guard let placement else { return point }
        let moved = placement * SIMD4(point, 1)
        return SIMD3(moved.x, moved.y, moved.z)
    }
}

/// A placed part's mesh in the document's coordinates, made when first
/// asked for and shared by the copies of the part, which have the same
/// mesh and placement until one of them is changed.
private final class PlacedMesh: @unchecked Sendable {
    private let lock = NSLock()
    private var made: DimensionalMesh?

    func mesh(of local: DimensionalMesh, by placement: simd_float4x4) -> DimensionalMesh {
        lock.lock()
        defer { lock.unlock() }
        if let made { return made }
        let placed = local.placed(by: placement).mesh
        made = placed
        return placed
    }
}

extension DimensionalMesh {
    /// The mesh where `placement`, a turn and a shift, puts it, and the box
    /// it then fills.
    public func placed(by placement: simd_float4x4) -> (mesh: DimensionalMesh, low: SIMD3<Float>, high: SIMD3<Float>) {
        let turn = simd_float3x3(
            SIMD3(placement.columns.0.x, placement.columns.0.y, placement.columns.0.z),
            SIMD3(placement.columns.1.x, placement.columns.1.y, placement.columns.1.z),
            SIMD3(placement.columns.2.x, placement.columns.2.y, placement.columns.2.z)
        )
        let shift = SIMD3(placement.columns.3.x, placement.columns.3.y, placement.columns.3.z)
        var placed = self
        var low = SIMD3<Float>(repeating: .greatestFiniteMagnitude), high = -low
        placed.vertices.withUnsafeMutableBufferPointer { vertices in
            for index in vertices.indices {
                let position = turn * vertices[index].position + shift
                vertices[index].position = position
                vertices[index].normal = turn * vertices[index].normal
                low = simd_min(low, position)
                high = simd_max(high, position)
            }
        }
        return (placed, low, high)
    }

    /// The box the mesh fills where `placement` puts it, found without
    /// making the mesh placed.
    public func box(placedBy placement: simd_float4x4) -> (low: SIMD3<Float>, high: SIMD3<Float>) {
        var low = SIMD3<Float>(repeating: .greatestFiniteMagnitude), high = -low
        vertices.withUnsafeBufferPointer { vertices in
            for vertex in vertices {
                let moved = placement * SIMD4(vertex.position, 1)
                let position = SIMD3(moved.x, moved.y, moved.z)
                low = simd_min(low, position)
                high = simd_max(high, position)
            }
        }
        return (low, high)
    }
}

extension DimensionalBounds {
    /// The box round this one where `placement` puts it.
    public func placed(by placement: simd_float4x4) -> DimensionalBounds {
        guard !isEmpty else { return self }
        var placed = DimensionalBounds()
        for corner in 0..<8 {
            let point = SIMD3<Float>(corner & 1 == 0 ? min.x : max.x, corner & 2 == 0 ? min.y : max.y, corner & 4 == 0 ? min.z : max.z)
            let moved = placement * SIMD4(point, 1)
            placed.expand(to: SIMD3(moved.x, moved.y, moved.z))
        }
        return placed
    }
}

/// A model loaded from disk, ready to render.
public struct DimensionalModel: Identifiable, Sendable {
    public var id = UUID()
    public var fileName: String
    public var mesh: DimensionalMesh
    public var bounds: DimensionalBounds
    /// Per-object provenance: a document's objects, a STEP file's parts, the
    /// one shape of a BREP file — parallel to `parts`.
    public var objects: [DimensionalObject]
    /// Per-object geometry, when the source could provide it. Empty when the
    /// model arrived as one merged mesh, in which case `mesh` is the whole model.
    public var parts: [DimensionalPart]
    public var warnings: [String]

    public init(
        fileName: String,
        mesh: DimensionalMesh,
        bounds: DimensionalBounds,
        objects: [DimensionalObject] = [],
        parts: [DimensionalPart] = [],
        warnings: [String] = []
    ) {
        self.fileName = fileName
        self.mesh = mesh
        self.bounds = bounds
        self.objects = objects
        self.parts = parts
        self.warnings = warnings
    }
}

extension DimensionalModel {
    /// The model without the parts in `hidden`: what a viewer draws when the
    /// user hides objects it cannot change. The merged mesh and the bounds are
    /// rebuilt from what is left, as the core's own model leaves a hidden
    /// object out of both, and the id is new, which is what tells the canvas
    /// to look at the parts again — those still shown keep their revisions,
    /// so it rewrites none of them.
    public func hiding(_ hidden: Set<Int>) -> DimensionalModel {
        let shown = parts.filter { !hidden.contains($0.id) }
        var merged = DimensionalMesh(vertices: [], indices: [])
        var bounds = DimensionalBounds()
        for part in shown {
            let offset = UInt32(merged.vertices.count)
            merged.vertices.append(contentsOf: part.mesh.vertices)
            merged.indices.append(contentsOf: part.mesh.indices.map { $0 + offset })
            merged.edgeIndices.append(contentsOf: part.mesh.edgeIndices.map { $0 + offset })
            for vertex in part.mesh.vertices { bounds.expand(to: vertex.position) }
        }
        var notes = warnings
        let count = parts.count - shown.count
        if shown.isEmpty, !parts.isEmpty {
            notes.append("Nothing is visible.")
        }
        if count > 0 {
            notes.append("\(count) hidden shape(s) were not drawn.")
        }
        return DimensionalModel(
            fileName: fileName, mesh: merged, bounds: bounds,
            objects: shown.map(\.object), parts: shown, warnings: notes
        )
    }
}

/// A named object from the source document. The read-only precursor to a real
/// document tree — it carries identity and labels but no parametric history.
public struct DimensionalObject: Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var label: String
    /// Display color from the document, when it has one. Nil means "no opinion",
    /// and the renderer picks its default.
    public var color: SIMD3<Float>?
    /// What it is made of, when the document says.
    public var material: PartMaterial?
    /// How much of what is behind it it hides, when the document says (see
    /// `Feature.opacity`); nil for what its material's does.
    public var opacity: Float?

    public init(
        name: String, label: String, color: SIMD3<Float>? = nil, material: PartMaterial? = nil, opacity: Float? = nil
    ) {
        self.name = name
        self.label = label
        self.color = color
        self.material = material
        self.opacity = opacity
    }

    /// How much of what is behind it it is drawn hiding: its own opacity, or
    /// else its material's, from 0 to 1.
    public var shownOpacity: Float { min(max(opacity ?? material?.opacity ?? 1, 0), 1) }

    /// Whether anything behind it shows through.
    public var isSeenThrough: Bool { shownOpacity < 1 }
}

extension DimensionalMesh {
    /// A box from `low` to `high`: its six faces, each a face of its own with
    /// normals square to it, and its twelve edges.
    public static func box(low: SIMD3<Float>, high: SIMD3<Float>, color: SIMD3<Float>) -> DimensionalMesh {
        var vertices = [DimensionalVertex]()
        var indices = [UInt32]()
        func corner(_ index: Int) -> SIMD3<Float> {
            SIMD3(index & 1 == 0 ? low.x : high.x, index & 2 == 0 ? low.y : high.y, index & 4 == 0 ? low.z : high.z)
        }
        // Each face's corners, counter-clockwise seen from outside.
        let faces: [([Int], SIMD3<Float>)] = [
            ([0, 4, 6, 2], [-1, 0, 0]), ([1, 3, 7, 5], [1, 0, 0]),
            ([0, 1, 5, 4], [0, -1, 0]), ([2, 6, 7, 3], [0, 1, 0]),
            ([0, 2, 3, 1], [0, 0, -1]), ([4, 5, 7, 6], [0, 0, 1]),
        ]
        for (number, (corners, normal)) in faces.enumerated() {
            let first = UInt32(vertices.count)
            for index in corners {
                vertices.append(DimensionalVertex(
                    position: corner(index), normal: normal, color: color, faceID: UInt32(number + 1)
                ))
            }
            indices += [first, first + 1, first + 2, first, first + 2, first + 3]
        }
        // The edges join corners that differ in one coordinate, on the
        // vertices of the first face each corner is on.
        let lines = [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)]
        var edges = [UInt32]()
        var ids = [UInt32]()
        for (number, (a, b)) in lines.enumerated() {
            for index in [a, b] {
                let face = faces.firstIndex { $0.0.contains(index) } ?? 0
                edges.append(UInt32(face * 4 + (faces[face].0.firstIndex(of: index) ?? 0)))
            }
            ids.append(UInt32(number + 1))
        }
        var mesh = DimensionalMesh(vertices: vertices, indices: indices)
        mesh.edgeIndices = edges
        mesh.edgeIDs = ids
        return mesh
    }
}

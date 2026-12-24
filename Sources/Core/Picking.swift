// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// A ray through the scene, in the document's own coordinates.
public struct DimensionalRay: Sendable {
    public var origin: SIMD3<Float>
    /// Unit length.
    public var direction: SIMD3<Float>

    public init(origin: SIMD3<Float>, direction: SIMD3<Float>) {
        self.origin = origin
        self.direction = simd_normalize(direction)
    }
}

/// What a pick struck: a part, and the face or edge of it under the pointer.
public struct DimensionalHit: Equatable, Sendable {
    /// The core object id of the part.
    public var partID: Int
    /// The face or edge struck, nil when the mesh does not name its faces or
    /// edges.
    public var element: DimensionalElement?
    /// How far along the ray: to the face struck, or to the point of the edge
    /// nearest the pointer.
    public var distance: Float

    public init(partID: Int, element: DimensionalElement?, distance: Float) {
        self.partID = partID
        self.element = element
        self.distance = distance
    }

    /// The face or edge as a selection names it.
    public var subElement: DimensionalSubElement? {
        element.map { DimensionalSubElement(objectID: partID, element: $0) }
    }
}

extension DimensionalModel {
    /// The nearest part the ray strikes, and how far along it.
    ///
    /// Tested against the triangles themselves rather than a collision proxy.
    /// RealityKit would hit-test a generated convex hull, which is the wrong
    /// shape for the geometry this draws: a bracket picked through its own bolt
    /// hole, or a housing picked where it is open, would both report a hit. At
    /// CAD scale the exact test is cheap enough — a few hundred thousand
    /// triangles is well under a millisecond — and it is the answer, not an
    /// approximation of it.
    public func firstPart(hitBy ray: DimensionalRay) -> (id: Int, distance: Float)? {
        firstFace(hitBy: ray).map { ($0.partID, $0.distance) }
    }

    /// The nearest face the ray strikes: the part, the face's FreeCAD number
    /// and the distance. The face is nil for a mesh whose vertices name no
    /// face.
    public func firstFace(hitBy ray: DimensionalRay) -> DimensionalHit? {
        firstFace(hitBy: ray, ignoring: [])
    }

    /// The same, looking through the parts `ignoring` names: what is under
    /// the pointer behind a thing it holds.
    public func firstFace(hitBy ray: DimensionalRay, ignoring: Set<Int>) -> DimensionalHit? {
        var best: DimensionalHit?
        for part in parts where !part.isUnpicked && (ignoring.isEmpty || !ignoring.contains(part.id)) {
            // A part all of which is further than what is struck already is
            // not looked through: the box around it tells, and the boxes
            // inside it which of its triangles to try.
            let mesh = part.localMesh
            guard let hit = mesh.firstTriangle(along: part.local(ray), before: best?.distance) else { continue }
            if best == nil || hit.distance < best!.distance {
                let face = mesh.vertices[Int(mesh.indices[hit.triangle * 3])].faceID
                best = DimensionalHit(
                    partID: part.id, element: face > 0 ? .face(Int(face)) : nil,
                    distance: hit.distance
                )
            }
        }
        return best
    }

    /// The face or edge under the pointer.
    ///
    /// An edge wins over the face behind it when the pointer is within
    /// `edgeTolerance` of it on screen — an edge is a line a person aims at,
    /// a pixel wide, and expecting them to land on it exactly would make edges
    /// all but unpickable. The test is in screen space for that reason, which
    /// is why it needs `project`, the camera's own model-to-screen mapping.
    ///
    /// An edge hidden behind a face is not offered, unless `hiddenEdges` says
    /// that those are drawn to be picked. Whether it is hidden is
    /// asked at the edge itself — a ray from the camera to the point of the
    /// edge nearest the pointer, `rayToward`, must reach it before striking
    /// anything, give or take `depthSlack` — and not by comparing it with the
    /// face under the pointer: an edge a few points to the side of the pointer
    /// lies on a different line of sight, and on a face seen at a slant its
    /// depth differs from the face's under the pointer by far more than any
    /// sensible slack. A closed shape's far edges would otherwise be picked
    /// straight through it.
    ///
    /// - Parameters:
    ///   - ray: The ray through the pointer.
    ///   - pointer: The pointer, in the same screen coordinates `project`
    ///     returns.
    ///   - edgeTolerance: How close to an edge on screen counts as on it.
    ///   - depthSlack: Model units an edge may lie behind a surface and still
    ///     count as in front of it — the tessellation's chordal error, where
    ///     a curved face's triangles bulge slightly past its own edge.
    ///   - hiddenEdges: Whether an edge behind a face can be picked as one in
    ///     view can. On in a wireframe that shows them.
    ///   - ignoring: Parts whose faces are looked through: what is in the
    ///     model and not drawn.
    ///   - solidEdges: Whether a solid's edges are drawn, and so can be
    ///     picked. A wire's edges — a sketch's — always are: they are all
    ///     there is of it.
    ///   - project: Where a model point lands on screen; nil for a point the
    ///     camera cannot see, such as one behind it. A camera's projection,
    ///     perspective or parallel, which takes a box in front of it to the
    ///     shape its corners span: edges in a box whose corners land far
    ///     from the pointer are not tried (`MeshPickIndex`).
    ///   - rayToward: The camera's ray through a model point.
    public func pick(
        _ ray: DimensionalRay,
        pointer: SIMD2<Float>,
        edgeTolerance: Float,
        depthSlack: Float,
        hiddenEdges: Bool = false,
        solidEdges: Bool = true,
        ignoring: Set<Int> = [],
        project: (SIMD3<Float>) -> SIMD2<Float>?,
        rayToward: (SIMD3<Float>) -> DimensionalRay,
        accepts: ((DimensionalHit) -> Bool)? = nil
    ) -> DimensionalHit? {
        var candidates = [(part: Int, edge: Int, screen: Float, point: SIMD3<Float>, depth: Float)]()
        for part in parts where !part.localMesh.edgeIDs.isEmpty && !part.isUnpicked {
            guard solidEdges || part.localMesh.indices.isEmpty else { continue }
            for near in part.edgesNear(pointer, within: edgeTolerance, project: project) {
                let depth = simd_dot(near.point - ray.origin, ray.direction)
                candidates.append((part.id, near.edge, near.screen, near.point, depth))
            }
        }
        // Nearest on screen first, and of two at one spot the nearer one.
        candidates.sort { ($0.screen, $0.depth) < ($1.screen, $1.depth) }
        for candidate in candidates {
            if !hiddenEdges {
                let sight = rayToward(candidate.point)
                let reach = simd_dot(candidate.point - sight.origin, sight.direction)
                if let blocker = firstFace(hitBy: sight, ignoring: ignoring), blocker.distance < reach - depthSlack {
                    continue
                }
            }
            let hit = DimensionalHit(partID: candidate.part, element: .edge(candidate.edge), distance: candidate.depth)
            // One not wanted is passed over for the next nearest.
            if let accepts, !accepts(hit) { continue }
            return hit
        }
        // A face not wanted is not seen through: nothing is picked.
        guard let face = firstFace(hitBy: ray, ignoring: ignoring) else { return nil }
        return accepts?(face) == false ? nil : face
    }

    /// Everything under the pointer, all the way through the model and not
    /// only what is in front: every face the ray goes through, and every
    /// edge that comes within `edgeTolerance` of the pointer on screen, in
    /// sight or behind something, nearest first.
    ///
    /// A face is struck once however many of its triangles the ray crosses,
    /// at the nearest of them. A mesh whose triangles name no face — the
    /// tint over what a sketch closes — is struck once as itself, with no
    /// element. `solidEdges` is as `pick` has it: off, only a wire's edges
    /// are offered. Of an edge and a face at one depth the edge comes
    /// first, as `pick` has an edge win over the face it is on.
    public func everything(
        under ray: DimensionalRay,
        pointer: SIMD2<Float>,
        edgeTolerance: Float,
        solidEdges: Bool = true,
        project: (SIMD3<Float>) -> SIMD2<Float>?
    ) -> [DimensionalHit] {
        var hits = [DimensionalHit]()
        for part in parts where !part.isUnpicked {
            for (face, distance) in part.localMesh.facesStruck(along: part.local(ray)) {
                hits.append(DimensionalHit(partID: part.id, element: face > 0 ? .face(Int(face)) : nil, distance: distance))
            }
            guard !part.localMesh.edgeIDs.isEmpty, solidEdges || part.localMesh.indices.isEmpty else { continue }
            for near in part.edgesNear(pointer, within: edgeTolerance, project: project) {
                let depth = simd_dot(near.point - ray.origin, ray.direction)
                hits.append(DimensionalHit(partID: part.id, element: .edge(near.edge), distance: depth))
            }
        }
        func rank(_ hit: DimensionalHit) -> Int {
            if case .edge = hit.element { 0 } else { 1 }
        }
        return hits.sorted {
            ($0.distance, rank($0), $0.partID, $0.element?.name ?? "") < ($1.distance, rank($1), $1.partID, $1.element?.name ?? "")
        }
    }
}

extension DimensionalPart {
    /// `DimensionalMesh.edgesNear` of the mesh where the part stands, found
    /// in its own coordinates.
    func edgesNear(
        _ pointer: SIMD2<Float>, within tolerance: Float, project: (SIMD3<Float>) -> SIMD2<Float>?
    ) -> [(edge: Int, screen: Float, point: SIMD3<Float>)] {
        guard placement != nil else { return localMesh.edgesNear(pointer, within: tolerance, project: project) }
        return localMesh.edgesNear(pointer, within: tolerance) { project(placed($0)) }
            .map { ($0.edge, $0.screen, placed($0.point)) }
    }
}

extension DimensionalMesh {
    /// Every face the ray goes through, by its number, and how far along
    /// the ray the nearest of its triangles is struck; under zero, the
    /// triangles that name no face.
    func facesStruck(along ray: DimensionalRay) -> [UInt32: Float] {
        var struck = [UInt32: Float]()
        forEachTriangle(near: ray, within: .greatestFiniteMagnitude) { triangle in
            let index = triangle * 3
            let first = vertices[Int(indices[index])]
            if let t = intersect(ray, first.position, vertices[Int(indices[index + 1])].position,
                                 vertices[Int(indices[index + 2])].position),
               struck[first.faceID].map({ $0 > t }) ?? true {
                struck[first.faceID] = t
            }
            return .greatestFiniteMagnitude
        }
        return struck
    }

    /// Distance along the ray to the nearest triangle it strikes, and which
    /// triangle that is — the triangle is what names the face.
    ///
    /// The triangles are tried by the boxes of `MeshPickIndex`, nearest box
    /// first, and a box further along the ray than a triangle struck already
    /// is passed over; of two struck at one distance it is the one first in
    /// `indices`, as trying every triangle in turn would have it. Given
    /// `before`, a box further than that is passed over too, and what is
    /// struck is the nearest triangle when that is nearer than `before` and
    /// otherwise any or none.
    func firstTriangle(along ray: DimensionalRay, before: Float? = nil) -> (distance: Float, triangle: Int)? {
        var nearest = Float.greatestFiniteMagnitude
        var found: Int?
        vertices.withUnsafeBufferPointer { vertices in
            indices.withUnsafeBufferPointer { indices in
                let limit = before ?? .greatestFiniteMagnitude
                forEachTriangle(near: ray, within: limit) { triangle in
                    let index = triangle * 3
                    let a = vertices[Int(indices[index])].position
                    let b = vertices[Int(indices[index + 1])].position
                    let c = vertices[Int(indices[index + 2])].position
                    guard let t = intersect(ray, a, b, c) else { return Swift.min(nearest, limit) }
                    let nearer = if let known = found { t < nearest || (t == nearest && triangle < known) } else { t < nearest }
                    if nearer {
                        nearest = t
                        found = triangle
                    }
                    return Swift.min(nearest, limit)
                }
            }
        }
        return found.map { (nearest, $0) }
    }

    /// Each named edge some drawn segment of which passes within `tolerance`
    /// of the pointer on screen: how near it comes, and the point of the edge
    /// where it does.
    ///
    /// The point is interpolated on screen, which perspective bends slightly;
    /// at a few pixels' reach that is far inside any slack it is judged with.
    func edgesNear(
        _ pointer: SIMD2<Float>,
        within tolerance: Float,
        project: (SIMD3<Float>) -> SIMD2<Float>?
    ) -> [(edge: Int, screen: Float, point: SIMD3<Float>)] {
        var nearest = [Int: (screen: Float, point: SIMD3<Float>)]()
        // The segments in runs, in order, a run passed over when the box
        // around it lands on screen further than `tolerance` from the
        // pointer — and every one of them first, when the box around all of
        // them does. What is left is tried as before and in the same order,
        // so that of two segments of an edge as near as each other it is
        // still the first that says where the edge is nearest.
        let segments = edgeIndices.count / 2
        for start in edgeRuns(near: pointer, within: tolerance, project: project) {
            for segment in start..<Swift.min(start + MeshPickIndex.edgeRun, segments) {
                guard let edge = edgeID(ofSegment: segment), edge > 0 else { continue }
                let a = vertices[Int(edgeIndices[segment * 2])].position
                let b = vertices[Int(edgeIndices[segment * 2 + 1])].position
                guard let screenA = project(a), let screenB = project(b) else { continue }

                let (distance, along) = screenDistance(from: pointer, toSegment: screenA, screenB)
                guard distance <= tolerance else { continue }
                if let known = nearest[Int(edge)], known.screen <= distance { continue }
                nearest[Int(edge)] = (distance, a + (b - a) * along)
            }
        }
        return nearest.map { ($0.key, $0.value.screen, $0.value.point) }
    }
}

/// Boxes around a mesh's triangles and edges, which a pick looks at before
/// the triangles and edges themselves: on a model of hundreds of parts most
/// of them, and most of the rest of a part, are nowhere near the pointer.
///
/// There is a box around all the triangles and one around all the edges;
/// the triangles in a tree of boxes, each holding the two boxes under it and
/// the last a few triangles; and the edges' segments in runs of `edgeRun`,
/// in order, each with its box. Each is made the first time a pick needs it
/// (`DimensionalMesh.pickIndex`) — the tree and the runs only once a ray
/// goes through the box around them, or it lands near the pointer — and
/// kept by every copy of the mesh.
///
/// A box is only ever a reason to pass triangles over, never to take one:
/// what is struck is worked out from the triangles themselves exactly as
/// before, so that a pick is what trying every one would make it. A box is
/// looked at a little larger than it is, by far more than the rounding of
/// the tests, so that rounding never passes over a triangle the test of it
/// would have struck.
final class MeshPickIndex: @unchecked Sendable {
    /// Every triangle and every edge tried in turn, no box looked at: what
    /// the boxes must agree with, and what they are timed against.
    @TaskLocal static var triesEvery = false

    /// The segments of an edge run.
    static let edgeRun = 32

    private let lock = NSLock()
    private var bounds: Bounds?
    private var tree: Tree?
    private var runs: [Box]?

    /// Whether anything of it has been made, asked only by a mesh holding
    /// the one reference to it, which nothing else can be making it for.
    var isMadeWhileUnshared: Bool { bounds != nil || tree != nil || runs != nil }

    func bounds(of mesh: DimensionalMesh) -> Bounds {
        lock.lock()
        defer { lock.unlock() }
        if let bounds { return bounds }
        let made = Bounds(mesh)
        bounds = made
        return made
    }

    func tree(of mesh: DimensionalMesh) -> Tree {
        lock.lock()
        defer { lock.unlock() }
        if let tree { return tree }
        let made = Tree(mesh)
        tree = made
        return made
    }

    func runs(of mesh: DimensionalMesh) -> [Box] {
        lock.lock()
        defer { lock.unlock() }
        if let runs { return runs }
        let segments = mesh.edgeIndices.count / 2
        var made = [Box]()
        made.reserveCapacity((segments + Self.edgeRun - 1) / Self.edgeRun)
        mesh.vertices.withUnsafeBufferPointer { vertices in
            mesh.edgeIndices.withUnsafeBufferPointer { ends in
                for start in stride(from: 0, to: segments, by: Self.edgeRun) {
                    var box = Box()
                    for end in start * 2..<Swift.min(start + Self.edgeRun, segments) * 2 {
                        box.expand(to: vertices[Int(ends[end])].position)
                    }
                    made.append(box)
                }
            }
        }
        runs = made
        return made
    }

    struct Box: Sendable {
        var low = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var high = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)

        var isEmpty: Bool { low.x > high.x }

        mutating func expand(to point: SIMD3<Float>) {
            low = simd_min(low, point)
            high = simd_max(high, point)
        }

        mutating func expand(to box: Box) {
            low = simd_min(low, box.low)
            high = simd_max(high, box.high)
        }
    }

    /// The box around all the triangles and the one around all the edges.
    struct Bounds: Sendable {
        var triangles = Box()
        var edges = Box()
        /// The largest coordinate of the mesh, from which how much larger a
        /// box is looked at follows.
        var scale: Float = 0

        init(_ mesh: DimensionalMesh) {
            mesh.vertices.withUnsafeBufferPointer { vertices in
                mesh.indices.withUnsafeBufferPointer { corners in
                    for corner in 0..<corners.count / 3 * 3 { triangles.expand(to: vertices[Int(corners[corner])].position) }
                }
                mesh.edgeIndices.withUnsafeBufferPointer { ends in
                    for end in 0..<ends.count / 2 * 2 { edges.expand(to: vertices[Int(ends[end])].position) }
                }
            }
            for box in [triangles, edges] where !box.isEmpty {
                scale = Swift.max(scale, simd_reduce_max(simd_max(simd_abs(box.low), simd_abs(box.high))))
            }
        }
    }

    /// The triangles in a tree of boxes.
    struct Tree: Sendable {
        /// The most triangles under a box with none under it.
        static let leafSize = 4

        /// One box of the tree. With `count` above zero it holds the
        /// triangles `order[first..<first + count]`; otherwise the box
        /// straight after it in `nodes` and the one at `first`.
        struct Node: Sendable {
            var box: Box
            var first: Int32
            var count: Int32
        }

        var nodes: [Node] = []
        /// The triangles, by their number in `indices`, in the tree's order.
        var order: [Int32] = []

        init(_ mesh: DimensionalMesh) {
            let triangles = mesh.indices.count / 3
            guard triangles > 0 else { return }
            var boxes = [Box](repeating: Box(), count: triangles)
            var centers = [SIMD3<Float>](repeating: .zero, count: triangles)
            mesh.vertices.withUnsafeBufferPointer { vertices in
                mesh.indices.withUnsafeBufferPointer { corners in
                    boxes.withUnsafeMutableBufferPointer { boxes in
                        centers.withUnsafeMutableBufferPointer { centers in
                            for triangle in 0..<triangles {
                                var box = Box()
                                box.expand(to: vertices[Int(corners[triangle * 3])].position)
                                box.expand(to: vertices[Int(corners[triangle * 3 + 1])].position)
                                box.expand(to: vertices[Int(corners[triangle * 3 + 2])].position)
                                boxes[triangle] = box
                                centers[triangle] = (box.low + box.high) / 2
                            }
                        }
                    }
                }
            }
            var order = (0..<Int32(triangles)).map { $0 }
            var nodes = [Node]()
            nodes.reserveCapacity(2 * triangles / Self.leafSize + 1)
            order.withUnsafeMutableBufferPointer { order in
                boxes.withUnsafeBufferPointer { boxes in
                    centers.withUnsafeBufferPointer { centers in
                        Self.build(&nodes, order, boxes, centers, start: 0, end: triangles, depth: 0)
                    }
                }
            }
            self.nodes = nodes
            self.order = order
        }

        /// Splits the triangles at the middle of their centers' box along its
        /// longest side, or in two halves where that would leave one side
        /// empty or the tree has grown deep.
        private static func build(
            _ nodes: inout [Node],
            _ order: UnsafeMutableBufferPointer<Int32>,
            _ boxes: UnsafeBufferPointer<Box>,
            _ centers: UnsafeBufferPointer<SIMD3<Float>>,
            start: Int, end: Int, depth: Int
        ) {
            var box = Box()
            var middles = Box()
            for slot in start..<end {
                box.expand(to: boxes[Int(order[slot])])
                middles.expand(to: centers[Int(order[slot])])
            }
            let me = nodes.count
            nodes.append(Node(box: box, first: Int32(start), count: Int32(end - start)))
            guard end - start > leafSize else { return }

            var split = (start + end) / 2
            let extent = middles.high - middles.low
            let axis = extent.x >= extent.y && extent.x >= extent.z ? 0 : extent.y >= extent.z ? 1 : 2
            if depth < 48, extent[axis] > 0 {
                let middle = (middles.low[axis] + middles.high[axis]) / 2
                var low = start, high = end - 1
                while low <= high {
                    if centers[Int(order[low])][axis] < middle {
                        low += 1
                    } else {
                        order.swapAt(low, high)
                        high -= 1
                    }
                }
                if low > start, low < end { split = low }
            }
            nodes[me].count = 0
            build(&nodes, order, boxes, centers, start: start, end: split, depth: depth + 1)
            nodes[me].first = Int32(nodes.count)
            build(&nodes, order, boxes, centers, start: split, end: end, depth: depth + 1)
        }

        /// Hands `body` every triangle in a box the ray goes through, nearer
        /// boxes first, passing over a box that begins further along the ray
        /// than the distance `body` last gave back, `within` at first.
        func forEachTriangle(_ slab: Slab, within: Float, _ body: (Int) -> Float) {
            guard !nodes.isEmpty else { return }
            var limit = within
            var stack = [(node: Int, entry: Float)]()
            stack.reserveCapacity(64)
            nodes.withUnsafeBufferPointer { nodes in
                order.withUnsafeBufferPointer { order in
                    guard let rootEntry = slab.entry(nodes[0].box) else { return }
                    stack.append((0, rootEntry))
                    while let top = stack.popLast() {
                        let (index, entry) = top
                        if entry > limit + slab.pad { continue }
                        let node = nodes[index]
                        if node.count > 0 {
                            for slot in Int(node.first)..<Int(node.first + node.count) {
                                limit = body(Int(order[slot]))
                            }
                            continue
                        }
                        let near = index + 1, far = Int(node.first)
                        let nearEntry = slab.entry(nodes[near].box), farEntry = slab.entry(nodes[far].box)
                        switch (nearEntry, farEntry) {
                        case let (a?, b?):
                            if a <= b {
                                stack.append((far, b))
                                stack.append((near, a))
                            } else {
                                stack.append((near, a))
                                stack.append((far, b))
                            }
                        case let (a?, nil): stack.append((near, a))
                        case let (nil, b?): stack.append((far, b))
                        case (nil, nil): break
                        }
                    }
                }
            }
        }
    }

    /// Whether all of a box lands on screen further than `tolerance` from
    /// the pointer, which needs it all in front of the camera: then whatever
    /// is in it lands inside the rectangle around its corners, as a camera's
    /// projection takes the box to the shape its corners span.
    static func lands(
        _ box: Box,
        beyond tolerance: Float,
        of pointer: SIMD2<Float>,
        project: (SIMD3<Float>) -> SIMD2<Float>?
    ) -> Bool {
        guard !box.isEmpty else { return true }
        var low = SIMD2<Float>(repeating: .greatestFiniteMagnitude)
        var high = SIMD2<Float>(repeating: -.greatestFiniteMagnitude)
        for corner in 0..<8 {
            let point = SIMD3(
                corner & 1 == 0 ? box.low.x : box.high.x,
                corner & 2 == 0 ? box.low.y : box.high.y,
                corner & 4 == 0 ? box.low.z : box.high.z
            )
            guard let screen = project(point), screen.x.isFinite, screen.y.isFinite else { return false }
            low = simd_min(low, screen)
            high = simd_max(high, screen)
        }
        let outside = simd_max(simd_max(low - pointer, pointer - high), .zero)
        let slack = 1e-3 * (1 + Swift.max(simd_reduce_max(simd_abs(low)), simd_reduce_max(simd_abs(high))))
        return simd_length(outside) > tolerance + slack
    }

    /// A ray made ready to be tried against boxes, each looked at larger by
    /// `pad` on every side.
    struct Slab {
        var origin: SIMD3<Float>
        var inverse: SIMD3<Float>
        var pad: Float

        init(_ ray: DimensionalRay, scale: Float) {
            origin = ray.origin
            inverse = 1 / ray.direction
            pad = 1e-5 * (scale + simd_reduce_max(simd_abs(ray.origin)))
        }

        /// How far along the ray it enters the box, zero where it begins in
        /// it, or nil where it misses it or the box is behind it.
        func entry(_ box: Box) -> Float? {
            let low = box.low - pad, high = box.high + pad
            var near: Float = 0, far = Float.greatestFiniteMagnitude
            for axis in 0..<3 {
                let inverse = self.inverse[axis]
                guard inverse.isFinite else {
                    // Square to the axis: in the slab or never.
                    if origin[axis] < low[axis] || origin[axis] > high[axis] { return nil }
                    continue
                }
                var a = (low[axis] - origin[axis]) * inverse
                var b = (high[axis] - origin[axis]) * inverse
                if a > b { swap(&a, &b) }
                near = Swift.max(near, a)
                far = Swift.min(far, b)
                if near > far { return nil }
            }
            return near
        }
    }
}

extension DimensionalMesh {
    /// Hands `body` every triangle in a box of `MeshPickIndex` the ray goes
    /// through, nearer boxes first, passing over a box that begins further
    /// along the ray than the distance `body` last gave back, `within` at
    /// first; every triangle in turn under `MeshPickIndex.triesEvery`.
    func forEachTriangle(near ray: DimensionalRay, within: Float, _ body: (Int) -> Float) {
        if MeshPickIndex.triesEvery {
            for triangle in 0..<indices.count / 3 { _ = body(triangle) }
            return
        }
        let bounds = pickIndex.bounds(of: self)
        guard !bounds.triangles.isEmpty else { return }
        let slab = MeshPickIndex.Slab(ray, scale: bounds.scale)
        guard let entry = slab.entry(bounds.triangles), entry <= within + slab.pad else { return }
        pickIndex.tree(of: self).forEachTriangle(slab, within: within, body)
    }

    /// The runs of segments, by their first, that may come within
    /// `tolerance` of the pointer on screen: every run under
    /// `MeshPickIndex.triesEvery`.
    func edgeRuns(near pointer: SIMD2<Float>, within tolerance: Float, project: (SIMD3<Float>) -> SIMD2<Float>?) -> [Int] {
        let segments = edgeIndices.count / 2
        let starts = stride(from: 0, to: segments, by: MeshPickIndex.edgeRun)
        if MeshPickIndex.triesEvery { return Array(starts) }
        guard segments > 0,
              !MeshPickIndex.lands(pickIndex.bounds(of: self).edges, beyond: tolerance, of: pointer, project: project)
        else { return [] }
        return zip(starts, pickIndex.runs(of: self)).compactMap { start, box in
            MeshPickIndex.lands(box, beyond: tolerance, of: pointer, project: project) ? nil : start
        }
    }
}

/// How far a point is from a segment, and where along the segment — from 0 at
/// `a` to 1 at `b` — the nearest point lies.
func screenDistance(
    from point: SIMD2<Float>,
    toSegment a: SIMD2<Float>,
    _ b: SIMD2<Float>
) -> (distance: Float, along: Float) {
    let span = b - a
    let lengthSquared = simd_length_squared(span)
    // A segment seen end-on collapses to a point, and is measured as one.
    guard lengthSquared > 1e-12 else { return (simd_distance(point, a), 0) }
    let along = max(0, min(1, simd_dot(point - a, span) / lengthSquared))
    return (simd_distance(point, a + span * along), along)
}

/// Möller–Trumbore, without the back-face cull.
///
/// CAD tessellation is single-sided per face and the renderer already draws
/// both sides, so culling here would make a part unpickable from the inside —
/// exactly where someone looking into a pocket is clicking.
private func intersect(
    _ ray: DimensionalRay,
    _ a: SIMD3<Float>,
    _ b: SIMD3<Float>,
    _ c: SIMD3<Float>
) -> Float? {
    let edge1 = b - a
    let edge2 = c - a
    let pvec = simd_cross(ray.direction, edge2)
    let determinant = simd_dot(edge1, pvec)

    // Parallel to the triangle's plane.
    guard abs(determinant) > 1e-9 else { return nil }

    let inverse = 1 / determinant
    let tvec = ray.origin - a
    let u = simd_dot(tvec, pvec) * inverse
    guard u >= 0, u <= 1 else { return nil }

    let qvec = simd_cross(tvec, edge1)
    let v = simd_dot(ray.direction, qvec) * inverse
    guard v >= 0, u + v <= 1 else { return nil }

    let t = simd_dot(edge2, qvec) * inverse
    return t > 1e-6 ? t : nil
}

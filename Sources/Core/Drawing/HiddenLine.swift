// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A view of some solids as a drawing shows them: their edges and the
// outlines of their curved faces, flat on the sheet, each cut into the
// stretches that are seen and the stretches something is in front of.
//
// This works on the tessellation the canvas already draws, not on the
// solids. The kernel has a hidden-line drawing of its own (springrep's
// `draw::hidden_lines`), which is exact, but it draws one solid at a time,
// so that nothing hides anything but itself; it finds the outline of a
// cylinder, a cone, a sphere and a torus and of no other curved face; and it
// compares every curve with every other. A drawing is of several bodies
// that hide one another, of imports whose faces are splines, and of
// sections, which the application cuts from the tessellation as well. From
// the tessellation all of that is one method: the lines are as true as the
// facets, which are finer than a printed line is wide.
//
// The method is the classical one. What can be drawn is every edge where
// the surface turns a corner, and every place where a curved face turns
// from facing the viewer to facing away. Whether a line is seen changes only
// where, on the sheet, it crosses another such line, so each is cut at
// every crossing, and each piece is then seen or hidden throughout: its
// middle is looked at, and it is hidden if any triangle lies over that
// point and nearer the viewer.

/// One solid to draw, as the evaluator last built it.
public struct DrawingSource: Sendable {
    public var feature: UUID
    /// Every feature of the body it is, `feature` the last of them: what a
    /// drawing may know the body by, the feature it ends with having
    /// changed since.
    public var members: Set<UUID> = []
    public var label: String
    public var mesh: DimensionalMesh
    public var topology: SolidTopology
    /// Where its part puts it, when that is not where it was built: the
    /// mesh is there already, and the topology's places are not.
    public var placement: Placement?
    /// Where its origin is in the model: the point the sketch it starts
    /// from calls ORIGIN, on that sketch's plane, where it starts from
    /// one (`DocumentContents.drawnOrigin`). Nil for where its part puts it.
    public var origin: SIMD3<Double>?
    /// Changes exactly when the solid does.
    public var revision: UInt64
    /// The decals on it, each a patch of its faces (see `DrawingDecals`).
    public var decals: [DecalPatch] = []
    /// The numbers its history drives it by, where it has a history: what
    /// a drawing that dimensions itself gives first (see `DrawingDriver`).
    /// Its sketches' reference dimensions are among them, marked as that;
    /// and where it has no history but boxes, cylinders and balls, their
    /// sizes are all there is, marked as ones no dimension is made from.
    public var drivers: [DrawingDriver] = []
    /// Its holes, where it is drawn: what a drawing calls out (see
    /// `HoleSpec`).
    public var holes: [HoleSpec] = []
    /// The holes its circular patterns set round a center, where it is
    /// drawn: what a drawing says as bolt circles (see `BoltCircle`).
    public var boltCircles: [BoltCircle] = []
    /// The threads on its outside, where it is drawn: what a drawing
    /// calls out on a shaft (see `ShaftThread`).
    public var threads: [ShaftThread] = []
    /// What it is made of, where the document says: what a drawing's
    /// title block gives as the material.
    public var material: PartMaterial?
    /// How much of it there is, in mm³, as the kernel measured it: with
    /// its material, what it weighs, which orders the materials a title
    /// block names.
    public var volume = 0.0
    /// What lays it flat, where it is sheet metal: what a flat view of it
    /// is drawn from (see DrawingFlat.swift).
    public var sheetMetal: SheetMetalStock?

    public init(feature: UUID, label: String, mesh: DimensionalMesh, topology: SolidTopology = SolidTopology(), revision: UInt64 = 0) {
        self.feature = feature
        self.label = label
        self.mesh = mesh
        self.topology = topology
        self.revision = revision
    }
}

extension DrawingSource {
    /// The solid turned about the model's origin: its shape as it is, set
    /// another way round. Its decals are left behind.
    func turned(by turn: simd_quatd) -> DrawingSource {
        let turn = simd_quatf(vector: SIMD4<Float>(turn.vector))
        var out = self
        out.decals = []
        out.mesh.vertices = mesh.vertices.map { vertex in
            var vertex = vertex
            vertex.position = turn.act(vertex.position)
            vertex.normal = turn.act(vertex.normal)
            return vertex
        }
        return out
    }
}

/// A line of a view, in the view's own plane: millimeters of the model,
/// across and up from the point all the views of a drawing share.
public struct ProjectedLine: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// Where two faces meet at an angle.
        case edge
        /// Where a curved face turns away from the viewer.
        case outline
        /// Where a section's plane went through the solid.
        case cut
        /// One side of the gap a break leaves: not of the model, but drawn
        /// with its lines where a view is cut out of a broken one.
        case breakLine
        /// Where a flat pattern is bent: not of the solid laid flat,
        /// which has no edge there, but of the bend it lays flat.
        case bend
        /// Where such a bend leaves the flat, and where it meets the next.
        case bendTangent
    }

    public var points: [SIMD2<Double>]
    public var kind: Kind
    public var isHidden: Bool
    /// Which of the view's solids it is on, by its place among them.
    public var source: Int
    /// The edge it is, as the solid numbers its edges from 1; 0 for none.
    public var edge: Int

    public var length: Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) }
    }
}

public struct ProjectedView: Sendable {
    public var lines: [ProjectedLine] = []
    /// For a section, the outline of what the plane cut of each solid, as
    /// loose pieces: what is hatched.
    public var cuts: [[ProjectedSegment]] = []
    /// The decals the view shows, each as a picture and where it goes.
    public var decals: [ProjectedDecal] = []
    /// The part behind the lines, lit, where the view is shaded or a
    /// detail of it is: a picture and where it goes (`DrawingShading`),
    /// in pieces where a break has cut through it.
    public var shading: [ProjectedDecal] = []
    public var low = SIMD2<Double>(repeating: .greatestFiniteMagnitude)
    public var high = SIMD2<Double>(repeating: -.greatestFiniteMagnitude)

    public var isEmpty: Bool { low.x > high.x }
    public var visible: [ProjectedLine] { lines.filter { !$0.isHidden } }
    public var hidden: [ProjectedLine] { lines.filter(\.isHidden) }
}

public struct ProjectedSegment: Hashable, Sendable {
    public var from: SIMD2<Double>
    public var to: SIMD2<Double>
}

/// Whoever is waiting for a drawing's views: told how far along they are,
/// and able to call them off. A big assembly takes minutes, which is too
/// long to wait out with nothing to look at, or to wait out at all for
/// views that are no longer wanted.
public final class DrawingWatch: @unchecked Sendable {
    private struct Entry {
        var id: UUID
        var key: String
        var done = 0.0
        var isCalledOff = false
    }

    private let lock = NSLock()
    private var entries = [Entry]()
    private var allOff = false
    private var told = -1.0
    private let report: (@Sendable (Double) -> Void)?

    /// `report` is told how far along the views are between them, from
    /// zero to one, from whichever thread got them there.
    public init(report: (@Sendable (Double) -> Void)? = nil) {
        self.report = report
    }

    /// Calls off every view, those not yet begun as well.
    public func cancel() {
        lock.withLock {
            allOff = true
            for index in entries.indices { entries[index].isCalledOff = true }
        }
    }

    /// Calls off the views being worked out that are not among `keys`,
    /// which are views and what each depends on, as `DrawingGeometry.keys`
    /// has them: the ones that would come out the same are left to finish.
    public func cancel(unless keys: [UUID: String]) {
        lock.withLock {
            for index in entries.indices where keys[entries[index].id] != entries[index].key {
                entries[index].isCalledOff = true
            }
        }
    }

    /// Whether anything was called off.
    public var isCancelled: Bool {
        lock.withLock { allOff || entries.contains(where: \.isCalledOff) }
    }

    func begin(_ views: [(id: UUID, key: String)]) {
        lock.withLock { entries = views.map { Entry(id: $0.id, key: $0.key, isCalledOff: allOff) } }
    }

    func isCancelled(_ view: Int) -> Bool {
        lock.withLock { entries.indices.contains(view) ? entries[view].isCalledOff : allOff }
    }

    func set(_ view: Int, done: Double) {
        let tell: Double? = lock.withLock {
            guard entries.indices.contains(view) else { return nil }
            entries[view].done = done
            let all = entries.reduce(0) { $0 + $1.done } / Double(entries.count)
            // Not for every step: a hundredth at a time is as fine as a bar shows.
            guard all - told >= 0.01 || all >= 1 else { return nil }
            told = all
            return all
        }
        if let tell { report?(tell) }
    }

    /// One view's place with the watch.
    struct View {
        var watch: DrawingWatch
        var index: Int

        var isCancelled: Bool { watch.isCancelled(index) }
        func set(_ done: Double) { watch.set(index, done: done) }
    }

    func view(_ index: Int) -> View { View(watch: self, index: index) }
}

public enum HiddenLine {
    /// A solid's tessellation, and for a section the face the plane cut.
    struct Body {
        var mesh: DimensionalMesh
        var topology: SolidTopology
        var cap: DimensionalMesh?
        /// The plane it was cut at, when it was: the way it faces, and how
        /// far along that it is.
        var opening: (normal: SIMD3<Double>, offset: Double)?
    }

    /// The drawing of `sources` seen through `frame`. `origin` is the point
    /// of the model that lands on the view's own origin.
    public static func project(
        _ sources: [DrawingSource], frame: DrawingFrame, origin: SIMD3<Double>, section: SectionPlane? = nil
    ) -> ProjectedView {
        project(sources, frame: frame, origin: origin, section: section, watch: nil)
    }

    /// The same, for someone watching. Called off, it comes back empty.
    static func project(
        _ sources: [DrawingSource], frame: DrawingFrame, origin: SIMD3<Double>, section: SectionPlane?,
        watch: DrawingWatch.View?
    ) -> ProjectedView {
        var bodies = [Body]()
        for source in sources {
            guard let section else {
                bodies.append(Body(mesh: source.mesh, topology: source.topology))
                continue
            }
            if watch?.isCancelled == true { return ProjectedView() }
            bodies.append(cut(source, by: section))
        }
        return project(bodies, frame: frame, origin: origin, watch: watch)
    }

    /// What a section's plane leaves of a solid: what is behind the plane
    /// as the section looks at it, and the face the plane cut.
    static func cut(_ source: DrawingSource, by section: SectionPlane) -> Body {
        let normal = SIMD3<Float>(section.normal)
        var low = Float.greatestFiniteMagnitude, high = -Float.greatestFiniteMagnitude
        for vertex in source.mesh.vertices {
            let along = simd_dot(vertex.position, normal)
            low = min(low, along)
            high = max(high, along)
        }
        // A plane exactly on a face of the solid would leave the face and
        // the cut in the same place, so, as the window's section does, the
        // plane sits a hair to the side that is cut away.
        let hair = Swift.max(1e-6, Double(high - low) * 2e-5)
        let offset = simd_dot(section.origin, section.normal) + hair
        if offset <= Double(low) || offset >= Double(high) {
            let whole = offset >= Double(high)
            return Body(
                mesh: whole ? source.mesh : DimensionalMesh(vertices: [], indices: []), topology: source.topology
            )
        }
        let result = MeshSection.cut(source.mesh, normal: normal, offset: Float(offset), capColor: .zero)
        return Body(
            mesh: result.mesh, topology: source.topology, cap: result.cap,
            opening: (section.normal, Double(Float(offset)))
        )
    }

    // MARK: The lines there are

    /// A line that may be drawn, flat: its ends across, up and towards the
    /// viewer.
    private struct Stroke {
        var a: SIMD3<Double>
        var b: SIMD3<Double>
        var kind: ProjectedLine.Kind
        var source: Int32
        var edge: Int32
        /// For an outline: a step on the sheet out of the face it is the
        /// outline of, to where the face is no longer in the way.
        var clear = SIMD2<Double>.zero
    }

    /// A triangle that can hide something, flat.
    private struct Cover {
        var a: SIMD3<Double>
        var b: SIMD3<Double>
        var c: SIMD3<Double>
        /// One over twice its area on the sheet.
        var inverse: Double
    }

    private struct Corner: Hashable {
        var x: Int64, y: Int64, z: Int64
    }

    /// How nearly edge on a triangle may be seen and still hide things.
    /// Thinner than this on the sheet it covers nothing worth the name, and
    /// its depth across that sliver cannot be trusted.
    private static let grazing = 1e-3

    // How far along a view is when its lines are gathered, and when they
    // have been cut and looked at, which is most of the work.
    private static let gathered = 0.1, looked = 0.85

    static func project(
        _ bodies: [Body], frame: DrawingFrame, origin: SIMD3<Double>, watch: DrawingWatch.View? = nil
    ) -> ProjectedView {
        var strokes = [Stroke]()
        var covers = [Cover]()
        var view = ProjectedView()
        view.cuts = Array(repeating: [], count: bodies.count)

        // How big everything is, which is what "close" is measured by.
        var low = SIMD3<Double>(repeating: .greatestFiniteMagnitude), high = -low
        for body in bodies {
            for vertex in body.mesh.vertices {
                let point = SIMD3<Double>(vertex.position)
                low = simd_min(low, point)
                high = simd_max(high, point)
            }
        }
        guard low.x <= high.x else { return view }
        let diagonal = Swift.max(simd_length(high - low), 1e-9)
        // Points this close are one point. Well above what a single-
        // precision coordinate can be out by, well below a facet.
        let weld = diagonal * 1e-5

        for (place, body) in bodies.enumerated() {
            if watch?.isCancelled == true { return ProjectedView() }
            watch?.set(gathered * Double(place) / Double(bodies.count))
            gather(body, source: Int32(place), frame: frame, origin: origin, weld: weld, strokes: &strokes, covers: &covers)
            guard let cap = body.cap else { continue }
            // The cut face hides what is behind it, and its outline is drawn.
            let flat = cap.vertices.map { frame.project(SIMD3<Double>($0.position), from: origin) }
            for triangle in stride(from: 0, to: cap.indices.count - 2, by: 3) {
                add(flat[Int(cap.indices[triangle])], flat[Int(cap.indices[triangle + 1])], flat[Int(cap.indices[triangle + 2])],
                    to: &covers)
            }
            for segment in 0..<cap.edgeCount {
                let a = flat[Int(cap.edgeIndices[segment * 2])], b = flat[Int(cap.edgeIndices[segment * 2 + 1])]
                strokes.append(Stroke(a: a, b: b, kind: .cut, source: Int32(place), edge: 0))
                view.cuts[place].append(ProjectedSegment(from: SIMD2(a.x, a.y), to: SIMD2(b.x, b.y)))
            }
        }

        // A line seen end on is a point, and draws nothing.
        let short = diagonal * 1e-7
        strokes.removeAll { simd_length(SIMD2($0.b.x - $0.a.x, $0.b.y - $0.a.y)) <= short }
        guard !strokes.isEmpty else { return view }

        guard let pieces = visibility(of: strokes, behind: covers, diagonal: diagonal, watch: watch) else {
            return ProjectedView()
        }
        view.lines = chained(pieces, strokes: strokes, weld: weld)
        watch?.set(1)
        for line in view.lines {
            for point in line.points {
                view.low = simd_min(view.low, point)
                view.high = simd_max(view.high, point)
            }
        }
        return view
    }

    private static func add(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>, to covers: inout [Cover]) {
        let area = (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)
        let longest = Swift.max(
            simd_length_squared(b - a), Swift.max(simd_length_squared(c - b), simd_length_squared(a - c))
        )
        guard abs(area) > grazing * longest else { return }
        covers.append(Cover(a: a, b: b, c: c, inverse: 1 / area))
    }

    /// The strokes and covering triangles of one solid.
    ///
    /// The lines are the facets' own edges, and not the finer lines the
    /// kernel gives for the solid's edges, which the canvas draws. A circle
    /// drawn finer than the facets of the face inside it bulges past them
    /// between their corners, and so past what is supposed to hide it; taken
    /// from the facets, what is drawn and what hides it are the same shape
    /// and cannot disagree.
    private static func gather(
        _ body: Body, source: Int32, frame: DrawingFrame, origin: SIMD3<Double>, weld: Double,
        strokes: inout [Stroke], covers: inout [Cover]
    ) {
        let mesh = body.mesh
        let count = mesh.vertices.count
        guard count > 0 else { return }
        var flat = [SIMD3<Double>]()
        flat.reserveCapacity(count)
        // Vertices in the same place are one corner, whichever face each
        // belongs to: that is what says which triangles are neighbors
        // across the line between two faces.
        var corners = [Corner: Int32]()
        var cornerOf = [Int32](repeating: 0, count: count)
        var first = [Int32]()
        for (index, vertex) in mesh.vertices.enumerated() {
            let point = SIMD3<Double>(vertex.position)
            flat.append(frame.project(point, from: origin))
            let key = Corner(
                x: Int64((point.x / weld).rounded()), y: Int64((point.y / weld).rounded()),
                z: Int64((point.z / weld).rounded())
            )
            if let known = corners[key] {
                cornerOf[index] = known
            } else {
                cornerOf[index] = Int32(corners.count)
                corners[key] = Int32(corners.count)
                first.append(Int32(index))
            }
        }

        /// The triangles on either side of a line between corners.
        struct Sides {
            var first: Int32 = -1
            var second: Int32 = -1
            var count: Int32 = 0
        }
        func key(_ a: Int32, _ b: Int32) -> UInt64 {
            a < b ? UInt64(UInt32(a)) << 32 | UInt64(UInt32(b)) : UInt64(UInt32(b)) << 32 | UInt64(UInt32(a))
        }
        let toward = frame.toward
        let triangles = mesh.indices.count / 3
        // How squarely the surface faces the viewer at each vertex, by the
        // surface's own normal there: above zero it faces them, and where
        // it passes through zero across a face is the face's outline. A
        // flat face seen edge on is zero all over, give or take the last
        // digit, and has no outline, so zero itself counts as facing away.
        // Within that last digit it is zero, and not moved off it: a
        // corner whose normal lies square across the line of sight, as a
        // bore's does where a standard view looks past its side, is on the
        // outline, which then runs through it and up the facets' side from
        // there. Taken a millionth on, the outline left the corner up the
        // long diagonal of a facet from one end of the bore to the other,
        // and came back to the rim in a step shorter than points are told
        // apart by, which `chained` drops: the line stopped that short of
        // the rim.
        let facing = mesh.vertices.map { vertex -> Double in
            let dot = simd_dot(SIMD3<Double>(vertex.normal), toward)
            return abs(dot) <= 1e-6 ? 0 : dot
        }
        var sides = [UInt64: Sides]()
        sides.reserveCapacity(triangles * 3 / 2)
        for triangle in 0..<triangles {
            let i = Int(mesh.indices[triangle * 3]), j = Int(mesh.indices[triangle * 3 + 1])
            let k = Int(mesh.indices[triangle * 3 + 2])
            let (ci, cj, ck) = (cornerOf[i], cornerOf[j], cornerOf[k])
            guard ci != cj, cj != ck, ck != ci else { continue }
            let p = SIMD3<Double>(mesh.vertices[i].position), q = SIMD3<Double>(mesh.vertices[j].position)
            let r = SIMD3<Double>(mesh.vertices[k].position)
            guard simd_length_squared(simd_cross(q - p, r - p)) > 0 else { continue }
            add(flat[i], flat[j], flat[k], to: &covers)

            // The outline across this triangle, if it has one: from where
            // the facing passes through zero on one side to where it
            // does on another.
            let up = [facing[i] > 0, facing[j] > 0, facing[k] > 0]
            if up[0] != up[1] || up[1] != up[2] {
                let around = [i, j, k]
                var ends = [SIMD3<Double>]()
                var normal = SIMD3<Double>.zero
                var turn = 0.0
                // Whether the face bends away from its normal, as the
                // outside of a cylinder does, or towards it, as a bore's
                // wall does: across the outline, the sides' corners part
                // as their normals do, or close.
                var bends = 0.0
                for side in 0..<3 {
                    let a = around[side], b = around[(side + 1) % 3]
                    // How far the surface bends away from the flat of the
                    // triangle along this side: how far the side goes the
                    // way its normal turns, by how much it turns. Round a
                    // cylinder that is twice how far the facets' rim can
                    // be inside the surface's, and so how far the outline
                    // may be from where the facets put the rim; along it,
                    // nothing, however long the facet is. A side's whole
                    // length would not do: a bore's facets run from one of
                    // its ends to the other, and a step as long as that
                    // lands outside the solid where its wall is thinner.
                    let bent = Double(simd_dot(
                        mesh.vertices[b].position - mesh.vertices[a].position,
                        mesh.vertices[b].normal - mesh.vertices[a].normal
                    ))
                    turn = Swift.max(turn, abs(bent))
                    guard up[side] != up[(side + 1) % 3] else { continue }
                    let t = facing[a] / (facing[a] - facing[b])
                    bends += bent
                    ends.append(flat[a] + (flat[b] - flat[a]) * t)
                    normal += simd_mix(SIMD3<Double>(mesh.vertices[a].normal), SIMD3<Double>(mesh.vertices[b].normal), SIMD3(repeating: t))
                }
                // Out of the face, on the sheet: the normal there lies in
                // the sheet, which is what being the outline means. Where
                // the face bends towards its normal, a bore's wall, that is
                // into the hole, where nothing may be in front, and the
                // outline would show a stretch below the rim that the end
                // of the solid hides: the line of sight that grazes a wall
                // curved so leaves it into the solid, whichever way it
                // runs, so the outline is looked at from the solid's side.
                var out = SIMD2(simd_dot(normal, frame.right), simd_dot(normal, frame.up))
                if bends < 0 { out = -out }
                if ends.count == 2, simd_length(out) > 0 {
                    strokes.append(Stroke(
                        a: ends[0], b: ends[1], kind: .outline, source: source, edge: 0,
                        clear: simd_normalize(out) * Swift.max(turn, weld)
                    ))
                }
            }
            for (a, b) in [(ci, cj), (cj, ck), (ck, ci)] {
                var entry = sides[key(a, b)] ?? Sides()
                if entry.count == 0 { entry.first = Int32(triangle) } else if entry.count == 1 { entry.second = Int32(triangle) }
                entry.count += 1
                sides[key(a, b)] = entry
            }
        }

        /// A triangle's vertex at a corner: its face's number and normal there.
        func vertex(of triangle: Int32, at corner: Int32) -> DimensionalVertex? {
            for offset in 0..<3 {
                let vertex = Int(mesh.indices[Int(triangle) * 3 + offset])
                if cornerOf[vertex] == corner { return mesh.vertices[vertex] }
            }
            return nil
        }
        // The solid's number for the edge between two of its faces, for
        // whoever wants to say which line this is. The first, where two
        // faces meet along more than one.
        var numbers = [UInt64: Int32]()
        for (index, edge) in body.topology.edges.enumerated() where edge.faces.count == 2 {
            let between = key(Int32(edge.faces[0]), Int32(edge.faces[1]))
            if numbers[between] == nil { numbers[between] = Int32(index + 1) }
        }

        // In the same order every time, so that the same solid always makes
        // the same drawing: a dictionary keeps no order of its own.
        for between in sides.keys.sorted() {
            guard let entry = sides[between] else { continue }
            let a = Int32(between >> 32), b = Int32(between & 0xffff_ffff)
            var kind: ProjectedLine.Kind?
            var number: Int32 = 0
            if entry.count == 2 {
                // An edge is where the surface turns a corner: the two
                // faces' own normals differ there. Where they agree the
                // triangles are neighbors in one face, or across a seam
                // where a face closes on itself, or across faces that meet
                // without a crease, as a fillet runs into a flat, and
                // there is no line to draw.
                var isSmooth = true
                var joined: (UInt32, UInt32) = (0, 0)
                for corner in [a, b] {
                    guard let one = vertex(of: entry.first, at: corner), let other = vertex(of: entry.second, at: corner)
                    else { continue }
                    joined = (one.faceID, other.faceID)
                    if simd_dot(one.normal, other.normal) <= 0.99999 { isSmooth = false }
                }
                if !isSmooth {
                    kind = .edge
                    number = numbers[key(Int32(bitPattern: joined.0), Int32(bitPattern: joined.1))] ?? 0
                }
            } else if entry.count == 1, let opening = body.opening {
                // Where a section's plane opened the solid, the cut face's
                // own outline is drawn. Any other open edge is the rim of a
                // surface that closes nothing.
                let onPlane = [a, b].allSatisfy { corner in
                    let point = SIMD3<Double>(mesh.vertices[Int(first[Int(corner)])].position)
                    return abs(simd_dot(point, opening.normal) - opening.offset) <= weld
                }
                if !onPlane { kind = .edge }
            } else {
                kind = .edge
            }
            guard let kind else { continue }
            strokes.append(Stroke(
                a: flat[Int(first[Int(a)])], b: flat[Int(first[Int(b)])], kind: kind, source: source, edge: number
            ))
        }
    }

    // MARK: What is seen

    /// A stretch of a stroke that is seen or hidden throughout.
    private struct Piece {
        var stroke: Int32
        var from: Double
        var to: Double
        var isHidden: Bool
    }

    /// Things on the sheet by where they are, so that what is near a point
    /// is found without looking at everything.
    private struct Grid {
        var low: SIMD2<Double>
        var cell: Double
        var across: Int
        var up: Int
        var starts: [Int32]
        var items: [Int32]

        private init(low: SIMD2<Double>, high: SIMD2<Double>, cells: Int) {
            self.low = low
            let size = high - low
            let longest = Swift.max(size.x, size.y, 1e-12)
            cell = longest / Double(Swift.max(1, cells))
            across = Swift.max(1, Int((size.x / cell).rounded(.up)))
            up = Swift.max(1, Int((size.y / cell).rounded(.up)))
            starts = []
            items = []
        }

        /// Files `count` things, each under the cells it says it covers: a
        /// row, and the first and last cell of it.
        private mutating func file(_ count: Int, _ cover: (Int, (Int, Int, Int) -> Void) -> Void) {
            var counts = [Int32](repeating: 0, count: across * up + 1)
            let across = across
            for item in 0..<count {
                cover(item) { y, x0, x1 in
                    for x in x0...x1 { counts[y * across + x + 1] += 1 }
                }
            }
            for index in 1..<counts.count { counts[index] += counts[index - 1] }
            var items = [Int32](repeating: 0, count: Int(counts[counts.count - 1]))
            var next = counts
            for item in 0..<count {
                cover(item) { y, x0, x1 in
                    for x in x0...x1 {
                        items[Int(next[y * across + x])] = Int32(item)
                        next[y * across + x] += 1
                    }
                }
            }
            starts = counts
            self.items = items
        }

        // Things are filed under the cells they are in, and not under every
        // cell of the box around them. A long line that runs aslant, as
        // most do in an isometric view, has a box of thousands of cells it
        // is nowhere near, and would be compared with everything in them;
        // a long thin triangle likewise.

        /// Of lines. `pad` is how far from a line something may be and
        /// still have to be found by it.
        init(lines: [(SIMD2<Double>, SIMD2<Double>)], pad: Double, low: SIMD2<Double>, high: SIMD2<Double>, cells: Int) {
            self.init(low: low, high: high, cells: cells)
            let grid = self
            file(lines.count) { item, cover in
                for y in grid.rows(of: lines[item], pad: pad) {
                    let (x0, x1) = grid.span(of: lines[item], row: y, pad: pad)
                    cover(y, x0, x1)
                }
            }
        }

        /// Of triangles.
        init(
            triangles: [(SIMD2<Double>, SIMD2<Double>, SIMD2<Double>)], pad: Double, low: SIMD2<Double>,
            high: SIMD2<Double>, cells: Int
        ) {
            self.init(low: low, high: high, cells: cells)
            let grid = self
            file(triangles.count) { item, cover in
                let (a, b, c) = triangles[item]
                let bottom = Swift.min(a.y, b.y, c.y), top = Swift.max(a.y, b.y, c.y)
                for y in grid.rows(of: (SIMD2(a.x, bottom), SIMD2(a.x, top)), pad: pad) {
                    // What a row has of a triangle lies between where its
                    // sides are in the row.
                    var from = Double.greatestFiniteMagnitude, to = -Double.greatestFiniteMagnitude
                    for side in [(a, b), (b, c), (c, a)] {
                        guard let (left, right) = grid.reach(of: side, row: y, pad: pad) else { continue }
                        from = Swift.min(from, left)
                        to = Swift.max(to, right)
                    }
                    guard from <= to else { continue }
                    cover(y, grid.column(from - pad), grid.column(to + pad))
                }
            }
        }

        private func column(_ x: Double) -> Int {
            Swift.min(across - 1, Swift.max(0, Int((x - low.x) / cell)))
        }

        /// The rows of cells a line passes through.
        func rows(of line: (SIMD2<Double>, SIMD2<Double>), pad: Double) -> ClosedRange<Int> {
            let y0 = Swift.min(up - 1, Swift.max(0, Int((Swift.min(line.0.y, line.1.y) - pad - low.y) / cell)))
            let y1 = Swift.min(up - 1, Swift.max(0, Int((Swift.max(line.0.y, line.1.y) + pad - low.y) / cell)))
            return y0...y1
        }

        /// How far across a line is while it is within a row, from its
        /// leftmost to its rightmost; nothing if it is not in the row.
        private func reach(of line: (SIMD2<Double>, SIMD2<Double>), row: Int, pad: Double) -> (Double, Double)? {
            let (a, b) = line
            let bottom = low.y + Double(row) * cell - pad, top = low.y + Double(row + 1) * cell + pad
            // The first and last rows take in whatever is beyond them.
            guard Swift.max(a.y, b.y) >= bottom || row == 0, Swift.min(a.y, b.y) <= top || row == up - 1 else { return nil }
            let rise = b.y - a.y
            // One that runs along the row is in it from end to end.
            guard abs(rise) > pad else { return (Swift.min(a.x, b.x), Swift.max(a.x, b.x)) }
            let enters = a.x + (b.x - a.x) * Swift.min(1, Swift.max(0, (bottom - a.y) / rise))
            let leaves = a.x + (b.x - a.x) * Swift.min(1, Swift.max(0, (top - a.y) / rise))
            return (Swift.min(enters, leaves), Swift.max(enters, leaves))
        }

        /// The cells of one of its rows that a line passes through: the
        /// first and the last.
        func span(of line: (SIMD2<Double>, SIMD2<Double>), row: Int, pad: Double) -> (Int, Int) {
            let (from, to) = reach(of: line, row: row, pad: pad) ?? (Swift.min(line.0.x, line.1.x), Swift.max(line.0.x, line.1.x))
            return (column(from - pad), column(to + pad))
        }

        private static func span(
            _ box: (SIMD2<Double>, SIMD2<Double>), low: SIMD2<Double>, cell: Double, across: Int, up: Int
        ) -> (Int, Int, Int, Int) {
            let x0 = Swift.min(across - 1, Swift.max(0, Int((box.0.x - low.x) / cell)))
            let x1 = Swift.min(across - 1, Swift.max(0, Int((box.1.x - low.x) / cell)))
            let y0 = Swift.min(up - 1, Swift.max(0, Int((box.0.y - low.y) / cell)))
            let y1 = Swift.min(up - 1, Swift.max(0, Int((box.1.y - low.y) / cell)))
            return (x0, x1, y0, y1)
        }

        func cells(_ box: (SIMD2<Double>, SIMD2<Double>)) -> (Int, Int, Int, Int) {
            Self.span(box, low: low, cell: cell, across: across, up: up)
        }

        func range(x: Int, y: Int) -> Range<Int> {
            Int(starts[y * across + x])..<Int(starts[y * across + x + 1])
        }
    }

    /// Nothing, if `watch` called it off.
    private static func visibility(
        of strokes: [Stroke], behind covers: [Cover], diagonal: Double, watch: DrawingWatch.View? = nil
    ) -> [Piece]? {
        var low = SIMD2<Double>(repeating: .greatestFiniteMagnitude), high = -low
        func box(_ points: SIMD3<Double>...) -> (SIMD2<Double>, SIMD2<Double>) {
            var low = SIMD2<Double>(repeating: .greatestFiniteMagnitude), high = -low
            for point in points {
                low = simd_min(low, SIMD2(point.x, point.y))
                high = simd_max(high, SIMD2(point.x, point.y))
            }
            return (low, high)
        }
        let strokeBoxes = strokes.map { box($0.a, $0.b) }
        let coverBoxes = covers.map { box($0.a, $0.b, $0.c) }
        for (a, b) in strokeBoxes + coverBoxes {
            low = simd_min(low, a)
            high = simd_max(high, b)
        }
        // Two that run this close side by side are one line twice.
        let same = diagonal * 1e-5
        let strokeLines = strokes.map { (SIMD2($0.a.x, $0.a.y), SIMD2($0.b.x, $0.b.y)) }

        // Lines in the same place on the sheet, end for end, are cut in the
        // same places by the same things, so they are cut once, as the
        // first of them. Seen along its axis a thread is hundreds of turns
        // on one circle, and each facet of it would otherwise be compared
        // with the same facet of every other turn.
        struct Ends: Hashable {
            var from: SIMD2<Int64>
            var to: SIMD2<Int64>
        }
        func place(_ point: SIMD2<Double>) -> SIMD2<Int64> {
            SIMD2(Int64((point.x / same).rounded()), Int64((point.y / same).rounded()))
        }
        // The first of each lot, the one after each line in its lot, and
        // which way round each line runs.
        var firsts = [Int32]()
        var lasts = [Int32]()
        var following = [Int32](repeating: -1, count: strokes.count)
        var runsBack = [Bool](repeating: false, count: strokes.count)
        var lots = [Ends: Int32]()
        for (index, line) in strokeLines.enumerated() {
            let p = place(line.0), q = place(line.1)
            runsBack[index] = (q.x, q.y) < (p.x, p.y)
            let ends = runsBack[index] ? Ends(from: q, to: p) : Ends(from: p, to: q)
            // One too short to say which way it runs is on its own.
            if p != q, let lot = lots[ends] {
                following[Int(lasts[Int(lot)])] = Int32(index)
                lasts[Int(lot)] = Int32(index)
            } else {
                if p != q { lots[ends] = Int32(firsts.count) }
                firsts.append(Int32(index))
                lasts.append(Int32(index))
            }
        }
        let firstLines = firsts.map { strokeLines[Int($0)] }
        let strokeGrid = Grid(
            lines: firstLines, pad: same, low: low, high: high,
            cells: Swift.min(1024, Int(Double(firsts.count).squareRoot()) + 1)
        )
        let coverGrid = Grid(
            triangles: covers.map { (SIMD2($0.a.x, $0.a.y), SIMD2($0.b.x, $0.b.y), SIMD2($0.c.x, $0.c.y)) }, pad: same,
            low: low, high: high, cells: Swift.min(1024, Int(Double(covers.count).squareRoot()) + 1)
        )

        // Two lines closer than this on the sheet touch.
        let near = diagonal * 1e-7
        // Something has to be this much nearer the viewer to hide a point:
        // a line lies in the faces it is an edge of, and they do not hide it.
        let nearer = diagonal * 5e-5

        var pieces = [Piece]()
        var seen = [Int32](repeating: -1, count: firsts.count)
        var cuts = [Double]()
        for (lot, first) in firsts.enumerated() {
            if lot % 256 == 0, let watch {
                if watch.isCancelled { return nil }
                watch.set(gathered + (looked - gathered) * Double(lot) / Double(firsts.count))
            }
            let index = Int(first)
            let stroke = strokes[index]
            let a = SIMD2(stroke.a.x, stroke.a.y)
            let along = SIMD2(stroke.b.x - stroke.a.x, stroke.b.y - stroke.a.y)
            let length = simd_length(along)
            // Not cut closer to an end than lines are told apart.
            let margin = near / length
            cuts.removeAll(keepingCapacity: true)
            for y in strokeGrid.rows(of: strokeLines[index], pad: same) {
                let (x0, x1) = strokeGrid.span(of: strokeLines[index], row: y, pad: same)
                for x in x0...x1 {
                    for slot in strokeGrid.range(x: x, y: y) {
                        let other = Int(strokeGrid.items[slot])
                        guard other != lot, seen[other] != Int32(lot) else { continue }
                        seen[other] = Int32(lot)
                        let (c, d) = firstLines[other]
                        let across = d - c
                        let turn = along.x * across.y - along.y * across.x
                        let offset = c - a
                        if abs(turn) > 1e-3 * length * simd_length(across) {
                            let t = (offset.x * across.y - offset.y * across.x) / turn
                            let u = (offset.x * along.y - offset.y * along.x) / turn
                            let slack = near / simd_length(across)
                            if t > margin, t < 1 - margin, u >= -slack, u <= 1 + slack { cuts.append(t) }
                        } else {
                            // Running the same way: where the other one's
                            // ends lie on this one, if it lies along it.
                            for end in [c, d] {
                                let from = end - a
                                guard abs(from.x * along.y - from.y * along.x) / length <= same else { continue }
                                let t = simd_dot(from, along) / (length * length)
                                if t > margin, t < 1 - margin { cuts.append(t) }
                            }
                        }
                    }
                }
            }
            cuts.sort()

            // A piece of one of the lot, which may run the other way to
            // the first of it, along which the cuts are.
            func keep(_ piece: Piece) {
                var piece = piece
                if runsBack[Int(piece.stroke)] != runsBack[index] { (piece.from, piece.to) = (1 - piece.to, 1 - piece.from) }
                pieces.append(piece)
            }
            var from = 0.0
            var run: Piece?
            for to in cuts + [1] {
                guard to - from > margin else { continue }
                let middle = (from + to) / 2
                // Of lines in the same place the first that is seen is the
                // one drawn, and the first of all if none is.
                var drawn = first
                var isHidden = true
                var one = first
                while one >= 0 {
                    let stroke = strokes[Int(one)]
                    let part = runsBack[Int(one)] == runsBack[index] ? middle : 1 - middle
                // An outline is looked at from just outside its own face.
                // The facets' rim is not quite where the surface's is, and
                // on the outline itself the face would be found in front of
                // one stretch and behind the next. Where the face curves
                // back towards the viewer instead, as the wall of a bore
                // does, it is looked at from the solid's side of it, which
                // is in front of it all along (see `gather`).
                    let point = stroke.a + (stroke.b - stroke.a) * part + SIMD3(stroke.clear.x, stroke.clear.y, 0)
                    if !hides(point, covers: covers, grid: coverGrid, nearer: nearer) {
                        drawn = one
                        isHidden = false
                        break
                    }
                    one = following[Int(one)]
                }
                if var current = run, current.isHidden == isHidden, current.stroke == drawn {
                    current.to = to
                    run = current
                } else {
                    if let run { keep(run) }
                    run = Piece(stroke: drawn, from: from, to: to, isHidden: isHidden)
                }
                from = to
            }
            if var run {
                run.to = 1
                keep(run)
            }
        }
        if watch?.isCancelled == true { return nil }
        watch?.set(looked)

        // A hidden line that runs exactly behind one that is seen — the far
        // edge of a block behind the near one — is not a line of the
        // drawing: the seen one is drawn there, and dashes under it would
        // only be more ink in the same place. Nor is the second of two
        // lines in the same place that are both seen or both hidden.
        // Pieces end wherever another line's end lies on them, so a piece
        // lies along another from end to end or not at all, and its middle
        // says which.
        func ends(_ piece: Piece) -> (SIMD2<Double>, SIMD2<Double>) {
            let stroke = strokes[Int(piece.stroke)]
            let from = stroke.a + (stroke.b - stroke.a) * piece.from, to = stroke.a + (stroke.b - stroke.a) * piece.to
            return (SIMD2(from.x, from.y), SIMD2(to.x, to.y))
        }
        let flat = pieces.map(ends)
        let pieceGrid = Grid(
            lines: flat, pad: same, low: low, high: high, cells: Swift.min(1024, Int(Double(flat.count).squareRoot()) + 1)
        )
        var kept = [Piece]()
        kept.reserveCapacity(pieces.count)
        for (index, piece) in pieces.enumerated() {
            let (from, to) = flat[index]
            let middle = (from + to) / 2
            let own = to - from
            let (x, _, y, _) = pieceGrid.cells((middle, middle))
            var isOver = false
            for slot in pieceGrid.range(x: x, y: y) {
                let other = Int(pieceGrid.items[slot])
                guard other != index else { continue }
                // Gives way to one that is seen, and to an earlier one like it.
                let wins = pieces[other].isHidden == piece.isHidden ? other < index : piece.isHidden
                guard wins else { continue }
                let (a, b) = flat[other]
                let along = b - a
                let length = simd_length(along)
                guard length > 0 else { continue }
                let offset = middle - a
                let t = simd_dot(offset, along) / (length * length)
                guard t >= 0, t <= 1, abs(offset.x * along.y - offset.y * along.x) / length <= same,
                      // And running the same way, not merely crossing there.
                      abs(own.x * along.y - own.y * along.x) <= 1e-3 * length * simd_length(own)
                else { continue }
                isOver = true
                break
            }
            if !isOver { kept.append(piece) }
        }
        return kept
    }

    /// Whether any triangle lies over `point` on the sheet and nearer the
    /// viewer than it.
    private static func hides(_ point: SIMD3<Double>, covers: [Cover], grid: Grid, nearer: Double) -> Bool {
        let x = Swift.min(grid.across - 1, Swift.max(0, Int((point.x - grid.low.x) / grid.cell)))
        let y = Swift.min(grid.up - 1, Swift.max(0, Int((point.y - grid.low.y) / grid.cell)))
        for slot in grid.range(x: x, y: y) {
            let cover = covers[Int(grid.items[slot])]
            let toA = SIMD2(cover.a.x - point.x, cover.a.y - point.y)
            let toB = SIMD2(cover.b.x - point.x, cover.b.y - point.y)
            let toC = SIMD2(cover.c.x - point.x, cover.c.y - point.y)
            let u = (toB.x * toC.y - toC.x * toB.y) * cover.inverse
            guard u >= -1e-9 else { continue }
            let v = (toC.x * toA.y - toA.x * toC.y) * cover.inverse
            guard v >= -1e-9 else { continue }
            let w = 1 - u - v
            guard w >= -1e-9 else { continue }
            if u * cover.a.z + v * cover.b.z + w * cover.c.z > point.z + nearer { return true }
        }
        return false
    }

    // MARK: Lines out of pieces

    /// Joins the pieces end to end into lines, each of one kind on one edge
    /// and seen or hidden throughout, so that a dashed circle is dashed
    /// evenly round and not a facet at a time.
    private static func chained(_ pieces: [Piece], strokes: [Stroke], weld: Double) -> [ProjectedLine] {
        struct Group: Hashable {
            var kind: ProjectedLine.Kind
            var isHidden: Bool
            var source: Int32
            var edge: Int32
        }
        struct End: Hashable {
            var group: Group
            var x: Int64, y: Int64, z: Int64
        }
        struct Link {
            var from: SIMD2<Double>
            var to: SIMD2<Double>
            var ends: (End, End)
            var group: Group
        }
        var links = [Link]()
        links.reserveCapacity(pieces.count)
        var meeting = [End: [Int32]]()
        for piece in pieces {
            let stroke = strokes[Int(piece.stroke)]
            let from = stroke.a + (stroke.b - stroke.a) * piece.from
            let to = stroke.a + (stroke.b - stroke.a) * piece.to
            let group = Group(kind: stroke.kind, isHidden: piece.isHidden, source: stroke.source, edge: stroke.edge)
            func end(_ point: SIMD3<Double>) -> End {
                End(group: group, x: Int64((point.x / weld).rounded()), y: Int64((point.y / weld).rounded()),
                    z: Int64((point.z / weld).rounded()))
            }
            let ends = (end(from), end(to))
            // What is left of a line seen all but end on.
            guard ends.0 != ends.1 else { continue }
            meeting[ends.0, default: []].append(Int32(links.count))
            meeting[ends.1, default: []].append(Int32(links.count))
            links.append(Link(from: SIMD2(from.x, from.y), to: SIMD2(to.x, to.y), ends: ends, group: group))
        }

        var used = [Bool](repeating: false, count: links.count)
        var lines = [ProjectedLine]()

        /// Follows links on from `end`, as long as exactly one goes on.
        func follow(from start: End, into points: inout [SIMD2<Double>]) {
            var end = start
            while let next = meeting[end], next.count == 2,
                  let index = next.first(where: { !used[Int($0)] }) {
                let link = links[Int(index)]
                used[Int(index)] = true
                if link.ends.0 == end {
                    points.append(link.to)
                    end = link.ends.1
                } else {
                    points.append(link.from)
                    end = link.ends.0
                }
            }
        }

        // From ends where a line stops or branches first, so that an open
        // line starts at its end; what is then left is closed rings.
        for pass in 0..<2 {
            for (index, link) in links.enumerated() where !used[index] {
                let startsHere = meeting[link.ends.0]?.count != 2
                let endsHere = meeting[link.ends.1]?.count != 2
                if pass == 0, !startsHere, !endsHere { continue }
                used[index] = true
                var points: [SIMD2<Double>]
                if startsHere || pass == 1 {
                    points = [link.from, link.to]
                    follow(from: link.ends.1, into: &points)
                } else {
                    points = [link.to, link.from]
                    follow(from: link.ends.0, into: &points)
                }
                lines.append(ProjectedLine(
                    points: points, kind: link.group.kind, isHidden: link.group.isHidden,
                    source: Int(link.group.source), edge: Int(link.group.edge)
                ))
            }
        }
        return lines
    }
}

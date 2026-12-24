// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import RealityKit
import SwiftUI
import simd

// The handles a thing is pulled and turned by — the extrusion's arrow and
// the move gizmo — as solid shapes in the canvas's scene, in a layer of
// their own over the model: nothing in the model hides them, though they
// hide one another as solids do.
//
// Each is a flat, thick glyph, like a shape cut from card: a white face,
// dark sides and a dark rim. Arrows and the gizmo's middle turn to face the
// eye; tiles lie in their planes and the tracks of the turning arrows lie
// in theirs. Sizes are given in points on screen and kept so however near
// or far the thing is, and a handle seen end on or edge on fades away.
//
// The layer is a trick of the eye rather than a second scene: the handles
// are made small and put close in front of the camera, on the line from
// the eye to where they stand, so that seen in perspective they are where
// and as large as they would be, and nearer than anything in the model. In
// a parallel view they are only moved toward the eye.

/// What handles the canvas is to show.
struct CanvasHandles: Equatable {
    /// The gizmo on what is selected, the part of it held, and the part the
    /// pointer is over.
    var gizmo: PlacementGizmo?
    var held: GizmoHandle?
    var hovered: GizmoHandle?
    /// The arrow an extrusion under way is pulled by.
    var arrow: ToolArrow?
    /// The arrow its second side is pulled by, two-sided.
    var secondArrow: ToolArrow?

    struct ToolArrow: Equatable {
        /// Its middle and which way it runs, in the document.
        var center: SIMD3<Double>
        var axis: SIMD3<Double>
        var isHeld: Bool
    }
}

/// The colors of handles.
enum HandleColor {
    static let face = SIMD3<Float>(1, 1, 1)
    /// What the pointer is over, or holds.
    static let lit = SIMD3<Float>(0.24, 0.46, 1)
    static let tool = SIMD3<Float>(0.33, 0.50, 0.98)
    static let toolHeld = SIMD3<Float>(0.50, 0.66, 1)
    static let side = SIMD3<Float>(0.2, 0.2, 0.22)
    static let track = SIMD3<Float>(0.6, 0.6, 0.62)
    static let dot = SIMD3<Float>(0.15, 0.6, 0.95)

    static func swiftUI(_ color: SIMD3<Float>) -> Color {
        Color(red: Double(color.x), green: Double(color.y), blue: Double(color.z))
    }
}

/// The handles' entities, made once and moved, turned, sized and colored
/// as the view and what is shown change.
@MainActor
final class HandleLayer {
    let root: Entity = {
        let root = Entity()
        root.name = "handles"
        return root
    }()

    // The glyphs' measures, in points.
    /// Half a glyph's line.
    static let stroke: Float = 3.2
    /// How thick a glyph is, and how far its rim reaches round it.
    static let depth: Float = 3.5
    static let rim: Float = 1.2
    static let toolArrowLength: Float = 40

    /// One handle: the glyph, and its face, whose color changes.
    private struct Piece {
        var entity: Entity
        var face: ModelEntity
    }

    private var gizmo: Entity?
    private var pieces: [GizmoHandle: Piece] = [:]
    private var tracks: [Int: ModelEntity] = [:]
    private var toolArrow: Entity?
    private var toolArrowPiece: Piece?
    private var secondToolArrow: Entity?
    private var secondToolArrowPiece: Piece?
    private var colors: [ObjectIdentifier: SIMD3<Float>] = [:]

    /// What it was last brought up to date with, to move the gizmo from.
    private var shown: (handles: CanvasHandles, viewpoint: Viewpoint, model: DimensionalModel, size: CGSize)?
    private weak var shownCamera: Entity?

    #if DEBUG
    /// Where the gizmo was last stood, in the scene, while it is shown:
    /// for a check that it is where the camera draws it.
    var gizmoStands: SIMD3<Float>? { gizmo?.isEnabled == true ? gizmo?.position(relativeTo: nil) : nil }
    #endif

    /// The gizmo where a held handle has it now, and the rest as it was
    /// last shown: a step of a drag, which no view is made again for.
    func move(gizmo: PlacementGizmo?) {
        guard let gizmo, var shown, let camera = shownCamera, let was = shown.handles.gizmo, was.id == gizmo.id, was != gizmo
        else { return }
        shown.handles.gizmo = gizmo
        sync(shown.handles, camera: camera, viewpoint: shown.viewpoint, model: shown.model, size: shown.size)
    }

    func sync(_ handles: CanvasHandles, camera: Entity, viewpoint: Viewpoint, model: DimensionalModel, size: CGSize) {
        shown = (handles, viewpoint, model, size)
        shownCamera = camera
        guard size.width > 0, size.height > 0 else {
            root.isEnabled = false
            return
        }
        root.isEnabled = true
        let projection = viewpoint.screenProjection(in: size, model: model)
        let eye = camera.position(relativeTo: nil)
        let forward = simd_normalize(camera.convert(direction: SIMD3(0, 0, -1), to: nil))
        let near = camera.components[PerspectiveCameraComponent.self]?.near
            ?? camera.components[OrthographicCameraComponent.self]?.near ?? 0.01
        let isParallel = camera.components[PerspectiveCameraComponent.self] == nil
        // How far in front of the eye the handles stand. Well clear of the
        // near plane, which cut the end of an arrow turned toward the eye
        // when they stood only a few times its distance off: halfway to the
        // nearest the model comes, so that they are still in front of all
        // of it. Only with the eye in among the model are they put as near
        // as the near plane allows.
        //
        // That takes the near plane to be close to the eye, as it nearly
        // always is. A parallel view in Visualized is the one where it is
        // not: its eye stands far back with its planes closed in on the
        // model, for the sun's shadows (`CanvasScene.shadowedParallelCamera`),
        // and six times its near plane is behind the model and past the
        // far plane, where no handle was drawn at all. There they stand
        // halfway from the near plane to the model.
        let middle: Float = model.bounds.isEmpty ? .greatestFiniteMagnitude : simd_dot(model.bounds.center - eye, forward)
        let nearestModel: Float = model.bounds.isEmpty ? .greatestFiniteMagnitude : middle - model.bounds.radius
        var least = near * 6
        if least > middle, nearestModel > near { least = (near + nearestModel) / 2 }
        let ahead = max(least, min(nearestModel * 0.5, near * 400))

        /// Puts a handle's root where a thing at `point` is seen, in front of
        /// the model, scaled so that one of its units is a point on screen.
        /// Returns the way toward the eye from there.
        func stand(_ entity: Entity, at point: SIMD3<Float>) -> SIMD3<Float> {
            let perPoint = 1 / max(projection.pointsPerUnit(at: point), 1e-9)
            // Never behind the thing itself.
            let ahead = min(ahead, max(simd_dot(point - eye, forward), least))
            if isParallel {
                let depth = simd_dot(point - eye, forward)
                entity.position = point - forward * (depth - ahead)
                entity.scale = SIMD3(repeating: perPoint)
                return -forward
            }
            let away = max(simd_distance(point, eye), 1e-9)
            let shrink = ahead / away
            entity.position = eye + (point - eye) * shrink
            entity.scale = SIMD3(repeating: perPoint * shrink)
            return simd_normalize(eye - point)
        }

        // The extrusion's arrow.
        if let arrow = handles.arrow {
            let (holder, piece) = makeToolArrow()
            holder.isEnabled = true
            let center = SIMD3<Float>(arrow.center), axis = simd_normalize(SIMD3<Float>(arrow.axis))
            let toEye = stand(holder, at: center)
            piece.entity.orientation = Self.facing(along: axis, toEye: toEye)
            paint(piece.face, arrow.isHeld ? HandleColor.toolHeld : HandleColor.tool)
        } else {
            toolArrow?.isEnabled = false
        }

        // And its second side's.
        if let arrow = handles.secondArrow {
            let (holder, piece) = makeSecondToolArrow()
            holder.isEnabled = true
            let center = SIMD3<Float>(arrow.center), axis = simd_normalize(SIMD3<Float>(arrow.axis))
            let toEye = stand(holder, at: center)
            piece.entity.orientation = Self.facing(along: axis, toEye: toEye)
            paint(piece.face, arrow.isHeld ? HandleColor.toolHeld : HandleColor.tool)
        } else {
            secondToolArrow?.isEnabled = false
        }

        // The gizmo.
        guard let shown = handles.gizmo else {
            gizmo?.isEnabled = false
            return
        }
        let holder = makeGizmo()
        holder.isEnabled = true
        let toEye = stand(holder, at: SIMD3<Float>(shown.origin))
        for (handle, piece) in pieces {
            let shownness = shown.visibility(handle, projection)
            piece.entity.isEnabled = shownness > 0
            if case let .turn(index) = handle { tracks[index]?.isEnabled = shownness > 0 }
            guard shownness > 0 else { continue }
            piece.entity.components.set(OpacityComponent(opacity: Float(shownness)))
            let isLit = handles.held == handle || (handles.held == nil && handles.hovered == handle)
            paint(piece.face, isLit ? HandleColor.lit : HandleColor.face)
            switch handle {
            case let .axis(index):
                let way = shown.way(index, projection)
                piece.entity.position = way * (PlacementGizmo.arrowStart + PlacementGizmo.arrowLength / 2)
                // A force's arrow points the way it pushes, on the line it shows on.
                piece.entity.orientation = Self.facing(along: shown.arrowWay(index, projection), toEye: toEye)
            case let .plane(index):
                let (u, v) = shown.plane(index, projection)
                piece.entity.position = (u + v) * (PlacementGizmo.tileFrom + PlacementGizmo.tileSize / 2)
                piece.entity.orientation = simd_quatf(simd_float3x3(columns: (u, v, simd_cross(u, v))))
            case let .turn(index):
                let (middle, along) = shown.ringArrow(index, projection)
                piece.entity.position = middle
                piece.entity.orientation = Self.facing(along: along, toEye: toEye)
                if let track = tracks[index], let mesh = HandleMesh.tubes([shown.ringTrack(index, projection)], radius: 1) {
                    track.model?.mesh = mesh
                    track.components.set(OpacityComponent(opacity: Float(shownness) * 0.55))
                }
            case .free:
                piece.entity.orientation = Self.facing(along: projection.right, toEye: toEye)
            }
        }
    }

    /// A glyph's turn, made lying in the x-y plane with x the way it runs,
    /// so that it runs along `along` with its face toward the eye.
    private static func facing(along: SIMD3<Float>, toEye: SIMD3<Float>) -> simd_quatf {
        let along = simd_normalize(along)
        var across = simd_cross(toEye, along)
        if simd_length(across) < 1e-4 {
            across = simd_cross(abs(along.z) < 0.9 ? SIMD3(0, 0, 1) : SIMD3(1, 0, 0), along)
        }
        across = simd_normalize(across)
        return simd_quatf(simd_float3x3(columns: (along, across, simd_cross(along, across))))
    }

    /// Recolors a face, when its color changed.
    private func paint(_ entity: ModelEntity, _ color: SIMD3<Float>) {
        let key = ObjectIdentifier(entity)
        guard colors[key] != color else { return }
        colors[key] = color
        entity.model?.materials = [Self.flat(color)]
    }

    /// The materials made so far. There are a handful, and each takes about
    /// a millisecond to make, where the gizmo alone has two dozen pieces.
    private static var flats = [Flat: RealityKit.Material]()

    private struct Flat: Hashable {
        var color: SIMD3<Float>
        var culls: Bool
    }

    /// One color, unlit; with `culls`, only the far side of what it is on.
    private static func flat(_ color: SIMD3<Float>, culls: Bool = false) -> RealityKit.Material {
        let key = Flat(color: color, culls: culls)
        if let made = flats[key] { return made }
        // Not tone-mapped, so that white is white rather than the gray the
        // scene's light would make it.
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(tint: PlatformColor(
            red: CGFloat(color.x), green: CGFloat(color.y), blue: CGFloat(color.z), alpha: 1
        ))
        material.faceCulling = culls ? .front : .none
        flats[key] = material
        return material
    }

    /// A glyph made of `outlines`, each a convex shape in the x-y plane: a
    /// face in `color`, dark sides, and a dark rim — the same shapes `grown`
    /// by the rim, drawn from behind.
    private func glyph(
        _ outlines: [[SIMD2<Float>]], grown: [[SIMD2<Float>]], _ color: SIMD3<Float>
    ) -> Piece {
        let holder = Entity()
        let (faces, sides) = HandleMesh.slab(outlines, depth: Self.depth)
        let face = ModelEntity(mesh: faces, materials: [Self.flat(color)])
        colors[ObjectIdentifier(face)] = color
        holder.addChild(face)
        holder.addChild(ModelEntity(mesh: sides, materials: [Self.flat(HandleColor.side)]))
        // A little thinner than the glyph, so that none of it stands above
        // the face: seen from in front it is only the outline round it.
        let (rimFaces, rimSides) = HandleMesh.slab(grown, depth: Self.depth * 0.9)
        for mesh in [rimFaces, rimSides] {
            holder.addChild(ModelEntity(mesh: mesh, materials: [Self.flat(HandleColor.side, culls: true)]))
        }
        return Piece(entity: holder, face: face)
    }

    /// An arrow's glyph, made running along x, with a chevron at its head
    /// or at both ends.
    private func arrowGlyph(length: Float, both: Bool, _ color: SIMD3<Float>) -> Piece {
        let half = length / 2, head = length * (both ? 0.32 : 0.45)
        var lines: [[SIMD2<Float>]] = [
            [SIMD2(-half, 0), SIMD2(half, 0)],
            [SIMD2(half - head, head), SIMD2(half, 0), SIMD2(half - head, -head)],
        ]
        if both { lines.append([SIMD2(-half + head, head), SIMD2(-half, 0), SIMD2(-half + head, -head)]) }
        return glyph(
            HandleMesh.strokes(lines, radius: Self.stroke),
            grown: HandleMesh.strokes(lines, radius: Self.stroke + Self.rim), color
        )
    }

    private func makeToolArrow() -> (Entity, Piece) {
        if let toolArrow, let toolArrowPiece { return (toolArrow, toolArrowPiece) }
        let holder = Entity()
        let piece = arrowGlyph(length: Self.toolArrowLength, both: true, HandleColor.tool)
        holder.addChild(piece.entity)
        root.addChild(holder)
        toolArrow = holder
        toolArrowPiece = piece
        return (holder, piece)
    }

    private func makeSecondToolArrow() -> (Entity, Piece) {
        if let secondToolArrow, let secondToolArrowPiece { return (secondToolArrow, secondToolArrowPiece) }
        let holder = Entity()
        let piece = arrowGlyph(length: Self.toolArrowLength, both: true, HandleColor.tool)
        holder.addChild(piece.entity)
        root.addChild(holder)
        secondToolArrow = holder
        secondToolArrowPiece = piece
        return (holder, piece)
    }

    private func makeGizmo() -> Entity {
        if let gizmo { return gizmo }
        let holder = Entity()
        let size = PlacementGizmo.tileSize
        for index in 0..<3 {
            let arrow = arrowGlyph(length: PlacementGizmo.arrowLength, both: false, HandleColor.face)
            let tile = glyph(
                [HandleMesh.roundedSquare(size, corner: 4)],
                grown: [HandleMesh.roundedSquare(size + Self.rim * 2, corner: 4 + Self.rim)], HandleColor.face
            )
            let turn = arrowGlyph(length: PlacementGizmo.ringArrow, both: true, HandleColor.face)
            for (handle, piece) in [(GizmoHandle.axis(index), arrow), (.plane(index), tile), (.turn(index), turn)] {
                holder.addChild(piece.entity)
                pieces[handle] = piece
            }
            let track = ModelEntity(
                mesh: .generateSphere(radius: 0.01), materials: [Self.flat(HandleColor.track)]
            )
            holder.addChild(track)
            tracks[index] = track
        }
        let middle = glyph(
            [HandleMesh.circle(radius: 7)], grown: [HandleMesh.circle(radius: 7 + Self.rim)], HandleColor.face
        )
        let (dotFace, _) = HandleMesh.slab([HandleMesh.circle(radius: 2.6)], depth: Self.depth + 0.6)
        middle.entity.addChild(ModelEntity(mesh: dotFace, materials: [Self.flat(HandleColor.dot)]))
        holder.addChild(middle.entity)
        pieces[.free] = middle
        root.addChild(holder)
        gizmo = holder
        return holder
    }
}

/// Meshes for handles.
enum HandleMesh {
    /// A flat solid made of convex `outlines` in the x-y plane, `depth`
    /// thick about z = 0: its two faces, and its sides.
    @MainActor
    static func slab(_ outlines: [[SIMD2<Float>]], depth: Float) -> (MeshResource, MeshResource) {
        var faces = Builder(), sides = Builder()
        let top = depth / 2
        for outline in outlines where outline.count > 2 {
            let middle = outline.reduce(.zero, +) / Float(outline.count)
            for (z, normal) in [(top, Float(1)), (-top, -1)] {
                let center = faces.add(SIMD3(middle.x, middle.y, z), SIMD3(0, 0, normal))
                let ring = outline.map { faces.add(SIMD3($0.x, $0.y, z), SIMD3(0, 0, normal)) }
                for k in ring.indices {
                    let a = ring[k], b = ring[(k + 1) % ring.count]
                    faces.indices += normal > 0 ? [center, a, b] : [center, b, a]
                }
            }
            for k in outline.indices {
                let p = outline[k], q = outline[(k + 1) % outline.count]
                let edge = q - p
                guard simd_length(edge) > 1e-6 else { continue }
                let out = simd_normalize(SIMD3(edge.y, -edge.x, 0))
                let a = sides.add(SIMD3(p.x, p.y, -top), out), b = sides.add(SIMD3(q.x, q.y, -top), out)
                let c = sides.add(SIMD3(q.x, q.y, top), out), d = sides.add(SIMD3(p.x, p.y, top), out)
                sides.indices += [a, b, c, a, c, d]
            }
        }
        return (faces.mesh(), sides.mesh())
    }

    /// A rounded stroke along each segment of `lines`: a stadium, `radius`
    /// either side of the segment and round at both ends, so that strokes
    /// that meet are round where they meet.
    static func strokes(_ lines: [[SIMD2<Float>]], radius: Float) -> [[SIMD2<Float>]] {
        lines.flatMap { line in
            line.indices.dropFirst().map { stadium(line[$0 - 1], line[$0], radius: radius) }
        }
    }

    static func stadium(_ a: SIMD2<Float>, _ b: SIMD2<Float>, radius: Float, steps: Int = 8) -> [SIMD2<Float>] {
        let d = simd_length(b - a) > 1e-6 ? simd_normalize(b - a) : SIMD2(1, 0)
        let n = SIMD2(-d.y, d.x)
        var outline = [SIMD2<Float>]()
        for (end, from) in [(b, -Float.pi / 2), (a, Float.pi / 2)] {
            for k in 0...steps {
                let angle = from + .pi * Float(k) / Float(steps)
                outline.append(end + (d * cos(angle) + n * sin(angle)) * radius)
            }
        }
        return outline
    }

    /// A square `size` across about the origin, its corners rounded.
    static func roundedSquare(_ size: Float, corner: Float, steps: Int = 5) -> [SIMD2<Float>] {
        let inner = size / 2 - corner
        let centers = [SIMD2<Float>(inner, inner), SIMD2(-inner, inner), SIMD2(-inner, -inner), SIMD2(inner, -inner)]
        var outline = [SIMD2<Float>]()
        for (quarter, center) in centers.enumerated() {
            for k in 0...steps {
                let angle = Float.pi / 2 * (Float(quarter) + Float(k) / Float(steps))
                outline.append(center + SIMD2(cos(angle), sin(angle)) * corner)
            }
        }
        return outline
    }

    static func circle(radius: Float, steps: Int = 28) -> [SIMD2<Float>] {
        (0..<steps).map { k in
            let angle = 2 * Float.pi * Float(k) / Float(steps)
            return SIMD2(cos(angle), sin(angle)) * radius
        }
    }

    /// A round tube along each of `paths`: the faint tracks of the turning
    /// arrows.
    @MainActor
    static func tubes(_ paths: [[SIMD3<Float>]], radius: Float, sides: Int = 8) -> MeshResource? {
        var mesh = Builder()
        for path in paths {
            for k in path.indices.dropFirst() {
                let a = path[k - 1], b = path[k], along = b - a
                guard simd_length(along) > 1e-6 else { continue }
                let w = simd_normalize(along)
                let p = simd_normalize(simd_cross(w, abs(w.z) < 0.9 ? SIMD3(0, 0, 1) : SIMD3(1, 0, 0)))
                let q = simd_cross(w, p)
                var ring = [(UInt32, UInt32)]()
                for s in 0...sides {
                    let t = 2 * Float.pi * Float(s) / Float(sides)
                    let n = p * cos(t) + q * sin(t)
                    ring.append((mesh.add(a + n * radius, n), mesh.add(b + n * radius, n)))
                }
                for s in 0..<sides {
                    let (i, j) = ring[s], (k, l) = ring[s + 1]
                    mesh.indices += [i, k, j, j, k, l]
                }
            }
        }
        return mesh.positions.isEmpty ? nil : mesh.mesh()
    }

    private struct Builder {
        var positions = [SIMD3<Float>](), normals = [SIMD3<Float>](), indices = [UInt32]()

        mutating func add(_ position: SIMD3<Float>, _ normal: SIMD3<Float>) -> UInt32 {
            positions.append(position)
            normals.append(normal)
            return UInt32(positions.count - 1)
        }

        @MainActor
        func mesh() -> MeshResource {
            var descriptor = MeshDescriptor(name: "handle")
            descriptor.positions = MeshBuffers.Positions(positions)
            descriptor.normals = MeshBuffers.Normals(normals)
            descriptor.primitives = .triangles(indices)
            return (try? MeshResource.generate(from: [descriptor])) ?? .generateSphere(radius: 0.001)
        }
    }
}

/// While the gizmo is held: how far it has moved or turned, in a pill
/// beside what is held, and for an arrow, the line it slides along.
struct GizmoReadout: View {
    var gizmo: PlacementGizmo
    var hold: GizmoHold
    var viewpoint: Viewpoint
    var model: DimensionalModel
    @Environment(\.lengthUnit) private var lengthUnit

    var body: some View {
        GeometryReader { geometry in
            let projection = viewpoint.screenProjection(in: geometry.size, model: model)
            let o = SIMD3<Float>(gizmo.origin), s = gizmo.unitsPerPoint(projection)
            ZStack {
                if case let .axis(index) = hold.handle {
                    let way = gizmo.way(index, projection)
                    if let a = Self.seen(o - way * (900 * s), projection), let b = Self.seen(o + way * (900 * s), projection) {
                        Path { $0.move(to: a); $0.addLine(to: b) }
                            .stroke(Self.axisColor(index).opacity(0.85), lineWidth: 1.5)
                    }
                }
                if let at = Self.seen(o + anchor(projection) * s, projection) {
                    pill.position(x: at.x + 34, y: at.y + 22)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private static func seen(_ q: SIMD3<Float>, _ projection: ScreenProjection) -> CGPoint? {
        projection.project(q).map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
    }

    static func axisColor(_ index: Int) -> Color {
        [Color(red: 0.9, green: 0.3, blue: 0.3), Color(red: 0.3, green: 0.75, blue: 0.35), Color(red: 0.3, green: 0.5, blue: 1)][index]
    }

    /// Where the pill goes from, in points from the gizmo's middle: beside
    /// what is held.
    private func anchor(_ projection: ScreenProjection) -> SIMD3<Float> {
        switch hold.handle {
        case let .axis(index):
            return gizmo.way(index, projection) * (PlacementGizmo.arrowStart + PlacementGizmo.arrowLength)
        case let .plane(index):
            let (u, v) = gizmo.plane(index, projection)
            return (u + v) * (PlacementGizmo.tileFrom + PlacementGizmo.tileSize)
        case let .turn(index):
            return gizmo.ringArrow(index, projection).middle
        case .free:
            return .zero
        }
    }

    /// What the pill says: how far along the arrow, how far across, or how
    /// far round.
    private var reading: (String, String) {
        let delta = hold.delta
        switch hold.handle {
        case let .axis(index):
            let way = SIMD3<Double>(gizmo.axes[index]) * Double(hold.start.heldFacing?[index] ?? 1)
            return (Self.number(lengthUnit.length(simd_dot(delta.position, way))), lengthUnit.symbol)
        case .plane, .free:
            return (Self.number(lengthUnit.length(simd_length(delta.position))), lengthUnit.symbol)
        case let .turn(index):
            let q = delta.rotation
            var degrees = 2 * acos(max(-1, min(1, q.real))) * 180 / .pi
            if degrees > 180 { degrees -= 360 }
            if simd_dot(q.imag, gizmo.axes[index]) < 0 { degrees = -degrees }
            return (Self.number(degrees), "°")
        }
    }

    private static func number(_ value: Double) -> String {
        (abs(value) < 0.005 ? 0 : value).formatted(.number.precision(.fractionLength(0...2)))
            .replacingOccurrences(of: "-", with: "−")
    }

    private var pill: some View {
        let (value, unit) = reading
        return HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(value).font(.system(size: 15, weight: .bold, design: .rounded))
            Text(unit).font(.system(size: 9, weight: .semibold))
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(HandleColor.swiftUI(HandleColor.lit), lineWidth: 2.5)
        )
        .fixedSize()
    }
}

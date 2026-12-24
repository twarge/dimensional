// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// Moving a thing by hand. Select something that stands somewhere of its own
// — a primitive, a Move, a part, an instance, a light or a detector, or a
// sketch once Move/Rotate is pressed for it — and a gizmo stands on it: an arrow along each of its axes, a tile in each of its
// planes, an arc round each axis, and a dot in the middle. An arrow slides
// it along its axis, a tile across its plane, an arc turns it about its
// axis through the middle, and the dot slides it across the screen. While
// the button is down the history is shown as it would be; the release puts
// it in the document as one step, as the inspector's Position, Axis and
// Angle would have it.
//
// A slide goes by steps and a turn by steps, of the sizes Drag Steps on the
// rail gives them (`GizmoStepsControl`): the size that suits the view and
// 5° until they are changed. A body, a part or an instance slid by a handle
// lines up with what is about it as one dragged by hand does (BodyDrag.swift),
// as far as the handle lets it go, which is before any step; and let go
// lined up, it offers the same mates. Option held, or Command as for every
// other drag, lets it go anywhere: no steps, and nothing lined up.
//
// A load that is a force has the same gizmo with only two of its arcs: it
// is aimed, not moved, and a turn about either line square to it is all
// there is to do (`PlacementGizmo.force`).

// Where such a thing stands, read and written, is `Feature.movablePlacement`
// (Standing.swift), which a drag on a solid uses too (BodyDrag.swift).

/// What of the gizmo a press took hold of. The number is the axis: the one
/// an arrow runs along, a tile is square to, or an arc turns about.
enum GizmoHandle: Hashable {
    case axis(Int), plane(Int), turn(Int), free
}

/// The gizmo on one thing: where it stands and which way its axes point,
/// in the document's coordinates, and how a move of it is said in the
/// thing's own placement.
struct PlacementGizmo: Equatable {
    var id: UUID
    /// Its middle, and its three axes, of unit length.
    var origin: SIMD3<Double>
    var axes: [SIMD3<Double>]
    /// The thing's own placement, and the frame that is given in.
    var placement: Placement
    var frame: Placement
    /// For a body picked whole, the body's first feature: the placement is
    /// then the body's own (`Feature.bodyPlacement`), which moves it and
    /// the sketches in it together, with nothing added to the history.
    var body: UUID?
    /// For a load that is a force: the force, in the document. The gizmo
    /// then aims it and moves nothing. Its first axis is the line the force
    /// acts along, out of the side of the faces its arrow is drawn on, and
    /// all there is to hold are the two arcs that turn that axis; the arrow
    /// between them only shows which way the force pushes.
    var force: SIMD3<Double>?

    /// Which way along each of its axes it shows itself, +1 or -1, while
    /// it is held: kept from the press, so that what is held does not turn
    /// round under the pointer. Nil otherwise: then whichever way faces the
    /// eye (see `facing`).
    var heldFacing: SIMD3<Float>?

    // Its measures, in points on screen.
    static let arrowStart: Float = 32
    static let arrowLength: Float = 26
    static let tileFrom: Float = 12
    static let tileSize: Float = 17
    /// How far out along the middle of its quarter each turning arrow sits.
    static let ringRadius: Float = 86
    /// How long a turning arrow is, and how much of a turn its track spans
    /// either side of it, in radians.
    static let ringArrow: Float = 28
    static let trackSpan: Float = 0.42
    /// How near a handle, in points, a press has to be to take hold of it.
    static let reach: Float = 10

    /// The thing's placement once it has been moved by `delta`, which is
    /// given in the document.
    func placement(after delta: Placement) -> Placement {
        frame.inverse.then(delta).then(frame).then(placement)
    }

    /// The gizmo once the thing has been moved by `delta`.
    func moved(by delta: Placement) -> PlacementGizmo {
        var moved = self
        moved.origin = delta.place(origin)
        moved.axes = axes.map { delta.rotation.act($0) }
        moved.placement = placement(after: delta)
        moved.force = force.map { delta.rotation.act($0) }
        return moved
    }

    // MARK: Its shapes, in the model's space

    /// The model's units in a point on screen, at its middle.
    func unitsPerPoint(_ projection: ScreenProjection) -> Float {
        1 / max(projection.pointsPerUnit(at: SIMD3<Float>(origin)), 1e-9)
    }

    private func axis(_ index: Int) -> SIMD3<Float> { SIMD3<Float>(axes[index]) }

    /// Toward the eye from its middle.
    func toEye(_ projection: ScreenProjection) -> SIMD3<Float> {
        projection.orthographicHalfHeight != nil
            ? -projection.forward : simd_normalize(projection.eye - SIMD3<Float>(origin))
    }

    /// Which way along each axis it shows itself: toward the eye, so that
    /// its arrows, tiles and turning arrows stand in the eighth of space
    /// on the viewer's side, and turn round as the view goes past an axis.
    func facing(_ projection: ScreenProjection) -> SIMD3<Float> {
        if let heldFacing { return heldFacing }
        let toEye = toEye(projection)
        var facing = SIMD3<Float>((0..<3).map { simd_dot(axis($0), toEye) < -1e-3 ? -1 : 1 })
        // A force's line is where it is, whichever side it is seen from.
        if force != nil { facing[0] = 1 }
        return facing
    }

    /// The way an arrow's head points: the way it shows itself, and for a
    /// force the way the force pushes, which may be back toward the middle.
    func arrowWay(_ index: Int, _ projection: ScreenProjection) -> SIMD3<Float> {
        if index == 0, let force, simd_length(force) > 0 { return SIMD3<Float>(simd_normalize(force)) }
        return way(index, projection)
    }

    /// An axis, the way it shows itself.
    func way(_ index: Int, _ projection: ScreenProjection) -> SIMD3<Float> {
        axis(index) * facing(projection)[index]
    }

    /// The two axes of the plane square to one, in turn, the ways they show.
    func plane(_ index: Int, _ projection: ScreenProjection) -> (SIMD3<Float>, SIMD3<Float>) {
        (way((index + 1) % 3, projection), way((index + 2) % 3, projection))
    }

    /// Where an arrow's line runs, from its foot to its head.
    func arrowLine(_ index: Int, _ projection: ScreenProjection) -> (SIMD3<Float>, SIMD3<Float>) {
        let s = unitsPerPoint(projection), o = SIMD3<Float>(origin), w = way(index, projection)
        return (o + w * (Self.arrowStart * s), o + w * ((Self.arrowStart + Self.arrowLength) * s))
    }

    /// The tile in the plane square to an axis, between the other two.
    func tile(_ index: Int, _ projection: ScreenProjection) -> [SIMD3<Float>] {
        let s = unitsPerPoint(projection), o = SIMD3<Float>(origin)
        let (u, v) = plane(index, projection)
        let a = Self.tileFrom * s, b = (Self.tileFrom + Self.tileSize) * s
        return [o + u * a + v * a, o + u * b + v * a, o + u * b + v * b, o + u * a + v * b]
    }

    /// The turning arrow round an axis: its middle, in points from the
    /// gizmo's, out along the middle of the quarter between the other two
    /// axes, and the way round it runs there.
    func ringArrow(_ index: Int, _ projection: ScreenProjection) -> (middle: SIMD3<Float>, along: SIMD3<Float>) {
        let (u, v) = plane(index, projection)
        let root2 = Float(2).squareRoot()
        return ((u + v) * (Self.ringRadius / root2), (v - u) / root2)
    }

    /// The track a turning arrow runs on: a stretch of its circle, in points
    /// from the gizmo's middle.
    func ringTrack(_ index: Int, _ projection: ScreenProjection) -> [SIMD3<Float>] {
        let (u, v) = plane(index, projection)
        return (0...16).map { k in
            let angle = Float.pi / 4 + Self.trackSpan * (Float(k) / 8 - 1)
            return (u * cos(angle) + v * sin(angle)) * Self.ringRadius
        }
    }

    /// How plainly a handle is seen, from 0 for one seen end on or edge on,
    /// which is not drawn and takes no press, to 1. An arrow fades as it
    /// comes to point at the eye; a tile or an arc as its plane comes to be
    /// seen edge on.
    func visibility(_ handle: GizmoHandle, _ projection: ScreenProjection) -> Double {
        let toEye = projection.orthographicHalfHeight != nil
            ? SIMD3<Double>(-projection.forward) : simd_normalize(SIMD3<Double>(projection.eye) - origin)
        func ramp(_ value: Double, _ from: Double, _ to: Double) -> Double { simd_clamp((value - from) / (to - from), 0, 1) }
        // A force has its arrow and the two arcs that turn it, and no more.
        if force != nil {
            switch handle {
            case .axis(0), .turn(1), .turn(2): break
            default: return 0
            }
        }
        switch handle {
        case let .axis(index):
            let facing = abs(simd_dot(axes[index], toEye))
            return ramp((1 - facing * facing).squareRoot(), 0.3, 0.5)
        case let .plane(index), let .turn(index):
            return ramp(abs(simd_dot(axes[index], toEye)), 0.2, 0.4)
        case .free:
            return 1
        }
    }

    // MARK: Taking hold

    /// What of it is under a point on screen, if anything.
    func handle(under point: CGPoint, _ projection: ScreenProjection) -> GizmoHandle? {
        let p = SIMD2<Float>(Float(point.x), Float(point.y))
        func seen(_ q: SIMD3<Float>) -> SIMD2<Float>? { projection.project(q) }
        func distance(to segment: (SIMD2<Float>, SIMD2<Float>)) -> Float {
            let (a, b) = segment, ab = b - a
            let t = simd_clamp(simd_dot(p - a, ab) / max(simd_length_squared(ab), 1e-9), 0, 1)
            return simd_distance(p, a + ab * t)
        }
        if force == nil, let middle = seen(SIMD3<Float>(origin)), simd_distance(p, middle) <= 9 { return .free }
        var best: (GizmoHandle, Float)?
        func offer(_ handle: GizmoHandle, _ d: Float) {
            if d <= Self.reach, d < (best?.1 ?? .infinity) { best = (handle, d) }
        }
        for index in 0..<3 {
            // A tile: inside it, or near its middle.
            let corners = tile(index, projection).compactMap(seen)
            if corners.count == 4, visibility(.plane(index), projection) > 0 {
                let path = Path { $0.addLines(corners.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }); $0.closeSubpath() }
                if path.contains(point) { offer(.plane(index), 0) }
                offer(.plane(index), simd_distance(p, corners.reduce(.zero, +) / 4) - 4)
            }
            // An arrow seen end on is no handle.
            let (foot, head) = arrowLine(index, projection)
            // Nor is a force's, which is only shown.
            if force == nil, let a = seen(foot), let b = seen(head), visibility(.axis(index), projection) > 0 {
                offer(.axis(index), distance(to: (a, b)))
            }
            guard visibility(.turn(index), projection) > 0 else { continue }
            let (middle, along) = ringArrow(index, projection)
            let o = SIMD3<Float>(origin), scale = unitsPerPoint(projection)
            if let a = seen(o + (middle - along * Self.ringArrow / 2) * scale),
               let b = seen(o + (middle + along * Self.ringArrow / 2) * scale) {
                offer(.turn(index), distance(to: (a, b)))
            }
        }
        return best?.0
    }

    /// The point the pointer's line of sight meets the plane through the
    /// middle square to `normal`, if it meets it at all.
    private func meet(_ ray: DimensionalRay, normal: SIMD3<Double>) -> SIMD3<Double>? {
        let origin = SIMD3<Double>(ray.origin), direction = SIMD3<Double>(ray.direction)
        let facing = simd_dot(direction, normal)
        guard abs(facing) > 1e-4 else { return nil }
        let t = simd_dot(self.origin - origin, normal) / facing
        return origin + direction * t
    }

    /// How far along an axis the pointer's line of sight passes nearest.
    private func along(_ ray: DimensionalRay, axis: SIMD3<Double>) -> Double? {
        let w = SIMD3<Double>(ray.origin) - origin, d = SIMD3<Double>(ray.direction)
        let b = simd_dot(axis, d), denominator = 1 - b * b
        guard denominator > 1e-6 else { return nil }
        return (simd_dot(axis, w) - b * simd_dot(d, w)) / denominator
    }

    /// What the pointer's line of sight says of a handle: a point the
    /// handle is held by, which a move of the pointer is measured from.
    func grip(_ handle: GizmoHandle, _ ray: DimensionalRay, _ projection: ScreenProjection) -> SIMD3<Double>? {
        switch handle {
        case let .axis(index): along(ray, axis: axes[index]).map { SIMD3($0, 0, 0) }
        case let .plane(index), let .turn(index): meet(ray, normal: axes[index])
        case .free: meet(ray, normal: SIMD3<Double>(-projection.forward))
        }
    }

    /// The axes a handle slides on: none for one that turns.
    func slideAxes(_ handle: GizmoHandle) -> [SIMD3<Double>] {
        switch handle {
        case let .axis(index): [axes[index]]
        case let .plane(index): [axes[(index + 1) % 3], axes[(index + 2) % 3]]
        case .free: axes
        case .turn: []
        }
    }

    /// What a handle that slides lets the thing do, and the point of the
    /// thing it is held by, for one held at `grip`: what lining it up is
    /// kept to (`HandleSlide`). Nil for one that turns.
    func slide(_ handle: GizmoHandle, heldAt grip: SIMD3<Double>, _ projection: ScreenProjection)
        -> (slide: HandleSlide, grip: SIMD3<Double>)? {
        switch handle {
        case let .axis(index): (.along(axes[index]), origin + axes[index] * grip.x)
        case let .plane(index): (.over(normal: axes[index]), grip)
        case .free: (.anywhere, grip)
        case .turn: nil
        }
    }

    /// The move, in the document, of a handle held at `grip` and now where
    /// the pointer's line of sight says. `step` is the size of the steps a
    /// slide goes by along each of its axes, and `turnStep` of those a turn
    /// goes by, in degrees, both counted from where it began; nil is none.
    func delta(
        _ handle: GizmoHandle, from grip: SIMD3<Double>, _ ray: DimensionalRay, _ projection: ScreenProjection,
        step: Double?, turnStep: Double?
    ) -> Placement? {
        guard let now = self.grip(handle, ray, projection) else { return nil }
        func slide(_ moved: SIMD3<Double>) -> Placement {
            let on = slideAxes(handle)
            return Placement(position: DragSteps.stepped(on.reduce(.zero) { $0 + $1 * simd_dot(moved, $1) }, along: on, by: step))
        }
        switch handle {
        case let .axis(index):
            return slide(axes[index] * (now.x - grip.x))
        case .plane, .free:
            return slide(now - grip)
        case let .turn(index):
            let u = axes[(index + 1) % 3], v = axes[(index + 2) % 3]
            func angle(_ q: SIMD3<Double>) -> Double { atan2(simd_dot(q - origin, v), simd_dot(q - origin, u)) }
            var turn = (angle(now) - angle(grip)) * 180 / .pi
            turn = (turn + 540).truncatingRemainder(dividingBy: 360) - 180
            turn = DragSteps.stepped(turn, by: turnStep)
            guard turn != 0 else { return .identity }
            let rotation = simd_quatd(angle: turn * .pi / 180, axis: axes[index])
            return Placement(position: origin - rotation.act(origin), rotation: rotation)
        }
    }

    /// Whether a move that was `before` and is now `after`, both on their
    /// steps, has come onto a mark worth telling the hand of: an eighth of
    /// a turn, or a rounder number than its steps along one of the axes it
    /// slides on, and where it began among them (see `DragSteps`).
    func landed(
        _ handle: GizmoHandle, from before: Placement, to after: Placement, _ projection: ScreenProjection
    ) -> Bool {
        switch handle {
        case let .turn(index):
            func degrees(_ move: Placement) -> Double {
                2 * atan2(simd_dot(move.rotation.imag, axes[index]), move.rotation.real) * 180 / .pi
            }
            return DragSteps.landed(from: degrees(before), to: degrees(after), on: 45)
        case .axis, .plane, .free:
            let mark = DragSteps.mark(unitsPerPoint: Double(unitsPerPoint(projection)))
            return axes.contains {
                DragSteps.landed(from: simd_dot(before.position, $0), to: simd_dot(after.position, $0), on: mark)
            }
        }
    }
}

/// A gizmo held by the pointer, between the press and the release.
struct GizmoHold {
    /// The gizmo as it was when the button went down.
    var start: PlacementGizmo
    var handle: GizmoHandle
    /// The history as it was, to go back to on Escape and to change on
    /// release.
    var base: DocumentContents
    var grip: SIMD3<Double>
    /// The move so far, in the document.
    var delta = Placement.identity
    /// The mates' ends as built at the press: what is held goes only where
    /// they allow, and what is held to it goes along.
    var geometry = MateGeometry()
    /// For a body, a part or an instance held by a handle that slides it:
    /// the hold a drag of the thing itself would have, by which it is
    /// lined up with what is about it and what it is lined up with is
    /// offered to be kept (BodyDrag.swift). Nil for anything else, and
    /// where there is nothing about it to line up with.
    var thing: ThingHold?
    /// For a body, a part or an instance, by any handle: what is drawn
    /// moved while it is held, with nothing built until it is let go, and
    /// the things as they stood at the press. Nil for anything else, which
    /// is built as it moves.
    var drawn: HeldDrawing?
    var known: Things?
    /// The move the handle asks for with nothing lined up, where the
    /// pointer last was.
    var free = Placement.identity
}

extension DocumentSession {
    /// The gizmo on the one thing selected, when that thing stands somewhere
    /// of its own and nothing else has the canvas.
    func placementGizmo(in contents: DocumentContents) -> PlacementGizmo? {
        // Not while a solid is being dragged: the gizmo would stand where
        // the thing was.
        guard editing == nil, tool == nil, planePick == nil, placedDecal == nil, !movesThing,
              referencePick == nil, selection.count == 1, let id = selection.first, let feature = contents.feature(id)
        else { return nil }
        // Held, it is where its handle has it. The hold is not observed:
        // whether there is one is what a view that asks this follows.
        let held = holdsGizmo ? gizmoHold : nil
        if bodySelection.contains(id), let body = contents.body(containing: id), body.isShown {
            return bodyGizmo(body, picked: id, in: contents)
        }
        if case let .structural(.load(load)) = feature.kind, case let .force(force) = load.kind {
            return loadGizmo(feature, force: force, in: contents)
        }
        guard let placement = feature.movablePlacement else { return nil }
        // A sketch is mostly selected to be built from, so its gizmo is up
        // only once Move/Rotate has asked for it.
        if feature.isSketch, movingSketch != id { return nil }
        if let held, held.start.id == id { return held.start.moved(by: held.delta) }
        var frame = contents.frame(of: id)
        // A sketch on a face or a datum is placed in the frame that gives it,
        // which is where its plane is now with its own placement taken off.
        if case let .sketch(sketch) = feature.kind, sketch.attachment != nil || sketch.datum != nil {
            frame = frame.then(plane(of: sketch, id: id)).then(placement.inverse)
        }
        let world = frame.then(placement)
        // In the middle of what it is drawn as; where it stands, if it is
        // drawn as nothing.
        let shown = feature.isPart ? contents.members(of: id).flatMap { evaluation.partIDs(of: $0) } : evaluation.partIDs(of: id)
        var bounds = DimensionalBounds()
        if !shown.isEmpty {
            let ids = Set(shown)
            for part in model.parts where ids.contains(part.id) && (!part.isSketch || feature.isSketch) {
                let box = drawnBox(of: part)
                if !box.isEmpty { bounds.expand(to: box.min); bounds.expand(to: box.max) }
            }
        }
        return PlacementGizmo(
            id: id,
            origin: bounds.isEmpty ? world.position : SIMD3<Double>(bounds.center),
            axes: [SIMD3<Double>(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)].map { world.rotation.act($0) },
            placement: placement, frame: frame
        )
    }

    /// The gizmo on a body picked whole: in the middle of its solid, along
    /// the body's own axes, moving the body in the part it is in.
    private func bodyGizmo(_ body: FeatureBody, picked id: UUID, in contents: DocumentContents) -> PlacementGizmo? {
        guard let base = contents.feature(body.base) else { return nil }
        if let hold = gizmoHold, hold.start.id == id { return hold.start.moved(by: hold.delta) }
        let placement = base.bodyPlacement ?? .identity
        let frame = contents.frames(withBodies: false)[body.base] ?? .identity
        let world = frame.then(placement)
        let ids = Set(evaluation.partIDs(of: id))
        var bounds = DimensionalBounds()
        for part in model.parts where ids.contains(part.id) && !part.isSketch {
            let box = drawnBox(of: part)
            if !box.isEmpty { bounds.expand(to: box.min); bounds.expand(to: box.max) }
        }
        return PlacementGizmo(
            id: id,
            origin: bounds.isEmpty ? world.position : SIMD3<Double>(bounds.center),
            axes: [SIMD3<Double>(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)].map { world.rotation.act($0) },
            placement: placement, frame: frame, body: body.base
        )
    }

    /// The box a part fills where it is drawn: where it stands, or where a
    /// drag let go has it until the build of that is in.
    private func drawnBox(of part: DimensionalPart) -> DimensionalBounds {
        let box = part.bounds
        return draggedParts[part.id].map { box.placed(by: $0) } ?? box
    }

    /// The gizmo on a load that is a force: two turning arrows that aim it,
    /// about the two lines square to it, with an arrow between them the way
    /// it pushes. It stands at the middle of the faces the load is on, on
    /// the side of them the force comes from or goes to.
    private func loadGizmo(_ feature: Feature, force: SIMD3<Double>, in contents: DocumentContents) -> PlacementGizmo? {
        if let hold = gizmoHold, hold.start.id == feature.id { return hold.start.moved(by: hold.delta) }
        let size = simd_length(force)
        guard size > 0 else { return nil }
        let push = force / size
        // The middle of its faces as they are drawn, and the way out of them.
        let faces = listedElements(of: feature, in: contents)
        var middle = SIMD3<Double>.zero, out = SIMD3<Double>.zero, count = 0.0
        for part in model.parts {
            let numbers = Set(faces.compactMap { element -> UInt32? in
                if element.objectID == part.id, case let .face(number) = element.element { UInt32(number) } else { nil }
            })
            guard !numbers.isEmpty else { continue }
            for vertex in part.mesh.vertices where numbers.contains(vertex.faceID) {
                middle += SIMD3<Double>(vertex.position)
                out += SIMD3<Double>(vertex.normal)
                count += 1
            }
        }
        if count > 0 {
            middle /= count
        } else {
            // With no faces yet, the middle of the part it is on.
            guard let on = feature.loadedOn, !on.isEmpty else { return nil }
            let ids = Set(on.flatMap { evaluation.partIDs(of: contents.body(containing: $0.part)?.tip ?? $0.part) })
            var bounds = DimensionalBounds()
            for drawn in model.parts where ids.contains(drawn.id) && !drawn.isSketch {
                for vertex in drawn.mesh.vertices { bounds.expand(to: vertex.position) }
            }
            guard !bounds.isEmpty else { return nil }
            middle = SIMD3<Double>(bounds.center)
        }
        // Pushing into its faces, the arrow comes at them from outside;
        // pulling, it leaves them.
        let line = simd_dot(push, out) > 1e-9 ? push : -push
        let across = simd_normalize(simd_cross(abs(push.z) < 0.9 ? SIMD3<Double>(0, 0, 1) : SIMD3(1, 0, 0), line))
        return PlacementGizmo(
            id: feature.id, origin: middle, axes: [line, across, simd_cross(line, across)],
            placement: .identity, frame: .identity, force: force
        )
    }

    /// Whether a click is on the gizmo, which keeps what it stands on
    /// selected.
    func gizmoClick(at point: CGPoint, in size: CGSize, contents: DocumentContents) -> Bool {
        guard let gizmo = placementGizmo(in: contents) else { return false }
        return gizmo.handle(under: point, viewpoint.screenProjection(in: size, model: model)) != nil
    }

    /// The pointer moved over the canvas: what of the gizmo it is over,
    /// which lights up.
    func gizmoHover(at point: CGPoint?, in size: CGSize, contents: DocumentContents) {
        var over: GizmoHandle?
        if let point, gizmoHold == nil, let gizmo = placementGizmo(in: contents) {
            over = gizmo.handle(under: point, viewpoint.screenProjection(in: size, model: model))
        }
        if over != gizmoHover { gizmoHover = over }
    }

    /// The button went down on the canvas. True when it took hold of the
    /// gizmo, which makes the drag that follows a move rather than an orbit
    /// or a lasso.
    func gizmoPress(at point: CGPoint, in size: CGSize, contents: DocumentContents) -> Bool {
        gizmoHold = nil
        guard let gizmo = placementGizmo(in: contents) else { return false }
        let projection = viewpoint.screenProjection(in: size, model: model)
        guard let handle = gizmo.handle(under: point, projection),
              let grip = gizmo.grip(handle, viewpoint.ray(through: point, in: size, model: model), projection)
        else { return false }
        var held = gizmo
        held.heldFacing = gizmo.facing(projection)
        var hold = GizmoHold(start: held, handle: handle, base: contents, grip: grip, geometry: evaluation.mates)
        // A thing slid by a handle lines up as one dragged by hand does.
        let known = contents.things
        if let thing = thing(movedBy: gizmo, known: known) {
            let followers = hold.geometry.isEmpty ? [] : contents.followers(of: thing, with: hold.geometry)
            hold.drawn = heldDrawing(of: thing, in: known.scope(of: thing), known: known, followers: followers)
            hold.known = known
            if let slide = gizmo.slide(handle, heldAt: grip, projection) {
                hold.thing = self.hold(
                    on: thing, in: known.scope(of: thing), contents: contents, known: known, geometry: hold.geometry,
                    grip: slide.grip, normal: SIMD3<Double>(-projection.forward), pressedAt: point
                )
                hold.thing?.isMoving = true
            }
        }
        gizmoHold = hold
        gizmoHover = nil
        // What the last thing dropped was lined up with is let go.
        mateOffer = nil
        if let thing = hold.thing { loadLandmarks(for: thing) }
        return true
    }

    /// The body, part or instance a gizmo moves, where it moves one as a
    /// drag of the thing itself would: a body picked whole by the body's
    /// placement, and a part, an instance or a primitive that is a body by
    /// itself by its own. Nil for a feature inside a body, a sketch, a
    /// light, a detector and a load, which are no things to line up or to
    /// hold by mates.
    private func thing(movedBy gizmo: PlacementGizmo, known: Things) -> Thing? {
        guard gizmo.force == nil else { return nil }
        let thing: Thing
        if let base = gizmo.body {
            thing = .body(base)
            guard !known.movesByOwnPlacement(thing) else { return nil }
        } else {
            guard let found = known.thing(of: gizmo.id), found.id == gizmo.id, known.movesByOwnPlacement(found) else { return nil }
            thing = found
        }
        return known.things(in: known.scope(of: thing)).contains(thing) ? thing : nil
    }

    /// The size of the steps a handle's slide goes by, in a view where a
    /// point on screen is `unitsPerPoint` of the model, and of those a turn
    /// goes by, in degrees, as Drag Steps has them: nil for none.
    func gizmoSteps(unitsPerPoint: Double) -> (slide: Double?, turn: Double?) {
        let defaults = UserDefaults.standard
        return (
            StepSize(stored: defaults.double(forKey: Preference.moveStep))
                .size(automatic: DragSteps.step(unitsPerPoint: unitsPerPoint)),
            StepSize(stored: defaults.double(forKey: Preference.turnStep)).size(automatic: DragSteps.turn)
        )
    }

    /// The history with the held thing where the pointer has it, as near
    /// as its mates allow, and what is held to it gone along.
    private func contents(of hold: GizmoHold) -> DocumentContents {
        var contents = hold.base
        if let force = hold.start.force {
            // A load is aimed: the same force, turned, to a figure that
            // reads as one.
            guard let index = contents.features.firstIndex(where: { $0.id == hold.start.id }),
                  case var .structural(.load(load)) = contents.features[index].kind else { return contents }
            let turned = hold.delta.rotation.act(force)
            load.kind = .force(SIMD3((0..<3).map { (turned[$0] * 1e4).rounded() / 1e4 + 0 }))
            contents.features[index].kind = .structural(.load(load))
            return contents
        }
        if let base = hold.start.body {
            guard let index = contents.features.firstIndex(where: { $0.id == base }) else { return contents }
            let placed = hold.start.placement(after: hold.delta)
            contents.features[index].bodyPlacement = placed.isIdentity ? nil : placed
        } else {
            guard let index = contents.features.firstIndex(where: { $0.id == hold.start.id }) else { return contents }
            let placed = hold.start.placement(after: hold.delta)
            if case var .move(move) = contents.features[index].kind {
                // A turn is about the middle of the solid, where its
                // handles are, as it stood before it was moved: that is
                // written, with how far it then slides.
                let middle = hold.start.placement.inverse.place(hold.start.frame.inverse.place(hold.start.origin))
                move.motion.set(placed, about: middle)
                contents.features[index].kind = .move(move)
            } else {
                contents.features[index].setMovablePlacement(placed)
            }
        }
        if !hold.geometry.isEmpty { contents.settle(since: hold.base, with: hold.geometry) }
        return contents
    }

    /// The move a held handle asks for where the pointer's line of sight
    /// is, and what that lines the thing up with. With `snaps`, a thing
    /// slid by a handle goes into line with what it is near, as far as the
    /// handle lets it go; what that leaves free, and anything with nothing
    /// near, goes by the steps Drag Steps gives. Without, it goes where
    /// the pointer says and no further.
    private func move(
        of hold: inout GizmoHold, _ ray: DimensionalRay, _ projection: ScreenProjection, in size: CGSize, snaps: Bool,
        ended: Bool
    ) -> (delta: Placement, lined: [Snap])? {
        let gizmo = hold.start
        let steps = snaps ? gizmoSteps(unitsPerPoint: Double(gizmo.unitsPerPoint(projection))) : (slide: nil, turn: nil)
        guard let stepped = gizmo.delta(hold.handle, from: hold.grip, ray, projection, step: steps.slide, turnStep: steps.turn)
        else { return nil }
        hold.free = stepped
        // Let go anywhere, a lining up still on its way is not taken.
        if !snaps { dropSnaps() }
        guard snaps, let thing = hold.thing, let slide = gizmo.slide(hold.handle, heldAt: hold.grip, projection),
              let asked = gizmo.delta(hold.handle, from: hold.grip, ray, projection, step: nil, turnStep: nil),
              // A handle off to one side of the thing has no face under it
              // to land on: only the dot in its middle has.
              let ask = snapAsk(
                  thing, seed: asked, ray: ray, in: size, handle: slide.slide.conditions(holding: slide.grip),
                  lands: hold.handle == .free
              )
        else { return (stepped, []) }
        // Lined up, it is where that puts it, and on its steps only along
        // what the lining up has left it free to slide in.
        let handle = hold.handle
        func lining(_ result: SnapResult) -> (delta: Placement, lined: [Snap])? {
            guard !result.snaps.isEmpty else { return nil }
            let position = DragSteps.stepped(
                result.move.position, along: gizmo.slideAxes(handle), by: steps.slide, free: result.freedom.slides
            )
            return (Placement(position: position), result.snaps)
        }
        // Let go, it is lined up where it is let go, at once; while it
        // moves, in the background.
        if ended {
            dropSnaps()
            return lining(ask.run().0) ?? (stepped, [])
        }
        let id = thing.id
        snapLater(ask) { [weak self] result, over, latest in
            guard let self, var current = gizmoHold, let held = current.thing, held.id == id else { return }
            if let over, held.others[over] == nil { loadLandmarks(for: held, also: [over]) }
            guard latest else { return }
            if let (delta, lined) = lining(result) {
                show(delta, lined: lined, in: &current, projection: projection, snaps: true)
                current.thing?.snappedAt = CACurrentMediaTime()
            } else if held.snaps.isEmpty == false {
                show(current.free, lined: [], in: &current, projection: projection, snaps: true)
            } else {
                return
            }
            gizmoHold = current
        }
        // What it is lined up with holds it a moment, until the lining up
        // for where the pointer is now comes in.
        if !thing.snaps.isEmpty, CACurrentMediaTime() - thing.snappedAt <= Self.snapPatience { return (hold.delta, thing.snaps) }
        return (stepped, [])
    }

    /// The pointer moved with the gizmo held. `snaps` is off while a key
    /// that lets it go anywhere is down; `keeps` is on at a release with
    /// the key that keeps what it is lined up with, unasked, down.
    func gizmoDrag(to point: CGPoint, in size: CGSize, ended: Bool, snaps: Bool, keeps: Bool = false) {
        guard var hold = gizmoHold else { return }
        let aimsLoad = hold.start.force != nil
        let projection = viewpoint.screenProjection(in: size, model: model)
        let ray = viewpoint.ray(through: point, in: size, model: model)
        if let (delta, lined) = move(of: &hold, ray, projection, in: size, snaps: snaps, ended: ended) {
            show(delta, lined: lined, in: &hold, projection: projection, snaps: snaps)
        }
        gizmoHold = hold
        guard ended else { return }
        gizmoHold = nil
        guard !hold.delta.isIdentity else {
            draggedParts = [:]
            return
        }
        var changed = contents(of: hold)
        let turned = if case .turn = hold.handle { true } else { false }
        var action = aimsLoad ? "Aim Load" : (turned ? "Rotate" : "Move") + (hold.start.body == nil ? "" : " Body")
        // What it is lined up with, to be kept: asked of the user, unless
        // the key that keeps it unasked is down. As for a thing dropped by
        // hand (`thingDrag`).
        var offer = hold.thing.flatMap { $0.snaps.isEmpty ? nil : mateOffer(for: $0) }
        if keeps, let kept = offer, kept.items.contains(where: { $0.isTicked && $0.mate != nil }) {
            kept.add(to: &changed)
            action = kept.action
            offer = nil
        }
        var took = false
        adoptsNewFeatures = false
        commit?(action) { document in
            // Only in the history the drag started from.
            guard document == hold.base else { return }
            document = changed
            took = true
        }
        adoptsNewFeatures = true
        guard took else {
            draggedParts = [:]
            if !aimsLoad { preview(hold.base) }
            return
        }
        if hold.drawn != nil { keepDraggedUntilBuilt(changed) }
        mateOffer = offer
    }

    /// Puts what the handle holds where `delta` has it, lined up with
    /// `lined`: a body, a part or an instance drawn moved by the canvas,
    /// anything else built there.
    private func show(
        _ delta: Placement, lined found: [Snap], in hold: inout GizmoHold, projection: ScreenProjection, snaps: Bool
    ) {
        var lined = found
        let was = hold.thing?.snaps ?? []
        guard delta != hold.delta || lined != was else { return }
        let moved = delta != hold.delta
        // Among the steps it stops on, the round ones are felt.
        if snaps, lined.isEmpty, hold.start.landed(hold.handle, from: hold.delta, to: delta, projection) {
            Haptics.detent()
        }
        hold.delta = delta
        hold.thing?.delta = delta
        // A load's study is not solved again at every step of the turn:
        // the gizmo's own arrow shows where it points until it is let go.
        let aimsLoad = hold.start.force != nil
        if moved, !aimsLoad {
            // Where its mates will not have it there, it is lined up with
            // nothing: they have put it somewhere else.
            let settles = !hold.geometry.isEmpty
            if !lined.isEmpty, hold.thing?.kept.isEmpty == false, !stands(hold, in: contents(of: hold)) { lined = [] }
            if let drawn = hold.drawn, let known = hold.known {
                let held = hold
                showHeld(drawn, by: delta, known: known, settled: settles) { contents(of: held) }
            } else {
                preview(contents(of: hold))
            }
        }
        // Coming into line with something it was not in line with is felt;
        // leaving it is not.
        if lined.contains(where: { snap in !was.contains { $0.isSame(as: snap) } }) { Haptics.alignment() }
        hold.thing?.snaps = lined
    }

    /// Whether what a held handle moves stands, in `contents`, where the
    /// handle put it: not where its mates have put it instead.
    private func stands(_ hold: GizmoHold, in contents: DocumentContents) -> Bool {
        guard let feature = contents.feature(hold.start.body ?? hold.start.id) else { return false }
        let asked = hold.start.placement(after: hold.delta)
        let stands = (hold.start.body == nil ? feature.movablePlacement : feature.bodyPlacement) ?? .identity
        let turn = asked.rotation.inverse * stands.rotation
        return simd_distance(asked.position, stands.position) < 1e-6 && abs(abs(turn.real) - 1) < 1e-9
    }

    /// Escape with the gizmo held: what it moved goes back, and the rest of
    /// the drag moves nothing. True when it was held.
    func cancelGizmoDrag() -> Bool {
        guard let hold = gizmoHold else { return false }
        gizmoHold = nil
        dropSnaps()
        if hold.drawn != nil {
            draggedParts = [:]
        } else if !hold.delta.isIdentity, hold.start.force == nil {
            preview(hold.base)
        }
        return true
    }
}

extension DocumentView {
    /// Whether a key that lets a handle of the gizmo go anywhere is down:
    /// Option, or Command, which is the one for every other drag
    /// (`dragsFreely`). No steps, and nothing lined up, while it is.
    static var gizmoDragsFreely: Bool {
        #if os(macOS)
        !NSEvent.modifierFlags.intersection([.option, .command]).isEmpty
        #else
        false
        #endif
    }
}

/// The sizes of the steps the gizmo's handles go by: what Drag Steps on
/// the rail pops out while the gizmo is up. A slide goes by the distance
/// and a turn by the angle, both counted from where the drag began, and
/// both are kept for every drag after (`Preference.moveStep`,
/// `Preference.turnStep`). What is typed into the inspector's Position and
/// Angle is as typed, whatever these say.
struct GizmoStepsControl: View {
    @AppStorage(Preference.moveStep) private var moveStep = 0.0
    @AppStorage(Preference.turnStep) private var turnStep = 0.0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Drag Steps").font(.headline)
            GizmoStepRow(
                title: "Distance", unit: " mm", stored: $moveStep, sizes: [0.1, 0.5, 1, 5, 10, 25],
                automatic: "Automatic", usual: 1
            )
            GizmoStepRow(
                title: "Angle", unit: "\u{B0}", stored: $turnStep, sizes: [1, 5, 10, 15, 30, 45, 90],
                automatic: nil, usual: DragSteps.turn
            )
            Text(
                "A handle slides and turns in whole steps from where it started. Something to line up with comes "
                    + "before a step. Hold Option to move freely."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 320)
    }
}

/// One of the two sizes: a list of the usual ones, with none and one typed.
private struct GizmoStepRow: View {
    var title: String
    var unit: String
    /// As `StepSize` keeps it.
    @Binding var stored: Double
    var sizes: [Double]
    /// What the size that suits the view is called, where there is one;
    /// where there is not, zero kept is `usual`.
    var automatic: String?
    var usual: Double
    /// Whether a size is being typed, which one of the list's own may be.
    @State private var types = false

    private enum Choice: Hashable { case automatic, off, size(Double), other }

    private var choice: Choice {
        if types { return .other }
        if stored < 0 { return .off }
        if stored == 0 { return automatic == nil ? .size(usual) : .automatic }
        return sizes.contains(stored) ? .size(stored) : .other
    }

    private func choose(_ choice: Choice) {
        types = choice == .other
        switch choice {
        case .automatic: stored = 0
        case .off: stored = -1
        case let .size(size): stored = size
        case .other: if stored <= 0 { stored = usual }
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title).fixedSize()
            Spacer(minLength: 8)
            if choice == .other {
                TextField(title, value: Binding(
                    get: { stored > 0 ? stored : usual },
                    // Zero and less are no size to step by.
                    set: { if $0 > 0 { stored = $0 } }
                ), format: .number)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                    .accessibilityLabel("\(title) step")
                    // It stays until a size is picked from the list, and
                    // does not go as soon as what is typed is one of them.
                    .onAppear { types = true }
                Text(unit.trimmingCharacters(in: .whitespaces)).foregroundStyle(.secondary)
            }
            Picker(title, selection: Binding(get: { choice }, set: choose)) {
                if let automatic { Text(automatic).tag(Choice.automatic) }
                ForEach(sizes, id: \.self) { size in
                    Text(size.formatted(.number.precision(.fractionLength(0...2))) + unit).tag(Choice.size(size))
                }
                Divider()
                Text("Other\u{2026}").tag(Choice.other)
                Text("Off").tag(Choice.off)
            }
            .labelsHidden()
            .fixedSize()
        }
    }
}

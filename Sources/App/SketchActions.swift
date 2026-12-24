// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

/// The three planes a sketch can be started on.
enum PrincipalPlane: String, CaseIterable, Identifiable {
    case xy, xz, yz

    var id: String { rawValue }
    var title: String { "\(rawValue.uppercased()) Plane" }

    /// The sketch's X and Y along the plane's two axes, in that order, as
    /// FreeCAD places them.
    var placement: Placement {
        switch self {
        case .xy: Placement()
        case .xz: Placement(axis: SIMD3(1, 0, 0), angle: 90)
        case .yz: Placement(axis: SIMD3(1, 1, 1), angle: 120)
        }
    }
}

/// Geometry being dragged: what was grabbed, the sketch as it was, and where
/// the pointer last was.
struct SketchDrag {
    var element: SketchElement
    var from: Feature.Sketch
    var last: SIMD2<Double>
    var moved = false
    /// A point a spline goes through, grabbed rather than `element`.
    var through: Int?
    /// A dimension's number, grabbed rather than `element`: which
    /// constraint, and from the pointer to where the number then goes.
    var label: (constraint: Int, base: SIMD2<Double>, grip: SIMD2<Double>)?
    /// How near what is dragged has to come to something to be caught by
    /// it, in the sketch's own lengths: the press's reach.
    var reach = 0.0
    /// What has caught it, which letting go here joins it to.
    var caught: SketchConnection?
}

// Drawing into a sketch: what the canvas's clicks, the bar's buttons and the
// keyboard do while one is open. Every change is made to the sketch as a
// value, solved, and only then written into the history as one step — so a
// constraint the solver refuses leaves nothing behind, undo included.
//
// On the session rather than the window's view, with the history reached
// through `commit`: a script can then drive the editor exactly as the window
// does (see `SnapshotLauncher`).
extension DocumentSession {
    /// Makes a sketch on a plane and opens it for drawing.
    ///
    /// On a face, `placement` is the face's plane as it stands in the
    /// document, and the sketch goes into the part the face's solid is in,
    /// in that part's coordinates, so that what is swept from it onto the
    /// solid is built where the solid is. Where the face has a name the
    /// sketch is attached to it, and follows it when the solid changes: its
    /// plane is then the one `Placement.sketchPlane` makes of the face in
    /// the part's coordinates, which is what building the history gives it.
    /// Otherwise `placement` is a plane of the active part, or of the
    /// document when none is active.
    func newSketch(on placement: Placement, host: UUID? = nil) {
        let contents = current
        let home = host.map { contents.partOf[$0] } ?? activePart(in: contents)
        let frame = home.flatMap { contents.partFrames[$0] } ?? .identity
        var sketch = Feature.Sketch()
        sketch.plane = host == nil ? placement : frame.inverse.then(placement)
        if host != nil, let face = pickedFaceName {
            sketch.attachment = Feature.Sketch.Attachment(face: face)
            sketch.plane = .sketchPlane(
                through: frame.inverse.place(placement.position), normal: frame.inverse.rotation.act(placement.zAxis)
            )
        }
        var made: Feature?
        adoptsNewFeatures = false
        let body = bodyForNewSketch(on: host, home: home, in: contents)
        commit?("New Sketch") { contents in
            made = contents.add(.sketch(sketch), named: "Sketch")
            contents.features[contents.features.count - 1].container = home
            made?.container = home
            contents.putLastSketch(in: body)
        }
        adoptsNewFeatures = true
        guard let made else { return }
        subSelection = []
        if let host { sketchHosts[made.id] = host }
        beginSketch(made.id, label: made.label, sketch: sketch, frame: frame)
    }

    /// The body a sketch made now is drawn in, by the feature the body
    /// starts from: the one whose face, origin or datum it is on, and
    /// otherwise the active one. None while the next extrusion is to start
    /// a body of its own, where what it is on is in no body that the list
    /// shows, or where the body is in another part than the sketch.
    func bodyForNewSketch(on owner: UUID?, home: UUID?, in contents: DocumentContents) -> UUID? {
        guard !startsNewBody else { return nil }
        let base: UUID?
        if let owner, let body = contents.body(containing: owner) ?? contents.bodyMembership[owner].flatMap(contents.body(containing:)) {
            base = body.isShown ? body.base : nil
        } else {
            base = activeBody(in: contents)
        }
        guard let base, contents.body(containing: base)?.isShown == true, contents.partOf[base] == home else { return nil }
        return base
    }

    /// The solid whose face is selected, which a sketch started there is
    /// later extruded onto.
    var pickedHost: UUID? {
        subSelection.first.flatMap { feature(ofPart: $0.objectID) }
    }

    /// The one face selected, said so that a sketch can hold on to it: a
    /// face of a solid this history made, not of an import whose faces
    /// have no names.
    var pickedFaceName: FaceReference? {
        guard subSelection.count == 1, let picked = subSelection.first, case let .face(number) = picked.element,
              let target = feature(ofPart: picked.objectID), let topology = state(of: target)?.topology
        else { return nil }
        return topology.reference(toFace: number)
    }

    /// Where a sketch's plane is in its part: for one attached to a face,
    /// where the face has it as the history was last built.
    func plane(of sketch: Feature.Sketch, id: UUID) -> Placement {
        evaluation.plane(of: sketch, id: id)
    }

    /// The history was built again: a sketch being edited is drawn on
    /// wherever its plane now is, whether a face it is attached to moved
    /// or its own placement was changed, in the inspector say. The view
    /// goes with it, so that the sketch stays where it was on the screen:
    /// moved as the plane moved, and, if it was looking at the plane
    /// square on, turned to look at it square on again.
    func followSketchPlane() {
        guard let editing, let feature = built.feature(editing.featureID),
              case let .sketch(sketch) = feature.kind else { return }
        let now = built.frame(of: feature.id).then(plane(of: sketch, id: feature.id)).drawnPlane
        let was = editing.plane
        guard now != was else { return }
        self.editing?.plane = now
        var goal = viewGoal ?? viewpoint
        let squareOn = simd_dot(goal.direction, was.normal) > 0.999
        if let target = goal.target {
            let from = target - was.origin
            goal.target = now.origin + now.xAxis * simd_dot(from, was.xAxis) + now.yAxis * simd_dot(from, was.yAxis)
                + now.normal * simd_dot(from, was.normal)
        }
        if squareOn { goal.align(to: now) }
        if goal != viewpoint { glide(to: goal, duration: Self.turnDuration) }
    }

    /// Attaches a sketch to the flat face selected, so that it follows it:
    /// Move to Face on the rail, Attach to Selected Face in the inspector.
    /// A face made later in the history takes the sketch, and what is built
    /// from it, after it (`DocumentContents.putSketch`).
    func attachSketch(_ id: UUID, action: String = "Attach Sketch") {
        guard let face = pickedFaceName, pickedPlane != nil else { return }
        if let refused = whyNotOnFace(id) {
            status = refused
            return
        }
        commit?(action) { contents in contents.putSketch(id, on: face) }
        subSelection = []
        selection = [id]
    }

    /// Why the sketch `id` cannot go on the face picked; nil when it can.
    func whyNotOnFace(_ id: UUID) -> String? {
        guard let face = pickedFaceName else { return "Pick a flat face of a solid made here." }
        guard pickedPlane != nil else { return "The face picked is not flat." }
        var trial = current
        return trial.putSketch(id, on: face)
    }

    /// Lets a sketch go of its face: it stays on the plane the face last
    /// gave it, and no longer follows.
    func detachSketch(_ id: UUID) {
        let stood = state(of: id)?.plane
        commit?("Detach Sketch") { contents in
            guard let index = contents.features.firstIndex(where: { $0.id == id }),
                  case var .sketch(sketch) = contents.features[index].kind,
                  sketch.attachment != nil || sketch.datum != nil else { return }
            sketch.attachment = nil
            sketch.datum = nil
            if let stood { sketch.plane = stood }
            contents.features[index].kind = .sketch(sketch)
        }
    }

    func editSketch(_ feature: Feature) {
        guard case let .sketch(sketch) = feature.kind else { return }
        activateBody(of: feature.id, in: current)
        beginSketch(feature.id, label: feature.label, sketch: sketch)
    }

    /// The document changed under the editor: an undo, or the inspector.
    func followSketch(in contents: DocumentContents) {
        guard let editing, dragging == nil else { return }
        guard let feature = contents.feature(editing.featureID), case let .sketch(sketch) = feature.kind else {
            finishSketch()
            return
        }
        // A mirror or a pattern being set up was set up on the sketch as it
        // was; it goes with that.
        if editing.patternEdit != nil {
            self.editing?.patternEdit = nil
            self.editing?.selected = []
        }
        // Turned over by an undo or a redo of Flip Sides: it turns, and the
        // view with it, as flipping it did.
        if let was = working, was.isFlipped != sketch.isFlipped, was.attachment?.face == sketch.attachment?.face,
           was.datum?.datum == sketch.datum?.datum {
            turnOver(editing.featureID, from: was, to: sketch)
        }
        take(sketch)
    }

    /// Changes the sketch being edited, as one undoable step. False, with
    /// the reason left for the bar to show, when the change was refused.
    @discardableResult
    func changeSketch(_ action: String, _ change: (inout Feature.Sketch) throws -> Void) -> Bool {
        // A mirror or a pattern being set up is finished by whatever is
        // done to the sketch next.
        if editing?.patternEdit != nil { finishSketchPattern() }
        guard let editing, var sketch = working else { return false }
        do {
            try change(&sketch)
        } catch {
            sketchFailure = error.localizedDescription
            return false
        }
        sketch.forgetBrokenShapes()
        sketchFailure = nil
        writeSketch(sketch, to: editing.featureID, action: action)
        return true
    }

    /// Puts a sketch into the history as one step, and takes it in here.
    func writeSketch(_ sketch: Feature.Sketch, to id: UUID, action: String) {
        commit?(action) { contents in
            guard let index = contents.features.firstIndex(where: { $0.id == id }),
                  contents.features[index].kind != .sketch(sketch) else { return }
            contents.features[index].kind = .sketch(sketch)
        }
        take(sketch)
    }

    /// The plane of the one face selected, when it is flat: where a sketch
    /// started on that face goes.
    ///
    /// Its origin is the model's own origin dropped onto the face, and its X
    /// runs level, so what is drawn there is measured from the same place as
    /// the solid it is drawn on. `newSketch` attaches the sketch to the face
    /// when the face has a name; a face without one only places it, and it
    /// then stays where the face was if the solid later changes.
    var pickedPlane: Placement? {
        guard subSelection.count == 1, let picked = subSelection.first, case let .face(number) = picked.element,
              let part = model.parts.first(where: { $0.id == picked.objectID })
        else { return nil }
        let corners = part.mesh.vertices.filter { $0.faceID == UInt32(number) }
        guard let first = corners.first, simd_length(first.normal) > 0.5 else { return nil }
        let normal = simd_normalize(SIMD3<Double>(first.normal))
        // Flat means every point of it faces the same way.
        guard corners.allSatisfy({ simd_dot(SIMD3<Double>($0.normal), normal) > 1 - 1e-5 }) else { return nil }

        let onFace = SIMD3<Double>(first.position)
        let origin = normal * simd_dot(onFace, normal)
        let up = SIMD3<Double>(0, 0, 1)
        let x: SIMD3<Double> = abs(simd_dot(normal, up)) > 0.999
            ? SIMD3(1, 0, 0)
            : simd_normalize(simd_cross(up, normal))
        let y = simd_cross(normal, x)
        return Placement(position: origin, rotation: simd_quatd(simd_double3x3(columns: (x, y, normal))))
    }

    // MARK: Projecting

    /// `sketch` with what it projects of the model put where the history
    /// last built has it (see `Feature.Sketch.caughtUp`).
    func caughtUp(_ sketch: Feature.Sketch, id: UUID) -> Feature.Sketch {
        sketch.caughtUp(with: state(of: id)?.sketch)
    }

    /// The history was built again: what the sketch being edited projects
    /// is drawn wherever the model now has it.
    func followProjections() {
        guard let editing, dragging == nil, let sketch = working else { return }
        let caught = caughtUp(sketch, id: editing.featureID)
        if caught != sketch { take(caught) }
    }

    /// A click with the project tool, on `picked` of the model: the edge
    /// goes into the sketch as construction geometry that follows it — or
    /// the corner at its end, where the click on the sketch's plane, at
    /// `point`, is near that end. Only what is named after the faces the
    /// features before the sketch made can be followed; anything else is
    /// refused, with the reason for the bar.
    func projectClick(_ picked: DimensionalSubElement?, at point: SIMD2<Double>?, tolerance: Double) {
        guard let editing, editing.tool == .project else { return }
        guard let picked, case let .edge(number) = picked.element,
              let target = feature(ofPart: picked.objectID), let topology = state(of: target)?.topology,
              topology.edges.indices.contains(number - 1)
        else {
            sketchFailure = "Click an edge of the model."
            return
        }
        let id = editing.featureID
        guard let stored = built.feature(id), case let .sketch(sketch) = stored.kind else { return }
        // A corner, where the click is by one end of the edge as the
        // sketch's plane has it.
        var projection: SketchProjection?
        if let point {
            let frame = built.frame(of: target)
            let joined = Set(topology.edges[number - 1].faces)
            let ends = topology.vertices.indices.filter { joined.isSubset(of: topology.vertices[$0].faces) }
            func flat(_ at: SIMD3<Double>) -> SIMD2<Double> {
                let offset = SIMD3<Float>(frame.place(at)) - editing.plane.origin
                return SIMD2(Double(simd_dot(offset, editing.plane.xAxis)), Double(simd_dot(offset, editing.plane.yAxis)))
            }
            let nearest = ends.min { simd_distance(flat(topology.vertices[$0].at), point) < simd_distance(flat(topology.vertices[$1].at), point) }
            if let nearest, simd_distance(flat(topology.vertices[nearest].at), point) <= tolerance * 1.5 {
                projection = topology.reference(toVertex: nearest + 1).map { .vertex($0) }
            }
        }
        guard let projection = projection ?? topology.edgeReference(number).map({ .edge($0) }) else {
            sketchFailure = "That edge is between faces with no names, so the sketch could not follow it."
            return
        }
        if sketch.geometry.contains(where: { $0.projection == projection }) {
            sketchFailure = "The sketch already projects that."
            return
        }
        let plane = plane(of: sketch, id: id)
        let document = built
        Task {
            guard let piece = await evaluator.placing(projection, inSketch: id, on: plane, of: document) else {
                sketchFailure = "That is not on anything made before this sketch, or lies flat into nothing it can hold."
                return
            }
            guard self.editing?.featureID == id else { return }
            changeSketch("Project") { $0.add(projection: projection, at: piece) }
        }
    }

    // MARK: Dragging

    /// How far from a point a press takes hold of it: as far again where it is
    /// a finger that does. `tolerance` itself is also what a dimension's
    /// number is laid out by, and is left as it is.
    private static func pressReach(_ tolerance: Double) -> Double { isPhone ? 2 * tolerance : tolerance }

    /// Whether a finger here takes hold of a point of the sketch or a
    /// dimension's number, as `sketchPress` would. A line or a curve under it
    /// is left alone, since a finger sliding the view lands on those too.
    func sketchHolds(at point: SIMD2<Double>, tolerance: Double) -> Bool {
        guard var editing, !editing.tool.draws, editing.patternEdit == nil, editing.tool != .erase else { return false }
        editing.snapDistance = tolerance
        if editing.dimension(at: point) != nil { return true }
        guard editing.tool != .dimension,
              let hit = SketchHitTest.element(at: point, in: editing.geometry, tolerance: Self.pressReach(tolerance))
        else { return false }
        return hit.point != .curve && !hit.isFixedReference
    }

    /// The button went down on the sketch with the select tool. True when it
    /// landed on something that can move, which makes the drag that follows
    /// a move rather than a turn of the camera.
    func sketchPress(at point: SIMD2<Double>, tolerance: Double) -> Bool {
        guard var editing, !editing.tool.draws, editing.patternEdit == nil, let sketch = working else { return false }
        // A dimension's number first: it is drawn over everything else.
        editing.snapDistance = tolerance
        if editing.tool == .erase {
            self.editing = editing
            eraserPress(at: point)
            return true
        }
        if let (constraint, layout) = editing.dimension(at: point) {
            dragging = SketchDrag(
                element: .origin, from: sketch, last: point,
                label: (constraint.id, layout.base, layout.label - point)
            )
            return true
        }
        // The Dimension tool moves numbers and nothing else: a press on
        // geometry is a pick.
        if editing.tool == .dimension { return false }
        let reach = Self.pressReach(tolerance)
        // A spline's own points first: they lie on the curve, which would
        // otherwise be what the press found. A B-spline's poles are points
        // of the sketch's own, which the press finds and the solver drags.
        for piece in editing.geometry where piece.kind == .spline {
            if let index = piece.loosePoints.first(where: { simd_distance(piece.handles[$0], point) <= reach }) {
                dragging = SketchDrag(element: .curve(piece.id), from: sketch, last: point, through: index)
                return true
            }
        }
        guard let hit = SketchHitTest.element(at: point, in: editing.geometry, tolerance: reach),
              !hit.isFixedReference
        else { return false }
        dragging = SketchDrag(element: hit, from: sketch, last: point, reach: tolerance)
        return true
    }

    /// The equation typed for a spline on the canvas; nil when the typing
    /// was given up. Returns why the sketch cannot take it, leaving the
    /// field open to change it, or nil once it is in the sketch.
    func finishEquationEdit(_ typed: String?) -> String? {
        guard let curve = editing?.editingEquation else { return nil }
        let text = typed?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !text.isEmpty, text != editing?.equation(on: curve)?.equation?.text else {
            editing?.editingEquation = nil
            return nil
        }
        guard var sketch = working else { return nil }
        do {
            try sketch.setEquation(text, on: curve)
        } catch {
            return error.localizedDescription
        }
        editing?.editingEquation = nil
        if changeSketch("Equation", { $0 = sketch }) { editing?.selected = [] }
        return nil
    }

    /// The number typed over a dimension on the canvas, in the unit shown;
    /// nil when the typing was given up. A value the solver refuses leaves
    /// the sketch as it was, with the reason for the bar to show.
    func finishDimensionEdit(_ typed: Calculator.Entry?) {
        guard let id = editing?.editingDimension else { return }
        editing?.editingDimension = nil
        guard let typed, let constraint = editing?.constraints.first(where: { $0.id == id }) else { return }
        let value = constraint.datum(fromDisplay: typed.value)
        let isNew = abs(value - constraint.value) > 1e-12
        // What it may be out by is as typed: none when none was.
        let tolerance = constraint.tolerance(fromDisplay: typed.tolerance)
        guard isNew || typed.formula != constraint.formula || tolerance != constraint.tolerance?.written else { return }
        if !constraint.isAngle, !["DistanceX", "DistanceY"].contains(constraint.type), value <= 0 {
            sketchFailure = "A dimension has to be more than zero."
            return
        }
        changeSketch("Change Dimension") {
            if isNew { try $0.setDatum(value, constraint: id) }
            $0.setFormula(typed.formula, constraint: id)
            $0.setTolerance(tolerance, constraint: id)
        }
    }

    /// Selects the pieces of the sketch that lie wholly inside an outline
    /// drawn round them, in the sketch's coordinates.
    func sketchLasso(_ outline: [SIMD2<Double>], extending: Bool) {
        guard var editing, outline.count > 2 else { return }
        func isInside(_ point: SIMD2<Double>) -> Bool {
            var inside = false
            var previous = outline[outline.count - 1]
            for corner in outline {
                if (corner.y > point.y) != (previous.y > point.y),
                   point.x < (previous.x - corner.x) * (point.y - corner.y) / (previous.y - corner.y) + corner.x {
                    inside.toggle()
                }
                previous = corner
            }
            return inside
        }
        let doubled = Feature.Sketch.doubledCopies(in: editing.geometry)
        let caught = editing.geometry.filter { piece in
            guard !doubled.contains(piece.id) else { return false }
            let along = piece.kind == .point ? [piece.start] : piece.polyline()
            return !along.isEmpty && along.allSatisfy(isInside)
        }.map { SketchElement.curve($0.id) }
        if editing.patternEdit != nil {
            patternLasso(caught.map(\.geometry))
            return
        }
        var selected = extending ? editing.selected : []
        for element in caught where !selected.contains(element) { selected.append(element) }
        editing.selected = selected
        self.editing = editing
    }

    /// The pointer moved with the button down, or let go. Each step starts
    /// the solver from where the last one ended with the grabbed points put
    /// under the pointer, so the rest of the sketch follows as its
    /// constraints allow. Only letting go writes to the history.
    ///
    /// A point is caught by what it comes near, as a drawing tool's pointer
    /// is, and a curve going as a whole by its points: the sketch is shown
    /// joined, the marker says to what, the hand is told, and letting go
    /// there adds the constraint. `snaps` off leaves it to go freely.
    func sketchDrag(to point: SIMD2<Double>, ended: Bool, snaps: Bool = true) {
        if eraserAt != nil, editing?.tool == .erase {
            eraserDrag(to: point, ended: ended)
            return
        }
        guard let drag = dragging, let editing, var sketch = working else { return }
        let step = point - drag.last
        if let label = drag.label {
            // Only where its number stands changes: nothing is solved.
            if simd_length(step) > 0 {
                sketch.setLabelOffset(point + label.grip - label.base, constraint: label.constraint)
                take(sketch, analyze: false)
                dragging?.moved = true
                dragging?.last = point
            }
            guard ended else { return }
            let moved = dragging?.moved == true
            dragging = nil
            if moved, let sketch = working { writeSketch(sketch, to: editing.featureID, action: "Move Dimension") }
            return
        }
        if simd_length(step) > 0 {
            var moves = [SketchMove]()
            if let through = drag.through {
                sketch.moveSplinePoint(through, of: drag.element.geometry, to: point)
            } else if drag.element.isPoint {
                moves.append(SketchMove(drag.element, to: point))
            } else if let piece = sketch.geometry.piece(at: drag.element.geometry) {
                // A curve grabbed by its middle goes as a whole, a
                // B-spline with all its poles; a leg with the two it joins.
                let points = drag.element.point == .leg
                    ? (piece.legEnds(drag.element.index).map { [$0.0, $0.1] } ?? [])
                    : piece.pointElements
                for element in points {
                    guard let at = piece.location(of: element) else { continue }
                    moves.append(SketchMove(element, to: at + step))
                }
            }
            let caught = snaps ? sketch.caught(moving: moves, within: drag.reach, holding: drag.caught) : nil
            if caught != nil {
                take(sketch, analyze: false)
                dragging?.moved = true
            } else if let state = try? sketch.solve(moving: moves, analyze: false), !state.hasConflicts {
                take(sketch, analyze: false)
                dragging?.moved = true
            }
            // Arriving on something is felt, and not again while on it.
            if let caught, caught.element != drag.caught?.element || caught.snap.target != drag.caught?.snap.target {
                Haptics.alignment()
            }
            dragging?.caught = caught
            pointer.caught = caught?.snap
            dragging?.last = point
        }
        guard ended else { return }
        let moved = dragging?.moved == true
        let caught = dragging?.caught
        dragging = nil
        pointer.caught = nil
        if moved, var sketch = working {
            // The solver's verdict was not kept up during the drag.
            self.editing?.solver = nil
            let isJoined = caught.map { sketch.connect($0) } ?? false
            writeSketch(sketch, to: editing.featureID, action: isJoined ? "Connect" : "Move")
        }
    }

    // MARK: Pointer

    /// Whether Shift is down, which holds a rectangle being drawn to a
    /// square. Asked of the keyboard rather than carried with each pointer
    /// event, so that what the canvas reports stays what it was.
    static var squares: Bool {
        #if os(macOS)
        NSEvent.modifierFlags.contains(.shift)
        #else
        false
        #endif
    }

    /// The pointer over the sketch plane: where a click would snap, so the
    /// rubber band can follow it. `square` holds a rectangle's second corner
    /// to a square's.
    func sketchHover(at point: SIMD2<Double>?, tolerance: Double, square: Bool = DocumentSession.squares) {
                guard let editing = editing, let point else {
            pointer.clear()
            return
        }
        // What the pointer was snapped to a moment ago, to be kept a little
        // further than it was caught from.
        let held = pointer.snap?.target
        pointer.location = point
        if editing.tool.draws {
            var snap = editing.snap(point, tolerance: tolerance, holding: held)
            // The square's corner, not the pointer's, is what a click would
            // place; a snap is only kept when it is there.
            if square, editing.tool == .rectangle || editing.tool == .centerRectangle, let first = editing.pending.first {
                let squared = SketchPlanner.squareCorner(snap.point, from: first.point)
                if simd_distance(squared, snap.point) > SketchPlanner.minimumSize { snap = SketchSnap(squared) }
            }
            // Arriving on something to snap to is felt, where the hand can
            // feel it; and coming back to where the shape began, which
            // closes it, is felt as that.
            if let target = snap.target, target != pointer.snap?.target {
                if target == .pendingStart { Haptics.detent() } else { Haptics.alignment() }
            }
            pointer.snap = snap
            pointer.hovered = nil
            // An arc's sweep is tracked as the pointer goes round, which is
            // the only way to tell the long way round from the short.
            if editing.tool == .arc, editing.pending.count == 2 {
                let center = editing.pending[0].point
                pointer.arcSweep = SketchAngles.unwrappedSweep(
                    previous: pointer.arcSweep,
                    start: SketchAngles.angle(of: editing.pending[1].point, from: center),
                    current: SketchAngles.angle(of: snap.point, from: center)
                )
            }
        } else {
            pointer.snap = nil
            pointer.hovered = SketchHitTest.element(at: point, in: editing.geometry, tolerance: tolerance)
        }
    }

    /// A click on the sketch plane: with the select tool it picks, with a
    /// drawing tool it places the next point of the shape, and the shape goes
    /// into the sketch with its last click. A tool is put down once its shape
    /// is in the sketch, and the select tool taken up again — all but the
    /// line tool, whose next line starts where the last one ended. `square`
    /// makes a rectangle a square.
    func sketchClick(
        at point: SIMD2<Double>, tolerance: Double, count: Int, square: Bool = DocumentSession.squares
    ) {
        // A press that never traveled was a click, not the start of a move.
        dragging = nil
        guard var editing else { return }
                editing.snapDistance = tolerance

        if editing.tool == .erase {
            self.editing = editing
            eraserClick(at: point)
            return
        }
        if editing.tool == .dimension {
            self.editing = editing
            dimensionClick(at: point, tolerance: tolerance, count: count)
            return
        }
        guard editing.tool.draws else {
            // A double-click on a dimension's number opens it for typing;
            // a single click there picks it, for Delete.
            if let (constraint, _) = editing.dimension(at: point) {
                if count >= 2 {
                    if constraint.isDriving { editing.editingDimension = constraint.id }
                } else if editing.patternEdit == nil {
                    editing.pick(constraint)
                }
                self.editing = editing
                return
            }
            editing.editingDimension = nil
            if editing.patternEdit != nil {
                self.editing = editing
                patternClick(at: point, tolerance: tolerance)
                return
            }
            // A constraint's mark picks the constraint; double-clicked, an
            // equation's opens it for typing.
            if let constraint = editing.constraintMark(at: point) {
                if count < 2 {
                    editing.pick(constraint)
                    self.editing = editing
                    return
                }
                if constraint.kind == .equation, let curve = constraint.elements.first?.geometry {
                    editing.highlighted = nil
                    editing.editingEquation = curve
                    self.editing = editing
                    return
                }
            }
            // So does a double-click on a spline that follows an equation.
            if count >= 2, let hit = SketchHitTest.element(at: point, in: editing.geometry, tolerance: tolerance),
               SketchSelectionKind(hit, in: editing.geometry) == .spline, editing.equation(on: hit.geometry) != nil {
                editing.editingEquation = hit.geometry
                editing.selected = []
                self.editing = editing
                return
            }
            // A double-click on a copy takes up the mirror or the pattern
            // that made it, to change.
            if count >= 2, let hit = SketchHitTest.element(at: point, in: editing.geometry, tolerance: tolerance),
               !hit.isFixedReference, let copy = editing.geometry.piece(at: hit.geometry)?.copy {
                self.editing = editing
                editSketchPattern(copy.pattern)
                return
            }
            editing.select(at: point)
            self.editing = editing
            return
        }

        // The click lands where the marker was: what the pointer was shown
        // snapped to here is kept as the hover kept it. A click somewhere the
        // pointer was not just shown, as a finger's tap can be, is on its own.
        let shown = pointer.location.map { simd_distance($0, point) <= tolerance } == true
        let snap = editing.snap(point, tolerance: tolerance, holding: shown ? pointer.snap?.target : nil)
        let tool = editing.tool
        if let cut = tool.cut {
            self.editing = editing
            cornerClick(at: point, snapped: snap.point, tolerance: tolerance, cut: cut)
            return
        }
        if tool == .line {
            self.editing = editing
            lineClick(snap, count: count)
            return
        }
        if tool.isChain {
            // The double-click that ends a polyline arrives as two clicks; the
            // first already placed the last point.
            if count >= 2 {
                self.editing = editing
                commitPolyline()
                return
            }
            editing.pending.append(snap)
            self.editing = editing
            if snap.target == .pendingStart { commitPolyline() }
            return
        }

        if tool == .arc, editing.pending.count == 1 { pointer.arcSweep = 0 }
        editing.pending.append(snap)
        guard editing.pending.count >= (tool.clicks ?? 1) else {
            self.editing = editing
            return
        }
        let clicks = editing.pending
        editing.pending = []
        self.editing = editing

        // The sweep the pointer made, finished by where the last click fell.
        let sweep = tool == .arc
            ? SketchAngles.unwrappedSweep(
                previous: pointer.arcSweep,
                start: SketchAngles.angle(of: clicks[1].point, from: clicks[0].point),
                current: SketchAngles.angle(of: clicks[2].point, from: clicks[0].point)
            )
            : 0
        pointer.arcSweep = 0
        // The tools that change what is there, rather than add a shape.
        let done: Bool
        switch tool {
        case .trim:
            done = changeSketch("Trim") { try $0.trim(at: point, tolerance: tolerance) }
        case .offset:
            let picked = clicks[0].point
            done = changeSketch("Offset") { sketch in
                guard let piece = sketch.geometry.filter({ $0.kind != .point })
                    .min(by: { $0.distance(to: picked) < $1.distance(to: picked) }),
                      piece.distance(to: picked) <= tolerance else { throw Feature.Sketch.ToolRefusal.nothingThere }
                try sketch.offset(piece.id, through: clicks[1].point)
            }
        default:
            done = draw(tool.title) { base in
                switch tool {
                case .rectangle:
                    SketchPlanner.rectangle(
                        from: clicks[0], to: clicks[1], radius: editing.rectangleRadius, base: base, square: square
                    )
                case .centerRectangle:
                    SketchPlanner.centerRectangle(
                        center: clicks[0], corner: clicks[1], radius: editing.rectangleRadius, base: base, square: square
                    )
                case .circle: SketchPlanner.circle(center: clicks[0], rim: clicks[1], base: base)
                case .arc:
                    SketchPlanner.arc(center: clicks[0], start: clicks[1], end: clicks[2], sweep: sweep, base: base)
                case .point: SketchPlanner.point(clicks[0], base: base)
                case .polygon:
                    SketchPlanner.polygon(center: clicks[0], corner: clicks[1], sides: editing.polygonSides, base: base)
                case .slot: SketchPlanner.slot(from: clicks[0], to: clicks[1], edge: clicks[2], base: base)
                case .ellipse: SketchPlanner.ellipse(center: clicks[0], end: clicks[1], side: clicks[2], base: base)
                case .select, .line, .polyline, .spline, .fillet, .chamfer, .trim, .erase, .offset, .project, .dimension: nil
                }
            }
        }
        // Its one thing placed, the tool is put down. A click that made
        // nothing, or was refused, leaves it in hand to try again.
        if done { self.editing?.tool = .select }
    }

    /// A click with the line tool: the first starts a line, and each one
    /// after ends a line and starts the next from the same place, joined to
    /// it — until the run comes back to where it began, which closes it, or
    /// a double-click, Return or Escape ends it. Each line is its own step
    /// to undo.
    private func lineClick(_ snap: SketchSnap, count: Int) {
        guard let editing else { return }
        // The first click of the double-click already placed the last line.
        if count >= 2 {
            endLineRun()
            return
        }
        guard let from = editing.pending.first else {
            self.editing?.pending = [snap]
            return
        }
        // Back where the run began: joined to its first line's start,
        // whatever else is at that point. Not straight back along the first
        // line, which closes nothing.
        var end = snap
        var closes = false
        if let start = editing.run, from.target != .point(SketchElement(geometry: start.geometry, point: .end)),
           let begun = editing.geometry.location(of: start), simd_distance(begun, snap.point) < 1e-9 {
            end = SketchSnap(begun, target: .point(start))
            closes = true
        }
        guard let base = working?.geometry.count,
              draw(SketchTool.line.title, { SketchPlanner.line(from: from, to: end, base: $0) }),
              let placed = working?.geometry.piece(at: base)
        else { return }
        if closes {
            self.editing?.tool = .select
            return
        }
        if editing.run == nil { self.editing?.run = SketchElement(geometry: base, point: .start) }
        // Where the solver left the end, which a snap may have moved.
        self.editing?.pending = [SketchSnap(placed.end, target: .point(SketchElement(geometry: base, point: .end)))]
    }

    /// Ends a run of lines where it is. With a line drawn, the tool is put
    /// down; with only a first point placed, that point is let go.
    private func endLineRun() {
        guard let editing, editing.tool == .line else { return }
        if editing.run != nil {
            self.editing?.tool = .select
        } else {
            self.editing?.pending = []
        }
    }

    /// A click with the fillet or the chamfer tool. Until a corner is
    /// picked, it picks one: by its point, or by the two lines that make it,
    /// one click each. With corners picked — or selected before the tool was
    /// taken up, any number of them — it says how far back to cut, by how
    /// far from the nearest of them it lands. The size is then a dimension,
    /// opened at once for a number to be typed over it.
    private func cornerClick(at point: SIMD2<Double>, snapped: SIMD2<Double>, tolerance: Double, cut: SketchCornerCut) {
        guard var editing else { return }
        guard !editing.corners.isEmpty else {
            do {
                guard let hit = SketchHitTest.element(at: point, in: editing.geometry, tolerance: tolerance),
                      !hit.isFixedReference else { throw Feature.Sketch.ToolRefusal.noCorner }
                if hit.isPoint, let at = editing.geometry.location(of: hit) {
                    editing.corners = [try editing.geometry.corner(at: at)]
                    editing.cornerLine = nil
                } else if let first = editing.cornerLine, first != hit.geometry {
                    editing.cornerLine = nil
                    editing.corners = [try editing.geometry.corner(between: first, and: hit.geometry)]
                } else {
                    guard editing.geometry.piece(at: hit.geometry)?.kind == .line else {
                        throw Feature.Sketch.ToolRefusal.notLines
                    }
                    editing.cornerLine = hit.geometry
                }
                sketchFailure = nil
            } catch {
                sketchFailure = error.localizedDescription
            }
            self.editing = editing
            return
        }
        let corners = editing.corners
        // From where the pointer snapped, as the preview was drawn.
        guard let size = editing.cornerSize(at: snapped) else { return }
        var dimension: Int?
        // Too far back for the lines is refused, and the corners kept for a
        // click nearer in.
        guard changeSketch(cut == .fillet ? "Fillet" : "Chamfer", { sketch in
            dimension = cut == .fillet
                ? try sketch.fillet(corners, radius: size) : try sketch.chamfer(corners, distance: size)
        }) else { return }
        self.editing?.tool = .select
        self.editing?.selected = []
        self.editing?.editingDimension = dimension
    }
    /// Puts the polyline drawn so far into the sketch, if it is one yet,
    /// and the tool down once it is there.
    private func commitPolyline() {
        guard var editing = editing, editing.tool.isChain else { return }
        let vertices = editing.pending
        let tool = editing.tool
        editing.pending = []
        self.editing = editing
        guard vertices.count >= 2 else { return }
        let done = draw(tool.title) { base in
            tool == .spline
                ? SketchPlanner.spline(vertices, base: base) : SketchPlanner.polyline(vertices, base: base)
        }
        if done { self.editing?.tool = .select }
    }

    /// Adds a shape, as one undo step; true when it went in. A click that
    /// makes no shape — a second click on the first — leaves no step behind.
    @discardableResult
    private func draw(_ name: String, _ plan: (Int) -> SketchDrawPlan?) -> Bool {
        guard let base = working?.geometry.count, var plan = plan(base) else { return false }
        if editing?.drawsConstruction == true {
            for index in plan.geometry.indices { plan.geometry[index].isConstruction = true }
        }
        return changeSketch(name) { try $0.draw(plan) }
    }

    // MARK: The bar

    /// Escape, one step at a time: the shape being drawn first — a polyline
    /// is finished rather than thrown away — then the selection and the
    /// highlighted constraint, and only then the sketch itself.
    func sketchEscape() {
        guard let editing else { return }
        if let edit = editing.patternEdit {
            if edit.picking != .pieces { self.editing?.patternEdit?.picking = .pieces } else { cancelSketchPattern() }
            return
        }
        // What the Dimension tool has picked, and a kind asked for.
        if !editing.dimensionPicks.isEmpty || editing.dimensionKind != nil {
            self.editing?.dimensionPicks = []
            self.editing?.dimensionKind = nil
            return
        }
        if !editing.pending.isEmpty {
            if editing.tool.isChain, editing.pending.count >= 2 {
                commitPolyline()
            } else if editing.tool == .line {
                endLineRun()
            } else {
                self.editing?.pending = []
            }
            pointer.arcSweep = 0
            return
        }
        // A corner picked for a fillet or a chamfer, or the first of its
        // two lines.
        if !editing.corners.isEmpty || editing.cornerLine != nil {
            self.editing?.corners = []
            self.editing?.cornerLine = nil
            return
        }
        if !editing.selected.isEmpty || !editing.pickedConstraints.isEmpty {
            self.editing?.selected = []
            self.editing?.highlighted = nil
            return
        }
        finishSketch()
    }

    /// Applies a constraint to whatever is selected in the sketch. A
    /// dimension takes the size the piece has now, which is what makes it a
    /// constraint rather than a change; the number is then in the inspector.
    func constrain(_ command: SketchConstraintCommand) {
        guard let editing else { return }
        let chosen = editing.selected
        guard editing.applicableConstraints.contains(command), editing.refusal(of: command) == nil else { return }
        // An equation is typed, in a field on the curve.
        if command == .equation {
            self.editing?.editingDimension = nil
            self.editing?.editingEquation = chosen.first?.geometry
            return
        }
        let unitsPerPoint = editing.snapDistance / 8
        let done = changeSketch(command.title) { sketch in
            let first = sketch.constraints.count
            try sketch.constrain(
                SketchConstraintRules.specs(for: command, selection: chosen, geometry: sketch.geometry)
            )
            // A length's number off the part.
            sketch.placeOffPart(from: first, unitsPerPoint: unitsPerPoint)
        }
        if done { self.editing?.selected = [] }
    }

    /// The one Horizontal/Vertical tile: each selected line made level or
    /// plumb, whichever its slope is nearer, or the line through two
    /// points so. Near 45° it does not guess, and says so.
    func squareSelection() {
        guard let editing, editing.patternEdit == nil else { return }
        let chosen = editing.selected
        let specs: [SketchConstraintSpec]
        do {
            specs = try SketchConstraintRules.squaringSpecs(for: chosen, in: editing.geometry, constraints: editing.constraints)
        } catch {
            sketchFailure = error.localizedDescription
            return
        }
        let title = SketchConstraintRules.squaringTitle(for: chosen, in: editing.geometry, constraints: editing.constraints)
        if changeSketch(title, { try $0.constrain(specs) }) { self.editing?.selected = [] }
    }

    /// Makes the selected pieces construction geometry, or — when they all
    /// are already — part of the profile again. With nothing selected, or a
    /// tool in hand, it is the tools it changes instead: whether what they
    /// draw from now on is construction.
    func toggleConstruction() {
        guard let editing else { return }
        let pieces = editing.deletableGeometry
        guard !pieces.isEmpty, editing.tool == .select else {
            self.editing?.drawsConstruction.toggle()
            return
        }
        let make = !pieces.allSatisfy { editing.geometry.piece(at: $0)?.isConstruction == true }
        changeSketch("Toggle Construction") { sketch in
            for piece in pieces { sketch.setConstruction(make, geometry: piece) }
        }
    }

    /// Deletes the selected pieces together or, with no geometry selected,
    /// the constraints picked, together.
    func deleteSketchSelection() {
        guard let editing, editing.patternEdit == nil else { return }
        let pieces = editing.deletableGeometry
        guard !pieces.isEmpty else {
            let picked = editing.pickedConstraints.map(\.id)
            if !picked.isEmpty {
                changeSketch(picked.count == 1 ? "Delete Constraint" : "Delete Constraints") { $0.removeConstraints(picked) }
                self.editing?.highlighted = nil
            }
            return
        }
        if changeSketch("Delete", { $0.removeGeometry(pieces) }) {
            self.editing?.selected = []
        }
    }
}

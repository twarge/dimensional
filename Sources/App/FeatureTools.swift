// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// The Pattern and Hole tools: picked from the rail, set up on the canvas and
// in a panel, shown as they will be while they are set, and ended as one
// feature in the history, as an extrusion is (see DirectModeling.swift).
//
// A pattern starts from what is selected — features, a face of one, or a
// solid — with numbers fitted to what it repeats; an edge or a face clicked
// while it is up gives it its direction, axis or plane, and its arrow on
// the canvas pulls the spacing. A hole goes where a flat face is clicked,
// as many as are clicked on that face, each the standard size the panel says.

/// A pattern or mirror being set up.
struct PatternTool: Equatable {
    /// The history as it was when the tool was picked; what Cancel goes back to.
    var base: DocumentContents
    var draft: PatternDraft
    /// The feature it will leave, already named, so that each preview is
    /// of the same feature and its state can be asked after.
    var feature: Feature
    /// Where the body repeated stands in the document: the draft's numbers
    /// are in its coordinates.
    var frame: Placement
    /// What it repeats, said.
    var subject: String
    /// What it was started from, to repeat whole or as features.
    var selection: Set<UUID>
    /// Whether what was selected can be repeated as features, not only whole.
    var hasFeatures: Bool
    /// While the arrow is held: how far along it the grip is from the run's end.
    var grip: Double?
    /// Changing a pattern already in the history, in its place.
    var isEditing = false
    /// Whether a click on the model is taken for a polar pattern's axis, as
    /// the target button beside it says: so until one is picked, and again
    /// when the button is clicked.
    var picksAxis = true

    var contents: DocumentContents { draft.contents(adding: feature, to: base) }

    /// The arrow that pulls a linear pattern's spacing: from the middle of
    /// what is repeated to the middle of its last copy, in the document.
    var arrow: (anchor: SIMD3<Double>, tip: SIMD3<Double>, axis: SIMD3<Double>)? {
        guard draft.kind == .linear, simd_length(draft.direction) > 1e-12 else { return nil }
        return (
            frame.place(draft.center), frame.place(draft.runEnd),
            simd_normalize(frame.rotation.act(draft.direction))
        )
    }

    var title: String { draft.kind == .mirror ? "Mirror" : "\(draft.kind.title) Pattern" }

    /// What the settings' header calls it.
    var heading: String { isEditing ? "Edit \(feature.label)" : title }

    var symbol: Symbol {
        switch draft.kind {
        case .linear: .linearPattern
        case .polar: .polarPattern
        case .scaled: "arrow.up.left.and.arrow.down.right"
        case .mirror: .mirrored
        }
    }

    /// What the canvas expects of a click.
    var prompt: String {
        switch draft.kind {
        case .linear: "Drag the arrow to space the copies, or click an edge to send them along it. Return finishes."
        case .polar: picksAxis
            ? "Click a round face, an edge, a line or circle of a sketch, or a datum axis, or pick an axis in the sidebar, to turn the copies about it. Return finishes."
            : "Click the target beside Axis to turn the copies about something else. Return finishes."
        case .scaled: "Each copy is larger than the last. Set how many and how much larger. Return finishes."
        case .mirror: "Click a flat face to mirror across it. Return finishes."
        }
    }
}

/// Holes being placed on a face, or at the circles of a sketch.
struct HoleTool: Equatable {
    var base: DocumentContents
    var recipe = HoleRecipe()
    /// The sketch that says where the holes go, when Hole was taken up with
    /// one selected: a hole at the center of each of its circles and arcs,
    /// whatever their size, and at each of its points. The holes follow it
    /// as it changes, and the tool places no points of its own.
    var driving: Driving?
    /// The solid drilled, the face's plane in the coordinates of the part
    /// the solid is in (Z out of the solid), and the face by its name.
    var target: UUID?
    var plane: Placement?
    var face: FaceReference?
    /// Where that part stands in the document.
    var frame = Placement.identity
    /// Where each hole is, on the face's plane.
    var points: [SIMD2<Double>] = []
    var sketchID = UUID()
    var holeID = UUID()
    /// A hole already in the history being changed: its sketch and itself
    /// as they were, and what the tool read from them.
    var original: Original?

    struct Original: Equatable {
        var sketch: Feature
        var hole: Feature
        var recipe: HoleRecipe
        var points: [SIMD2<Double>]
        var plane: Placement
        var face: FaceReference?
    }

    struct Driving: Equatable {
        var sketch: UUID
        var label: String
        /// Where its holes are, in the document, for the marks.
        var mouths: [SIMD3<Double>]
        /// The Hole feature they carry on from another body, and the solids
        /// further along it that they may go into, the nearest first.
        var continuing: Continuing?

        struct Continuing: Equatable {
            var label: String
            var solids: [UUID]
        }
    }

    var isEditing: Bool { original != nil }

    var contents: DocumentContents {
        if let driving {
            guard let target, !driving.mouths.isEmpty else { return base }
            var contents = base
            guard let original, case var .hole(hole) = original.hole.kind else {
                contents.addHoles(
                    at: driving.sketch, into: target, recipe: recipe, fromEntry: driving.continuing != nil, holeID: holeID
                )
                return contents
            }
            if hole.target != target, base.isOnAnotherBody(driving.sketch, than: target) { hole.startsAtEntry = true }
            hole.target = target
            if recipe != original.recipe { recipe.apply(to: &hole) }
            var holeFeature = original.hole
            holeFeature.kind = .hole(hole)
            contents.put(holeFeature)
            return contents
        }
        guard let target, let plane, !points.isEmpty else { return base }
        var contents = base
        guard let original, case var .hole(hole) = original.hole.kind else {
            contents.addHoles(
                at: points, on: plane, face: face, into: target, recipe: recipe, sketchID: sketchID, holeID: holeID
            )
            return contents
        }
        // In their places: the sketch drawn again only where its points or
        // its face changed, and the hole given the recipe only where that did,
        // so that what the tool does not say of them is kept.
        var sketchFeature = original.sketch
        if points != original.points || face != original.face || !Self.samePlane(plane, original.plane),
           case let .sketch(was) = original.sketch.kind {
            var sketch = Feature.Sketch()
            sketch.plane = plane
            sketch.attachment = face == original.face ? was.attachment : face.map { Feature.Sketch.Attachment(face: $0) }
            for point in points { sketch.add(.point(point)) }
            sketchFeature.kind = .sketch(sketch)
            sketchFeature.container = base.partOf[target]
        }
        hole.target = target
        if recipe != original.recipe { recipe.apply(to: &hole) }
        var holeFeature = original.hole
        holeFeature.kind = .hole(hole)
        contents.put(sketchFeature)
        contents.put(holeFeature)
        return contents
    }

    /// Whether two planes are the same one, to what a click on a face's
    /// mesh finds of it: square to the same way, and no farther apart.
    static func samePlane(_ a: Placement, _ b: Placement) -> Bool {
        simd_dot(a.zAxis, b.zAxis) > 1 - 1e-6 && abs(simd_dot(b.position - a.position, a.zAxis)) < 1e-3
    }

    var isEmpty: Bool { target == nil || (driving.map { $0.mouths.isEmpty } ?? points.isEmpty) }

    /// How many holes it makes.
    var count: Int { driving?.mouths.count ?? points.count }

    /// Each hole's mouth, in the document.
    var mouths: [SIMD3<Double>] {
        if let driving { return driving.mouths }
        guard let plane else { return [] }
        return points.map { frame.then(plane).place(SIMD3($0.x, $0.y, 0)) }
    }
}

extension DocumentSession {

    /// Any tool in hand: an extrusion, a pattern, holes, what fastens them.
    var hasTool: Bool { tool != nil || patternTool != nil || holeTool != nil || fastenerTool != nil }

    /// Puts down whichever tool is in hand, as it was.
    func cancelAnyTool() {
        cancelTool()
        cancelPattern()
        cancelHoles()
        cancelFasteners()
        endFeatureEdit()
    }

    /// Done with whichever tool is in hand.
    func finishAnyTool() {
        if tool != nil { finishTool() }
        if patternTool != nil { finishPattern() }
        if holeTool != nil { finishHoles() }
        if fastenerTool != nil { finishFasteners() }
    }

    // MARK: Patterns

    /// What is selected, with the features the selected faces were made by:
    /// a face of a hole's wall stands for the hole.
    func patternSelection(in contents: DocumentContents) -> Set<UUID> {
        var picked = selection
        for element in subSelection {
            guard case let .face(number) = element.element, let solid = feature(ofPart: element.objectID),
                  let source = state(of: solid)?.topology?.reference(toFace: number)?.source,
                  let maker = contents.features.first(where: { $0.name == source })
            else { continue }
            picked.insert(maker.id)
        }
        return picked
    }

    /// Whether a pattern of what is selected can be made.
    func canPattern(in contents: DocumentContents) -> Bool {
        contents.patternSubject(of: patternSelection(in: contents)) != nil
    }

    /// The planes sketches attached to faces were last built on.
    private func builtPlanes(in contents: DocumentContents) -> [UUID: Placement] {
        var planes = [UUID: Placement]()
        for feature in contents.features where feature.isSketch {
            if let plane = state(of: feature.id)?.plane { planes[feature.id] = plane }
        }
        return planes
    }

    /// Whether a pattern of `picked` is one of bodies (PatternBodies.swift):
    /// a body picked by its row, or a solid picked whole, while no body is
    /// active, as when a part is: the copies are bodies beside it, and the
    /// body is left as it is. Picked in the body that is active, they are
    /// made in it, joined to it.
    func patternsBodies(_ picked: Set<UUID>, in contents: DocumentContents) -> Bool {
        // An instance, a part or a pattern of bodies is only ever repeated so.
        if picked.count == 1, let id = picked.first, contents.repeatsShown(id) { return true }
        guard picked.count == 1, let id = picked.first, let body = contents.body(containing: id),
              contents.feature(id)?.isPart == false, contents.feature(id)?.isInstance == false,
              contents.feature(id)?.isOptical == false
        else { return false }
        let whole = bodySelection.contains(id) || contents.patternSubject(of: picked)?.sources.isEmpty == true
        return whole && activeBody(in: contents) != body.base
    }

    /// Pattern, Mirror and Scaled, from the rail: set up on what is selected.
    /// `apart` makes it a pattern of bodies or one in the body; unsaid, it
    /// is of bodies where `patternsBodies` says.
    func beginPattern(_ kind: PatternKind, whole: Bool = false, apart: Bool? = nil, in contents: DocumentContents) {
        cancelAnyTool()
        finishSketch()
        planePick = nil
        let picked = patternSelection(in: contents)
        // Of what shows solids again it is of bodies, whatever is asked.
        let shown = picked.count == 1 && picked.first.map(contents.repeatsShown) == true
        let apart = shown || (apart ?? patternsBodies(picked, in: contents))
        // A body picked by its row is the whole of it.
        let whole = whole || apart || picked.count == 1 && picked.isSubset(of: bodySelection)
        guard let subject = contents.patternSubject(of: picked, whole: whole) else {
            status = "Select features that add to or cut from a solid, a face of one, or a solid, to repeat."
            return
        }
        let info = state(of: subject.target)?.infoInBody
        let box = info.map { ($0.min, $0.max) }
        guard var draft = contents.patternDraft(
            kind, of: picked, whole: whole, solidBox: box, planes: builtPlanes(in: contents)
        ) else { return }
        // Of bodies, it names the body by where it starts, and stands for
        // it as it ends up.
        if apart, draft.isWholeSolid, contents.repeatsShown(subject.target) {
            // What shows solids again is named as itself.
            draft.isApart = true
        } else if apart, draft.isWholeSolid, let body = contents.body(containing: subject.target) {
            draft.isApart = true
            draft.target = body.base
        }
        let hasFeatures = !(contents.patternSubject(of: picked)?.sources.isEmpty ?? true) && !apart
        // An edge or a face picked beforehand says which way.
        let frame = contents.frame(of: subject.target)
        if let element = subSelection.first { aim(&draft, at: element, frame: frame) }
        var scratch = contents
        let made = scratch.add(draft.kindOfFeature, named: draft.baseName)
        let subjectTitle = draft.isWholeSolid
            ? (contents.body(containing: subject.target)?.label ?? contents.feature(subject.target)?.label ?? "Solid")
            : draft.sources.compactMap { contents.feature($0)?.label }.joined(separator: ", ")
        patternTool = PatternTool(
            base: contents, draft: draft, feature: made, frame: frame, subject: subjectTitle,
            selection: picked, hasFeatures: hasFeatures,
            picksAxis: draft.axisReference == nil && draft.axisDatum == nil
        )
        subSelection = []
        status = nil
        if let patternTool { preview(patternTool.contents) }
    }

    /// Changes the pattern and shows what it now makes.
    func updatePattern(_ change: (inout PatternTool) -> Void) {
        guard var changed = patternTool else { return }
        let before = changed.contents
        change(&changed)
        // A mirror kept apart is another feature; its name follows. One
        // already in the history keeps its name, which faces are named by.
        if !changed.isEditing, changed.draft.baseName != patternTool?.draft.baseName {
            var scratch = changed.base
            changed.feature = scratch.add(changed.draft.kindOfFeature, named: changed.draft.baseName)
        }
        guard changed != patternTool else { return }
        patternTool = changed
        if changed.contents != before { preview(changed.contents) }
    }

    /// Repeats what was picked whole, or as the features picked.
    func setPatternWhole(_ whole: Bool) {
        guard let tool = patternTool, whole != tool.draft.isWholeSolid else { return }
        let kind = tool.draft.kind
        let base = tool.base
        let picked = tool.selection
        let restore = selection
        selection = picked
        patternTool = nil
        beginPattern(kind, whole: whole, apart: false, in: base)
        selection = restore
    }

    /// Makes the copies bodies of their own beside the body, or joins
    /// them to it, in it (PatternBodies.swift). Of the whole solid only.
    func setPatternApart(_ apart: Bool) {
        guard let tool = patternTool, tool.draft.isWholeSolid, apart != tool.draft.isApart,
              !tool.base.repeatsShown(tool.draft.target),
              let body = tool.base.body(containing: tool.draft.target) else { return }
        updatePattern {
            $0.draft.isApart = apart
            // Of bodies, the body by where it starts; in it, onto its tip.
            $0.draft.target = apart ? body.base : body.tip
        }
    }

    /// Switches between linear, polar, scaled and mirror, keeping what is repeated.
    func setPatternKind(_ kind: PatternKind) {
        guard patternTool?.draft.kind != kind else { return }
        updatePattern {
            $0.draft.kind = kind
            $0.draft.formulas = [:]
        }
    }

    /// Why the pattern, as it stands, makes nothing.
    var patternFailure: String? {
        guard let patternTool, !isBuilding else { return nil }
        return state(of: patternTool.feature.id)?.error
    }

    func finishPattern() {
        guard let finished = patternTool else { return }
        let contents = finished.contents
        patternTool = nil
        commit?(finished.isEditing ? "Change \(finished.feature.label)" : finished.title) { document in
            guard document == finished.base else { return }
            document = contents
        }
        selection = [finished.feature.id]
        subSelection = []
        endFeatureEdit()
    }

    func cancelPattern() {
        guard let canceled = patternTool else { return }
        patternTool = nil
        preview(canceled.base)
        endFeatureEdit()
    }

    /// An edge or face clicked while a pattern is up: its direction, axis
    /// or plane. Always taken, so that the selection stays as it was.
    func patternClick(at point: CGPoint, in size: CGSize, element: DimensionalSubElement?) -> Bool {
        guard let tool = patternTool else { return false }
        // Only what has a line can be clicked for an axis; the rest is nothing.
        if tool.draft.kind == .polar {
            guard tool.picksAxis else {
                status = "Click the target beside Axis first to pick what the copies turn about."
                return true
            }
            if case let .failure(refusal) = pickedAxis(element) {
                status = refusal.message
                return true
            }
        }
        guard let element else { return true }
        var draft = tool.draft
        if aim(&draft, at: element, frame: tool.frame) {
            updatePattern { $0.draft = draft; if draft.kind == .polar { $0.picksAxis = false } }
            status = nil
        } else {
            status = tool.draft.kind == .mirror ? "Click a flat face to mirror across." : "Click an edge to set which way."
        }
        return true
    }

    /// Aims a draft by a picked edge or face. False when it says nothing to
    /// this kind of pattern.
    @discardableResult
    private func aim(_ draft: inout PatternDraft, at element: DimensionalSubElement, frame: Placement) -> Bool {
        guard let part = model.parts.first(where: { $0.id == element.objectID }) else { return false }
        let inverse = frame.inverse
        func local(_ point: SIMD3<Double>) -> SIMD3<Double> { inverse.place(point) }
        func turned(_ direction: SIMD3<Double>) -> SIMD3<Double> { inverse.rotation.act(direction) }
        // A polar pattern turns about what was picked, wherever it goes:
        // a round face, an edge, a piece of a sketch or a datum axis.
        if draft.kind == .polar {
            guard case let .success(picked) = pickedAxis(element) else { return false }
            switch picked.axis {
            case let .reference(reference): (draft.axisReference, draft.axisDatum) = (reference, nil)
            case let .datum(datum): (draft.axisReference, draft.axisDatum) = (nil, datum)
            }
            draft.isAxisReversed = false
            draft.axis = turned(picked.line.direction)
            draft.origin = local(picked.line.origin)
            return true
        }
        switch element.element {
        case let .edge(number):
            if let line = part.mesh.line(ofEdge: number) {
                let along = PatternDraft.onward(turned(line.direction))
                switch draft.kind {
                case .linear:
                    draft.direction = along
                    draft.spacing = PatternDraft.roomyStep(for: draft.extent(along: along))
                    draft.formulas["spacing"] = nil
                case .mirror:
                    // Across the plane square to the edge, through its middle.
                    draft.planeNormal = along
                    draft.planeOrigin = local(line.point)
                case .scaled, .polar:
                    return false
                }
                return true
            }
            if let circle = part.mesh.circle(ofEdge: number) {
                let axis = PatternDraft.onward(turned(circle.normal))
                switch draft.kind {
                case .linear:
                    draft.direction = axis
                    draft.spacing = PatternDraft.roomyStep(for: draft.extent(along: axis))
                    draft.formulas["spacing"] = nil
                default:
                    return false
                }
                return true
            }
            return false
        case let .face(number):
            guard let face = flatFace(of: part, number: number) else { return false }
            switch draft.kind {
            case .mirror:
                draft.planeNormal = PatternDraft.onward(turned(face.normal))
                draft.planeOrigin = local(face.point)
            case .linear:
                let along = PatternDraft.onward(turned(face.normal))
                draft.direction = along
                draft.spacing = PatternDraft.roomyStep(for: draft.extent(along: along))
                draft.formulas["spacing"] = nil
            case .scaled, .polar:
                return false
            }
            return true
        }
    }

    /// A flat face: a point on it, its middle, and the way out of the solid,
    /// in the document. Nil for a face that is not flat.
    func flatFace(of part: DimensionalPart, number: Int) -> (point: SIMD3<Double>, middle: SIMD3<Double>, normal: SIMD3<Double>)? {
        let corners = part.mesh.vertices.filter { $0.faceID == UInt32(number) }
        guard let first = corners.first, simd_length(first.normal) > 0.5 else { return nil }
        let normal = simd_normalize(SIMD3<Double>(first.normal))
        guard corners.allSatisfy({ simd_dot(SIMD3<Double>($0.normal), normal) > 1 - 1e-5 }) else { return nil }
        var low = SIMD3<Double>(repeating: .infinity), high = SIMD3<Double>(repeating: -.infinity)
        for corner in corners {
            low = simd_min(low, SIMD3<Double>(corner.position))
            high = simd_max(high, SIMD3<Double>(corner.position))
        }
        let point = SIMD3<Double>(first.position)
        // The middle of its box, dropped onto the face.
        var middle = (low + high) / 2
        middle -= normal * simd_dot(middle - point, normal)
        return (point, middle, normal)
    }

    // The arrow a linear pattern's spacing is pulled by.

    func patternHandle(in size: CGSize) -> CGPoint? {
        guard let arrow = patternTool?.arrow else { return nil }
        return viewpoint.project(SIMD3<Float>(arrow.tip), in: size, model: model)
    }

    func patternPress(at point: CGPoint, in size: CGSize) -> Bool {
        guard let tool = patternTool, let handle = patternHandle(in: size),
              hypot(handle.x - point.x, handle.y - point.y) <= Self.handleReach,
              let along = distanceAlongPattern(under: point, in: size)
        else { return false }
        let reach = tool.draft.spacing * Double(max(tool.draft.count - 1, 1))
        updatePattern { $0.grip = along - reach }
        return true
    }

    /// The pointer moved with the arrow held. `snaps` is off while the key
    /// that lets it go anywhere is down.
    func patternDrag(to point: CGPoint, in size: CGSize, ended: Bool, snaps: Bool = true) {
        guard let tool = patternTool, let grip = tool.grip else { return }
        if let along = distanceAlongPattern(under: point, in: size) {
            let steps = Double(max(tool.draft.count - 1, 1))
            // To a half, so the numbers that come out are ones to read, and
            // never so close that the copies are on top of each other.
            let raw = (along - grip) / steps
            var spacing = (raw * 2).rounded() / 2
            if snaps, let arrow = tool.arrow {
                // Onto a round number from near one, which is felt. The
                // arrow's head is at the last copy, so the spacing goes a
                // part of as far as the pointer does.
                let perPoint = unitsPerPoint(at: arrow.anchor, in: size) / steps
                let pulled = DragSteps.caught(raw, from: tool.draft.spacing, unitsPerPoint: perPoint, fine: 0.5)
                spacing = pulled.value
                if pulled.landed, abs(spacing) >= 0.5 { Haptics.detent() }
            }
            if abs(spacing) < 0.5 { spacing = raw < 0 ? -0.5 : 0.5 }
            updatePattern {
                $0.draft.spacing = spacing
                $0.draft.formulas["spacing"] = nil
            }
        }
        if ended { updatePattern { $0.grip = nil } }
    }

    /// How far along the pattern's first direction, from what it repeats,
    /// the point under the pointer is.
    private func distanceAlongPattern(under point: CGPoint, in size: CGSize) -> Double? {
        guard let arrow = patternTool?.arrow else { return nil }
        let ray = viewpoint.ray(through: point, in: size, model: model)
        let origin = SIMD3<Double>(ray.origin), sight = simd_normalize(SIMD3<Double>(ray.direction))
        let across = simd_dot(arrow.axis, sight)
        let denominator = 1 - across * across
        guard denominator > 0.02 else { return nil }
        let offset = arrow.anchor - origin
        return (across * simd_dot(sight, offset) - simd_dot(arrow.axis, offset)) / denominator
    }

    // MARK: Holes

    /// Hole, from the rail: holes go where a flat face is clicked. With a
    /// flat face already picked, the first goes in its middle. With a
    /// sketch selected, they go at its circles instead, whatever size they
    /// are drawn, and at its points.
    func beginHoles(in contents: DocumentContents) {
        let picked = selection.count == 1 ? contents.feature(selection.first) : nil
        cancelAnyTool()
        finishSketch()
        planePick = nil
        var tool = HoleTool(base: contents)
        tool.recipe = lastHoleRecipe
        if let picked, case let .sketch(sketch) = picked.kind, let driving = drivingHoles(picked, sketch, in: contents) {
            tool.driving = driving
            tool.sketchID = picked.id
            tool.target = holeTarget(for: picked, sketch, in: contents)
            if let target = tool.target { tool.recipe.isReversed = drillsAway(from: target, sketch: picked, sketch, in: contents) }
            holeTool = tool
            if tool.target != nil { preview(tool.contents) }
            subSelection = []
            selection = []
            status = tool.target == nil ? "Click the solid to drill." : nil
            return
        }
        holeTool = tool
        if subSelection.count == 1, let picked = subSelection.first, case let .face(number) = picked.element,
           let part = model.parts.first(where: { $0.id == picked.objectID }),
           let face = flatFace(of: part, number: number) {
            placeHole(at: face.middle, on: picked, normal: face.normal)
        }
        subSelection = []
        selection = []
        status = nil
    }

    /// A Hole feature carried on into the next body along it: another at the
    /// same places, with a size and a depth of its own, measured from where
    /// it goes into that body.
    func continueHole(_ id: UUID, in contents: DocumentContents) {
        cancelAnyTool()
        finishSketch()
        planePick = nil
        guard let feature = contents.feature(id), case let .hole(hole) = feature.kind,
              let sketch = contents.feature(hole.sketch), case let .sketch(drawn) = sketch.kind,
              var driving = drivingHoles(sketch, drawn, in: contents)
        else {
            status = "Its holes are not at a sketch's circles or points."
            return
        }
        let plane = contents.frame(of: sketch.id).then(self.plane(of: drawn, id: sketch.id))
        let solids = solids(along: driving.mouths, going: (hole.isReversed ? 1 : -1) * plane.zAxis, past: hole, in: contents)
        driving.continuing = HoleTool.Driving.Continuing(label: feature.label, solids: solids)
        var tool = HoleTool(base: contents)
        tool.recipe = HoleRecipe(hole: hole).continued
        tool.driving = driving
        tool.sketchID = sketch.id
        tool.target = solids.first
        holeTool = tool
        subSelection = []
        selection = []
        if tool.target != nil { preview(tool.contents) }
        status = tool.target == nil ? "Nothing drawn lies further along \(feature.label). Click the solid it goes on into." : nil
    }

    /// Goes on into another of the solids along the holes.
    func continueHoles(into solid: UUID) {
        updateHoles { $0.target = solid }
    }

    /// The solids drawn that lines from `mouths` meet, the nearest first,
    /// but those the holes at `hole`'s places are in already.
    private func solids(
        along mouths: [SIMD3<Double>], going way: SIMD3<Double>, past hole: Feature.Hole, in contents: DocumentContents
    ) -> [UUID] {
        let drilled = Set(contents.holeSeries(of: hole).compactMap { contents.body(containing: $0.id)?.base })
        var found = [UUID: Float]()
        for mouth in mouths {
            let ray = DimensionalRay(origin: SIMD3<Float>(mouth), direction: SIMD3<Float>(way))
            var passed = Set<Int>()
            while let hit = model.firstFace(hitBy: ray, ignoring: passed) {
                passed.insert(hit.partID)
                guard let solid = feature(ofPart: hit.partID), let feature = contents.feature(solid),
                      !feature.isPart, !feature.isInstance, !feature.isOptical,
                      let body = contents.body(containing: solid), !drilled.contains(body.base) else { continue }
                // Not a screw that is in the holes.
                if case .fastener = feature.kind { continue }
                found[solid] = min(found[solid] ?? hit.distance, hit.distance)
            }
        }
        return found.sorted { $0.value < $1.value }.map(\.key)
    }

    /// A click while holes are being placed: a hole where it lands on a flat
    /// face. Always taken.
    func holeClick(at point: CGPoint, in size: CGSize, element: DimensionalSubElement?) -> Bool {
        guard let tool = holeTool else { return false }
        let ray = viewpoint.ray(through: point, in: size, model: model)
        guard let hit = model.firstFace(hitBy: ray), let face = hit.subElement, case let .face(number) = face.element,
              let part = model.parts.first(where: { $0.id == hit.partID })
        else { return true }
        // At a sketch's circles, a click says which solid they go into.
        if tool.driving != nil {
            drillSolid(clicked: face)
            return true
        }
        guard let flat = flatFace(of: part, number: number) else {
            status = "That face is not flat; a hole goes into a flat face."
            return true
        }
        let at = SIMD3<Double>(ray.origin + ray.direction * hit.distance)
        placeHole(at: at, on: face, normal: flat.normal)
        return true
    }

    /// Puts a hole at a point of a face, in the document. Another face
    /// starts again there: one tool drills one face.
    private func placeHole(at point: SIMD3<Double>, on face: DimensionalSubElement, normal: SIMD3<Double>) {
        guard var tool = holeTool, let clicked = feature(ofPart: face.objectID),
              case let .face(number) = face.element else { return }
        var target = clicked
        if let original = tool.original, case let .hole(hole) = original.hole.kind {
            let order = tool.base.features.firstIndex { $0.id == clicked } ?? 0
            let at = tool.base.features.firstIndex { $0.id == tool.holeID } ?? 0
            if clicked == tool.holeID {
                // Rolled back to the hole being changed, its solid is drawn
                // as the hole left it: a hole there goes into what the hole
                // itself went into.
                target = hole.target
            } else if order > at {
                status = "That solid is built after \(original.hole.label); its holes go into what comes before it."
                return
            }
        }
        let contents = tool.base
        guard contents.feature(target)?.isPart == false else { return }
        let home = contents.partOf[target]
        let frame = home.flatMap { contents.partFrames[$0] } ?? .identity
        let inverse = frame.inverse
        let plane = Placement.sketchPlane(through: inverse.place(point), normal: inverse.rotation.act(normal))
        // Named by the solid clicked, whose face it is.
        let reference = state(of: clicked)?.topology?.reference(toFace: number)
        if tool.target != target || tool.face != reference || tool.plane.map({ !Self.samePlane($0, plane) }) ?? true {
            if !tool.points.isEmpty { status = "Holes go into one face at a time: started again on this one." }
            tool.points = []
            tool.plane = plane
        }
        tool.target = target
        tool.face = reference
        tool.frame = frame
        // On the plane in hand: the face's, as a click on its mesh finds it,
        // or as the sketch of a hole being changed has it.
        let held = tool.plane ?? plane
        let onPlane = held.inverse.place(inverse.place(point))
        // To a tenth of a millimeter, so the numbers read cleanly.
        let rounded = SIMD2((onPlane.x * 10).rounded() / 10, (onPlane.y * 10).rounded() / 10)
        tool.points.append(rounded)
        updateHoles { $0 = tool }
    }

    private static func samePlane(_ a: Placement, _ b: Placement) -> Bool {
        HoleTool.samePlane(a, b)
    }

    /// Where a sketch says holes go, if it says anywhere: the centers of
    /// its circles and arcs and its points, placed in the document.
    func drivingHoles(_ feature: Feature, _ sketch: Feature.Sketch, in contents: DocumentContents) -> HoleTool.Driving? {
        let drawn = state(of: feature.id)?.sketch ?? sketch
        let centers = Feature.Hole.centers(in: drawn)
        guard !centers.isEmpty else { return nil }
        let plane = contents.frame(of: feature.id).then(self.plane(of: sketch, id: feature.id))
        return HoleTool.Driving(
            sketch: feature.id, label: feature.label, mouths: centers.map { plane.place(SIMD3($0.x, $0.y, 0)) }
        )
    }

    /// The solid a sketch's holes go into, as far as can be told without a
    /// click: the one whose face it is drawn on, or the one it was drawn on
    /// in this window, or the body being built.
    private func holeTarget(for feature: Feature, _ sketch: Feature.Sketch, in contents: DocumentContents) -> UUID? {
        if let source = sketch.attachment?.source,
           let host = contents.features.first(where: { $0.name == source }) {
            return contents.body(containing: host.id)?.tip ?? host.id
        }
        if let host = sketchHosts[feature.id] { return contents.body(containing: host)?.tip ?? host }
        return activeBody(in: contents).flatMap { contents.body(containing: $0)?.tip }
    }

    /// Whether the solid lies on the side of the sketch its normal points
    /// to, so that its holes have to be drilled along the normal, not
    /// against it, to go into it.
    private func drillsAway(
        from target: UUID, sketch feature: Feature, _ sketch: Feature.Sketch, in contents: DocumentContents
    ) -> Bool {
        guard let info = state(of: target)?.info else { return false }
        let plane = contents.frame(of: feature.id).then(self.plane(of: sketch, id: feature.id))
        let middle = contents.frame(of: target).place((info.min + info.max) / 2)
        return simd_dot(middle - plane.position, plane.zAxis) > 1e-6
    }

    /// A click on a solid while a sketch's holes are being set up: they go
    /// into that one.
    private func drillSolid(clicked face: DimensionalSubElement) {
        guard var tool = holeTool, tool.driving != nil, let clicked = feature(ofPart: face.objectID) else { return }
        var target = clicked
        if let original = tool.original, case let .hole(hole) = original.hole.kind {
            let order = tool.base.features.firstIndex { $0.id == clicked } ?? 0
            let at = tool.base.features.firstIndex { $0.id == tool.holeID } ?? 0
            if clicked == tool.holeID {
                target = hole.target
            } else if order > at {
                status = "That solid is built after \(original.hole.label); its holes go into what comes before it."
                return
            }
        }
        guard tool.base.feature(target)?.isPart == false else { return }
        let first = tool.target == nil
        tool.target = target
        if first, !tool.isEditing, tool.driving?.continuing == nil, let sketch = tool.base.feature(tool.sketchID), case let .sketch(drawn) = sketch.kind {
            tool.recipe.isReversed = drillsAway(from: target, sketch: sketch, drawn, in: tool.base)
        }
        status = nil
        updateHoles { $0 = tool }
    }

    func updateHoles(_ change: (inout HoleTool) -> Void) {
        guard var changed = holeTool else { return }
        let before = changed.contents
        change(&changed)
        guard changed != holeTool else { return }
        holeTool = changed
        if !changed.isEditing {
            // Which way a sketch's holes go is the sketch's, not for holes
            // clicked on a face next time.
            var kept = changed.recipe
            if changed.driving != nil { kept.isReversed = lastHoleRecipe.isReversed }
            lastHoleRecipe = kept
        }
        if changed.contents != before { preview(changed.contents) }
    }

    var holeFailure: String? {
        guard let holeTool, !holeTool.isEmpty, !isBuilding else { return nil }
        return state(of: holeTool.holeID)?.error
    }

    func finishHoles() {
        guard let finished = holeTool else { return }
        guard !finished.isEmpty else {
            cancelHoles()
            return
        }
        let contents = finished.contents
        holeTool = nil
        let action = finished.original.map { "Change \($0.hole.label)" } ?? (finished.count == 1 ? "Hole" : "Holes")
        commit?(action) { document in
            guard document == finished.base else { return }
            document = contents
        }
        selection = [finished.holeID]
        subSelection = []
        endFeatureEdit()
    }

    func cancelHoles() {
        guard let canceled = holeTool else { return }
        holeTool = nil
        preview(canceled.base)
        endFeatureEdit()
    }

    // MARK: Changing a feature already made

    /// A feature double-clicked: the view rolled back to it, so that what
    /// was built on it since is out of the way, and the tool that made it
    /// picked up again on it, its arrow on the canvas and its settings in
    /// the inspector, as when it was made. A feature no tool makes, or one
    /// set in ways its tool cannot say, is changed in the inspector, still
    /// rolled back to. Done, Cancel, or picking something else ends it, and
    /// rolls the view forward again.
    func editFeature(_ id: UUID, in contents: DocumentContents) {
        cancelAnyTool()
        finishSketch()
        planePick = nil
        guard let feature = contents.feature(id) else { return }
        subSelection = []
        selection = [id]
        let before = shownUpTo
        if !shownUpTo.contains(id), canShowUpTo(id) { toggleShownUpTo(id, in: contents) }
        featureEdit = FeatureEdit(feature: id, restoring: before)
        activateBody(of: id, in: contents)
        status = nil
        _ = editExtrude(feature, in: contents) || editPattern(feature, in: contents) || editHoles(feature, in: contents)
            || editFasteners(feature, in: contents)
    }

    /// Rolls the view forward again from a feature being changed.
    func endFeatureEdit() {
        guard let edit = featureEdit else { return }
        // A reference of it being picked is done with too, and the view
        // back where the feature was taken up before it is put back.
        if referencePick?.feature == edit.feature { endReferencePick() }
        featureEdit = nil
        shownUpTo = edit.restoring
    }

    /// An extrusion of a length, along its sketch's normal, taken up by the
    /// Extrude tool: its arrow at the length it has, and a second arrow at
    /// the length it has the other way, if it has one.
    private func editExtrude(_ feature: Feature, in contents: DocumentContents) -> Bool {
        guard case let .extrude(extrude) = feature.kind, let reach = ExtrudeReach(extrude.extent),
              extrude.direction == nil, extrude.directionDatum == nil, extrude.lengthBehind >= 0,
              // A second side up to a face of its own is the inspector's.
              extrude.extentBehind.map({ ExtrudeReach($0) != nil }) ?? true,
              let sketchFeature = contents.feature(extrude.sketch), case let .sketch(sketch) = sketchFeature.kind,
              !sketch.segments.isEmpty
        else { return false }
        let regions = regions(of: sketchFeature.id, sketch)
        let middle = Self.middle(of: sketch, regions: extrude.regions, in: regions) ?? .zero
        let plane = contents.frame(of: sketchFeature.id).then(self.plane(of: sketch, id: sketchFeature.id))
        // A face or a plane it starts at, where the build found it parallel
        // to the sketch: the arrow stands on it, and its start offset is
        // counted from it. Tilted, or not found, the inspector has it.
        var lift = 0.0
        if extrude.startFace != nil || extrude.startDatum != nil || extrude.startPlane != nil {
            guard let found = state(of: feature.id)?.plane else { return false }
            let start = contents.frame(of: feature.id).then(found)
            guard abs(simd_dot(start.zAxis, plane.zAxis)) > 1 - 1e-9 else { return false }
            lift = simd_dot(start.position - plane.position, plane.zAxis)
        }
        let result: ExtrudeResult = switch extrude.operation {
        case .new: .newBody
        case .add: .union
        case .cut: .subtract
        }
        regionPick = nil
        // Through or up to the solid, the arrow only says which way.
        let length = if case let .length(length) = extrude.extent { length } else { 10.0 }
        tool = ExtrudeTool(
            base: contents, feature: feature, sketchLabel: sketchFeature.label,
            anchor: plane.place(SIMD3(middle.x, middle.y, 0)) + plane.zAxis * lift, normal: plane.zAxis,
            plane: plane, regions: extrude.regions, regionCount: regions.regions.count,
            distance: extrude.isReversed ? -length : length,
            distanceFormula: reach == .length ? feature.formulas[Feature.formulaKey("Length")] : nil,
            isSymmetric: extrude.isSymmetric,
            isTwoSided: extrude.isTwoSided, secondDistance: extrude.lengthBehind,
            secondDistanceFormula: feature.formulas[Feature.formulaKey("Length Behind")],
            secondReach: extrude.extentBehind.flatMap { ExtrudeReach($0) } ?? .length,
            reach: reach, result: result,
            host: extrude.target, active: extrude.target, isEditing: true
        )
        turnToSeeArrow(along: plane.zAxis)
        return true
    }

    /// A pattern or mirror taken up by its tool, with the numbers it has.
    /// Not one that follows a datum or spaces its copies unevenly, which
    /// the tool cannot say.
    private func editPattern(_ feature: Feature, in contents: DocumentContents) -> Bool {
        var draft: PatternDraft
        switch feature.kind {
        case let .linearPattern(pattern):
            guard pattern.first.spacings == nil, pattern.first.directionDatum == nil,
                  pattern.second?.spacings == nil, pattern.second?.directionDatum == nil else { return false }
            draft = PatternDraft(kind: .linear, target: pattern.target, sources: pattern.isWholeSolid ? [] : pattern.sources)
            draft.direction = pattern.first.direction
            draft.spacing = pattern.first.spacing
            draft.count = pattern.first.count
            if let second = pattern.second {
                draft.rows = second.count
                draft.rowDirection = second.direction
                draft.rowSpacing = second.spacing
            }
        case let .polarPattern(pattern):
            guard pattern.angles == nil else { return false }
            draft = PatternDraft(kind: .polar, target: pattern.target, sources: pattern.isWholeSolid ? [] : pattern.sources)
            draft.origin = pattern.origin
            draft.axis = pattern.axis
            // About a datum or something of the model, where it was last found.
            draft.axisReference = pattern.axisReference
            draft.axisDatum = pattern.axisDatum
            draft.isAxisReversed = pattern.isReversed
            if pattern.axisReference != nil || pattern.axisDatum != nil, let found = state(of: feature.id)?.patternAxis {
                draft.origin = found.origin
                draft.axis = found.direction
            }
            draft.polarCount = pattern.count
            draft.sweep = pattern.angle
        case let .scaledPattern(pattern):
            draft = PatternDraft(kind: .scaled, target: pattern.target, sources: pattern.isWholeSolid ? [] : pattern.sources)
            draft.factor = pattern.factor
            draft.scaledCount = pattern.count
        case let .mirrored(mirrored):
            guard mirrored.planeDatum == nil else { return false }
            draft = PatternDraft(kind: .mirror, target: mirrored.target, sources: mirrored.isWholeSolid ? [] : mirrored.sources)
            draft.planeOrigin = mirrored.origin
            draft.planeNormal = mirrored.normal
            draft.joinsMirror = true
        case let .mirror(mirror):
            guard mirror.planeDatum == nil else { return false }
            draft = PatternDraft(kind: .mirror, target: mirror.target, sources: [])
            draft.planeOrigin = mirror.origin
            draft.planeNormal = mirror.normal
            draft.joinsMirror = false
        default:
            return false
        }
        draft.isApart = feature.isPatternOfBodies
        // Where what it repeats is, for the arrow and the plane drawn: of
        // bodies, the body as it ends up.
        let measured = draft.isApart ? (contents.body(containing: draft.target)?.tip ?? draft.target) : draft.target
        let solidBox = state(of: measured)?.infoInBody.map { ($0.min, $0.max) }
        let box = draft.isWholeSolid
            ? solidBox : contents.sketchBox(of: draft.sources, planes: builtPlanes(in: contents)) ?? solidBox
        if let box {
            draft.center = (box.0 + box.1) / 2
            draft.halfSize = simd_max((box.1 - box.0) / 2, SIMD3(repeating: 0.5))
        }
        if let solidBox { draft.solidCenter = (solidBox.0 + solidBox.1) / 2 }
        draft.formulas = feature.formulas
        let subject = draft.isWholeSolid
            ? (contents.body(containing: draft.target)?.label ?? contents.feature(draft.target)?.label ?? "Solid")
            : draft.sources.compactMap { contents.feature($0)?.label }.joined(separator: ", ")
        patternTool = PatternTool(
            base: contents, draft: draft, feature: feature, frame: contents.frame(of: draft.target), subject: subject,
            selection: draft.isWholeSolid ? [draft.target] : Set(draft.sources),
            // What it repeats is what it was made to; another feature would
            // be started from the selection, not changed.
            hasFeatures: false, isEditing: true,
            picksAxis: draft.axisReference == nil && draft.axisDatum == nil
        )
        return true
    }

    /// Holes the Hole tool placed — a sketch of points and nothing else,
    /// that only the hole uses — taken up by it: its points to add to or
    /// move, and its size. Holes at the circles of a sketch of any other
    /// kind are taken up with that sketch still driving them: their size,
    /// and the solid they go into.
    private func editHoles(_ feature: Feature, in contents: DocumentContents) -> Bool {
        guard case let .hole(hole) = feature.kind, let sketchFeature = contents.feature(hole.sketch),
              case let .sketch(sketch) = sketchFeature.kind else { return false }
        guard sketch.datum == nil, sketch.constraints.isEmpty,
              !sketch.geometry.isEmpty, sketch.geometry.allSatisfy({ $0.kind == .point && !$0.isConstruction }),
              !contents.features.contains(where: { $0.id != feature.id && $0.inputs.contains(hole.sketch) })
        else {
            guard let driving = drivingHoles(sketchFeature, sketch, in: contents) else { return false }
            var tool = HoleTool(base: contents)
            tool.recipe = HoleRecipe(hole: hole)
            tool.target = hole.target
            tool.driving = driving
            tool.sketchID = sketchFeature.id
            tool.holeID = feature.id
            tool.original = HoleTool.Original(
                sketch: sketchFeature, hole: feature, recipe: tool.recipe, points: [],
                plane: plane(of: sketch, id: sketchFeature.id), face: sketch.attachment?.face
            )
            holeTool = tool
            return true
        }
        let home = contents.partOf[hole.target]
        var tool = HoleTool(base: contents)
        tool.recipe = HoleRecipe(hole: hole)
        tool.target = hole.target
        let plane = self.plane(of: sketch, id: sketchFeature.id)
        tool.plane = plane
        tool.face = sketch.attachment?.face
        tool.frame = home.flatMap { contents.partFrames[$0] } ?? .identity
        tool.points = sketch.geometry.map(\.start)
        tool.sketchID = sketchFeature.id
        tool.holeID = feature.id
        tool.original = HoleTool.Original(
            sketch: sketchFeature, hole: feature, recipe: tool.recipe, points: tool.points, plane: plane, face: tool.face
        )
        holeTool = tool
        return true
    }
}

/// A feature already in the history being changed, after a double-click:
/// the view is rolled back to it until it is done.
struct FeatureEdit: Equatable {
    var feature: UUID
    /// What the view was rolled back to before, to put back after.
    var restoring: Set<UUID>
}

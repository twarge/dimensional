// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// Modeling by pointing: pick a plane and a sketch opens on it; pick a
// sketch, pull its arrow and it becomes a solid, shown as it will be while
// the arrow moves. The history is still what is saved — a pull ends as one
// extrude feature — but nothing is asked for in a dialog first.

/// What an extrusion does with the solid it makes.
enum ExtrudeResult: String, CaseIterable, Identifiable {
    /// Onto the solid the sketch was drawn on when pulled away from it, out
    /// of that solid when pushed into it, and a body of its own otherwise.
    case auto
    case newBody, union, subtract

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: "Auto"
        case .newBody: "New Body"
        case .union: "Union"
        case .subtract: "Subtract"
        }
    }

    var symbol: Symbol {
        switch self {
        case .auto: "wand.and.stars"
        case .newBody: .body
        case .union: .union
        case .subtract: .subtract
        }
    }
}

/// How far an extrusion under way goes: its own distance, or through or up
/// to the solid it works on. Up to a face of its own is picked on the
/// canvas once it is made, in the inspector.
enum ExtrudeReach: String, CaseIterable, Identifiable {
    case length, throughAll, toFirst, toLast, toShape

    var id: String { rawValue }

    /// What a second side may go to: not up to the shape.
    static let second: [ExtrudeReach] = [.length, .throughAll, .toFirst, .toLast]

    var title: String {
        switch self {
        case .length: "Distance"
        case .throughAll: "Through All"
        case .toFirst: "Up to First Face"
        case .toLast: "Up to Last Face"
        case .toShape: "Up to Shape"
        }
    }

    /// Up to the body it works on, where its sides are straight.
    var isUpTo: Bool { self == .toFirst || self == .toLast || self == .toShape }

    /// The reach an extrusion has, where the tool can say it.
    init?(_ extent: Feature.Extrude.Extent) {
        switch extent {
        case .length: self = .length
        case .throughAll: self = .throughAll
        case .toFirst: self = .toFirst
        case .toLast: self = .toLast
        case .toShape: self = .toShape
        case .toFace, .toPlane: return nil
        }
    }

    /// What a second side goes to, where that is not a distance.
    var beyondDistance: Feature.Extrude.Extent? {
        switch self {
        case .length, .toShape: nil
        case .throughAll: .throughAll
        case .toFirst: .toFirst
        case .toLast: .toLast
        }
    }
}

/// Which sides of where it starts an extrusion goes to.
enum ExtrudeSides: String, CaseIterable, Identifiable {
    /// One way, by its distance.
    case oneSided
    /// Half its distance each way.
    case symmetric
    /// Its distance one way, and a second distance the other.
    case twoSided

    var id: String { rawValue }

    var title: String {
        switch self {
        case .oneSided: "One-Sided"
        case .symmetric: "Symmetric"
        case .twoSided: "Two-Sided"
        }
    }

    var symbol: String {
        switch self {
        case .oneSided: "arrow.up.to.line"
        case .symmetric: "arrow.up.and.down"
        case .twoSided: "arrow.up.and.line.horizontal.and.arrow.down"
        }
    }
}

/// A sketch being pulled into a solid.
struct ExtrudeTool: Equatable {
    /// The history as it was when the pull began; what Cancel goes back to.
    var base: DocumentContents
    /// The feature the pull will leave, already named, and updated as it goes.
    var feature: Feature
    var sketchLabel: String
    /// Where the arrow starts, in the document's coordinates, and which way
    /// it points: the middle of the sketch, and its plane's normal. Of an
    /// extrusion that starts at a face or a plane parallel to its sketch,
    /// the middle of the sketch moved onto that.
    var anchor: SIMD3<Double>
    var normal: SIMD3<Double>
    /// The sketch's plane as it stands in the document.
    var plane = Placement.identity
    /// The regions of the sketch it uses, picked on the canvas; none for
    /// the whole sketch. And how many the sketch has, to say so.
    var regions: [SketchRegionID] = []
    var regionCount = 0
    /// Signed: negative is against the normal.
    var distance = 0.0
    /// The calculation typed for the distance, which names the document's
    /// values: kept as the extrusion's length's, so that it follows them.
    /// Gone once the distance is changed any other way.
    var distanceFormula: String?
    var isSymmetric = false
    /// Two-sided: the other way from where it starts it goes a distance of
    /// its own as well, never negative. The distance is kept while another
    /// choice of sides is tried. Not with `isSymmetric`.
    var isTwoSided = false
    var secondDistance = 0.0
    /// The calculation typed for the second distance, kept as the
    /// inspector's field for it keeps it.
    var secondDistanceFormula: String?
    /// What the second side goes to: its distance, or through or up to the
    /// solid, as `reach` is for the first.
    var secondReach = ExtrudeReach.length {
        didSet {
            // A distance newly asked for goes as far as the first side.
            if secondReach == .length, secondDistance == 0 {
                secondDistance = abs(distance)
                secondDistanceFormula = nil
            }
        }
    }
    /// Its own distance, or through or up to the solid it works on; the
    /// distance's sign still says which way.
    var reach = ExtrudeReach.length
    var result = ExtrudeResult.auto
    /// The tip of the body the sketch's face belongs to, and of the active one.
    var host: UUID?
    var active: UUID?
    /// While the arrow is held: how far along it the grip is from the value.
    var grip: Double?
    /// Whether the arrow held is the second side's.
    var gripsSecond = false
    /// Changing an extrusion already in the history, in its place, rather
    /// than making a new one at the end.
    var isEditing = false

    /// What the inspector's header calls it.
    var heading: String { isEditing ? "Edit \(feature.label)" : "Extrude" }

    /// What the feature does, and to which solid; nil when the chosen result
    /// needs a solid and there is none.
    var operation: (SolidOperation, UUID?)? {
        let target = host ?? active
        switch result {
        case .auto:
            guard let host else { return (.new, nil) }
            return (isAgainst ? .cut : .add, host)
        case .newBody:
            return (.new, nil)
        case .union:
            return target.map { (.add, $0) } ?? (.new, nil)
        case .subtract:
            return target.map { (.cut, $0) }
        }
    }

    /// What the result picker's caption says.
    var resultTitle: String {
        guard result == .auto, let operation else { return result.title }
        switch operation.0 {
        case .new: return "New Body – Auto"
        case .add: return "Union – Auto"
        case .cut: return "Subtract – Auto"
        }
    }

    /// Degrees its sides lean out as they leave the sketch, in to narrow:
    /// the extrusion's own, which a pull leaves as it is.
    var taper: Double {
        if case let .extrude(extrude) = feature.kind { extrude.taper } else { 0 }
    }

    /// The calculation typed for the taper, kept as the inspector's Taper
    /// field keeps it.
    var taperFormula: String? { feature.formulas[Feature.formulaKey("Taper")] }

    /// Sets the taper, and the calculation it was typed as, if any.
    mutating func setTaper(_ degrees: Double, formula: String?) {
        guard case var .extrude(extrude) = feature.kind else { return }
        extrude.taper = degrees
        feature.kind = .extrude(extrude)
        feature.formulas[Feature.formulaKey("Taper")] = formula
    }

    /// How far on from the sketch it starts, the way it goes: the
    /// extrusion's own, which a pull leaves as it is.
    var startOffset: Double {
        if case let .extrude(extrude) = feature.kind { extrude.startOffset } else { 0 }
    }

    /// The calculation typed for the start offset, kept as the inspector's
    /// Start Offset field keeps it.
    var startOffsetFormula: String? { feature.formulas[Feature.formulaKey("Start Offset")] }

    /// Sets the start offset, and the calculation it was typed as, if any.
    mutating func setStartOffset(_ offset: Double, formula: String?) {
        guard case var .extrude(extrude) = feature.kind else { return }
        extrude.startOffset = offset
        feature.kind = .extrude(extrude)
        feature.formulas[Feature.formulaKey("Start Offset")] = formula
    }

    /// Where the pull starts: the arrow's anchor, moved on by the start
    /// offset the way it goes.
    var start: SIMD3<Double> { anchor + normal * way * startOffset }

    /// Whether it goes against the normal: the distance's sign, which a
    /// distance of zero keeps, so that a side pulled shut opens again
    /// the way it went.
    var isAgainst: Bool { distance.sign == .minus }

    /// One along the normal, minus one against it.
    var way: Double { isAgainst ? -1 : 1 }

    /// The distance as a field shows it: zero without its sign.
    var distanceShown: Double { distance == 0 ? 0 : distance }

    /// Which sides it goes to.
    var sides: ExtrudeSides {
        get { isSymmetric ? .symmetric : isTwoSided ? .twoSided : .oneSided }
        set {
            isSymmetric = newValue == .symmetric
            isTwoSided = newValue == .twoSided
            // A second side newly asked for goes as far as the first.
            if isTwoSided, secondDistance == 0 {
                secondDistance = abs(distance)
                secondDistanceFormula = nil
            }
        }
    }

    /// Whether the second side's arrow and distance are shown: two-sided
    /// with a distance of its own, whatever the first side goes to.
    var showsSecondArrow: Bool { isTwoSided && secondReach == .length }

    /// Where the second side's arrow is: its distance the other way from
    /// where the pull starts.
    var secondTip: SIMD3<Double> { start - normal * way * secondDistance }

    /// The second distance that puts its arrow `along` the arrow's line
    /// from the anchor. It stops at zero, where the first side begins.
    func secondDistance(headAt along: Double) -> Double { max(startOffset - way * along, 0) }

    /// Whether the arrow and its distance are shown and can be pulled:
    /// not right through the body, where no distance is its own and the
    /// panel says which way it goes.
    var showsArrow: Bool { reach != .throughAll }

    /// Whether it starts at a face or a plane rather than its sketch.
    var startsAtReference: Bool {
        guard case let .extrude(extrude) = feature.kind else { return false }
        return extrude.startFace != nil || extrude.startDatum != nil || extrude.startPlane != nil
    }

    /// What its start offset is counted from, as a help tag says it.
    var startOffsetHelp: String {
        let from = startsAtReference ? "the face or plane it starts at" : "the sketch"
        return "How far on from \(from) it starts, the way it goes; negative starts behind there."
    }

    /// The distance that puts the arrow's head `along` the arrow's line
    /// from its anchor, or half of it where it is symmetric: `along` less
    /// the start offset, which is on the side the distance goes.
    func distance(headAt along: Double) -> Double {
        let offset = startOffset
        guard offset != 0 else { return along }
        for way in isAgainst ? [-1.0, 1.0] : [1.0, -1.0] {
            let pulled = along - way * offset
            if pulled * way >= 0 { return pulled }
        }
        return 0
    }

    /// Why nothing can be made as things stand.
    var refusal: String? {
        guard let operation else {
            return "There is no body to subtract from."
        }
        if reach != .length, operation.1 == nil {
            return "\(reach.title) needs a body to go through or up to."
        }
        if reach != .length, reach != .throughAll, taper != 0 {
            return "Up to a face, its sides are straight: take off its taper."
        }
        if reach == .toShape, isSymmetric || (isTwoSided && secondReach != .length) {
            return "Up to the shape, it goes one way, with at most a distance the other way."
        }
        if isTwoSided, secondReach != .length {
            if operation.1 == nil {
                return "A second side \(secondReach == .throughAll ? "through all" : "up to a face") needs a body to go through or up to."
            }
            if secondReach != .throughAll, taper != 0 {
                return "Its second side up to a face, its sides are straight: take off its taper."
            }
        }
        return nil
    }

    var isEmpty: Bool { reach == .length && abs(distance) < 1e-6 }

    /// The history with the pull in it, or as it was while there is nothing
    /// to make yet.
    var contents: DocumentContents {
        guard !isEmpty, let (operation, target) = operation, case var .extrude(extrude) = feature.kind else {
            return base
        }
        switch reach {
        case .length: extrude.extent = .length(abs(distance))
        case .throughAll: extrude.extent = .throughAll
        case .toFirst: extrude.extent = .toFirst
        case .toLast: extrude.extent = .toLast
        case .toShape: extrude.extent = .toShape
        }
        extrude.isReversed = isAgainst
        extrude.isSymmetric = isSymmetric
        // The second side is the tool's to say one-sided and two-sided;
        // symmetric, what the extrusion had behind it is left as it is.
        if !isSymmetric {
            extrude.lengthBehind = showsSecondArrow ? secondDistance : 0
            extrude.extentBehind = isTwoSided ? secondReach.beyondDistance : nil
            if extrude.extentBehind?.isUpTo != true { extrude.offsetBehind = 0 }
        }
        extrude.operation = operation
        extrude.target = target
        extrude.regions = regions
        var made = feature
        made.kind = .extrude(extrude)
        // Under the key the inspector's Length field keeps it.
        made.formulas[Feature.formulaKey("Length")] = reach == .length ? distanceFormula : nil
        // And the second distance under the key the inspector's field for it has.
        if !isSymmetric {
            made.formulas[Feature.formulaKey("Length Behind")] = showsSecondArrow ? secondDistanceFormula : nil
        }
        var contents = base
        contents.put(made)
        return contents
    }

    /// Where the arrow's head is.
    var tip: SIMD3<Double> { start + normal * (isSymmetric ? distance / 2 : distance) }
}

/// Choosing where a new sketch goes.
struct PlanePick: Equatable {
    var hovered: PrincipalPlane?
    /// Where the planes on offer stand: the active part's frame, so that
    /// they are that part's own XY, XZ and YZ.
    var frame = Placement.identity

    /// A point of the part's, in the document.
    func place(_ point: SIMD3<Float>) -> SIMD3<Float> {
        frame.isIdentity ? point : SIMD3<Float>(frame.place(SIMD3<Double>(point)))
    }

    /// The corners of `plane`'s tile in the document: see `PrincipalPlane.tile`.
    func tile(_ plane: PrincipalPlane, size: Float, toward: SIMD3<Float>) -> [SIMD3<Float>] {
        let local = frame.isIdentity ? toward : SIMD3<Float>(frame.rotation.inverse.act(SIMD3<Double>(toward)))
        return plane.tile(size: size, toward: local).map(place)
    }
}

extension PrincipalPlane {
    /// The tile that stands for the plane while one is being chosen: a
    /// square a little way out from the origin, on the side of each axis
    /// that faces the eye, so that the three stand apart from wherever they
    /// are looked at. `size` is the tile's side, `toward` the direction
    /// from the model to the eye.
    func tile(size: Float, toward: SIMD3<Float>) -> [SIMD3<Float>] {
        let near = size * 0.35, far = near + size
        let corners: [(Float, Float)] = [(near, near), (far, near), (far, far), (near, far)]
        let x: Float = toward.x >= 0 ? 1 : -1, y: Float = toward.y >= 0 ? 1 : -1, z: Float = toward.z >= 0 ? 1 : -1
        return corners.map { u, v in
            switch self {
            case .xy: SIMD3(u * x, v * y, 0)
            case .xz: SIMD3(u * x, 0, v * z)
            case .yz: SIMD3(0, u * y, v * z)
            }
        }
    }

    var planeName: String { rawValue.uppercased() }
}

extension DocumentSession {
    // MARK: Choosing a plane

    /// Sketch, from the rail: straight onto the flat face that is selected,
    /// and otherwise by asking which plane.
    func startSketch() {
        cancelAnyTool()
        if let datum = pickedDatumPlane {
            newSketch(onDatum: datum)
            return
        }
        if let origin = pickedOriginPlane {
            newSketch(onOrigin: origin)
            return
        }
        if let plane = pickedPlane {
            newSketch(on: plane, host: pickedHost)
            return
        }
        finishSketch()
        selection = []
        subSelection = []
        let contents = current
        planePick = PlanePick(frame: activePart(in: contents).flatMap { contents.partFrames[$0] } ?? .identity)
    }

    /// How big a plane tile is, for a view that frames `radius`.
    static func tileSize(forRadius radius: Float) -> Float { max(radius, 1e-3) * 0.3 }

    /// The principal plane whose tile is under a point on screen.
    func planeTile(at point: CGPoint, in size: CGSize) -> PrincipalPlane? {
        let projection = viewpoint.screenProjection(in: size, model: model)
        let side = Self.tileSize(forRadius: viewpoint.radius(in: model))
        let pointer = SIMD2(Float(point.x), Float(point.y))
        // The nearest one, where two overlap on screen.
        var best: (plane: PrincipalPlane, depth: Float)?
        for plane in PrincipalPlane.allCases {
            let corners = (planePick ?? PlanePick()).tile(plane, size: side, toward: viewpoint.direction)
            let onScreen = corners.compactMap { projection.project($0) }
            guard onScreen.count == corners.count, Self.contains(onScreen, pointer) else { continue }
            let center = corners.reduce(SIMD3<Float>.zero, +) / Float(corners.count)
            let depth = simd_dot(center - projection.eye, projection.forward)
            if best == nil || depth < best!.depth { best = (plane, depth) }
        }
        return best?.plane
    }

    /// Whether a polygon on screen contains a point.
    static func contains(_ polygon: [SIMD2<Float>], _ point: SIMD2<Float>) -> Bool {
        var inside = false
        var previous = polygon[polygon.count - 1]
        for corner in polygon {
            if (corner.y > point.y) != (previous.y > point.y),
               point.x < (previous.x - corner.x) * (point.y - corner.y) / (previous.y - corner.y) + corner.x {
                inside.toggle()
            }
            previous = corner
        }
        return inside
    }

    func planeHover(at point: CGPoint?, in size: CGSize) {
        guard planePick != nil else { return }
        let hovered = point.flatMap { planeTile(at: $0, in: size) }
        if planePick?.hovered != hovered { planePick?.hovered = hovered }
    }

    /// A click while a plane is being chosen: a tile, or a flat face of a
    /// solid. True when the click was taken, which is always — a click on
    /// nothing leaves the choice open rather than selecting.
    func planeClick(at point: CGPoint, in size: CGSize, face: DimensionalSubElement?) -> Bool {
        guard planePick != nil else { return false }
        if let plane = planeTile(at: point, in: size) {
            planePick = nil
            newSketch(on: plane.placement)
            return true
        }
        if let face, case .face = face.element { planeTake(face) }
        return true
    }

    /// A face chosen while a plane is being chosen, by a click on it or
    /// from the menu of what is under a right-click: the sketch begins on
    /// it where it is flat, and where it is not, that is said.
    func planeTake(_ face: DimensionalSubElement) {
        guard planePick != nil else { return }
        subSelection = [face]
        if let plane = pickedPlane {
            let host = pickedHost
            planePick = nil
            newSketch(on: plane, host: host)
        } else {
            subSelection = []
            status = "That face is not flat; a sketch needs a plane."
        }
    }

    /// Leaves the sketch, and takes it out of the history again if nothing
    /// was drawn in it.
    func exitSketch() {
        planePick = nil
        guard let editing else { return }
        let id = editing.featureID
        let isEmpty = editing.geometry.isEmpty
        finishSketch()
        if isEmpty {
            commit?("Discard Empty Sketch") { $0.remove([id]) }
            selection = []
        } else {
            selection = [id]
        }
    }

    // MARK: Extruding

    /// The one sketch selected, when nothing has swept it yet and it closes
    /// something: what Extrude can start from.
    func extrudable(in contents: DocumentContents) -> Feature? {
        guard selection.count == 1, let feature = contents.feature(selection.first),
              case let .sketch(sketch) = feature.kind, !sketch.segments.isEmpty,
              state(of: feature.id)?.isConsumed != true
        else { return nil }
        return feature
    }

    func beginExtrude(in contents: DocumentContents) {
        cancelPattern()
        cancelHoles()
        endFeatureEdit()
        guard tool == nil, let feature = extrudable(in: contents), case let .sketch(sketch) = feature.kind else {
            return
        }
        finishSketch()
        planePick = nil

        // The regions picked of it, if any; and the middle of what is
        // swept, on the plane.
        let regions = regions(of: feature.id, sketch)
        let chosen = pickedRegions(of: feature.id)
        let middle = Self.middle(of: sketch, regions: chosen, in: regions) ?? .zero
        regionPick = nil
        // The sketch's plane as it stands in the document: the arrow is
        // drawn and pulled there.
        let plane = contents.frame(of: feature.id).then(self.plane(of: sketch, id: feature.id))
        var scratch = contents
        let made = scratch.add(.extrude(Feature.Extrude(sketch: feature.id)), named: "Extrude")

        var body = sketchHosts[feature.id].flatMap { contents.body(containing: $0)?.tip }
        // A body with nothing in it yet is nothing to build onto: what is
        // swept from a sketch drawn in it is its first solid.
        if startsNewBody || contents.feature(body)?.isEmptyBody == true { body = nil }
        tool = ExtrudeTool(
            base: contents, feature: made, sketchLabel: feature.label,
            anchor: plane.place(SIMD3(middle.x, middle.y, 0)), normal: plane.zAxis,
            plane: plane, regions: chosen, regionCount: regions.regions.count,
            host: body,
            active: activeBody(in: contents).flatMap { contents.body(containing: $0)?.tip }
                .flatMap { contents.feature($0)?.isEmptyBody == true ? nil : $0 }
        )
        status = nil
        turnToSeeArrow(along: plane.zAxis)
    }

    /// Looked at square on, an arrow points at the eye and cannot be
    /// pulled; turns the view far enough to see it from the side.
    /// It glides there, as a turn of the view does: the camera is the
    /// scene's own, which a SwiftUI animation does not reach, so it would
    /// otherwise jump, most of all from square onto a sketch just left.
    func turnToSeeArrow(along axis: SIMD3<Double>) {
        // From where the view is going, where it is on its way: begun
        // before a sketch's view has come round square to it, the arrow
        // would be judged in sight and then be turned end on.
        let from = viewGoal ?? viewpoint
        let facing = abs(simd_dot(from.direction, SIMD3<Float>(axis)))
        guard facing > 0.92 else { return }
        var goal = viewpoint
        goal.turntable = from.turntable
        goal.target = from.target
        goal.zoom = from.zoom
        goal.fitRadius = from.fitRadius
        goal.projection = from.projection
        goal.roll = 0
        goal.azimuth += 0.6
        goal.elevation = goal.elevation > 0.5 ? goal.elevation - 0.85 : min(goal.elevation + 0.5, 1.2)
        glide(to: goal, duration: Self.turnDuration)
    }

    /// Changes the pull and shows what it now makes.
    func updateTool(_ change: (inout ExtrudeTool) -> Void) {
        guard var changed = tool else { return }
        change(&changed)
        guard changed != tool else { return }
        let before = tool?.contents
        tool = changed
        if changed.contents != before { preview(changed.contents) }
    }

    /// Why the pull, as it stands, makes nothing: the kernel's own words
    /// when it refused, or the tool's when it could not ask.
    var toolFailure: String? {
        guard let tool else { return nil }
        if let refusal = tool.refusal { return refusal }
        guard !tool.isEmpty, !isBuilding else { return nil }
        return state(of: tool.feature.id)?.error
    }

    /// Done: the pull goes into the history as one step.
    func finishTool() {
        guard let finished = tool else { return }
        guard !finished.isEmpty, finished.refusal == nil else {
            cancelTool()
            return
        }
        let contents = finished.contents
        tool = nil
        commit?(finished.isEditing ? "Change \(finished.feature.label)" : "Extrude") { document in
            // Only onto the history the pull started from.
            guard document == finished.base else { return }
            document = contents
            document.releaseSketches(usedBy: finished.feature.id)
        }
        selection = [finished.feature.id]
        startsNewBody = false
        if let made = contents.body(containing: finished.feature.id)?.base { makeActive(body: made) }
        endFeatureEdit()
    }

    /// Cancel: back to the history as it was.
    func cancelTool() {
        guard let canceled = tool else { return }
        tool = nil
        preview(canceled.base)
        endFeatureEdit()
    }

    /// The document changed by some other hand — an undo — while a pull was
    /// under way: the pull was of a history that is no longer there.
    func documentChanged(to contents: DocumentContents) {
        // What the values come to is worked out from the values and the
        // features, and from the model, which a build that follows tells
        // again: a change to a drawing or the exports leaves it as it was.
        let isAlike = valuesContents?.buildsAlike(contents) == true
        valuesContents = contents
        if !isAlike { reportValues(of: contents, measuring: evaluation) }
        let hadTool = hasTool
        if let tool, tool.base != contents, tool.contents != contents { self.tool = nil }
        if let patternTool, patternTool.base != contents, patternTool.contents != contents { self.patternTool = nil }
        if let holeTool, holeTool.base != contents, holeTool.contents != contents { self.holeTool = nil }
        if let fastenerTool, fastenerTool.base != contents, fastenerTool.contents != contents { self.fastenerTool = nil }
        // A feature being changed with its tool goes with the tool.
        if hadTool, !hasTool { endFeatureEdit() }
        if let decalHold, decalHold.base != contents { self.decalHold = nil }
    }

    /// Where the arrow's head is on screen.
    func toolHandle(in size: CGSize) -> CGPoint? {
        guard let tool, tool.showsArrow else { return nil }
        return viewpoint.project(SIMD3<Float>(tool.tip), in: size, model: model)
    }

    /// Where the second side's arrow is on screen, two-sided.
    func toolSecondHandle(in size: CGSize) -> CGPoint? {
        guard let tool, tool.showsSecondArrow else { return nil }
        return viewpoint.project(SIMD3<Float>(tool.secondTip), in: size, model: model)
    }

    /// How near the arrow's head, in points, a press has to be to take hold.
    static let handleReach: CGFloat = 34

    /// Whether a point on screen is within reach of either arrow.
    func isOnToolHandle(_ point: CGPoint, in size: CGSize) -> Bool {
        [toolHandle(in: size), toolSecondHandle(in: size)].contains { handle in
            handle.map { hypot($0.x - point.x, $0.y - point.y) <= Self.handleReach } ?? false
        }
    }

    /// Whether a point on screen is within reach of an arrow whose head is
    /// at `tip`.
    func isOnArrow(_ tip: SIMD3<Double>?, _ point: CGPoint, in size: CGSize) -> Bool {
        guard let tip, let head = viewpoint.project(SIMD3<Float>(tip), in: size, model: model) else { return false }
        return hypot(head.x - point.x, head.y - point.y) <= Self.handleReach
    }

    /// The button went down on the canvas. True when it took hold of an
    /// arrow, which makes the drag that follows a pull rather than an
    /// orbit: the nearer of the two within reach, and the first side's
    /// where they are as near.
    func toolPress(at point: CGPoint, in size: CGSize) -> Bool {
        func reach(_ handle: CGPoint?) -> CGFloat? {
            guard let handle else { return nil }
            let away = hypot(handle.x - point.x, handle.y - point.y)
            return away <= Self.handleReach ? away : nil
        }
        let first = reach(toolHandle(in: size)), second = reach(toolSecondHandle(in: size))
        guard let tool, first != nil || second != nil,
              let along = distanceAlongArrow(under: point, in: size)
        else { return false }
        let takesSecond = second.map { $0 < (first ?? .infinity) } ?? false
        // From the head, which is the start offset on from the anchor too.
        let head = simd_dot((takesSecond ? tool.secondTip : tool.tip) - tool.anchor, tool.normal)
        updateTool { $0.grip = along - head; $0.gripsSecond = takesSecond }
        return true
    }

    /// The pointer moved with the arrow held. `snaps` is off while the key
    /// that lets it go anywhere is down.
    func toolDrag(to point: CGPoint, in size: CGSize, ended: Bool, snaps: Bool = true) {
        guard let tool, let grip = tool.grip else { return }
        let along = distanceAlongArrow(under: point, in: size)
        if tool.gripsSecond, let along {
            // The second side's arrow: its distance alone, the first side
            // and what it goes to as they were.
            var second = tool.secondDistance(headAt: along - grip)
            if snaps {
                let perPoint = unitsPerPoint(at: tool.anchor, in: size)
                let pulled = DragSteps.caught(second, from: tool.secondDistance, unitsPerPoint: perPoint, fine: 0.1)
                second = max(pulled.value, 0)
                if pulled.landed { Haptics.detent() }
            } else {
                second = (second * 10).rounded() / 10
            }
            updateTool { $0.secondDistance = second; $0.secondDistanceFormula = nil }
        }
        if !tool.gripsSecond, let along {
            var distance = tool.distance(headAt: along - grip)
            if tool.isSymmetric { distance *= 2 }
            if snaps {
                // To a tenth, so the numbers that come out are ones to
                // read, and onto a round number from near one, which is
                // felt: zero, where adding turns to cutting, among them.
                let perPoint = unitsPerPoint(at: tool.anchor, in: size) * (tool.isSymmetric ? 2 : 1)
                let pulled = DragSteps.caught(distance, from: tool.distance, unitsPerPoint: perPoint, fine: 0.1)
                distance = pulled.value
                if pulled.landed { Haptics.detent() }
            } else {
                distance = (distance * 10).rounded() / 10
            }
            // Two-sided, each arrow has its own side: the first stops at
            // where the pull starts, and does not turn the extrusion round
            // and send the second side across. Flip Direction does that.
            if tool.isTwoSided, distance == 0 || (distance < 0) != tool.isAgainst {
                distance = Double(sign: tool.isAgainst ? .minus : .plus, exponent: 0, significand: 0)
            }
            // Pulled, it goes as far as it is pulled.
            updateTool { $0.distance = distance; $0.distanceFormula = nil; $0.reach = .length }
        }
        if ended { updateTool { $0.grip = nil; $0.gripsSecond = false } }
    }

    /// The model's units in a point on screen, at a point of the model:
    /// what says which round numbers a size dragged there is caught by
    /// (see `DragSteps`).
    func unitsPerPoint(at point: SIMD3<Double>, in size: CGSize) -> Double {
        let projection = viewpoint.screenProjection(in: size, model: model)
        return 1 / Double(max(projection.pointsPerUnit(at: SIMD3<Float>(point)), 1e-9))
    }

    /// How far along the arrow's line the point under the pointer is: where
    /// that line comes closest to the line of sight through the pointer.
    /// Nil when the two run together, and the pointer says nothing about it.
    private func distanceAlongArrow(under point: CGPoint, in size: CGSize) -> Double? {
        guard let tool else { return nil }
        let ray = viewpoint.ray(through: point, in: size, model: model)
        let origin = SIMD3<Double>(ray.origin), sight = simd_normalize(SIMD3<Double>(ray.direction))
        let across = simd_dot(tool.normal, sight)
        let denominator = 1 - across * across
        guard denominator > 0.02 else { return nil }
        let offset = tool.anchor - origin
        return (across * simd_dot(sight, offset) - simd_dot(tool.normal, offset)) / denominator
    }
}

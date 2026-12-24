// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

/// What can be drawn into a sketch.
enum SketchTool: String, CaseIterable, Identifiable {
    case select, line, polyline, rectangle, centerRectangle, circle, arc, spline, point
    case polygon, slot, ellipse
    /// The ones that change what is drawn rather than add to it.
    case fillet, chamfer, trim, offset
    /// Deletes what it touches (PencilTools.swift).
    case erase
    /// Takes an edge or a corner of the model into the sketch, to follow it.
    case project
    /// Picks what to measure and puts a dimension on it, of the kind the
    /// picks call for (see SketchDimensionTool.swift).
    case dimension

    var id: String { rawValue }
    var title: String { self == .centerRectangle ? "Center Rectangle" : self == .erase ? "Eraser" : rawValue.capitalized }

    /// Drawn through as many points as are clicked, until told to stop.
    var isChain: Bool { self == .polyline || self == .spline }

    /// How many sides the Polygon tool can be told to draw, each a choice
    /// on its tile. Any other number is written in the text:
    /// `polygon(sides = 7, …)`.
    static let polygonSides = [3, 5, 6, 8]

    /// What a polygon of so many sides is called.
    static func polygonTitle(_ sides: Int) -> String {
        switch sides {
        case 3: "Triangle"
        case 4: "Square"
        case 5: "Pentagon"
        case 6: "Hexagon"
        case 7: "Heptagon"
        case 8: "Octagon"
        default: "Polygon of \(sides) Sides"
        }
    }

    static func polygonSymbol(_ sides: Int) -> Symbol {
        switch sides {
        case 3: "triangle"
        case 5: "pentagon"
        case 8: "octagon"
        default: "hexagon"
        }
    }

    var symbol: Symbol {
        switch self {
        case .select: "cursorarrow"
        case .line: "line.diagonal"
        case .polyline: "point.topleft.down.to.point.bottomright.curvepath"
        case .rectangle: "rectangle"
        case .centerRectangle: "rectangle.center.inset.filled"
        case .spline: "scribble.variable"
        case .polygon: "hexagon"
        case .slot: "capsule"
        case .ellipse: "oval"
        case .fillet: .fillet
        case .chamfer: .chamfer
        case .trim: "scissors"
        case .erase: "eraser"
        case .offset: "square.on.square.dashed"
        case .circle: "circle"
        case .arc: "circle.bottomhalf.filled"
        case .point: "smallcircle.filled.circle"
        case .project: "cube.transparent"
        case .dimension: "arrow.left.and.line.vertical.and.arrow.right"
        }
    }

    /// Whether a click places a point rather than picking something.
    var draws: Bool { self != .select && self != .dimension && self != .erase }

    /// What it cuts a corner back with, for the two that do.
    var cut: SketchCornerCut? {
        switch self {
        case .fillet: .fillet
        case .chamfer: .chamfer
        default: nil
        }
    }

    /// How many clicks make the shape. A polyline has no fixed count: it ends
    /// when told to.
    var clicks: Int? {
        switch self {
        case .select, .dimension, .erase: nil
        case .point: 1
        case .line, .rectangle, .centerRectangle, .circle, .polygon, .offset: 2
        case .arc, .slot, .ellipse: 3
        case .trim, .project: 1
        // A corner, or the two lines that make it, and then how far back.
        case .fillet, .chamfer: nil
        case .polyline, .spline: nil
        }
    }

    /// What to say before the click numbered `placed` (from zero): nothing
    /// for Select, which does what a click does anywhere.
    func prompt(after placed: Int) -> String {
        switch (self, placed) {
        case (.select, _): ""
        case (.line, 0): "Click where the line starts"
        case (.line, _): "Click where it ends — the next line carries on from there; double-click or Esc ends"
        case (.polyline, 0): "Click the first point"
        case (.polyline, 1): "Click the next point"
        case (.polyline, _): "Next point — double-click or Esc ends, the first point closes"
        case (.rectangle, 0): "Click a corner"
        case (.rectangle, _): "Click the opposite corner"
        case (.centerRectangle, 0): "Click the middle"
        case (.centerRectangle, _): "Click a corner"
        case (.spline, 0): "Click the first point"
        case (.spline, 1): "Click the next control point the curve is drawn towards"
        case (.spline, _): "Next control point — double-click or Esc ends, the first one closes"
        case (.polygon, 0): "Click the middle of the polygon"
        case (.polygon, _): "Click a corner"
        case (.slot, 0): "Click the middle of one end"
        case (.slot, 1): "Click the middle of the other end"
        case (.slot, _): "Click to set how wide it is"
        case (.ellipse, 0): "Click the center"
        case (.ellipse, 1): "Click the end of one axis"
        case (.ellipse, _): "Click to set the other axis"
        case (.fillet, 0): "Click a corner between two lines to round it, or one of the lines"
        case (.fillet, _): "Move away from the corner and click to set the radius"
        case (.chamfer, 0): "Click a corner between two lines to cut it off, or one of the lines"
        case (.chamfer, _): "Move away from the corner and click to set the distance"
        case (.trim, _): "Click the part of a line to cut away"
        case (.erase, _): "Click what to delete, or drag across it"
        case (.offset, 0): "Click a line, circle or arc to draw beside"
        case (.offset, _): "Click where the new one should pass"
        case (.circle, 0): "Click the center"
        case (.circle, _): "Click to set the radius"
        case (.arc, 0): "Click the center"
        case (.arc, 1): "Click where the arc starts"
        case (.arc, _): "Sweep round and click where it ends"
        case (.point, _): "Click to place a point"
        case (.project, _): "Click an edge of the model to project it, or near its end for the corner"
        case (.dimension, _): "Click what to dimension, then where the number goes"
        }
    }
}

/// A sketch being drawn into.
///
/// Held only while the mode is active. Everything in it is UI state — which
/// tool, which clicks are pending, what is selected — except the plane, which
/// is where the sketch actually is and what turns a click into a coordinate,
/// and the sketch's own contents, which `refresh` keeps in step with the core.
///
/// Geometry and constraints are addressed by position, and positions shift
/// when something before them is deleted or an undo takes it away. So
/// everything here that names one — the selection, the snaps of a shape half
/// drawn, the highlighted constraint — is checked again on every refresh, and
/// whatever no longer names what it did is let go.
struct SketchSession: Equatable {
    var featureID: UUID
    var label: String
    var plane: SketchPlane
    /// The document's unit, which its dimensions are said and typed in.
    var lengthUnit = LengthUnit.millimeter
    /// Selection to start with, new sketch or old: a click picks what is
    /// there until a drawing tool is chosen.
    var tool: SketchTool = .select {
        didSet {
            // A half-drawn shape belongs to the tool that started it.
            guard tool != oldValue else { return }
            pending = []
            run = nil
            cornerLine = nil
            // The corners already selected are the ones to cut, all alike.
            corners = tool.cut == nil ? [] : selectedCorners
            dimensionPicks = []
            dimensionKind = nil
        }
    }
    /// What the Dimension tool has picked to measure, in order, before its
    /// number is put down.
    var dimensionPicks: [SketchElement] = []
    /// The kind of dimension asked for by Tab or the tile's menu, in place
    /// of the one the picks call for: for the next dimension only.
    var dimensionKind: SketchConstraintCommand?
    /// The clicks of the shape being drawn, as snapped.
    var pending: [SketchSnap] = []
    /// Whether what the tools draw goes in as construction geometry: lines,
    /// circles and the rest that guide the sketch and are not part of its
    /// profile. It stays as it is from tool to tool, until turned off or the
    /// sketch is left.
    var drawsConstruction = false
    /// How many sides the Polygon tool draws: a hexagon's, until another
    /// is taken from its tile.
    var polygonSides = 6
    /// What the Rectangle tools round a rectangle's corners to: nothing,
    /// for sharp corners, until a radius is given in the inspector.
    var rectangleRadius = 0.0
    /// Where the run of lines being drawn began: the start of its first
    /// line, once that line is in the sketch. Coming back to it closes the
    /// run.
    var run: SketchElement?
    /// The corners the fillet or chamfer tool is about to cut back, once
    /// picked; the next click says how far.
    var corners: [SketchCorner] = []
    /// The first of two lines clicked to say which corner, while the second
    /// is waited for.
    var cornerLine: Int?
    /// How close a click has to be to count as meaning something. Set from the
    /// canvas on every click, so it is a fixed distance on screen rather than
    /// in the model — which is what "near" means to whoever is clicking, and
    /// what keeps it as forgiving zoomed in as zoomed out.
    var snapDistance: Double = 0.5

    /// Everything the sketch is made of, refreshed after every change so the
    /// selection, the snapping and the hit test are aimed at what is there.
    var geometry: [SketchGeometry] = []
    var constraints: [SketchConstraint] = []
    var solver: SketchSolverState?
    /// What is selected, in the order it was clicked — which matters: the
    /// third point of a symmetric constraint is the one the other two mirror
    /// about.
    var selected: [SketchElement] = []
    /// The constraints picked, shown on the canvas by lighting up what they
    /// constrain: one in the inspector's list or by its number or mark, or
    /// all those the solver flags at once, from the right rail's status.
    /// Held whole, not by position alone, so a refresh can tell whether the
    /// position still means each.
    var pickedConstraints: [SketchConstraint] = []
    /// The constraint picked, while it is the only one; set, it is picked
    /// alone, and nil lets go of them all.
    var highlighted: SketchConstraint? {
        get { pickedConstraints.count == 1 ? pickedConstraints[0] : nil }
        set { pickedConstraints = newValue.map { [$0] } ?? [] }
    }
    /// The dimension whose number is being typed over on the canvas, by its
    /// position among the constraints.
    var editingDimension: Int?
    /// The spline whose equation is being typed on the canvas, by its
    /// position among the geometry.
    var editingEquation: Int?
    /// The mirror or pattern being set up or changed, while one is (see
    /// SketchPatterns.swift). What it repeats is shown as the selection.
    var patternEdit: SketchPatternEdit?

    /// The "Equation" constraint that holds the spline at `curve`, if one
    /// does.
    func equation(on curve: Int) -> SketchConstraint? {
        constraints.first { $0.kind == .equation && $0.elements.first?.geometry == curve }
    }

    init(featureID: UUID, label: String, plane: SketchPlane) {
        self.featureID = featureID
        self.label = label
        self.plane = plane
    }

    /// What the status line should say; empty with nothing to say.
    var prompt: String {
        if let patternEdit { return patternEdit.prompt }
        if tool == .dimension { return dimensionPrompt }
        if tool == .erase { return tool.prompt(after: 0) }
        guard tool.draws else {
            if selected.isEmpty, let highlighted {
                // By its kind, as its tile calls it, and its own name if
                // it has one: not its place in the list, which reads as a
                // number it holds.
                let type = highlighted.type
                let kind = SketchConstraintCommand(rawValue: type.prefix(1).lowercased() + type.dropFirst())?.title ?? type
                let what = highlighted.name.isEmpty ? kind : "\(kind) \(highlighted.name)"
                return "\(what) picked — Delete takes it out, Esc lets it go"
            }
            if selected.isEmpty, pickedConstraints.count > 1 {
                return "\(pickedConstraints.count) constraints picked — Delete takes them out, Esc lets them go"
            }
            guard !selected.isEmpty else { return tool.prompt(after: 0) }
            // What can be done to pieces picked that nothing else says.
            return deletableGeometry.isEmpty ? "\(selected.count) selected" : "\(selected.count) selected — Q turns construction on or off"
        }
        if tool.cut != nil {
            if cornerLine != nil { return "Click the other line of the corner" }
            return tool.prompt(after: corners.isEmpty ? 0 : 1)
        }
        if tool == .polygon, pending.isEmpty {
            return "Click the middle of the \(SketchTool.polygonTitle(polygonSides).lowercased())"
        }
        return tool.prompt(after: pending.count)
    }

    /// Whether Return has something to finish: a polyline with a line in it
    /// yet, or a run of lines.
    var endsOnReturn: Bool {
        tool.isChain ? pending.count >= 2 : tool == .line && !pending.isEmpty
    }

    /// The corners among what is selected: each selected point two lines
    /// meet at, and each pair of selected lines that meet.
    var selectedCorners: [SketchCorner] {
        var found = [SketchCorner]()
        func note(_ corner: SketchCorner?) {
            guard let corner, !found.contains(where: { Set($0.lines) == Set(corner.lines) }) else { return }
            found.append(corner)
        }
        let lines = selected.filter { !$0.isPoint && geometry.piece(at: $0.geometry)?.kind == .line }.map(\.geometry)
        for element in selected where element.isPoint {
            note(geometry.location(of: element).flatMap { try? geometry.corner(at: $0) })
        }
        for (index, line) in lines.enumerated() {
            for other in lines.dropFirst(index + 1) { note(try? geometry.corner(between: line, and: other)) }
        }
        return found
    }

    /// The size the pointer at `point` asks for of the tool's cut: measured
    /// from whichever picked corner it is nearest.
    func cornerSize(at point: SIMD2<Double>) -> Double? {
        guard let cut = tool.cut else { return nil }
        func reach(_ corner: SketchCorner) -> Double {
            geometry.location(of: corner.first).map { simd_distance($0, point) } ?? .infinity
        }
        guard let nearest = corners.min(by: { reach($0) < reach($1) }) else { return nil }
        return geometry.cornerSize(nearest, cut, through: point)
    }

    /// The first vertex of a polyline, once there are enough after it that
    /// returning there would close a profile rather than double back.
    var closingVertex: SIMD2<Double>? {
        tool.isChain && pending.count >= 3 ? pending[0].point : nil
    }

    /// Where a pointer snaps to, given what is pending. What it was snapped
    /// to a moment ago, `held`, is kept a little further than it is caught
    /// from (see `SketchSnapper.snap`).
    func snap(_ point: SIMD2<Double>, tolerance: Double, holding held: SketchSnap.Target? = nil) -> SketchSnap {
        SketchSnapper.snap(point, in: geometry, tolerance: tolerance, pendingStart: closingVertex, holding: held)
    }

    /// Kinds of what is selected, for the rules that decide what the bar
    /// offers.
    var selectionKinds: [SketchSelectionKind] {
        selected.compactMap { SketchSelectionKind($0, in: geometry) }
    }

    /// The constraints the selection can take.
    var applicableConstraints: [SketchConstraintCommand] {
        let kinds = selectionKinds
        guard kinds.count == selected.count else { return [] }
        return SketchConstraintRules.commands(for: kinds)
    }

    /// Why the bar shows `command` disabled, though it applies to what is
    /// selected: what the sketch and the selection already say the solver
    /// would refuse. Nil when it is offered.
    func refusal(of command: SketchConstraintCommand) -> String? {
        SketchConstraintRules.refusal(for: command, selection: selected, geometry: geometry, solver: solver)
    }

    /// Geometry positions a delete would remove: the selected curves and
    /// sketch points. An end or a center is part of its curve, and selecting
    /// one says nothing about wanting the curve gone.
    var deletableGeometry: [Int] {
        Array(Set(selected.compactMap { element -> Int? in
            guard !element.isFixedReference, let piece = geometry.piece(at: element.geometry)
            else { return nil }
            return element.point == .curve || piece.kind == .point ? element.geometry : nil
        })).sorted()
    }

    /// Takes in the sketch as it now stands, and lets go of anything that no
    /// longer names what it did.
    mutating func refresh(
        geometry pieces: [SketchGeometry],
        constraints: [SketchConstraint],
        solver: SketchSolverState?
    ) {
        geometry = pieces
        self.constraints = constraints
        self.solver = solver
        selected = selected.filter { element in
            SketchSelectionKind(element, in: pieces) != nil
        }
        dimensionPicks = dimensionPicks.filter { ![nil, .spline].contains(SketchSelectionKind($0, in: pieces)) }
        pending = pending.map { $0.revalidated(against: pieces) }
        if let start = run, !pieces.stillNames(start) { run = nil }
        // A corner is one while its two ends are still in the same place.
        corners = corners.filter { corner in
            (try? pieces.corner(between: corner.first.geometry, and: corner.second.geometry)) == corner
        }
        if let line = cornerLine, pieces.piece(at: line)?.kind != .line { cornerLine = nil }
        if let editingDimension, constraints.first(where: { $0.id == editingDimension })?.isDimensional != true {
            self.editingDimension = nil
        }
        if let editingEquation, SketchSelectionKind(.curve(editingEquation), in: pieces) != .spline {
            self.editingEquation = nil
        }
        pickedConstraints = pickedConstraints.compactMap { picked in
            let now = constraints.first { $0.id == picked.id }
            return now?.type == picked.type && now?.elements == picked.elements ? now : nil
        }
    }

    /// The constraints the solver flags — those that conflict, take no
    /// freedom away or are malformed — in the list's order.
    var flaggedConstraints: [SketchConstraint] {
        guard let flagged = solver?.flagged, !flagged.isEmpty else { return [] }
        return constraints.filter { flagged.contains($0.id) }
    }

    /// Picks every constraint the solver flags, for Delete to take out and
    /// the inspector's list to show lit; picked already, lets them go. With
    /// none flagged it leaves what is picked as it is.
    mutating func pickFlagged() {
        let flagged = flaggedConstraints
        guard !flagged.isEmpty else { return }
        selected = []
        pickedConstraints = pickedConstraints.map(\.id) == flagged.map(\.id) ? [] : flagged
    }

    /// The dimension whose number is under a point, the topmost first.
    func dimension(at point: SIMD2<Double>) -> (constraint: SketchConstraint, layout: SketchDimensionLayout)? {
        let unitsPerPoint = snapDistance / 8
        for constraint in constraints.reversed() {
            if let layout = SketchDimensionLayout(constraint, in: geometry, unitsPerPoint: unitsPerPoint, unit: lengthUnit),
               layout.isOnLabel(point, unitsPerPoint: unitsPerPoint) {
                return (constraint, layout)
            }
        }
        return nil
    }

    /// The geometric constraint whose mark is under a point, the topmost
    /// first.
    func constraintMark(at point: SIMD2<Double>) -> SketchConstraint? {
        let unitsPerPoint = snapDistance / 8
        guard let mark = constraintMarks(unitsPerPoint: unitsPerPoint)
            .last(where: { $0.covers(point, unitsPerPoint: unitsPerPoint) })
        else { return nil }
        return constraints.first { $0.id == mark.constraint }
    }

    /// A dimension's number or a constraint's mark clicked: it is picked,
    /// on its own, for Delete to take out and the inspector's list to
    /// show lit; clicked again, it is let go.
    mutating func pick(_ constraint: SketchConstraint) {
        selected = []
        highlighted = highlighted?.id == constraint.id ? nil : constraint
    }

    /// A click with the select tool: the element under it joins the
    /// selection, or leaves it if it was already there; a click on nothing
    /// clears it. Either lets go of a constraint picked.
    mutating func select(at point: SIMD2<Double>) {
        highlighted = nil
        guard let hit = SketchHitTest.element(at: point, in: geometry, tolerance: snapDistance) else {
            selected = []
            return
        }
        if let index = selected.firstIndex(of: hit) {
            selected.remove(at: index)
        } else {
            selected.append(hit)
        }
    }

    /// Where each geometric constraint's mark goes, in the sketch's own
    /// coordinates, for a view where a point on screen covers
    /// `unitsPerPoint` of the sketch. One that holds curves has a mark by
    /// each of them; one that holds points only, as a coincidence does,
    /// or a point to a curve, has one by its point, or between its points.
    /// Marks on the same curve, or at the same point, are stepped along so
    /// they do not sit on one another.
    func constraintMarks(unitsPerPoint: Double) -> [SketchConstraintMark] {
        var marks = [SketchConstraintMark]()
        var marksOn = [Int: Int]()
        var marksAt = [SIMD2<Int>: Int]()
        for constraint in constraints where !constraint.isDimensional {
            // An equation's mark is what it says, beside its curve; left
            // out while it is open for typing there.
            if constraint.kind == .equation {
                guard let text = constraint.equation?.text, let curve = constraint.elements.first?.geometry,
                      curve != editingEquation, let piece = geometry.piece(at: curve) else { continue }
                let glyph = "ƒ  " + text
                let width = Double(glyph.count) * SketchConstraintMark.letterWidth
                marks.append(SketchConstraintMark(
                    constraint: constraint.id, glyph: glyph,
                    at: SketchConstraintMark.beside(piece, width: width, unitsPerPoint: unitsPerPoint),
                    halfWidth: width / 2
                ))
                continue
            }
            guard let glyph = SketchConstraintMark.glyph(for: constraint.type) else { continue }
            let curves = constraint.elements.filter { !$0.isPoint && !$0.isFixedReference }
            let atPoint = constraint.type == SketchConstraintKind.coincident.rawValue
                || constraint.type == SketchConstraintKind.pointOnObject.rawValue
            if !atPoint, !curves.isEmpty {
                for element in curves {
                    guard var piece = geometry.piece(at: element.geometry) else { continue }
                    // A B-spline's leg is marked as a line of its own.
                    if element.point == .leg {
                        guard let leg = piece.leg(element.index) else { continue }
                        piece = .line(from: leg.start, to: leg.end)
                        piece.id = -1000 * (element.geometry + 1) - element.index
                    }
                    let step = marksOn[piece.id, default: 0]
                    marksOn[piece.id] = step + 1
                    let at = piece.labelAnchor + SketchConstraintMark.offset(along: piece, step: step) * unitsPerPoint
                    marks.append(SketchConstraintMark(constraint: constraint.id, glyph: glyph, at: at))
                }
                continue
            }
            let places = constraint.elements.filter(\.isPoint).compactMap { geometry.location(of: $0) }
            guard !places.isEmpty else { continue }
            // A point on a curve is marked where the point is; points held
            // to one another, between them, which is where they meet for a
            // coincidence and the middle for a symmetry about a point.
            let place = constraint.type == SketchConstraintKind.pointOnObject.rawValue
                ? places[0] : places.reduce(.zero, +) / Double(places.count)
            let key = SIMD2(Int((place.x / unitsPerPoint).rounded()), Int((place.y / unitsPerPoint).rounded()))
            let step = marksAt[key, default: 0]
            marksAt[key] = step + 1
            let at = place + SIMD2(9 + Double(step) * 12, 9) * unitsPerPoint
            marks.append(SketchConstraintMark(constraint: constraint.id, glyph: glyph, at: at))
        }
        return marks
    }
}

extension SketchSession {
    /// Takes in `sketch` as it now stands, with what the solver makes of
    /// it: what a sketch opens with, in a window or for a picture with
    /// none, and what every edit after shows.
    ///
    /// Counting freedom costs more than a solve, so a drag goes without
    /// (`analyze` false) and keeps the last verdict until the pointer is
    /// let go.
    mutating func show(_ sketch: Feature.Sketch, analyze: Bool = true) {
        let state = analyze ? try? sketch.solved().state : solver
        refresh(geometry: sketch.geometry, constraints: sketch.constraints, solver: state)
    }

    /// Everything of the sketch that is drawn, as points of it: its
    /// curves, its dimensions with their numbers, its constraints' marks,
    /// for a view where a point on screen covers `unitsPerPoint` of the
    /// sketch. The numbers and the marks keep their size on screen, so
    /// how much of the sketch they cover depends on that.
    func drawnPoints(unitsPerPoint: Double) -> [SIMD2<Double>] {
        var points = geometry.flatMap { $0.polyline(segmentsPerTurn: 48) }
        for constraint in constraints where constraint.isDimensional {
            guard let layout = SketchDimensionLayout(
                constraint, in: geometry, unitsPerPoint: unitsPerPoint, unit: lengthUnit
            ) else { continue }
            points += layout.lines.flatMap { [$0.0, $0.1] } + layout.labelCorners(unitsPerPoint: unitsPerPoint)
        }
        let pad = SketchConstraintMark.reach * unitsPerPoint
        for mark in constraintMarks(unitsPerPoint: unitsPerPoint) {
            points += [mark.at - SIMD2(pad, pad), mark.at + SIMD2(pad, pad)]
        }
        return points
    }
}

extension Viewpoint {
    /// Frames all of `sketch` that is drawn (`SketchSession.drawnPoints`)
    /// in `room`, a rectangle of a canvas of `canvas` size, seen as the
    /// view looks now: what Fit does in a sketch, and how a picture of one
    /// is framed. False, and nothing done, with nothing drawn yet.
    @discardableResult
    mutating func frame(_ sketch: SketchSession, in room: CGRect, of canvas: CGSize, model: DimensionalModel) -> Bool {
        guard sketch.geometry.contains(where: { !$0.polyline(segmentsPerTurn: 48).isEmpty }),
              canvas.width > 1, canvas.height > 1 else { return false }
        // How much the numbers cover depends on the framing: worked out
        // again from each try, which settles in a few.
        for _ in 0..<4 {
            let unitsPerPoint = Double(visibleHalfHeight(in: model)) * 2 / Double(canvas.height)
            let points = sketch.drawnPoints(unitsPerPoint: unitsPerPoint)
            frame(points.map { sketch.plane.place($0) }, in: room, of: canvas, model: model)
        }
        return true
    }
}

/// A geometric constraint's mark on the canvas: a letter or sign by what
/// it holds, which a click picks.
struct SketchConstraintMark: Equatable {
    /// The constraint, by its position among the sketch's constraints.
    var constraint: Int
    var glyph: String
    /// Where it is drawn, in the sketch's own coordinates.
    var at: SIMD2<Double>
    /// Half how wide it is, in points, for one that is words rather than
    /// a sign: an equation's.
    var halfWidth = 0.0

    /// How near a click has to be to a mark's middle to pick it, in points.
    static let reach = 8.0
    /// About how wide a letter of a mark is, in points.
    static let letterWidth = 6.2

    /// Whether a click at `point` is on it.
    func covers(_ point: SIMD2<Double>, unitsPerPoint: Double) -> Bool {
        let off = point - at
        guard halfWidth > 0 else { return simd_length(off) <= Self.reach * unitsPerPoint }
        return abs(off.x) <= halfWidth * unitsPerPoint && abs(off.y) <= Self.reach * unitsPerPoint
    }

    /// Where an equation's text goes by its curve: halfway along it, on
    /// the side below it, out far enough that text `width` points wide
    /// clears the curve's tangent there.
    static func beside(_ piece: SketchGeometry, width: Double, unitsPerPoint: Double) -> SIMD2<Double> {
        let along = piece.polyline()
        guard along.count >= 2 else { return piece.labelAnchor }
        let middle = along.count / 2
        let run = along[min(middle + 1, along.count - 1)] - along[max(middle - 1, 0)]
        var normal = SIMD2(-run.y, run.x) / max(simd_length(run), 1e-12)
        if normal.y > 0 { normal = -normal }
        let out = 12 + abs(normal.x) * width / 2 + abs(normal.y) * 7
        return along[middle] + normal * out * unitsPerPoint
    }

    /// Mostly from FreeCAD's own constraint icons, as letters and signs.
    static func glyph(for type: String) -> String? {
        switch type {
        case "Coincident": "⊙"
        case "PointOnObject": "∈"
        case "Horizontal": "H"
        case "Vertical": "V"
        case "Parallel": "∥"
        case "Perpendicular": "⊥"
        case "Equal": "="
        case "Tangent": "T"
        case "Symmetric": "⋈"
        case "Block": "⊠"
        default: nil
        }
    }

    /// Off to one side of a curve, in points: square to a line, and further
    /// along it for each mark already there.
    static func offset(along piece: SketchGeometry, step: Int) -> SIMD2<Double> {
        guard piece.kind == .line else { return SIMD2(12 + Double(step) * 12, 12) }
        let run = piece.end - piece.start
        let length = max(simd_length(run), 1e-12)
        let along = run / length
        // The side away from where a dimension's number goes.
        let normal = SIMD2(-along.y, along.x)
        return normal * 12 + along * (Double(step) * 14 - 20)
    }
}

/// Where the pointer is over the sketch, and what it would snap to there.
///
/// Apart from `SketchSession` on purpose. It changes on every pointer move,
/// and anything that read it would be redrawn as often — so only the overlay
/// that draws the rubber band and the snap marker reads it, and the window,
/// the canvas and the bar do not.
@MainActor
@Observable
final class SketchPointer {
    /// In the sketch's own coordinates; nil when the pointer is off the plane
    /// or over a control.
    var location: SIMD2<Double>?
    /// Where a click here would land, for a drawing tool.
    var snap: SketchSnap?
    /// What a click here would select, for the select tool.
    var hovered: SketchElement?
    /// What a point being dragged has been caught by, and where.
    var caught: SketchSnap?
    /// The turn the pointer has made round an arc's center since its start
    /// click, signed: positive counterclockwise.
    var arcSweep: Double = 0

    func clear() {
        location = nil
        snap = nil
        hovered = nil
        caught = nil
    }
}

/// The bar shown while a sketch is being edited.
struct SketchBar: View {
    @Binding var session: SketchSession
    var onConstrain: (SketchConstraintCommand) -> Void
    var onToggleConstruction: () -> Void
    var onDelete: () -> Void
    var onEscape: () -> Void
    var onFinish: () -> Void
    /// Why the last drawing or constraining edit made from the bar was
    /// refused; the selection it was made with is kept, to try another.
    var failure: String?

    var body: some View {
        VStack(alignment: .leading) {
            #if !os(macOS)
            // Two rows on a touch screen: the tools and the buttons a Mac
            // reaches with Escape and Delete, then what the sketch says — a
            // phone has no room for all of it on one.
            HStack {
                toolPicker
                Spacer()
                // Escape, for a screen with no keyboard: the shape being
                // drawn first (a polyline is finished), then the selection,
                // then the sketch.
                Button("Step Back", systemImage: "arrow.uturn.backward.circle", action: onEscape)
                    .labelStyle(.iconOnly)
                Button("Done", action: onFinish)
                    .keyboardShortcut(.return, modifiers: .command)
            }
            HStack {
                Label(session.label, symbol: .sketch)
                    .lineLimit(1)
                    .fixedSize()
                SolverStatus(solver: session.solver, isEmpty: session.geometry.isEmpty)
                Text(Self.touchWording(session.prompt))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            #else
            HStack {
                Label(session.label, symbol: .sketch)
                    .lineLimit(1)
                    .fixedSize()

                toolPicker

                SolverStatus(solver: session.solver, isEmpty: session.geometry.isEmpty)

                Text(session.prompt)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer()

                Button("Done", action: onFinish)
                    .keyboardShortcut(.return, modifiers: .command)
            }
            #endif

            // Only what applies: the rules decide from what is selected, so a
            // button here is one that will do something — or, when the sketch
            // and the selection already say the solver would refuse it, one
            // shown disabled with the reason beside it.
            if !session.selected.isEmpty {
                let applicable = session.applicableConstraints
                let refusals = applicable.map { session.refusal(of: $0) }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(Array(zip(applicable, refusals)), id: \.0) { command, refusal in
                            Button(command.title) { onConstrain(command) }
                                .disabled(refusal != nil)
                                .help(refusal ?? command.title)
                        }
                        if applicable.isEmpty {
                            Text("No constraint applies to this selection")
                                .foregroundStyle(.secondary)
                        }
                        if !session.deletableGeometry.isEmpty {
                            Divider()
                            Button("Construction", action: onToggleConstruction)
                                .help("Toggle construction geometry")
                            Button(role: .destructive, action: onDelete) {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }

            // Why the buttons are disabled, on a line of its own so the
            // row of buttons never scrolls it out of sight.
            if !session.selected.isEmpty,
               let reason = Self.commonReason(session.applicableConstraints.map { session.refusal(of: $0) })
            {
                Label(reason, systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }

            // The refusal of the last edit made from here, under the buttons
            // it was made with.
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        // Escape steps back — the shape being drawn, then the selection, then
        // the mode — and Delete deletes what is selected. Both as shortcuts on
        // buttons nobody sees, because a key the bar does not hold focus for
        // would otherwise never reach it. A text field that has focus takes
        // its own Delete first.
        .background {
            Group {
                Button("Step Back", action: onEscape)
                    .keyboardShortcut(.escape, modifiers: [])
                Button("Delete Selection", action: onDelete)
                    .keyboardShortcut(.delete, modifiers: [])
            }
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
    }
}

extension SketchBar {
    private var toolPicker: some View {
        Picker("Tool", selection: $session.tool) {
            ForEach(SketchTool.allCases) { tool in
                Label(tool.title, symbol: tool.symbol)
                    .labelStyle(.iconOnly)
                    .help(tool.title)
                    .tag(tool)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    /// A prompt as a touch screen says it: taps, not clicks, and Step Back
    /// where a Mac has Escape and a double-click.
    static func touchWording(_ prompt: String) -> String {
        prompt
            .replacingOccurrences(of: "double-click or Esc ends", with: "Step Back ends")
            .replacingOccurrences(of: "Click", with: "Tap")
            .replacingOccurrences(of: "click", with: "tap")
    }

    /// The reason to show beside the buttons: the one every refused button
    /// shares — a fully constrained sketch refuses them all alike — or none,
    /// when they differ and each says its own in its help.
    static func commonReason(_ refusals: [String?]) -> String? {
        let reasons = Set(refusals.compactMap { $0 })
        return reasons.count == 1 ? reasons.first : nil
    }
}

extension HintCard {
    /// A sketch's hint: what its tool expects, under it the solver's
    /// verdict, and why the last edit was refused (`failure`). None with
    /// none of them to say, as in an empty sketch with nothing in hand.
    static func sketch(_ editing: SketchSession, failure: String?) -> HintCard? {
        // An empty sketch has no verdict worth saying.
        let solver = editing.geometry.isEmpty ? nil : editing.solver
        let status = solver.map(SolverStatus.describe)
        guard !editing.prompt.isEmpty || status != nil || failure != nil else { return nil }
        return HintCard(
            symbol: editing.patternEdit?.kind.symbol ?? editing.tool.symbol, text: editing.prompt,
            detail: status?.0, detailColor: status?.1 == .primary ? .secondary : status?.1 ?? .secondary,
            failure: failure, detailHelp: solver.map(SolverStatus.detail)
        )
    }
}

/// The solver's verdict, in FreeCAD's colors: green when nothing is left
/// free, red when the constraints cannot all hold.
struct SolverStatus: View {
    var solver: SketchSolverState?
    /// A sketch with nothing in it has no freedom to speak of, and calling it
    /// fully constrained would be true and useless.
    var isEmpty = false

    var body: some View {
        if let solver {
            let (text, color) = isEmpty ? ("Empty", Color.secondary) : Self.describe(solver)
            Text(text)
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(color)
                .help(Self.detail(solver))
        }
    }

    static func describe(_ solver: SketchSolverState) -> (String, Color) {
        switch solver.status {
        case .fullyConstrained: ("Fully constrained", .green)
        case let .underConstrained(dof): ("\(dof) degree\(dof == 1 ? "" : "s") of freedom", .primary)
        case .overConstrained: ("Over-constrained", .red)
        case .conflicting: ("Conflicting constraints", .red)
        case .redundant: ("Redundant constraints", .orange)
        case .malformed: ("Malformed constraints", .red)
        }
    }

    /// Which constraints, counted from one as the inspector's list counts them.
    static func detail(_ solver: SketchSolverState) -> String {
        func list(_ positions: [Int]) -> String {
            positions.map { String($0 + 1) }.joined(separator: ", ")
        }
        var lines = [String]()
        if !solver.conflicting.isEmpty { lines.append("Conflicting: \(list(solver.conflicting))") }
        if !solver.redundant.isEmpty { lines.append("Redundant: \(list(solver.redundant))") }
        if !solver.partiallyRedundant.isEmpty {
            lines.append("Partially redundant: \(list(solver.partiallyRedundant))")
        }
        if !solver.malformed.isEmpty { lines.append("Malformed: \(list(solver.malformed))") }
        return lines.isEmpty ? "The solver is satisfied" : lines.joined(separator: "\n")
    }
}

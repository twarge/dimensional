// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// The sketch's Dimension tool, SolidWorks' Smart Dimension: click one or
// two things, then where the number goes, and the dimension they call for
// goes on there, opened for its number to be typed. Which kind follows from
// what was picked and where the number is put (`SketchConstraintRules
// .smartDimension`), and the tile's menu, Tab while placing, and a right-
// click or a long press on a number afterwards reach any kind on purpose.
//
// With something already selected when it is taken up, the dimension goes
// on at once, its number where it stands by default. The tool stays in hand
// after each dimension, unlike the shape tools: dimensions come in runs.

/// A dimension's number right-clicked on the canvas, or held: its menu of
/// other kinds opens there.
struct SketchDimensionMenuRequest: Equatable {
    /// The dimension, by its position among the sketch's constraints.
    var constraint: Int
    /// Where on the canvas it was asked for.
    var at: CGPoint
}

extension SketchSession {
    /// The kind of dimension the tool would make of what it has picked with
    /// its number at `place`: the one asked for by Tab or the menu, or else
    /// the one the picks call for.
    func dimensionChoice(at place: SIMD2<Double>?) -> SketchDimensionChoice? {
        dimensionChoice(of: dimensionPicks, at: place)
    }

    func dimensionChoice(of picks: [SketchElement], at place: SIMD2<Double>?) -> SketchDimensionChoice? {
        if let dimensionKind,
           let asked = SketchConstraintRules.dimensionChoices(for: picks, in: geometry, near: place)
               .first(where: { $0.command == dimensionKind }) {
            return asked
        }
        return SketchConstraintRules.smartDimension(for: picks, in: geometry, at: place)
    }

    /// The dimension the tool would put on with its number at `place`, as
    /// the overlay draws it before the click: nil until there is one.
    func dimensionGhost(at place: SIMD2<Double>) -> (constraint: SketchConstraint, title: String)? {
        guard tool == .dimension, !dimensionPicks.isEmpty, let choice = dimensionChoice(at: place),
              let specs = try? SketchConstraintRules.specs(for: choice.command, selection: choice.selection, geometry: geometry),
              specs.count == 1
        else { return nil }
        var constraint = SketchConstraint(specs[0])
        constraint.id = Int.max
        if let layout = SketchDimensionLayout(constraint, in: geometry, unitsPerPoint: snapDistance / 8, unit: lengthUnit) {
            constraint.labelOffset = place - layout.base
        }
        return (constraint, choice.command.title)
    }

    /// What the hint says while the Dimension tool is in hand.
    var dimensionPrompt: String {
        let asked = dimensionKind.map { "\($0.title): " } ?? ""
        switch dimensionPicks.count {
        case 0:
            return dimensionKind == nil
                ? "Click a line, a circle or an arc, or a point, or two of them, then where the number goes. Right-click or hold the tile for a particular kind."
                : asked + "click what it measures, then where the number goes."
        case 1:
            return asked + "click where the number goes — above or below for across, beside for up, between for straight — or a second thing to measure between. Tab for another kind."
        default:
            if SketchConstraintRules.acrossCenterline(dimensionPicks, in: geometry) != nil {
                return asked + "click where the number goes — past the centerline for the distance across it, this side of it for the distance from it. Tab for another kind."
            }
            return asked + "click where the number goes — above or below for across, beside for up, between for straight. Tab for another kind."
        }
    }
}

extension DocumentSession {
    /// Takes up the Dimension tool. With something selected that can be
    /// dimensioned, the dimension goes on at once, opened for typing; with
    /// `kind`, that kind, and otherwise the one the selection calls for.
    /// With nothing selected, `kind` is what the next dimension is to be,
    /// once.
    func takeUpDimension(_ kind: SketchConstraintCommand? = nil) {
        guard let editing, editing.patternEdit == nil else { return }
        let selected = editing.selected
        if editing.tool != .dimension { self.editing?.tool = .dimension }
        self.editing?.dimensionKind = kind
        guard !selected.isEmpty else { return }
        if self.editing?.dimensionChoice(of: selected, at: nil) != nil {
            placeDimension(selected, at: nil)
            self.editing?.selected = []
        }
    }

    /// A click with the Dimension tool: on something to measure, it is
    /// picked, or let go again; on empty canvas, or anywhere once two are
    /// picked, the dimension goes on with its number there.
    func dimensionClick(at point: SIMD2<Double>, tolerance: Double, count: Int) {
        guard var editing, editing.tool == .dimension else { return }
        editing.snapDistance = tolerance
        // A number, before anything is picked: a double-click opens it for
        // typing, as with Select.
        if editing.dimensionPicks.isEmpty, let (constraint, _) = editing.dimension(at: point) {
            if count >= 2, constraint.isDriving { editing.editingDimension = constraint.id }
            self.editing = editing
            return
        }
        editing.editingDimension = nil
        if editing.dimensionPicks.count < 2,
           let hit = SketchHitTest.element(at: point, in: editing.geometry, tolerance: tolerance) {
            if let index = editing.dimensionPicks.firstIndex(of: hit) {
                editing.dimensionPicks.remove(at: index)
                sketchFailure = nil
            } else if [nil, .spline].contains(SketchSelectionKind(hit, in: editing.geometry)) {
                sketchFailure = "A spline, a B-spline or an ellipse cannot be dimensioned; its points can."
            } else {
                editing.dimensionPicks.append(hit)
                sketchFailure = nil
            }
            self.editing = editing
            return
        }
        self.editing = editing
        guard !editing.dimensionPicks.isEmpty else { return }
        placeDimension(editing.dimensionPicks, at: point)
    }

    /// Puts on the dimension `picks` call for, or the kind asked for, with
    /// its number at `place`, or where it stands by default with no place,
    /// and opens the number for typing. A sketch that already holds the
    /// size takes it as a reference, which measures without driving, as
    /// SolidWorks makes a driven dimension. True when it went on.
    @discardableResult
    func placeDimension(_ picks: [SketchElement], at place: SIMD2<Double>?) -> Bool {
        guard let editing else { return false }
        guard let choice = editing.dimensionChoice(of: picks, at: place) else {
            sketchFailure = "Nothing there can be dimensioned that way: pick a line, a circle or an arc, a point, or two of them."
            self.editing?.dimensionPicks = []
            return false
        }
        let unitsPerPoint = editing.snapDistance / 8
        var opened: Int?
        var isReference = false
        let done = changeSketch(choice.command.title) { sketch in
            let specs = try SketchConstraintRules.specs(for: choice.command, selection: choice.selection, geometry: sketch.geometry)
            let first = sketch.constraints.count
            do {
                try sketch.constrain(specs)
            } catch Feature.Sketch.Refusal.redundant, Feature.Sketch.Refusal.conflicting {
                sketch.addReference(specs)
                isReference = true
            }
            let added = sketch.constraints.indices.filter { $0 >= first }
            guard added.count == 1, let position = added.first else { return }
            if let place, let layout = SketchDimensionLayout(
                sketch.constraints[position], in: sketch.geometry, unitsPerPoint: unitsPerPoint, unit: lengthUnit
            ) {
                sketch.setLabelOffset(place - layout.base, constraint: sketch.constraints[position].id)
            } else if place == nil {
                // Put on with no place, as D does: its number off the part.
                sketch.placeOffPart(from: position, unitsPerPoint: unitsPerPoint)
            }
            if !isReference { opened = sketch.constraints[position].id }
        }
        self.editing?.dimensionPicks = []
        self.editing?.dimensionKind = nil
        guard done else { return false }
        self.editing?.editingDimension = opened
        if isReference {
            sketchFailure = "The sketch already holds that, so it went on as a reference dimension, in brackets: it measures and does not drive."
        }
        return true
    }

    /// Tab while placing: the next kind of dimension the picks can make,
    /// round to the first again.
    func nextDimensionKind() -> Bool {
        guard let editing, editing.tool == .dimension, !editing.dimensionPicks.isEmpty else { return false }
        let choices = SketchConstraintRules.dimensionChoices(for: editing.dimensionPicks, in: editing.geometry)
        guard choices.count > 1 else { return true }
        let current = editing.dimensionChoice(at: pointer.location)?.command
        let index = choices.firstIndex { $0.command == current } ?? -1
        self.editing?.dimensionKind = choices[(index + 1) % choices.count].command
        sketchFailure = nil
        return true
    }

    // MARK: Afterwards

    /// A right-click or a long press on the sketch: on a dimension's
    /// number, its menu of other kinds opens there. True when it did.
    func sketchSecondaryClick(at point: SIMD2<Double>, tolerance: Double, screen: CGPoint) -> Bool {
        guard var editing, editing.patternEdit == nil else { return false }
        editing.snapDistance = tolerance
        guard let (constraint, _) = editing.dimension(at: point) else { return false }
        self.editing = editing
        dimensionMenu = SketchDimensionMenuRequest(constraint: constraint.id, at: screen)
        return true
    }

    /// A dimension turned into another kind that measures the same things:
    /// a radius into a diameter, a distance into one across or up.
    func switchDimension(_ position: Int, to command: SketchConstraintCommand) {
        dimensionMenu = nil
        changeSketch("Change to \(command.title)") { try $0.switchDimension(position, to: command) }
    }

    /// A dimension made to measure only, or to drive again. Driving again
    /// is refused where the sketch already holds the size another way.
    func setDimensionDriving(_ position: Int, _ driving: Bool) {
        dimensionMenu = nil
        changeSketch(driving ? "Make Driving" : "Make Reference") { sketch in
            var trial = sketch
            trial.setDriving(driving, constraint: position)
            guard try !trial.solve().hasConflicts else { throw Feature.Sketch.Refusal.conflicting }
            sketch = trial
        }
    }

    func deleteDimension(_ position: Int) {
        dimensionMenu = nil
        changeSketch("Delete Constraint") { $0.removeConstraints([position]) }
    }
}

/// What a dimension's number offers when it is right-clicked or held on
/// the canvas, and its row in the inspector: the other kinds it can be,
/// whether it drives, and Delete.
struct SketchDimensionMenu: View {
    var constraint: SketchConstraint
    var switches: [SketchConstraintCommand]
    var session: DocumentSession

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(constraint.isAcrossCenterline ? SketchConstraintCommand.acrossCenterline.title
                : constraint.kind.flatMap { SketchConstraintCommand(kind: $0)?.title } ?? constraint.type)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.bottom, 2)
            ForEach(switches) { command in
                row("Change to \(command.title)", symbol: command.dimensionSymbol) {
                    session.switchDimension(constraint.id, to: command)
                }
            }
            if !switches.isEmpty { Divider().padding(.vertical, 2) }
            row(constraint.isDriving ? "Make Reference" : "Make Driving",
                symbol: constraint.isDriving ? "parentheses" : "lock") {
                session.setDimensionDriving(constraint.id, !constraint.isDriving)
            }
            row("Delete", symbol: "trash", role: .destructive) { session.deleteDimension(constraint.id) }
        }
        .font(.system(size: 12))
        .padding(6)
        .frame(minWidth: 200, alignment: .leading)
    }

    private func row(_ title: String, symbol: Symbol, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            Label(title, symbol: symbol)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(role == .destructive ? Color.red : Color.primary)
    }
}

extension SketchConstraintCommand {
    /// The dimension command a stored dimension is a kind of.
    init?(kind: SketchConstraintKind) {
        switch kind {
        case .distance: self = .distance
        case .distanceX: self = .distanceX
        case .distanceY: self = .distanceY
        case .radius: self = .radius
        case .diameter: self = .diameter
        case .angle: self = .angle
        default: return nil
        }
    }

    /// How a kind of dimension is drawn in a menu.
    var dimensionSymbol: Symbol {
        switch self {
        case .distance: "line.diagonal.arrow"
        case .distanceX: "arrow.left.and.right"
        case .distanceY: "arrow.up.and.down"
        case .acrossCenterline: "arrow.up.and.line.horizontal.and.arrow.down"
        case .radius: "circle.dashed"
        case .diameter: "circle.slash"
        case .angle: "angle"
        case .lock: "lock"
        default: "ruler"
        }
    }
}

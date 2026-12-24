// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// The smart dimension: which dimension a pick calls for, worked out from
// what was picked and, where that leaves a choice, from where its number is
// put, as SolidWorks' Smart Dimension and every drawing program does it. A
// sketch's Dimension tool and a drawing's use the same placement rule, so a
// number put above two points means the same thing on either.

/// Which way a length between two places is measured, from where its number
/// is put.
public enum DimensionWay: Sendable, Equatable {
    /// Across, along the sketch's or the sheet's X.
    case horizontal
    /// Up, along Y.
    case vertical
    /// Straight from the one to the other.
    case straight

    /// For a length whose two ends make the box from `low` to `high`, with
    /// its number at `place`: across when the number is above or below the
    /// box, up when it is beside it, and straight when it is inside it or
    /// off a corner. A box with no size one way leaves only the other.
    public static func placed(_ place: SIMD2<Double>, low: SIMD2<Double>, high: SIMD2<Double>) -> DimensionWay {
        let slack = SIMD2(repeating: 1e-4 + 1e-4 * simd_reduce_max(high - low))
        let outsideX = place.x < low.x || place.x > high.x
        let outsideY = place.y < low.y || place.y > high.y
        if high.y - low.y <= slack.y { return .horizontal }
        if high.x - low.x <= slack.x { return .vertical }
        if outsideY, !outsideX { return .horizontal }
        if outsideX, !outsideY { return .vertical }
        return .straight
    }
}

/// A dimension the sketch's Dimension tool can make: its kind, and what it
/// is made between. That is not always what was picked: a circle picked
/// with something else stands for its center, a point alone is measured from
/// the origin, and two parallel lines from an end of one to the other.
public struct SketchDimensionChoice: Hashable, Sendable {
    public var command: SketchConstraintCommand
    public var selection: [SketchElement]

    public init(_ command: SketchConstraintCommand, _ selection: [SketchElement]) {
        self.command = command
        self.selection = selection
    }
}

extension SketchConstraintRules {
    /// The kinds of dimension the Dimension tool makes, in the order its
    /// menu lists them and Tab steps through them.
    public static let dimensionKinds: [SketchConstraintCommand] = [
        .distance, .distanceX, .distanceY, .acrossCenterline, .radius, .diameter, .angle,
    ]

    /// How near 45° a line can be before its slope says nothing about
    /// whether it was meant level or plumb.
    public static let slopeDoubt = 10 * Double.pi / 180

    /// What a pick stands for when it is dimensioned, where that is not the
    /// pick itself; nil where it is.
    static func dimensionTargets(
        of selection: [SketchElement], in geometry: [SketchGeometry]
    ) -> [SketchElement]? {
        let kinds = selection.compactMap { SketchSelectionKind($0, in: geometry) }
        guard kinds.count == selection.count else { return nil }
        // A point alone: from the origin.
        if kinds == [.point] { return [selection[0], .origin] }
        guard selection.count == 2 else { return nil }
        // A circle or an arc with something else: its center.
        if kinds.contains(where: \.isRound) {
            return zip(selection, kinds).map { element, kind in
                kind.isRound ? SketchElement(geometry: element.geometry, point: .center) : element
            }
        }
        // Two lines, or a line and an axis, that are parallel: from an end
        // of one square across to the other. The end is one that lies
        // across from the other line and not past its end, so that the
        // dimension is drawn between the two; the first picked is tried
        // first, and an axis has no ends to give.
        if kinds.allSatisfy(\.isLine), let a = geometry.line(of: selection[0]), let b = geometry.line(of: selection[1]) {
            let da = a.end - a.start, db = b.end - b.start
            let cross = da.x * db.y - da.y * db.x
            guard abs(cross) <= 1e-9 * max(1, simd_length(da) * simd_length(db)) else { return nil }
            var tries = [(SketchElement, SketchElement, SIMD2<Double>, (start: SIMD2<Double>, end: SIMD2<Double>))]()
            for (line, other, own, across) in [(selection[0], selection[1], a, b), (selection[1], selection[0], b, a)]
            where !line.isFixedReference {
                tries.append((SketchElement(geometry: line.geometry, point: .start), other, own.start, across))
                tries.append((SketchElement(geometry: line.geometry, point: .end), other, own.end, across))
            }
            let across = tries.first { _, _, point, line in
                let run = line.end - line.start
                let t = simd_dot(point - line.start, run) / max(simd_length_squared(run), 1e-12)
                return t >= -1e-9 && t <= 1 + 1e-9
            }
            guard let (end, other, _, _) = across ?? tries.first else { return nil }
            return [end, other]
        }
        return nil
    }

    /// Every dimension the Dimension tool can make of `selection`, in the
    /// order of `dimensionKinds`: those of the pick itself, and those of
    /// what it stands for where that is something else. Each can be made
    /// from the geometry as it is now.
    ///
    /// A centerline and a point, or a line parallel to it, can also be the
    /// point's distance across the centerline (see `acrossCenterline`);
    /// with `place`, a line is measured from its end nearer there.
    public static func dimensionChoices(
        for selection: [SketchElement], in geometry: [SketchGeometry], near place: SIMD2<Double>? = nil
    ) -> [SketchDimensionChoice] {
        var found = [SketchConstraintCommand: [SketchElement]]()
        let candidates = [selection] + (dimensionTargets(of: selection, in: geometry).map { [$0] } ?? [])
        for candidate in candidates {
            let kinds = candidate.compactMap { SketchSelectionKind($0, in: geometry) }
            guard kinds.count == candidate.count else { continue }
            let offered = commands(for: kinds)
            for command in dimensionKinds where found[command] == nil && offered.contains(command) {
                if (try? specs(for: command, selection: candidate, geometry: geometry)) != nil {
                    found[command] = candidate
                }
            }
        }
        if let across = acrossCenterline(selection, in: geometry, near: place),
           (try? specs(for: .acrossCenterline, selection: across, geometry: geometry)) != nil {
            found[.acrossCenterline] = across
        }
        return dimensionKinds.compactMap { command in found[command].map { SketchDimensionChoice(command, $0) } }
    }

    // MARK: Across a centerline

    /// Whether a line is a centerline, across which a distance can be
    /// measured: a construction line, or the sketch's X or Y axis.
    public static func isCenterline(_ element: SketchElement, in geometry: [SketchGeometry]) -> Bool {
        if element == .horizontalAxis || element == .verticalAxis { return true }
        guard element.point == .curve, let piece = geometry.piece(at: element.geometry) else { return false }
        return piece.kind == .line && piece.isConstruction
    }

    /// What a distance across a centerline is made between, for a pick of
    /// a centerline and a point, a line parallel to it, or a circle or an
    /// arc: the point, an end of the line (the one nearer `place`, where
    /// there is one) or the center, and then the centerline. Nil for any
    /// other pick. Of two lines that could each be the centerline, an axis
    /// is, or else the first picked. That is SolidWorks' way of sizing what
    /// a revolve turns: the size of the part it makes, rather than how far
    /// it is from its axis.
    public static func acrossCenterline(
        _ selection: [SketchElement], in geometry: [SketchGeometry], near place: SIMD2<Double>? = nil
    ) -> [SketchElement]? {
        guard selection.count == 2 else { return nil }
        let centerlines = selection.filter { isCenterline($0, in: geometry) }
        guard let centerline = centerlines.first(where: \.isFixedReference) ?? centerlines.first,
              let axis = geometry.line(of: centerline)
        else { return nil }
        let other = selection[0] == centerline ? selection[1] : selection[0]
        if other.isPoint { return geometry.location(of: other) == nil ? nil : [other, centerline] }
        guard !other.isFixedReference, let piece = geometry.piece(at: other.geometry) else { return nil }
        switch piece.kind {
        case .circle, .arc:
            return [SketchElement(geometry: other.geometry, point: .center), centerline]
        case .line:
            let run = piece.end - piece.start, along = axis.end - axis.start
            let cross = run.x * along.y - run.y * along.x
            guard abs(cross) <= 1e-9 * max(1, simd_length(run) * simd_length(along)) else { return nil }
            let end: SketchElement.Point = place.map {
                simd_distance($0, piece.end) < simd_distance($0, piece.start) ? .end : .start
            } ?? .start
            return [SketchElement(geometry: other.geometry, point: end), centerline]
        default:
            return nil
        }
    }

    /// Whether a number at `place` is past the centerline from the point a
    /// distance across it measures, `across` being the two
    /// `acrossCenterline` gives: on the far side of it, which is what asks
    /// for the distance across rather than the distance from it.
    static func isPast(_ place: SIMD2<Double>, _ across: [SketchElement], in geometry: [SketchGeometry]) -> Bool {
        guard across.count == 2, let point = geometry.location(of: across[0]), let axis = geometry.line(of: across[1])
        else { return false }
        let along = axis.end - axis.start
        func side(_ p: SIMD2<Double>) -> Double { along.x * (p.y - axis.start.y) - along.y * (p.x - axis.start.x) }
        return side(point) * side(place) < 0
    }

    /// The dimension a pick calls for, with its number at `place` — nil
    /// while it has not been put down yet, or when it was selected first:
    ///
    /// - A line alone is its length, unless it slants and the number is
    ///   put above or below it, which is how far across it runs, or beside
    ///   it, how far up.
    /// - A circle is its diameter and an arc its radius; several of them,
    ///   one each.
    /// - Two points, or a point and the origin, are the distance across,
    ///   up or straight between them, by where the number is put, as on a
    ///   drawing; with nowhere put, straight, unless they are level or
    ///   plumb already.
    /// - A point and a line are how far the point is square off the line.
    /// - Two lines that are not parallel are the angle between them, and
    ///   two that are, the gap between them.
    /// - A centerline and a point, a line parallel to it, or a circle, with
    ///   the number put past the centerline, are the distance across it of
    ///   the point, the line or the circle's center, to where that would be
    ///   on the far side; on its near side, the distance from it.
    ///
    /// Nil when nothing can be dimensioned: a spline, say.
    public static func smartDimension(
        for selection: [SketchElement], in geometry: [SketchGeometry], at place: SIMD2<Double>? = nil
    ) -> SketchDimensionChoice? {
        let choices = dimensionChoices(for: selection, in: geometry, near: place)
        guard !choices.isEmpty else { return nil }
        func pick(_ command: SketchConstraintCommand) -> SketchDimensionChoice {
            choices.first { $0.command == command } ?? choices[0]
        }
        if let place, let across = choices.first(where: { $0.command == .acrossCenterline }),
           isPast(place, across.selection, in: geometry) {
            return across
        }
        let kinds = selection.compactMap { SketchSelectionKind($0, in: geometry) }
        if kinds.count == selection.count, kinds.allSatisfy(\.isRound), selection.count != 2 {
            let circles = kinds.allSatisfy { $0 == .circle }
            return pick(circles ? .diameter : .radius)
        }
        if kinds == [.line], let line = geometry.line(of: selection[0]) {
            let run = abs(line.end - line.start)
            let slack = 1e-6 * max(1, simd_reduce_max(run))
            // Level or plumb, its length is all it has; and with no place
            // for the number yet, that is what an edge is taken to mean.
            guard let place, run.x > slack, run.y > slack else { return pick(.distance) }
            return pick(way(place, line.start, line.end))
        }
        let targets = dimensionTargets(of: selection, in: geometry) ?? selection
        let targetKinds = targets.compactMap { SketchSelectionKind($0, in: geometry) }
        if targetKinds.count == 2, targetKinds.allSatisfy(\.isPoint),
           let a = geometry.location(of: targets[0]), let b = geometry.location(of: targets[1]) {
            if let place { return pick(way(place, a, b)) }
            let run = abs(b - a)
            let slack = 1e-6 * max(1, simd_reduce_max(run))
            if run.y <= slack { return pick(.distanceX) }
            if run.x <= slack { return pick(.distanceY) }
            return pick(.distance)
        }
        if targetKinds.count == 2, targetKinds.allSatisfy(\.isLine) { return pick(.angle) }
        return pick(.distance)
    }

    /// The kind of distance between `a` and `b` that a number at `place`
    /// asks for.
    static func way(_ place: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> SketchConstraintCommand {
        switch DimensionWay.placed(place, low: simd_min(a, b), high: simd_max(a, b)) {
        case .horizontal: .distanceX
        case .vertical: .distanceY
        case .straight: .distance
        }
    }

    // MARK: Level or plumb by slope

    /// Which of Horizontal and Vertical a run is nearer; nil within
    /// `slopeDoubt` of 45°, where its slope says nothing about which was
    /// meant, and for no run at all.
    public static func levelOrPlumb(_ run: SIMD2<Double>) -> SketchConstraintCommand? {
        let length = simd_length(run)
        guard length > 1e-12 else { return nil }
        let slope = atan2(abs(run.y), abs(run.x))
        if slope < .pi / 4 - slopeDoubt { return .horizontal }
        if slope > .pi / 4 + slopeDoubt { return .vertical }
        return nil
    }

    /// What the one Horizontal/Vertical tile adds for `selection`: each
    /// line made level or plumb, whichever it is nearer, or the line
    /// through two points so; which squares a shape drawn by hand in one
    /// go. A line that already carries either is left as it is. Throws
    /// when a line is too near 45° to tell, or there is nothing to add.
    public static func squaringSpecs(
        for selection: [SketchElement], in geometry: [SketchGeometry], constraints: [SketchConstraint] = []
    ) throws -> [SketchConstraintSpec] {
        let kinds = selection.compactMap { SketchSelectionKind($0, in: geometry) }
        guard kinds.count == selection.count else { throw Refusal.selectionChanged }
        let offered = commands(for: kinds)
        guard offered.contains(.horizontal) else { throw Refusal.notApplicable }
        if kinds.allSatisfy(\.isPoint) {
            guard let a = geometry.location(of: selection[0]), let b = geometry.location(of: selection[1]) else {
                throw Refusal.selectionChanged
            }
            guard let command = levelOrPlumb(b - a) else { throw Refusal.nearDiagonal }
            return try specs(for: command, selection: selection, geometry: geometry)
        }
        let held = Set(constraints.filter { ($0.type == "Horizontal" || $0.type == "Vertical") && $0.elements.count == 1 }
            .flatMap(\.elements))
        var made = [SketchConstraintSpec]()
        for element in selection where !held.contains(element) {
            guard let line = geometry.line(of: element) else { throw Refusal.selectionChanged }
            guard let command = levelOrPlumb(line.end - line.start) else { throw Refusal.nearDiagonal }
            made.append(SketchConstraintSpec(command == .horizontal ? .horizontal : .vertical, element))
        }
        guard !made.isEmpty else { throw Refusal.alreadyLevel }
        return made
    }

    /// The title the Horizontal/Vertical tile takes for what is selected:
    /// the one it would add, or both where the lines want different ones.
    public static func squaringTitle(
        for selection: [SketchElement], in geometry: [SketchGeometry], constraints: [SketchConstraint] = []
    ) -> String {
        guard let specs = try? squaringSpecs(for: selection, in: geometry, constraints: constraints) else {
            return "Horizontal/Vertical"
        }
        let kinds = Set(specs.map(\.kind))
        return kinds == [.horizontal] ? "Horizontal" : kinds == [.vertical] ? "Vertical" : "Horizontal/Vertical"
    }
}

extension Feature.Sketch {
    /// Turns a dimension into another kind that measures the same things,
    /// at what the geometry measures now: a radius into a diameter and
    /// back, or a distance from a centerline into the distance across it
    /// and back, keeping a formula right by doubling or halving it, or a
    /// distance into one across, up or straight. Where its number was put,
    /// its name, its tolerance and whether it drives are kept. Throws, leaving the sketch
    /// alone, when the new kind does not apply or the sketch cannot take
    /// it.
    public mutating func switchDimension(_ position: Int, to command: SketchConstraintCommand) throws {
        guard let index = constraints.firstIndex(where: { $0.id == position }) else {
            throw SketchConstraintRules.Refusal.selectionChanged
        }
        let old = constraints[index]
        var new = old
        switch (old.type, command) {
        case ("Radius", .diameter), ("Diameter", .radius):
            let doubles = command == .diameter
            new.type = doubles ? "Diameter" : "Radius"
            new.value = doubles ? old.value * 2 : old.value / 2
            new.formula = old.formula.map { "(\($0)) \(doubles ? "*" : "/") 2" }
        case ("Distance", .acrossCenterline), ("Distance", .distance):
            // A point's distance from a centerline is half its distance
            // across it, and the number stays where it was.
            let across = command == .acrossCenterline
            guard across != old.isAcrossCenterline else { return }
            if across {
                guard let elements = acrossCenterlineElements(of: old) else {
                    throw SketchConstraintRules.Refusal.notApplicable
                }
                new.elements = elements
            } else {
                // Back to the distance from whatever line it is across,
                // a centerline still or not.
                guard old.elements.count == 2, old.elements[0].isPoint else {
                    throw SketchConstraintRules.Refusal.notApplicable
                }
            }
            let doubles = across
            new.isAcrossCenterline = across
            new.value = doubles ? old.value * 2 : old.value / 2
            new.formula = old.formula.map { "(\($0)) \(doubles ? "*" : "/") 2" }
            if let offset = old.labelOffset, let was = SketchDimensionLayout.measured(old, in: geometry),
               let now = SketchDimensionLayout.measured(new, in: geometry) {
                new.labelOffset = offset + (was.a + was.b) / 2 - (now.a + now.b) / 2
            }
        case ("Distance", .distanceX), ("Distance", .distanceY), ("DistanceX", .distance), ("DistanceX", .distanceY),
             ("DistanceY", .distance), ("DistanceY", .distanceX):
            var measured = old.elements
            // A point's distance across or up is from the origin; straight,
            // it is between the point and the origin.
            if measured.count == 1, measured[0].isPoint, command == .distance { measured.append(.origin) }
            let made = try SketchConstraintRules.specs(for: command, selection: measured, geometry: geometry)
            guard made.count == 1 else { throw SketchConstraintRules.Refusal.notApplicable }
            new.type = made[0].kind.rawValue
            new.elements = made[0].elements
            new.value = made[0].value ?? old.value
            // A number worked out for one length is not the other's.
            new.formula = nil
        default:
            guard old.type != command.constraintType else { return }
            throw SketchConstraintRules.Refusal.notApplicable
        }
        var trial = self
        trial.constraints[index] = new
        guard try !trial.solve().hasConflicts else { throw Refusal.conflicting }
        self = trial
    }

    /// The kinds a dimension can be switched to with `switchDimension`.
    public func switches(of position: Int) -> [SketchConstraintCommand] {
        guard let constraint = constraints.first(where: { $0.id == position }) else { return [] }
        switch constraint.type {
        case "Radius": return [.diameter]
        case "Diameter": return [.radius]
        case "Distance", "DistanceX", "DistanceY":
            // Between a point and a line there is only the one distance,
            // and from a centerline, the distance across it.
            if constraint.elements.count == 2, !constraint.elements[1].isPoint || !constraint.elements[0].isPoint {
                if constraint.isAcrossCenterline { return [.distance] }
                return acrossCenterlineElements(of: constraint) == nil ? [] : [.acrossCenterline]
            }
            return [SketchConstraintCommand.distance, .distanceX, .distanceY].filter { $0.constraintType != constraint.type }
        default: return []
        }
    }

    /// Whether a dimension is a distance across a centerline, for one that
    /// is or could be, which is what the inspector's switch shows and
    /// `switchDimension` changes; nil for any other dimension, which has
    /// no such switch.
    public func isAcrossCenterline(_ position: Int) -> Bool? {
        guard let constraint = constraints.first(where: { $0.id == position }) else { return nil }
        if constraint.isAcrossCenterline { return true }
        return acrossCenterlineElements(of: constraint) == nil ? nil : false
    }

    /// What a distance from a centerline would be measured between across
    /// it: its point and the centerline, as they are; or, for the gap
    /// between a centerline and a line beside it that was measured from an
    /// end of the centerline, an end of that line and the centerline, as
    /// the Dimension tool makes it of the two with the number put past the
    /// centerline. Nil for a dimension that is across one already, and for
    /// any that is not from a centerline.
    func acrossCenterlineElements(of constraint: SketchConstraint) -> [SketchElement]? {
        guard constraint.type == "Distance", !constraint.isAcrossCenterline, constraint.elements.count == 2 else { return nil }
        let point = constraint.elements[0], line = constraint.elements[1]
        guard point.isPoint, !line.isPoint, let at = geometry.location(of: point) else { return nil }
        if SketchConstraintRules.isCenterline(line, in: geometry) { return [point, line] }
        // From an end of the centerline to the line: the same gap, which
        // across the centerline is measured from the line's end, the one
        // nearer the number.
        let own = SketchElement.curve(point.geometry)
        guard point.point == .start || point.point == .end, SketchConstraintRules.isCenterline(own, in: geometry),
              !line.isFixedReference, own != line, geometry.piece(at: line.geometry)?.kind == .line
        else { return nil }
        var number = at
        if let offset = constraint.labelOffset, let ends = SketchDimensionLayout.measured(constraint, in: geometry) {
            number = (ends.a + ends.b) / 2 + offset
        }
        return SketchConstraintRules.acrossCenterline([own, line], in: geometry, near: number)
    }

    /// Adds a dimension that measures without driving: what a sketch that
    /// already holds the size takes in its place, drawn in brackets.
    public mutating func addReference(_ specs: [SketchConstraintSpec]) {
        for spec in specs {
            var constraint = SketchConstraint(spec)
            constraint.isDriving = false
            add(constraint)
        }
    }
}

extension SketchConstraintCommand {
    /// The constraint type a dimension of this kind is stored as.
    public var constraintType: String? {
        switch self {
        case .distance: "Distance"
        case .distanceX: "DistanceX"
        case .distanceY: "DistanceY"
        case .acrossCenterline: "Distance"
        case .radius: "Radius"
        case .diameter: "Diameter"
        case .angle: "Angle"
        default: nil
        }
    }
}

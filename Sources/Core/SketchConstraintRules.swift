// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// Which constraints a selection can take, and the constraints each one adds.
// Decided from the selection alone — what kinds of thing are selected, and in
// what order — so the sketch bar offers exactly what applies rather than a row
// of mostly disabled buttons, and so the rules can be tested without a sketch.

/// What one selected element is, as far as constraining it goes.
public enum SketchSelectionKind: Hashable, Sendable {
    /// An end, a center, or a sketch point.
    case point
    case origin
    case line
    /// The sketch's X or Y axis.
    case axis
    case circle
    case arc
    /// An open spline drawn in the sketch: it can be held to an equation,
    /// and, once it is, a point put on it.
    case spline
    /// A leg of a B-spline's control polygon: a line in all but that it
    /// cannot be blocked apart from its curve.
    case leg

    public init?(_ element: SketchElement, in geometry: [SketchGeometry]) {
        switch element {
        case .origin: self = .origin
        case .horizontalAxis, .verticalAxis: self = .axis
        default:
            guard let piece = geometry.piece(at: element.geometry) else { return nil }
            if element.point == .leg {
                guard piece.leg(element.index) != nil, piece.copy == nil, piece.projection == nil else { return nil }
                self = .leg
                return
            }
            if element.isPoint {
                guard piece.location(of: element) != nil else { return nil }
                self = .point
                return
            }
            switch piece.kind {
            case .line: self = .line
            case .circle: self = .circle
            case .arc: self = .arc
            case .point: self = .point
            case .spline where !piece.isClosed && piece.copy == nil && piece.projection == nil: self = .spline
            // An open B-spline can be given an equation too, which makes it
            // a spline through points.
            case .bspline where piece.bspline?.isClamped == true && piece.copy == nil && piece.projection == nil:
                self = .spline
            case .spline, .bspline, .ellipse, .other: return nil
            }
        }
    }

    var isPoint: Bool { self == .point || self == .origin }
    var isLine: Bool { self == .line || self == .axis || self == .leg }
    var isRound: Bool { self == .circle || self == .arc }
}

/// A constraint the sketch bar can offer.
public enum SketchConstraintCommand: String, CaseIterable, Identifiable, Sendable {
    case coincident, pointOnObject, horizontal, vertical, parallel, perpendicular, tangent
    case equal, symmetric, lock, block
    case distance, distanceX, distanceY, radius, diameter, angle
    /// A point's distance across a centerline, to where it would be on the
    /// far side: what the Dimension tool makes of a point and a centerline
    /// with the number put past the centerline, and not offered on the bar.
    case acrossCenterline
    /// An open spline held to an equation typed for it (see
    /// `Feature.Sketch.setEquation`), rather than made from the selection
    /// alone.
    case equation

    public var id: String { rawValue }

    /// What the button and the undo step are called.
    public var title: String {
        switch self {
        case .coincident: "Coincident"
        case .pointOnObject: "Point on Object"
        case .horizontal: "Horizontal"
        case .vertical: "Vertical"
        case .parallel: "Parallel"
        case .perpendicular: "Perpendicular"
        case .tangent: "Tangent"
        case .equal: "Equal"
        case .symmetric: "Symmetric"
        case .lock: "Lock"
        case .block: "Block"
        case .distance: "Distance"
        case .distanceX: "Horizontal Distance"
        case .distanceY: "Vertical Distance"
        case .acrossCenterline: "Distance Across Centerline"
        case .radius: "Radius"
        case .diameter: "Diameter"
        case .angle: "Angle"
        case .equation: "Equation"
        }
    }
}

public enum SketchConstraintRules {
    /// Why a constraint that applies to the selection's kinds still cannot be
    /// made from what is actually there.
    public enum Refusal: Error, Equatable, LocalizedError {
        case notApplicable
        case selectionChanged
        case zeroDistance
        case parallelLines
        case nearDiagonal
        case alreadyLevel

        public var errorDescription: String? {
            switch self {
            case .notApplicable: "That constraint does not apply to what is selected."
            case .selectionChanged: "The selection no longer names what it did."
            case .zeroDistance:
                "Those are already in the same place; a distance of nothing is a coincident constraint."
            case .parallelLines: "Parallel lines have no angle between them."
            case .nearDiagonal:
                "That is too near 45° to tell level from plumb: hold the tile for the one meant, or press ⇧H or ⇧V."
            case .alreadyLevel: "Those are level or plumb already."
            }
        }
    }

    /// The constraints a selection of these kinds, in this order, can take.
    public static func commands(for kinds: [SketchSelectionKind]) -> [SketchConstraintCommand] {
        let count = kinds.count
        guard count > 0 else { return [] }
        let points = kinds.filter(\.isPoint).count
        let ordinaryPoints = kinds.filter { $0 == .point }.count
        let lines = kinds.filter { $0 == .line || $0 == .leg }.count
        let axes = kinds.filter { $0 == .axis }.count
        let rounds = kinds.filter(\.isRound).count
        let curves = lines + axes + rounds
        let ownCurves = kinds.filter { $0 == .line }.count + rounds

        var commands = [SketchConstraintCommand]()
        if points >= 2, points == count, kinds.filter({ $0 == .origin }).count <= 1 {
            commands.append(.coincident)
        }
        let splines = kinds.filter { $0 == .spline }.count
        if count == 2, points == 1, curves + splines == 1 { commands.append(.pointOnObject) }
        if count == 1, splines == 1 { commands.append(.equation) }
        // Level and plumb: a line, several, or the line through two points.
        // An axis is already both, so it is never offered them.
        if (lines >= 1 && lines == count) || (count == 2 && points == 2) {
            commands += [.horizontal, .vertical]
        }
        if count >= 2, lines >= 1, lines + axes == count, axes <= 1 { commands.append(.parallel) }
        if count == 2, curves == 2, lines + axes >= 1, axes <= 1 { commands.append(.perpendicular) }
        if count == 2, curves == 2, rounds >= 1 { commands.append(.tangent) }
        if count >= 2, lines == count || rounds == count { commands.append(.equal) }
        if count == 3, (points == 2 && lines + axes == 1) || points == 3 {
            commands.append(.symmetric)
        }
        if count == 1, ordinaryPoints == 1 { commands.append(.lock) }
        if ownCurves >= 1, ownCurves == count { commands.append(.block) }

        if (count == 1 && lines == 1) || (count == 2 && points == 2)
            || (count == 2 && points == 1 && lines + axes == 1)
        {
            commands.append(.distance)
        }
        if (count == 1 && lines == 1) || (count == 2 && points == 2)
            || (count == 1 && ordinaryPoints == 1)
        {
            commands += [.distanceX, .distanceY]
        }
        if rounds >= 1, rounds == count { commands += [.radius, .diameter] }
        if (count == 1 && lines == 1) || (count == 2 && lines == 2)
            || (count == 2 && lines == 1 && axes == 1)
        {
            commands.append(.angle)
        }
        return commands
    }

    /// Why `command`, which applies to the selection's kinds, would still be
    /// refused — said before it is tried, so the bar can show it disabled
    /// with the reason rather than offer it and have the solver refuse it.
    /// Nil when nothing short of the solver can tell.
    ///
    /// Two things are known without solving: a sketch with no freedom left
    /// takes no further constraint — any one would either hold what is held
    /// already or fight it, and FreeCAD refuses both — and what the selection
    /// measures now may be no constraint at all, such as a distance between
    /// two points in the same place.
    public static func refusal(
        for command: SketchConstraintCommand,
        selection: [SketchElement],
        geometry: [SketchGeometry],
        solver: SketchSolverState?
    ) -> String? {
        // Giving a spline an equation, or changing the one it follows, is
        // tried and refused as it is typed.
        if command == .equation { return nil }
        if let solver, !geometry.isEmpty, solver.status == .fullyConstrained {
            return "The sketch is fully constrained; another constraint would over-constrain it."
        }
        // A point goes on a spline only by the equation it follows.
        if command == .pointOnObject, let spline = selection.first(where: { !$0.isPoint }),
           let piece = geometry.piece(at: spline.geometry), piece.kind == .spline || piece.kind == .bspline,
           piece.equationCurve == nil {
            return "A point goes on a spline once the spline follows an equation: give it one first."
        }
        do {
            _ = try specs(for: command, selection: selection, geometry: geometry)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// The constraints `command` adds for `selection`, in the order it was
    /// selected, with every dimension holding what the geometry measures now —
    /// which is what makes a dimension a constraint rather than a change.
    public static func specs(
        for command: SketchConstraintCommand,
        selection: [SketchElement],
        geometry: [SketchGeometry]
    ) throws -> [SketchConstraintSpec] {
        let kinds = selection.compactMap { SketchSelectionKind($0, in: geometry) }
        guard kinds.count == selection.count else { throw Refusal.selectionChanged }
        // A point's distance across a centerline, which the Dimension tool
        // makes and the bar does not offer: twice how far it is from it.
        if command == .acrossCenterline {
            guard selection.count == 2, let at = selection.firstIndex(where: \.isPoint),
                  isCenterline(selection[1 - at], in: geometry)
            else { throw Refusal.notApplicable }
            guard let point = geometry.location(of: selection[at]), let axis = geometry.line(of: selection[1 - at]) else {
                throw Refusal.selectionChanged
            }
            let gap = distance(from: point, toLine: axis)
            guard gap > 1e-9 else { throw Refusal.zeroDistance }
            return [SketchConstraintSpec(.distance, selection[at], selection[1 - at], value: 2 * gap, acrossCenterline: true)]
        }
        guard commands(for: kinds).contains(command) else { throw Refusal.notApplicable }

        let pointsSelected = zip(selection, kinds).filter { $0.1.isPoint }.map(\.0)
        let curvesSelected = zip(selection, kinds).filter { !$0.1.isPoint }.map(\.0)
        func location(_ element: SketchElement) throws -> SIMD2<Double> {
            guard let location = geometry.location(of: element) else {
                throw Refusal.selectionChanged
            }
            return location
        }
        func piece(_ element: SketchElement) throws -> SketchGeometry {
            guard let piece = geometry.piece(at: element.geometry) else {
                throw Refusal.selectionChanged
            }
            return piece
        }

        switch command {
        case .coincident:
            return selection.dropFirst().map { SketchConstraintSpec(.coincident, selection[0], $0) }

        case .pointOnObject:
            return [SketchConstraintSpec(.pointOnObject, pointsSelected[0], curvesSelected[0])]

        case .equation, .acrossCenterline:
            // The equation is typed, not taken from the selection; across
            // a centerline is made above.
            throw Refusal.notApplicable

        case .horizontal, .vertical:
            let kind: SketchConstraintKind = command == .horizontal ? .horizontal : .vertical
            if pointsSelected.count == 2 {
                return [SketchConstraintSpec(kind, pointsSelected[0], pointsSelected[1])]
            }
            return selection.map { SketchConstraintSpec(kind, $0) }

        case .parallel, .equal:
            let kind: SketchConstraintKind = command == .parallel ? .parallel : .equal
            // Against a line of the sketch's own where there is one, so an
            // axis is only ever the reference.
            let reference = selection.first { !$0.isFixedReference } ?? selection[0]
            return selection.filter { $0 != reference }.map {
                SketchConstraintSpec(kind, reference, $0)
            }

        case .perpendicular:
            return [SketchConstraintSpec(.perpendicular, selection[0], selection[1])]

        case .tangent:
            // A line first when there is one, which is the order FreeCAD's own
            // command builds.
            let ordered = zip(selection, kinds).sorted { a, b in a.1.isLine && !b.1.isLine }
            // A B-spline's end leg and an arc that ends where the curve
            // does join there smoothly: tangent at their ends, as FreeCAD
            // says a join, rather than the leg's line touching the circle
            // somewhere.
            if let join = endJoin(ordered[0].0, ordered[1].0, in: geometry) {
                return [SketchConstraintSpec(.tangent, join.0, join.1)]
            }
            return [SketchConstraintSpec(.tangent, ordered[0].0, ordered[1].0)]

        case .symmetric:
            // Two points about the line, or about the last point selected.
            if curvesSelected.count == 1 {
                return [SketchConstraintSpec(
                    .symmetric, pointsSelected[0], pointsSelected[1], curvesSelected[0]
                )]
            }
            return [SketchConstraintSpec(.symmetric, selection[0], selection[1], selection[2])]

        case .lock:
            // FreeCAD's lock: the point held at its own coordinates from the
            // origin, as two dimensions that can then be edited.
            let at = try location(selection[0])
            return [
                SketchConstraintSpec(.distanceX, selection[0], value: at.x),
                SketchConstraintSpec(.distanceY, selection[0], value: at.y),
            ]

        case .block:
            return selection.map { SketchConstraintSpec(.block, $0) }

        case .distance:
            if pointsSelected.count == 2 {
                let length = simd_distance(try location(pointsSelected[0]),
                                           try location(pointsSelected[1]))
                guard length > 1e-9 else { throw Refusal.zeroDistance }
                return [SketchConstraintSpec(
                    .distance, pointsSelected[0], pointsSelected[1], value: length
                )]
            }
            if pointsSelected.count == 1 {
                guard let line = geometry.line(of: curvesSelected[0]) else {
                    throw Refusal.selectionChanged
                }
                let gap = distance(from: try location(pointsSelected[0]), toLine: line)
                guard gap > 1e-9 else { throw Refusal.zeroDistance }
                return [SketchConstraintSpec(
                    .distance, pointsSelected[0], curvesSelected[0], value: gap
                )]
            }
            guard let line = geometry.line(of: selection[0]) else { throw Refusal.selectionChanged }
            return [SketchConstraintSpec(
                .distance, selection[0], value: simd_distance(line.start, line.end)
            )]

        case .distanceX, .distanceY:
            let kind: SketchConstraintKind = command == .distanceX ? .distanceX : .distanceY
            let axis = command == .distanceX ? 0 : 1
            if selection.count == 1, kinds[0] == .point {
                // Measured from the origin, sign and all: a point left of the
                // origin has a negative horizontal distance.
                return [SketchConstraintSpec(kind, selection[0], value: try location(selection[0])[axis])]
            }
            var first: SketchElement
            var second: SketchElement
            if selection.count == 1 {
                (first, second) = try ends(of: selection[0], in: geometry)
            } else {
                first = selection[0]
                second = selection[1]
            }
            var value = try location(second)[axis] - location(first)[axis]
            // Named so the distance comes out positive, as FreeCAD names them.
            if value < 0 {
                swap(&first, &second)
                value = -value
            }
            return [SketchConstraintSpec(kind, first, second, value: value)]

        case .radius, .diameter:
            return try selection.map { element in
                let radius = try piece(element).radius
                return command == .radius
                    ? SketchConstraintSpec(.radius, element, value: radius)
                    : SketchConstraintSpec(.diameter, element, value: radius * 2)
            }

        case .angle:
            if selection.count == 1 {
                guard let line = geometry.line(of: selection[0]) else { throw Refusal.selectionChanged }
                let direction = line.end - line.start
                return [SketchConstraintSpec(
                    .angle, selection[0], value: atan2(direction.y, direction.x)
                )]
            }
            if selection.contains(where: { $0.isFixedReference || $0.point == .leg }) {
                // Against an axis there are no ends to name, nor on a
                // B-spline's leg, which runs from its pole to the next, so the angle is
                // between the curves as drawn: from the first's direction to
                // the second's, named so that it comes out positive.
                guard let a = geometry.line(of: selection[0]),
                      let b = geometry.line(of: selection[1]) else { throw Refusal.selectionChanged }
                let turn = signedAngle(from: a.end - a.start, to: b.end - b.start)
                guard abs(sin(turn)) > 1e-9 else { throw Refusal.parallelLines }
                return turn > 0
                    ? [SketchConstraintSpec(.angle, selection[0], selection[1], value: turn)]
                    : [SketchConstraintSpec(.angle, selection[1], selection[0], value: -turn)]
            }
            return [try angleBetween(selection[0], selection[1], in: geometry)]
        }
    }

    /// The angle between two of the sketch's lines, as FreeCAD's own command
    /// measures it (`SketcherGui::calculateAngle`): from the ends that are
    /// nearest where the lines meet, along each line away from there, named so
    /// that the angle comes out positive.
    static func angleBetween(
        _ first: SketchElement, _ second: SketchElement, in geometry: [SketchGeometry]
    ) throws -> SketchConstraintSpec {
        guard let a = geometry.line(of: first), let b = geometry.line(of: second) else {
            throw Refusal.selectionChanged
        }
        let da = a.end - a.start
        let db = b.end - b.start
        let cross = da.x * db.y - da.y * db.x
        guard abs(cross) > 1e-12 * max(1, simd_length_squared(da) * simd_length_squared(db)) else {
            throw Refusal.parallelLines
        }
        // Where the two infinite lines cross.
        let t = ((b.start - a.start).x * db.y - (b.start - a.start).y * db.x) / cross
        let meet = a.start + da * t
        let firstAt: SketchElement.Point =
            simd_distance_squared(meet, a.start) < simd_distance_squared(meet, a.end) ? .start : .end
        let secondAt: SketchElement.Point =
            simd_distance_squared(meet, b.start) < simd_distance_squared(meet, b.end) ? .start : .end
        let d1 = firstAt == .start ? da : -da
        let d2 = secondAt == .start ? db : -db
        var angle = signedAngle(from: d1, to: d2)
        var one = SketchElement(geometry: first.geometry, point: firstAt)
        var two = SketchElement(geometry: second.geometry, point: secondAt)
        if angle < 0 {
            angle = -angle
            swap(&one, &two)
        }
        return SketchConstraintSpec(.angle, one, two, value: angle)
    }

    /// The elements naming a line's two ends: a line's start and end, or the
    /// poles a B-spline's leg joins.
    static func ends(
        of line: SketchElement, in geometry: [SketchGeometry]
    ) throws -> (SketchElement, SketchElement) {
        if line.point == .leg {
            guard let ends = geometry.piece(at: line.geometry)?.legEnds(line.index) else {
                throw Refusal.selectionChanged
            }
            return ends
        }
        return (SketchElement(geometry: line.geometry, point: .start), SketchElement(geometry: line.geometry, point: .end))
    }

    /// Where a clamped B-spline's first or last leg meets an arc's end at
    /// the curve's own end, those two ends.
    static func endJoin(
        _ leg: SketchElement, _ round: SketchElement, in geometry: [SketchGeometry]
    ) -> (SketchElement, SketchElement)? {
        guard leg.point == .leg, round.point == .curve, let curve = geometry.piece(at: leg.geometry),
              let spline = curve.bspline, spline.isClamped, let arc = geometry.piece(at: round.geometry), arc.kind == .arc
        else { return nil }
        let end: SketchElement.Point
        switch leg.index {
        case 0: end = .start
        case spline.poles.count - 2: end = .end
        default: return nil
        }
        guard let at = curve.location(of: end) else { return nil }
        let reach = 1e-6 * max(1, simd_length(at)) + 1e-9
        for arcEnd in [SketchElement.Point.start, .end] {
            if let there = arc.location(of: arcEnd), simd_distance(there, at) < reach {
                return (SketchElement(geometry: leg.geometry, point: end), SketchElement(geometry: round.geometry, point: arcEnd))
            }
        }
        return nil
    }

    static func signedAngle(from a: SIMD2<Double>, to b: SIMD2<Double>) -> Double {
        atan2(a.x * b.y - a.y * b.x, a.x * b.x + a.y * b.y)
    }

    static func distance(
        from point: SIMD2<Double>, toLine line: (start: SIMD2<Double>, end: SIMD2<Double>)
    ) -> Double {
        let along = line.end - line.start
        let length = simd_length(along)
        guard length > 1e-12 else { return simd_distance(point, line.start) }
        let offset = point - line.start
        return abs(along.x * offset.y - along.y * offset.x) / length
    }
}

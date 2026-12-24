// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// The sketch tools that are more than a shape dropped in: shapes held
// together by several constraints, and the ones that change what is already
// drawn — rounding a corner, cutting a line back, drawing beside a curve.

extension SketchPlanner {
    /// A regular polygon from its middle to one corner, as FreeCAD draws it:
    /// sides joined end to start and all equal, every corner on a
    /// construction circle about the middle. What is left free is where it
    /// is, how big, and how it is turned.
    public static func polygon(
        center: SketchSnap, corner: SketchSnap, sides: Int, base: Int, construction: Bool = false
    ) -> SketchDrawPlan? {
        let radius = simd_distance(center.point, corner.point)
        guard sides >= 3, radius > minimumSize else { return nil }
        let first = SketchAngles.angle(of: corner.point, from: center.point)
        let corners = (0..<sides).map { index -> SIMD2<Double> in
            let angle = first + 2 * .pi * Double(index) / Double(sides)
            return center.point + SIMD2(cos(angle), sin(angle)) * radius
        }
        var geometry = (0..<sides).map { index in
            SketchGeometry.line(from: corners[index], to: corners[(index + 1) % sides], construction: construction)
        }
        let circle = base + sides
        geometry.append(.circle(center: center.point, radius: radius, construction: true))
        let kind = SketchShape.Kind.polygon(sides: sides)
        let constraints = kind.holding(base: base)
        var auto = [SketchConstraintSpec]()
        if let spec = SketchSnapper.constraint(
            placing: SketchElement(geometry: circle, point: .center), at: center
        ) { auto.append(spec) }
        if let spec = SketchSnapper.constraint(
            placing: SketchElement(geometry: base, point: .start), at: corner
        ) { auto.append(spec) }
        var plan = SketchDrawPlan(geometry: geometry, constraints: constraints, autoConstraints: auto)
        plan.shape = kind
        return plan
    }

    /// A slot: two straight sides and a half circle about each of the two
    /// points clicked, as wide as the third click is far from the line
    /// between them. The sides stay tangent to the ends and the ends equal.
    public static func slot(
        from one: SketchSnap, to other: SketchSnap, edge: SketchSnap, base: Int, construction: Bool = false
    ) -> SketchDrawPlan? {
        let (a, b) = (one.point, other.point)
        let length = simd_distance(a, b)
        guard length > minimumSize else { return nil }
        let along = (b - a) / length
        let across = SIMD2(-along.y, along.x)
        let radius = abs(simd_dot(edge.point - a, across))
        guard radius > minimumSize else { return nil }
        let turn = atan2(across.y, across.x)
        // Counter-clockwise round the outline: under, round the far end,
        // back over, round the near end.
        let geometry: [SketchGeometry] = [
            .line(from: a - across * radius, to: b - across * radius, construction: construction),
            .arc(center: b, radius: radius, from: turn - .pi, to: turn, construction: construction),
            .line(from: b + across * radius, to: a + across * radius, construction: construction),
            .arc(center: a, radius: radius, from: turn, to: turn + .pi, construction: construction),
        ]
        // Tangent named by the two ends that meet: that joins them as well,
        // and says which way each curve leaves the joint.
        var constraints = (0..<4).map { index in
            SketchConstraintSpec(
                .tangent, SketchElement(geometry: base + index, point: .end),
                SketchElement(geometry: base + (index + 1) % 4, point: .start)
            )
        }
        constraints.append(SketchConstraintSpec(.equal, .curve(base + 1), .curve(base + 3)))
        var auto = [SketchConstraintSpec]()
        if let spec = SketchSnapper.constraint(
            placing: SketchElement(geometry: base + 3, point: .center), at: one
        ) { auto.append(spec) }
        if let spec = SketchSnapper.constraint(
            placing: SketchElement(geometry: base + 1, point: .center), at: other
        ) { auto.append(spec) }
        return SketchDrawPlan(geometry: geometry, constraints: constraints, autoConstraints: auto)
    }

    /// An ellipse from its middle, the end of its long axis, and a point as
    /// far off that axis as it is wide.
    public static func ellipse(
        center: SketchSnap, end: SketchSnap, side: SketchSnap, base: Int, construction: Bool = false
    ) -> SketchDrawPlan? {
        let axis = end.point - center.point
        let major = simd_length(axis)
        guard major > minimumSize else { return nil }
        let across = SIMD2(-axis.y, axis.x) / major
        let minor = abs(simd_dot(side.point - center.point, across))
        guard minor > minimumSize else { return nil }
        // The long axis is whichever is longer, so that the two radii mean
        // what their names say.
        let rotation = atan2(axis.y, axis.x)
        return SketchDrawPlan(geometry: [
            minor <= major
                ? .ellipse(center: center.point, majorRadius: major, minorRadius: minor, rotation: rotation,
                           construction: construction)
                : .ellipse(center: center.point, majorRadius: minor, minorRadius: major, rotation: rotation + .pi / 2,
                           construction: construction),
        ])
    }
}

/// A corner two lines make: the end of each that is where they meet.
public struct SketchCorner: Hashable, Sendable {
    public var first: SketchElement
    public var second: SketchElement

    public init(_ first: SketchElement, _ second: SketchElement) {
        self.first = first
        self.second = second
    }

    /// The two lines, by position.
    public var lines: [Int] { [first.geometry, second.geometry] }
}

/// What a corner is cut back with: an arc, or a straight line across it.
public enum SketchCornerCut: Sendable {
    case fillet, chamfer
}

/// A corner as its point, the way each line leaves it, how long each is,
/// and the angle between them.
private struct SketchCornerShape {
    var apex: SIMD2<Double>
    var directions: [SIMD2<Double>]
    var lengths: [Double]
    var between: Double

    /// Where a cut `setback` along each line from the corner meets them.
    func touches(_ setback: Double) -> [SIMD2<Double>] { directions.map { apex + $0 * setback } }
}

// Finding corners and sizing what cuts them needs only where the pieces
// are, so the editor can ask while the pointer moves.
extension Array where Element == SketchGeometry {
    /// The corner at `point`: the two lines that end there. More than two
    /// is a corner still when all but two are construction lines, which
    /// guide the sketch and are not what is being cut.
    public func corner(at point: SIMD2<Double>, within tolerance: Double = 1e-6) throws -> SketchCorner {
        var lines = [SketchElement]()
        var others = 0
        for piece in self {
            for end in [SketchElement.Point.start, .end] {
                guard let at = piece.location(of: end), simd_distance(at, point) <= tolerance else { continue }
                switch piece.kind {
                case .line: lines.append(SketchElement(geometry: piece.id, point: end))
                case .arc, .spline, .bspline: others += 1
                default: break
                }
            }
        }
        guard others == 0 else { throw Feature.Sketch.ToolRefusal.notLines }
        if lines.count > 2 {
            let drawn = lines.filter { piece(at: $0.geometry)?.isConstruction == false }
            if drawn.count == 2 { lines = drawn }
        }
        guard lines.count == 2, lines[0].geometry != lines[1].geometry else { throw Feature.Sketch.ToolRefusal.noCorner }
        return SketchCorner(lines[0], lines[1])
    }

    /// The corner two lines make where an end of one is an end of the other.
    public func corner(between one: Int, and other: Int, within tolerance: Double = 1e-6) throws -> SketchCorner {
        guard let a = piece(at: one), let b = piece(at: other), one != other else {
            throw Feature.Sketch.ToolRefusal.noCorner
        }
        guard a.kind == .line, b.kind == .line else { throw Feature.Sketch.ToolRefusal.notLines }
        for first in [SketchElement.Point.start, .end] {
            for second in [SketchElement.Point.start, .end] {
                guard let here = a.location(of: first), let there = b.location(of: second),
                      simd_distance(here, there) <= tolerance else { continue }
                return SketchCorner(SketchElement(geometry: one, point: first), SketchElement(geometry: other, point: second))
            }
        }
        throw Feature.Sketch.ToolRefusal.noCorner
    }

    /// A corner measured, or why it is not one that can be cut.
    fileprivate func shape(of corner: SketchCorner) throws -> SketchCornerShape {
        let ends = [corner.first, corner.second]
        let lines = ends.compactMap { piece(at: $0.geometry) }
        guard lines.count == 2, corner.first.geometry != corner.second.geometry,
              let apex = lines[0].location(of: ends[0].point) else { throw Feature.Sketch.ToolRefusal.noCorner }
        guard lines.allSatisfy({ $0.kind == .line }) else { throw Feature.Sketch.ToolRefusal.notLines }
        guard lines.allSatisfy({ $0.copy == nil }) else { throw Feature.Sketch.ToolRefusal.isCopy }
        let far = zip(lines, ends).map { line, end in end.point == .start ? line.end : line.start }
        let lengths = far.map { simd_distance($0, apex) }
        guard lengths.allSatisfy({ $0 > 1e-9 }) else { throw Feature.Sketch.ToolRefusal.noCorner }
        let directions: [SIMD2<Double>] = zip(far, lengths).map { end, length in (end - apex) / length }
        let between = acos(Swift.max(-1, Swift.min(1, simd_dot(directions[0], directions[1]))))
        // Two lines that run on into each other, or back along each other,
        // make no corner to cut.
        guard between > 1e-3, between < .pi - 1e-3 else { throw Feature.Sketch.ToolRefusal.noCorner }
        return SketchCornerShape(apex: apex, directions: directions, lengths: lengths, between: between)
    }

    /// How far along each line a cut of `size` starts: a chamfer's size is
    /// that distance; a fillet's is its radius.
    fileprivate static func setback(_ cut: SketchCornerCut, size: Double, between: Double) -> Double {
        cut == .fillet ? size / tan(between / 2) : size
    }

    /// The size — a fillet's radius, a chamfer's distance — whose cut passes
    /// as far from the corner as `point` is: what dragging away from a
    /// corner asks for. Nil when the corner is none.
    public func cornerSize(_ corner: SketchCorner, _ cut: SketchCornerCut, through point: SIMD2<Double>) -> Double? {
        guard let shape = try? shape(of: corner) else { return nil }
        let reach = simd_distance(point, shape.apex)
        let half = shape.between / 2
        switch cut {
        // The arc's nearest point to the corner is on the line that halves
        // it, short of the center by the radius.
        case .fillet: return reach / (1 / sin(half) - 1)
        case .chamfer: return reach / cos(half)
        }
    }

    /// The size a cut is given when none is asked for: a fifth of the way
    /// along the shorter line.
    public func cornerSize(_ corner: SketchCorner, _ cut: SketchCornerCut) -> Double? {
        guard let shape = try? shape(of: corner), let shortest = shape.lengths.min() else { return nil }
        return cut == .fillet ? shortest * 0.2 * tan(shape.between / 2) : shortest * 0.2
    }

    /// What cutting a corner back would put there — the arc, or the line
    /// across — for showing before it is done. Nil when the lines are too
    /// short for it.
    public func cornerPreview(_ corner: SketchCorner, _ cut: SketchCornerCut, size: Double) -> SketchGeometry? {
        guard let shape = try? shape(of: corner), size > 1e-9 else { return nil }
        let setback = Self.setback(cut, size: size, between: shape.between)
        guard setback < (shape.lengths.min() ?? 0) - 1e-9 else { return nil }
        let touches = shape.touches(setback)
        switch cut {
        case .chamfer: return .line(from: touches[0], to: touches[1])
        case .fillet: return Self.filletArc(shape, radius: size).arc
        }
    }

    /// The arc of a fillet, and which of the corner's two lines it starts
    /// from: arcs are kept counter-clockwise, so it starts from whichever
    /// makes that the short way round.
    fileprivate static func filletArc(_ shape: SketchCornerShape, radius: Double) -> (arc: SketchGeometry, from: Int) {
        let touches = shape.touches(radius / tan(shape.between / 2))
        let center = shape.apex
            + simd_normalize(shape.directions[0] + shape.directions[1]) * (radius / sin(shape.between / 2))
        let angles = touches.map { SketchAngles.angle(of: $0, from: center) }
        let from = SketchAngles.counterClockwise(from: angles[0], to: angles[1]) < .pi ? 0 : 1
        return (
            .arc(
                center: center, radius: radius, from: angles[from],
                to: angles[from] + SketchAngles.counterClockwise(from: angles[from], to: angles[1 - from])
            ),
            from
        )
    }
}

extension Feature.Sketch {
    public enum ToolRefusal: LocalizedError, Equatable {
        case noCorner
        case notLines
        case tooLarge
        case nothingThere
        case cannotTrim
        case cannotOffset
        /// A copy a mirror or a pattern made, which follows its source.
        case isCopy

        public var errorDescription: String? {
            switch self {
            case .noCorner: "Click a corner where two lines meet."
            case .notLines: "Only a corner between two lines can be rounded or cut off so far, not one an arc or a spline ends at."
            case .tooLarge: "The lines are too short for a corner cut back that far."
            case .nothingThere: "There is nothing there."
            case .cannotTrim: "Only lines can be trimmed so far."
            case .cannotOffset: "Lines, circles and arcs can be offset."
            case .isCopy: "That is a copy a mirror or a pattern made, which follows what it was made from: change that instead."
            }
        }
    }

    // MARK: Corners

    /// Whether a constraint is about how long one of a corner's lines is,
    /// which is not what it would be about once the line has been cut back.
    /// The two lines held equal to each other are not: both are cut back
    /// alike.
    private static func measuresLength(_ constraint: SketchConstraint, of end: SketchElement, in corner: SketchCorner) -> Bool {
        let line = SketchElement.curve(end.geometry)
        switch constraint.kind {
        case .equal:
            return constraint.elements.contains(line)
                && !corner.lines.allSatisfy { constraint.elements.contains(.curve($0)) }
        case .distance, .distanceX, .distanceY: return constraint.elements == [line]
        default: return false
        }
    }

    /// Whether anything is held to a corner's point besides the two lines'
    /// own joint, or to the length of either line: what needs the corner
    /// kept, as a point, once the lines no longer reach it.
    private func leans(on corner: SketchCorner) -> Bool {
        let ends: Set = [corner.first, corner.second]
        return constraints.contains { constraint in
            if constraint.kind == .coincident, Set(constraint.elements) == ends { return false }
            if constraint.elements.contains(where: ends.contains) {
                return constraint.kind != .tangent && constraint.kind != .perpendicular
            }
            return [corner.first, corner.second].contains { Self.measuresLength(constraint, of: $0, in: corner) }
        }
    }

    /// Lets a corner's point go from its two lines, before they are cut
    /// back from it, with `virtual` standing where it was.
    ///
    /// The joint between the two lines goes: what replaces the corner joins
    /// them again. Everything else that named the corner by either line's
    /// end names `virtual` instead, so a dimension to the corner, a corner
    /// held on the origin or on a curve, a rectangle's symmetry about its
    /// middle, all still say what they said. A length — a distance along
    /// one of the lines — is measured to `virtual` from the line's other
    /// end; and a line held equal to another is stood in for by a
    /// construction line over its whole length, from that other end to
    /// `virtual` — unless it is the corner's other line it is equal to,
    /// which is cut back as far. Only tangency and squareness asked for at
    /// the corner's point have nothing to follow, and are dropped.
    ///
    /// With no `virtual`, which is right only when nothing `leans(on:)` the
    /// corner, just the joint goes.
    private mutating func release(_ corner: SketchCorner, apex: SIMD2<Double>, to virtual: SketchElement?) {
        let ends = [corner.first, corner.second]
        var kept = [SketchConstraint]()
        var equaled = [SketchElement]()
        for var constraint in constraints {
            if constraint.elements.contains(where: ends.contains) {
                if constraint.kind == .coincident, Set(constraint.elements) == Set(ends) { continue }
                guard let virtual, constraint.kind != .tangent, constraint.kind != .perpendicular else { continue }
                constraint.elements = constraint.elements.map { ends.contains($0) ? virtual : $0 }
                // Both ends were named: it says nothing of one point.
                guard Set(constraint.elements).count == constraint.elements.count else { continue }
                // Each end held to the same thing is that thing held once.
                if !constraint.isDimensional, kept.contains(where: {
                    $0.type == constraint.type && Set($0.elements) == Set(constraint.elements)
                }) { continue }
            }
            if let virtual {
                for end in ends where Self.measuresLength(constraint, of: end, in: corner) {
                    if constraint.kind == .equal {
                        if !equaled.contains(end) { equaled.append(end) }
                    } else {
                        // From start to end, as the line itself is measured.
                        constraint.elements = end.point == .start
                            ? [virtual, SketchElement(geometry: end.geometry, point: .end)]
                            : [SketchElement(geometry: end.geometry, point: .start), virtual]
                    }
                }
            }
            kept.append(constraint)
        }
        constraints = kept
        for index in constraints.indices { constraints[index].id = index }

        guard let virtual else { return }
        for end in equaled {
            let far = SketchElement(geometry: end.geometry, point: end.point == .start ? .end : .start)
            guard let from = geometry.location(of: far) else { continue }
            let whole = add(.line(from: from, to: apex, construction: true))
            for index in constraints.indices where constraints[index].kind == .equal {
                constraints[index].elements = constraints[index].elements.map {
                    $0 == .curve(end.geometry) ? .curve(whole) : $0
                }
            }
            add([
                SketchConstraintSpec(.coincident, SketchElement(geometry: whole, point: .start), far),
                SketchConstraintSpec(.coincident, SketchElement(geometry: whole, point: .end), virtual),
            ])
        }
    }

    /// Moves the two ends of a corner's lines to where a cut meets them.
    private mutating func cutBack(_ corner: SketchCorner, to touches: [SIMD2<Double>]) {
        for (end, touch) in zip([corner.first, corner.second], touches) {
            if end.point == .start { geometry[end.geometry].start = touch } else { geometry[end.geometry].end = touch }
        }
    }

    /// Rounds corners: each pair of lines is cut back and an arc put between
    /// them, joined to both and tangent to both, with its radius as a
    /// dimension to change later. Several corners take the one radius: the
    /// first arc carries the dimension and the others are held equal to it.
    /// No radius given takes what a fifth of the first corner's shorter line
    /// allows.
    ///
    /// What was held to a corner's point is held to a construction point
    /// left where the corner was, on both lines (see `release`); a corner
    /// nothing else was held to leaves no such point. Returns the radius
    /// dimension's position.
    @discardableResult
    public mutating func fillet(_ corners: [SketchCorner], radius wanted: Double? = nil) throws -> Int {
        guard let first = corners.first else { throw ToolRefusal.noCorner }
        var trial = self
        guard let radius = wanted ?? trial.geometry.cornerSize(first, .fillet), radius > 1e-9 else { throw ToolRefusal.tooLarge }
        var arcs = [Int]()
        for corner in corners {
            // As the sketch now stands: an earlier corner may have shortened
            // one of this one's lines.
            let shape = try trial.geometry.shape(of: corner)
            let setback = [SketchGeometry].setback(.fillet, size: radius, between: shape.between)
            guard setback < (shape.lengths.min() ?? 0) - 1e-9 else { throw ToolRefusal.tooLarge }
            var virtual: SketchElement?
            if trial.leans(on: corner) {
                let point = trial.add(.point(shape.apex, construction: true))
                virtual = SketchElement(geometry: point, point: .start)
            }
            trial.release(corner, apex: shape.apex, to: virtual)
            if let virtual {
                trial.add(corner.lines.map { SketchConstraintSpec(.pointOnObject, virtual, .curve($0)) })
            }
            trial.cutBack(corner, to: shape.touches(setback))
            var (piece, from) = [SketchGeometry].filletArc(shape, radius: radius)
            piece.isConstruction = trial.geometry[corner.first.geometry].isConstruction
            let arc = trial.add(piece)
            let ends = [corner.first, corner.second]
            // Tangent named by the ends that meet, which joins them too.
            trial.add([
                SketchConstraintSpec(.tangent, ends[from], SketchElement(geometry: arc, point: .start)),
                SketchConstraintSpec(.tangent, ends[1 - from], SketchElement(geometry: arc, point: .end)),
            ])
            arcs.append(arc)
        }
        let dimension = trial.constraints.count
        trial.add([SketchConstraintSpec(.radius, .curve(arcs[0]), value: radius)])
        trial.add(arcs.dropFirst().map { SketchConstraintSpec(.equal, .curve(arcs[0]), .curve($0)) })
        guard try !trial.solve(analyze: false).hasConflicts else { throw Refusal.conflicting }
        self = trial
        return dimension
    }

    /// Rounds the corner two lines make at `point`.
    @discardableResult
    public mutating func fillet(
        cornerAt point: SIMD2<Double>, radius: Double? = nil, tolerance: Double = 1e-6
    ) throws -> Int {
        try fillet([geometry.corner(at: point, within: tolerance)], radius: radius)
    }

    /// Cuts corners off: each pair of lines is cut back the same distance
    /// from the corner and a line put across, joined to both.
    ///
    /// The corner stays, as the meeting of two construction lines that run
    /// from it along the lines it was the corner of, as far as each was cut
    /// back. Those two are held equal, which is what keeps the cut even, and
    /// the first carries the distance as a dimension to change later;
    /// several corners take the one distance, the others' held equal to the
    /// first's. What was held to the corner's point is held to where the two
    /// meet (see `release`). Returns the distance dimension's position.
    @discardableResult
    public mutating func chamfer(_ corners: [SketchCorner], distance wanted: Double? = nil) throws -> Int {
        guard let first = corners.first else { throw ToolRefusal.noCorner }
        var trial = self
        guard let distance = wanted ?? trial.geometry.cornerSize(first, .chamfer), distance > 1e-9 else {
            throw ToolRefusal.tooLarge
        }
        var setbacks = [Int]()
        for corner in corners {
            let shape = try trial.geometry.shape(of: corner)
            guard distance < (shape.lengths.min() ?? 0) - 1e-9 else { throw ToolRefusal.tooLarge }
            let touches = shape.touches(distance)
            let ends = [corner.first, corner.second]
            let legs = touches.map { trial.add(.line(from: shape.apex, to: $0, construction: true)) }
            let virtual = SketchElement(geometry: legs[0], point: .start)
            trial.release(corner, apex: shape.apex, to: virtual)
            trial.cutBack(corner, to: touches)
            let across = trial.add(.line(
                from: touches[0], to: touches[1], construction: trial.geometry[corner.first.geometry].isConstruction
            ))
            trial.add([
                SketchConstraintSpec(.coincident, virtual, SketchElement(geometry: legs[1], point: .start)),
                SketchConstraintSpec(.pointOnObject, virtual, .curve(corner.first.geometry)),
                SketchConstraintSpec(.pointOnObject, virtual, .curve(corner.second.geometry)),
                SketchConstraintSpec(.coincident, SketchElement(geometry: legs[0], point: .end), ends[0]),
                SketchConstraintSpec(.coincident, SketchElement(geometry: legs[1], point: .end), ends[1]),
                SketchConstraintSpec(.coincident, ends[0], SketchElement(geometry: across, point: .start)),
                SketchConstraintSpec(.coincident, SketchElement(geometry: across, point: .end), ends[1]),
                SketchConstraintSpec(.equal, .curve(legs[0]), .curve(legs[1])),
            ])
            setbacks.append(legs[0])
        }
        let dimension = trial.constraints.count
        trial.add([SketchConstraintSpec(.distance, .curve(setbacks[0]), value: distance)])
        trial.add(setbacks.dropFirst().map { SketchConstraintSpec(.equal, .curve(setbacks[0]), .curve($0)) })
        guard try !trial.solve(analyze: false).hasConflicts else { throw Refusal.conflicting }
        self = trial
        return dimension
    }

    /// Where along a line (0 at its start, 1 at its end) other pieces cross
    /// it, with the piece that does.
    private func crossings(of line: SketchGeometry) -> [(t: Double, by: Int)] {
        let along = line.end - line.start
        let lengthSquared = simd_length_squared(along)
        guard lengthSquared > 1e-18 else { return [] }
        var found = [(t: Double, by: Int)]()
        func note(_ point: SIMD2<Double>, _ piece: Int) {
            let t = simd_dot(point - line.start, along) / lengthSquared
            if t > 1e-9, t < 1 - 1e-9 { found.append((t, piece)) }
        }
        func cross(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ piece: Int) {
            let other = b - a
            let denominator = along.x * other.y - along.y * other.x
            guard abs(denominator) > 1e-12 else { return }
            let offset = a - line.start
            let t = (offset.x * other.y - offset.y * other.x) / denominator
            let u = (offset.x * along.y - offset.y * along.x) / denominator
            if u >= -1e-9, u <= 1 + 1e-9 { note(line.start + along * t, piece) }
        }
        for piece in geometry where piece.id != line.id && !piece.isConstruction {
            switch piece.kind {
            case .line:
                cross(piece.start, piece.end, piece.id)
            case .circle, .arc:
                // Where the line's own line meets the circle.
                let offset = line.start - piece.center
                let b = simd_dot(offset, along)
                let discriminant = b * b - lengthSquared * (simd_length_squared(offset) - piece.radius * piece.radius)
                guard discriminant >= 0 else { continue }
                for sign in [-1.0, 1.0] {
                    let point = line.start + along * ((-b + sign * discriminant.squareRoot()) / lengthSquared)
                    if piece.kind == .arc,
                       !piece.arcContains(angle: SketchAngles.angle(of: point, from: piece.center)) { continue }
                    note(point, piece.id)
                }
            case .spline, .bspline, .ellipse:
                let chords = piece.polyline()
                for (a, b) in zip(chords, chords.dropFirst()) { cross(a, b, piece.id) }
            case .point, .other:
                continue
            }
        }
        return found.sorted { $0.t < $1.t }
    }

    /// Cuts away the stretch of a line that is under `point`, back to
    /// whatever crosses it on either side. A line nothing crosses goes
    /// altogether. What is left ends on the pieces that cut it, and the
    /// first of it keeps the line's tag; a second piece takes a new one.
    public mutating func trim(at point: SIMD2<Double>, tolerance: Double) throws {
        guard let piece = geometry.filter({ $0.kind != .point && $0.kind != .other })
            .min(by: { $0.distance(to: point) < $1.distance(to: point) }),
              piece.distance(to: point) <= tolerance else { throw ToolRefusal.nothingThere }
        guard piece.copy == nil else { throw ToolRefusal.isCopy }
        guard piece.kind == .line else {
            // Anything else goes whole when nothing would be left to cut to.
            throw ToolRefusal.cannotTrim
        }
        let cuts = crossings(of: piece)
        let along = piece.end - piece.start
        let clicked = simd_dot(point - piece.start, along) / simd_length_squared(along)
        let before = cuts.last { $0.t < clicked }
        let after = cuts.first { $0.t > clicked }
        let straight = constraints.first {
            ($0.kind == .horizontal || $0.kind == .vertical) && $0.elements == [.curve(piece.id)]
        }?.kind

        var trial = self
        trial.removeGeometry([piece.id], tidying: false)
        // The cutters' places after the line has gone.
        func moved(_ position: Int) -> Int { position > piece.id ? position - 1 : position }
        var specs = [SketchConstraintSpec]()
        func keep(from start: SIMD2<Double>, to end: SIMD2<Double>, cutAt: SketchElement.Point, by cutter: Int) {
            // The first piece left is the line it was, to whatever is
            // named after it: the wall a pad made of it is `Pad.e3` still.
            var kept = SketchGeometry.line(from: start, to: end, construction: piece.isConstruction)
            if specs.isEmpty {
                kept.tag = piece.tag
                kept.givenName = piece.givenName
            }
            let made = trial.add(kept)
            specs.append(SketchConstraintSpec(
                .pointOnObject, SketchElement(geometry: made, point: cutAt), .curve(moved(cutter))
            ))
            if let straight { specs.append(SketchConstraintSpec(straight, .curve(made))) }
        }
        if let before { keep(from: piece.start, to: piece.start + along * before.t, cutAt: .end, by: before.by) }
        if let after { keep(from: piece.start + along * after.t, to: piece.end, cutAt: .start, by: after.by) }
        for spec in specs { try? trial.constrain([spec]) }
        // The line's copies follow what is left of it, or go with it.
        trial.tidyPatterns()
        self = trial
    }

    /// The lines joined end to end with the one at `position`, in order,
    /// as the corners they run through; closed when they come back round.
    private func chain(through position: Int) -> (corners: [SIMD2<Double>], isClosed: Bool) {
        let lines = geometry.filter { $0.kind == .line && !$0.isConstruction }
        guard let first = lines.first(where: { $0.id == position }) else { return ([], false) }
        var used: Set<Int> = [first.id]
        var corners = [first.start, first.end]
        func grow(atEnd: Bool) {
            while true {
                let tip = atEnd ? corners[corners.count - 1] : corners[0]
                guard let next = lines.first(where: {
                    !used.contains($0.id) && (simd_distance($0.start, tip) < 1e-6 || simd_distance($0.end, tip) < 1e-6)
                }) else { return }
                used.insert(next.id)
                let onward = simd_distance(next.start, tip) < 1e-6 ? next.end : next.start
                if atEnd { corners.append(onward) } else { corners.insert(onward, at: 0) }
                if simd_distance(corners[0], corners[corners.count - 1]) < 1e-6 { return }
            }
        }
        grow(atEnd: true)
        var closed = corners.count > 3 && simd_distance(corners[0], corners[corners.count - 1]) < 1e-6
        if !closed {
            grow(atEnd: false)
            closed = corners.count > 3 && simd_distance(corners[0], corners[corners.count - 1]) < 1e-6
        }
        if closed { corners.removeLast() }
        return (corners, closed)
    }

    /// Draws beside what is at `curve`, as far from it as `through` is and
    /// on that side: a circle or an arc about the same center, or for a
    /// line the whole outline it belongs to, its corners kept sharp.
    public mutating func offset(_ curve: Int, through point: SIMD2<Double>) throws {
        guard let piece = geometry.piece(at: curve) else { throw ToolRefusal.nothingThere }
        var plan: SketchDrawPlan
        let base = geometry.count
        switch piece.kind {
        case .circle:
            let radius = simd_distance(point, piece.center)
            guard radius > 1e-9 else { throw ToolRefusal.cannotOffset }
            plan = SketchDrawPlan(
                geometry: [.circle(center: piece.center, radius: radius, construction: piece.isConstruction)],
                constraints: [SketchConstraintSpec(
                    .coincident, SketchElement(geometry: base, point: .center),
                    SketchElement(geometry: curve, point: .center)
                )]
            )
        case .arc:
            let radius = simd_distance(point, piece.center)
            guard radius > 1e-9 else { throw ToolRefusal.cannotOffset }
            plan = SketchDrawPlan(
                geometry: [.arc(
                    center: piece.center, radius: radius, from: piece.startAngle,
                    to: piece.startAngle + piece.sweep, construction: piece.isConstruction
                )],
                constraints: [SketchConstraintSpec(
                    .coincident, SketchElement(geometry: base, point: .center),
                    SketchElement(geometry: curve, point: .center)
                )]
            )
        case .line:
            let (corners, isClosed) = chain(through: curve)
            guard corners.count >= 2 else { throw ToolRefusal.cannotOffset }
            // Signed by the side of the clicked line the point is on, in
            // the direction the chain runs.
            let count = corners.count
            let sides = isClosed ? count : count - 1
            func normal(_ side: Int) -> SIMD2<Double> {
                let step = simd_normalize(corners[(side + 1) % count] - corners[side])
                return SIMD2(-step.y, step.x)
            }
            guard let clicked = (0..<sides).min(by: { one, other in
                func far(_ side: Int) -> Double {
                    SketchGeometry.line(from: corners[side], to: corners[(side + 1) % count]).distance(to: piece.labelAnchor)
                }
                return far(one) < far(other)
            }) else { throw ToolRefusal.cannotOffset }
            let distance = simd_dot(point - corners[clicked], normal(clicked))
            guard abs(distance) > 1e-9 else { throw ToolRefusal.cannotOffset }
            func shifted(_ side: Int) -> (SIMD2<Double>, SIMD2<Double>) {
                let by = normal(side) * distance
                return (corners[side] + by, corners[(side + 1) % count] + by)
            }
            // Each new corner is where the two shifted sides that met there
            // meet now.
            func meeting(_ one: Int, _ other: Int) -> SIMD2<Double> {
                let (a, b) = shifted(one)
                let (c, d) = shifted(other)
                let (r, s) = (b - a, d - c)
                let denominator = r.x * s.y - r.y * s.x
                guard abs(denominator) > 1e-12 else { return b }
                let t = ((c.x - a.x) * s.y - (c.y - a.y) * s.x) / denominator
                return a + r * t
            }
            var moved = [SIMD2<Double>]()
            for corner in 0..<count {
                if isClosed {
                    moved.append(meeting((corner + count - 1) % count, corner))
                } else if corner == 0 {
                    moved.append(shifted(0).0)
                } else if corner == count - 1 {
                    moved.append(shifted(sides - 1).1)
                } else {
                    moved.append(meeting(corner - 1, corner))
                }
            }
            var lines = [SketchGeometry]()
            var joints = [SketchConstraintSpec]()
            for side in 0..<sides {
                lines.append(.line(from: moved[side], to: moved[(side + 1) % count], construction: piece.isConstruction))
                if side > 0 {
                    joints.append(SketchConstraintSpec(
                        .coincident, SketchElement(geometry: base + side - 1, point: .end),
                        SketchElement(geometry: base + side, point: .start)
                    ))
                }
            }
            if isClosed {
                joints.append(SketchConstraintSpec(
                    .coincident, SketchElement(geometry: base + sides - 1, point: .end),
                    SketchElement(geometry: base, point: .start)
                ))
            }
            plan = SketchDrawPlan(geometry: lines, constraints: joints)
        case .point, .spline, .bspline, .ellipse, .other:
            throw ToolRefusal.cannotOffset
        }
        plan.autoConstraints = []
        try draw(plan)
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// Where a dimension is drawn: its number, and the lines that tie the
/// number to what it measures.
///
/// The number stands off what it measures by a fixed distance on screen
/// until it is dragged somewhere else; from then on the constraint carries
/// where it was put (`SketchConstraint.labelOffset`), relative to the middle
/// of what it measures, so that it follows the geometry as that moves.
public struct SketchDimensionLayout: Sendable {
    /// The point the offset is measured from: the middle of what is
    /// measured, a circle's center, or the point an angle names first (the
    /// end of its first line, or of an arc).
    public var base: SIMD2<Double>
    /// The middle of the number.
    public var label: SIMD2<Double>
    public var text: String
    /// The way the number reads, in the sketch: along the dimension line
    /// for a length, out along the leader for a radius or a diameter, and
    /// level for an angle. Either way round; the canvas turns it to read
    /// from the left or from below. The number's box lies along it.
    public var reading = SIMD2<Double>(1, 0)
    /// Extension lines, the dimension line and leaders.
    public var lines: [(SIMD2<Double>, SIMD2<Double>)] = []
    /// Arrowheads: where each points to, and the way it points.
    public var arrows: [(tip: SIMD2<Double>, direction: SIMD2<Double>)] = []

    /// How far the number stands off by default, in points on screen.
    public static let standOff: Double = 26

    /// `unitsPerPoint` is how much of the sketch a point on screen covers,
    /// which is what makes the default stand-off and the gaps the same size
    /// at any zoom. A length is said in `unit`, the document's.
    public init?(
        _ constraint: SketchConstraint, in geometry: [SketchGeometry], unitsPerPoint: Double, unit: LengthUnit = .millimeter
    ) {
        guard constraint.isDimensional, let first = constraint.elements.first else { return nil }
        let u = max(unitsPerPoint, 1e-12)
        // What it may be out by, after the size: an angle's in degrees.
        let tolerance = constraint.tolerance.map { tolerance in
            constraint.isAngle ? " " + tolerance.scaled(by: 180 / .pi).text { Self.fine($0) + "°" }
                : " " + tolerance.scaled(by: 1 / unit.millimeters).text { Self.fine($0, in: unit) }
        } ?? ""
        let value = constraint.isAngle ? Self.format(constraint.displayValue) : Self.format(constraint.displayValue, in: unit)
        let away = Self.standOff * u

        switch constraint.type {
        case "Radius", "Diameter":
            guard let piece = geometry.piece(at: first.geometry), piece.radius > 0 else { return nil }
            let angle = piece.kind == .arc ? piece.startAngle + piece.sweep * 0.2 : -Double.pi / 4
            let way = SIMD2(cos(angle), sin(angle))
            // Clear of the curve by the stand-off at the number's near edge,
            // not its middle, which on a small circle would put the number
            // against it.
            // The number reads along the leader, so its near edge is half
            // its width from its middle.
            let shown = "\(constraint.type == "Radius" ? "R" : "⌀") \(value)\(tolerance)"
            let edge = Self.halfSize(of: shown).width * u
            let offset = constraint.labelOffset ?? way * (piece.radius + away + edge)
            base = piece.center
            label = base + offset
            let reach = simd_length(offset)
            let direction = reach > 1e-9 ? offset / reach : SIMD2(1, 0)
            let onCurve = base + direction * piece.radius
            text = shown
            reading = direction
            if constraint.type == "Radius" {
                lines.append((base, reach > piece.radius ? label : onCurve))
                arrows.append((onCurve, reach > piece.radius ? -direction : direction))
            } else {
                let opposite = base - direction * piece.radius
                lines.append((opposite, reach > piece.radius ? label : onCurve))
                arrows.append((onCurve, reach > piece.radius ? -direction : direction))
                arrows.append((opposite, direction))
            }
        case "Angle":
            guard let named = geometry.location(of: first) ?? geometry.piece(at: first.geometry)?.start
            else { return nil }
            base = named
            text = "\(value)°\(tolerance)"
            if let drawn = Self.angle(constraint, in: geometry, from: named, text: text, unitsPerPoint: u) {
                label = drawn.label
                lines = drawn.lines
                arrows = drawn.arrows
            } else {
                // Lines parallel as they stand meet nowhere: the number
                // alone, by the first.
                label = base + (constraint.labelOffset ?? SIMD2(away, away) * 0.6)
            }
        default:
            guard let (a, b, along) = Self.measured(constraint, in: geometry) else { return nil }
            // To the right of that, which for the sides of a shape drawn
            // counterclockwise is outside it.
            let side = SIMD2(along.y, -along.x)
            base = (a + b) / 2
            let clear = abs(simd_dot(b - a, side)) / 2 + away
            let offset = constraint.labelOffset ?? side * clear
            label = base + offset
            // Across a centerline, ⌀ as a drawing writes the size of a
            // turned part.
            text = constraint.isAcrossCenterline ? "⌀ \(value)\(tolerance)" : "\(value)\(tolerance) \(unit.symbol)"
            reading = along

            let from = a + side * simd_dot(label - a, side)
            let to = b + side * simd_dot(label - b, side)
            // Each extension line leaves a gap at the geometry and runs a
            // little past the dimension line.
            for (point, foot) in [(a, from), (b, to)] {
                let run = foot - point
                let length = simd_length(run)
                guard length > 3 * u else { continue }
                let way = run / length
                lines.append((point + way * 3 * u, foot + way * 5 * u))
            }
            // The dimension line, and on to the number where that has been
            // pulled out past one end.
            let place = simd_dot(label - from, along)
            let length = simd_dot(to - from, along)
            lines.append((from + along * min(0, place), from + along * max(length, place)))
            arrows.append((from, -along))
            arrows.append((to, along))
        }
    }

    /// An angle as a drawing draws one, and as Onshape, SolidWorks and
    /// FreeCAD do in a sketch: an arc about the corner, where the two lines
    /// meet or would meet if drawn on, from one line to the other and
    /// through the number, an arrowhead at each end, and an extension line
    /// out along a line where the arc passes beyond it. One line's angle is
    /// from the sketch's X, drawn as a short line out from the line's
    /// start; an arc's sweep is about its center, from one end to the other.
    ///
    /// Of the four angles two lines make, the arc spans the one the
    /// constraint holds, or the one across the corner from it, whichever is
    /// nearer the number. A number put in one of the other two is reached
    /// by the arc running on to it, as a length's line runs on to a number
    /// pulled past its end, so the arc only ever spans the angle measured.
    /// Where the arc is too short for its arrowheads they stand outside it,
    /// pointing in. Unplaced, the number is in the angle, out far enough to
    /// lie between its lines and past them where they do not reach the
    /// corner; where a narrow angle cannot hold it, just past the arc's end.
    ///
    /// `base` is the point the number's offset is from. Nil where there is
    /// no corner: two lines that are parallel as they stand.
    static func angle(
        _ constraint: SketchConstraint, in geometry: [SketchGeometry], from base: SIMD2<Double>,
        text: String, unitsPerPoint u: Double
    ) -> (label: SIMD2<Double>, lines: [(SIMD2<Double>, SIMD2<Double>)],
          arrows: [(tip: SIMD2<Double>, direction: SIMD2<Double>)])? {
        guard let first = constraint.elements.first else { return nil }
        // Each side of the angle: the way it leaves the corner, and how far
        // along that way what it stands for lies, nearest and furthest;
        // endless for an axis.
        struct Side { var way: SIMD2<Double>; var near: Double; var far: Double }
        func side(_ line: (start: SIMD2<Double>, end: SIMD2<Double>), from corner: SIMD2<Double>,
                  reversed: Bool, endless: Bool) -> Side {
            let way = simd_normalize(reversed ? line.start - line.end : line.end - line.start)
            guard !endless else { return Side(way: way, near: -.infinity, far: .infinity) }
            let ends = (simd_dot(line.start - corner, way), simd_dot(line.end - corner, way))
            return Side(way: way, near: min(ends.0, ends.1), far: max(ends.0, ends.1))
        }
        func turn(from a: SIMD2<Double>, to b: SIMD2<Double>) -> Double {
            atan2(a.x * b.y - a.y * b.x, a.x * b.x + a.y * b.y)
        }
        var corner: SIMD2<Double>
        var one: Side, two: Side
        var sweep: Double
        // An arc's sweep has no angle across the corner from it, and nor
        // has more than a half turn.
        var turnsOver = true
        var isArc = false
        if constraint.elements.count >= 2 {
            // As the solver measures it: along each line away from the end
            // named, or start to end where none is.
            let named = Array(constraint.elements.prefix(2))
            let curves = named.map { $0.isFixedReference ? $0 : SketchElement.curve($0.geometry) }
            guard let a = geometry.line(of: curves[0]), let b = geometry.line(of: curves[1]) else { return nil }
            let da = a.end - a.start, db = b.end - b.start
            let cross = da.x * db.y - da.y * db.x
            guard simd_length(da) > 1e-12, simd_length(db) > 1e-12,
                  abs(cross) > 1e-9 * simd_length(da) * simd_length(db) else { return nil }
            let t = ((b.start - a.start).x * db.y - (b.start - a.start).y * db.x) / cross
            corner = a.start + da * t
            one = side(a, from: corner, reversed: named[0].point == .end, endless: named[0].isFixedReference)
            two = side(b, from: corner, reversed: named[1].point == .end, endless: named[1].isFixedReference)
            sweep = turn(from: one.way, to: two.way)
        } else if let line = geometry.line(of: first), simd_length(line.end - line.start) > 1e-12 {
            corner = line.start
            one = Side(way: SIMD2(1, 0), near: 0, far: 0)
            two = side(line, from: corner, reversed: false, endless: first.isFixedReference)
            sweep = turn(from: one.way, to: two.way)
            // The way round the value says: 210° is the long way from X to
            // a line pointing down and to the left, not 150° back.
            if constraint.value > 0, sweep < 0 { sweep += 2 * .pi }
            if constraint.value < 0, sweep > 0 { sweep -= 2 * .pi }
        } else if let arc = geometry.piece(at: first.geometry), arc.kind == .arc, arc.radius > 0 {
            corner = arc.center
            one = Side(way: SIMD2(cos(arc.startAngle), sin(arc.startAngle)), near: arc.radius, far: arc.radius)
            two = Side(way: SIMD2(cos(arc.endAngle), sin(arc.endAngle)), near: arc.radius, far: arc.radius)
            sweep = arc.sweep
            turnsOver = false
            isArc = true
        } else {
            return nil
        }
        // Counter-clockwise from the first side to the second.
        if sweep < 0 {
            swap(&one, &two)
            sweep = -sweep
        }
        guard sweep > 1e-9 else { return nil }
        if sweep >= .pi { turnsOver = false }

        func way(_ angle: Double) -> SIMD2<Double> { SIMD2(cos(angle), sin(angle)) }
        func round(_ angle: Double) -> Double {
            let turned = angle.truncatingRemainder(dividingBy: 2 * .pi)
            return turned < 0 ? turned + 2 * .pi : turned
        }
        // How far the number's box reaches toward a direction, in the
        // sketch: it lies level.
        let (halfWidth, halfHeight) = halfSize(of: text)
        func reach(_ d: SIMD2<Double>) -> Double { (abs(d.x) * halfWidth + abs(d.y) * halfHeight) * u }
        var start = atan2(one.way.y, one.way.x)

        let label: SIMD2<Double>
        if let offset = constraint.labelOffset {
            label = base + offset
        } else {
            let middle = way(start + sweep / 2)
            // Past the ends of the lines that stop short of the corner, or
            // outside an arc.
            let nearest = max(one.near.isFinite ? one.near : 0, two.near.isFinite ? two.near : 0, 0)
            let least = isArc
                ? nearest + standOff * u + reach(middle)
                : max(standOff * u + reach(middle) + 6 * u, nearest > 0 ? nearest + reach(middle) + 6 * u : 0)
            // Out far enough for the box to lie between the two sides, and
            // for some of the arc and its arrowheads to show either side
            // of it, as far as a comfortable reach.
            let across = reach(SIMD2(-middle.y, middle.x))
            let between = sweep < .pi ? (across + 4 * u) / sin(sweep / 2) : 0
            let reaches = max(least, 140 * u)
            if between <= reaches {
                let shown = (2 * across + 30 * u) / sweep
                label = corner + middle * max(least, between, min(shown, reaches))
            } else {
                // Too narrow to hold it: just past the second side, clear
                // of it.
                let out = max(least, 90 * u)
                let clear = (reach(way(start + sweep + .pi / 2)) + 6 * u) / out
                label = corner + way(start + sweep + asin(min(clear, 1))) * out
            }
        }

        let out = label - corner
        let radius = max(simd_length(out), 8 * u)
        let at = round(atan2(out.y, out.x))
        // How far round from the span starting at `from` the number is:
        // nothing inside it.
        func past(_ from: Double) -> Double {
            let into = round(at - from)
            return into <= sweep ? 0 : min(into - sweep, 2 * .pi - into)
        }
        if turnsOver, past(start + .pi) < past(start) {
            start += .pi
            for index in [0, 1] {
                var side = index == 0 ? one : two
                side = Side(way: -side.way, near: -side.far, far: -side.near)
                if index == 0 { one = side } else { two = side }
            }
        }
        var from = start, to = start + sweep
        let into = round(at - start)
        if into > sweep {
            if into - sweep < 2 * .pi - into { to = start + into } else { from = start + into - 2 * .pi }
        }
        // Arrowheads are 7 points long: on an arc shorter than two of them
        // and a gap they stand outside it, pointing in, on a little more
        // of the arc.
        let inside = radius * sweep / u >= 24
        if !inside {
            from = min(from, start - 14 * u / radius)
            to = max(to, start + sweep + 14 * u / radius)
        }

        var lines: [(SIMD2<Double>, SIMD2<Double>)] = []
        let pieces = max(6, Int(((to - from) / (.pi / 60)).rounded(.up)))
        var previous = corner + way(from) * radius
        for index in 1...pieces {
            let point = corner + way(from + (to - from) * Double(index) / Double(pieces)) * radius
            lines.append((previous, point))
            previous = point
        }
        // Each extension line leaves a gap at what it extends and runs a
        // little past the arc, as a length's do.
        for side in [one, two] where side.near.isFinite {
            if radius - side.far > 3 * u {
                lines.append((corner + side.way * (side.far + 3 * u), corner + side.way * (radius + 5 * u)))
            } else if side.near - radius > 3 * u {
                lines.append((corner + side.way * (side.near - 3 * u), corner + side.way * (radius - 5 * u)))
            }
        }
        // Each arrowhead along the chord of its own length, so that its
        // back sits on the arc.
        var arrows: [(tip: SIMD2<Double>, direction: SIMD2<Double>)] = []
        let headTurn = 7 * u / radius
        for (end, back) in [(start, inside ? headTurn : -headTurn), (start + sweep, inside ? -headTurn : headTurn)] {
            let tip = corner + way(end) * radius
            arrows.append((tip, simd_normalize(tip - (corner + way(end + back) * radius))))
        }
        return (label, lines, arrows)
    }

    /// Whether a point is on the number, near enough: the number's box is
    /// taken from how many characters it has, and lies the way it reads.
    public func isOnLabel(_ point: SIMD2<Double>, unitsPerPoint: Double) -> Bool {
        let (halfWidth, halfHeight) = Self.halfSize(of: text)
        let off = point - label
        return abs(simd_dot(off, reading)) <= halfWidth * unitsPerPoint
            && abs(simd_dot(off, SIMD2(-reading.y, reading.x))) <= halfHeight * unitsPerPoint
    }

    /// How far the number's box reaches from its middle toward a
    /// direction in the sketch, in points: half its width along the way it
    /// reads, half its height across that.
    public func halfReach(toward direction: SIMD2<Double>) -> Double {
        let (halfWidth, halfHeight) = Self.halfSize(of: text)
        return abs(simd_dot(direction, reading)) * halfWidth + abs(simd_dot(direction, SIMD2(-reading.y, reading.x))) * halfHeight
    }

    /// Half the number's box, in points: taken from how many characters it has.
    static func halfSize(of text: String) -> (width: Double, height: Double) {
        (Double(text.count) * 3.4 + 6, 9)
    }

    /// The corners of the number's box, in the sketch's coordinates, for a
    /// view where a point on screen covers `unitsPerPoint` of the sketch:
    /// what framing the sketch has to take in besides its lines.
    public func labelCorners(unitsPerPoint: Double) -> [SIMD2<Double>] {
        let (halfWidth, halfHeight) = Self.halfSize(of: text)
        let along = reading * halfWidth * unitsPerPoint
        let across = SIMD2(-reading.y, reading.x) * halfHeight * unitsPerPoint
        return [label - along - across, label + along - across, label + along + across, label - along + across]
    }

    /// What a length measures: the two points it lies between, and the
    /// way it is measured, along the sketch's X or Y for the two that say
    /// so and otherwise from one end to the other. A distance across a
    /// centerline lies between its point and the point's mirror across the
    /// centerline. Nil for a dimension that is not a length, or one whose
    /// geometry is gone.
    static func measured(
        _ constraint: SketchConstraint, in geometry: [SketchGeometry]
    ) -> (a: SIMD2<Double>, b: SIMD2<Double>, along: SIMD2<Double>)? {
        if constraint.isAcrossCenterline, constraint.elements.count == 2 {
            guard let point = geometry.location(of: constraint.elements[0]),
                  let axis = geometry.line(of: constraint.elements[1]) else { return nil }
            let run = axis.end - axis.start
            let t = simd_dot(point - axis.start, run) / max(simd_length_squared(run), 1e-12)
            let mirror = 2 * (axis.start + run * t) - point
            let span = mirror - point
            // Square to the centerline, even with the point on it.
            let square = simd_length(run) > 1e-12 ? simd_normalize(SIMD2(-run.y, run.x)) : SIMD2(0, 1)
            return (point, mirror, simd_length(span) > 1e-9 ? simd_normalize(span) : square)
        }
        guard ["Distance", "DistanceX", "DistanceY"].contains(constraint.type), let first = constraint.elements.first
        else { return nil }
        var ends: (SIMD2<Double>, SIMD2<Double>)?
        if constraint.elements.count == 1 {
            if first.isPoint {
                ends = geometry.location(of: first).map { (.zero, $0) }
            } else {
                ends = geometry.line(of: first).map { ($0.start, $0.end) }
            }
        } else {
            let second = constraint.elements[1]
            if let a = geometry.location(of: first), let b = geometry.location(of: second) {
                ends = (a, b)
            } else if let a = geometry.location(of: first), let line = geometry.line(of: second) {
                // Square to the line it lies on, which is what the
                // number measures, even where that is past its end.
                let run = line.end - line.start
                let t = simd_dot(a - line.start, run) / max(simd_length_squared(run), 1e-12)
                ends = (a, line.start + run * t)
            }
        }
        guard let (a, b) = ends else { return nil }
        let along: SIMD2<Double>
        switch constraint.type {
        case "DistanceX": along = SIMD2(b.x >= a.x ? 1 : -1, 0)
        case "DistanceY": along = SIMD2(0, b.y >= a.y ? 1 : -1)
        default:
            let span = b - a
            along = simd_length(span) > 1e-9 ? simd_normalize(span) : SIMD2(1, 0)
        }
        return (a, b, along)
    }

    /// Where a new length's number goes when it is put on without a place,
    /// as D does with a line selected: off the part, the pieces joined end
    /// to end with what it measures. Of the two sides of what it measures,
    /// the one with less of the part beyond it across the dimension's span,
    /// which for an edge of a shape is outside; on that side past all of
    /// the part there by the stand-off, and stepped on past any number
    /// already there that it would sit on. Construction geometry is not the
    /// part and is left out, and so are other shapes, which may lie
    /// anywhere. As an offset from the middle of what it measures
    /// (`SketchConstraint.labelOffset`); nil for a dimension that is not a
    /// length.
    public static func offPart(
        _ constraint: SketchConstraint, in geometry: [SketchGeometry], among constraints: [SketchConstraint],
        unitsPerPoint: Double
    ) -> SIMD2<Double>? {
        guard let (a, b, along) = measured(constraint, in: geometry) else { return nil }
        let u = max(unitsPerPoint, 1e-12)
        let base = (a + b) / 2
        // The default side, to the right of the way it is measured.
        let right = SIMD2(along.y, -along.x)
        // Its own number, wherever it is put: how far its box reaches.
        guard let mine = SketchDimensionLayout(constraint, in: geometry, unitsPerPoint: u) else { return nil }
        // Across the span, or the number where that is wider, and a little
        // past each end.
        let reach = max(abs(simd_dot(b - a, along)) / 2, mine.halfReach(toward: along) * u) + 4 * u
        // How far the part reaches to the right within the span, and to
        // the left, each at least nothing.
        var toRight = max(simd_dot(a - base, right), simd_dot(b - base, right), 0)
        var toLeft = max(-simd_dot(a - base, right), -simd_dot(b - base, right), 0)
        func take(_ point: SIMD2<Double>) {
            let across = simd_dot(point - base, right)
            toRight = max(toRight, across)
            toLeft = max(toLeft, -across)
        }
        for piece in part(of: constraint, in: geometry) {
            let points = piece.polyline(segmentsPerTurn: 48)
            if points.count == 1, abs(simd_dot(points[0] - base, along)) <= reach { take(points[0]) }
            for (p, q) in zip(points, points.dropFirst()) {
                // The part of each segment within the span.
                let tp = simd_dot(p - base, along), tq = simd_dot(q - base, along)
                guard max(tp, tq) >= -reach, min(tp, tq) <= reach else { continue }
                for t in [max(min(tp, tq), -reach), min(max(tp, tq), reach)] {
                    let f = abs(tq - tp) > 1e-12 ? (t - tp) / (tq - tp) : 0
                    take(p + (q - p) * f)
                }
            }
        }
        // Out the side with less beyond it: the right when level.
        let side = toRight <= toLeft + 1e-9 ? right : -right
        let own = mine.halfReach(toward: side)
        // Clear of the part by the stand-off, or by the number's box and a
        // gap where that is more.
        let gap = 8.0
        var out = (side == right ? toRight : toLeft) + max(standOff, own + gap) * u
        // The numbers already on that side, across the span: one that it
        // would sit on puts it as far past that one instead.
        let numbers: [(at: Double, half: Double)] = constraints.compactMap { other in
            guard other.id != constraint.id,
                  let layout = SketchDimensionLayout(other, in: geometry, unitsPerPoint: u) else { return nil }
            let offset = layout.label - base
            let alongside = layout.halfReach(toward: along) + mine.halfReach(toward: along)
            guard abs(simd_dot(offset, along)) <= abs(simd_dot(b - a, along)) / 2 + alongside * u else { return nil }
            return (simd_dot(offset, side), layout.halfReach(toward: side))
        }
        for _ in 0...numbers.count {
            guard let under = numbers.first(where: { abs($0.at - out) < ($0.half + own + gap / 2) * u }) else { break }
            out = under.at + max(standOff, under.half + own + gap) * u
        }
        return side * out
    }

    /// The part a dimension measures: the pieces joined end to end, at
    /// their ends, with those it names, leaving out construction geometry
    /// and whatever is drawn apart. The whole of the sketch drawn when it
    /// names none of it, as a distance from the origin to the origin would.
    static func part(of constraint: SketchConstraint, in geometry: [SketchGeometry]) -> [SketchGeometry] {
        func ends(_ piece: SketchGeometry) -> [SIMD2<Double>] {
            switch piece.kind {
            case .point: [piece.start]
            case .circle, .ellipse: []
            default: piece.isClosed ? [] : [piece.start, piece.end]
            }
        }
        let named = Set(constraint.elements.map(\.geometry).filter { $0 >= 0 })
        var joined = geometry.filter { named.contains($0.id) }
        guard !joined.isEmpty else { return geometry.filter { !$0.isConstruction } }
        var rest = geometry.filter { !named.contains($0.id) && !$0.isConstruction }
        var reached = joined.flatMap(ends)
        while let index = rest.firstIndex(where: { piece in
            ends(piece).contains { end in reached.contains { simd_distance($0, end) < 1e-6 } }
        }) {
            let piece = rest.remove(at: index)
            joined.append(piece)
            reached += ends(piece)
        }
        return joined.filter { !$0.isConstruction }
    }

    public static func format(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        return rounded == rounded.rounded() ? String(Int64(rounded)) : String(format: "%.2f", rounded)
            .replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
    }

    /// A length, in millimeters, as a dimension on the canvas says it in
    /// `unit`: to a hundredth of a millimeter, a thousandth of an inch, and
    /// as fine in the others, the zeros after the point dropped.
    public static func format(_ millimeters: Double, in unit: LengthUnit) -> String {
        guard unit != .millimeter else { return format(millimeters) }
        return figures(unit.length(millimeters), places: max(2, unit.usualPlaces))
    }

    /// What a length may be out by, in `unit`, already in it.
    static func fine(_ value: Double, in unit: LengthUnit) -> String {
        unit == .millimeter ? fine(value) : figures(value, places: max(4, unit.usualPlaces + 1))
    }

    private static func figures(_ value: Double, places: Int) -> String {
        var text = String(format: "%.\(places)f", value)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text == "-0" ? "0" : text
    }

    /// What a size may be out by, to the places a field keeps: a fit's
    /// 0.012 is not the 0.01 a size is rounded to, and 0.004 is not nothing.
    public static func fine(_ value: Double) -> String {
        let rounded = (value * 10000).rounded() / 10000
        return rounded == rounded.rounded() ? String(Int64(rounded)) : String(format: "%.4f", rounded)
            .replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
    }
}

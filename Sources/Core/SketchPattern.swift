// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// Mirror, Linear Pattern and Circular Pattern in a sketch, kept as what
// they do rather than as what they made, the way SolidWorks keeps them.
//
// An operation is stored in the sketch beside its geometry: which pieces it
// repeats, and how. Its copies are ordinary pieces of the sketch that each
// say what they are a copy of, and they are put where the operation says
// every time the sketch is solved. Drag a source and its copies follow;
// change a count, a spacing, an axis or a center and the copies are made
// again; delete the operation and they go. The solver holds a copy where it
// is put, as it holds a projection (SketchProjection.swift), so something
// drawn against a copy can be constrained to it.
//
// The other way is to tie each copy to its source with symmetric, equal and
// distance constraints. That gives the solver every copy's freedom and then
// asks it to take it all away again. It can only do so for lines, circles
// and points: an arc's sweep, a spline's points and an ellipse have nothing
// to tie them by, and a circular pattern needs construction lines and
// angles to hold each copy round. Worked out here instead, each copy is
// its source moved, exactly, for any kind of piece, and it costs the solver
// nothing.
//
// A copy keeps its tag for as long as its operation makes it, so the faces
// swept from it keep their names (`pad.e12`) when the source moves or the
// count grows. A copy is known by its operation, its source and which
// repeat it is, and only one that was not made before takes a new tag.

/// An operation that repeats pieces of a sketch: a mirror, a linear
/// pattern or a circular one.
public struct SketchPattern: Identifiable, Hashable, Codable, Sendable {
    /// What it repeats.
    public enum Sources: Hashable, Codable, Sendable {
        /// Everything in the profile, drawn before it or after: every piece
        /// that is not construction geometry, other than a mirror's own
        /// axis. A mirror of the whole sketch.
        case all
        /// These pieces, by tag.
        case pieces([Int])
    }

    /// The line a mirror is across.
    public enum Axis: Hashable, Codable, Sendable {
        /// The sketch's own X axis.
        case horizontal
        /// The sketch's own Y axis.
        case vertical
        /// A line of the sketch, by tag, wherever it is solved to.
        case line(Int)
    }

    /// The point a circular pattern turns about.
    public enum Center: Hashable, Codable, Sendable {
        case origin
        /// A point of a piece of the sketch, by tag: a sketch point, a
        /// circle's or an arc's center, a line's end.
        case point(Int, SketchElement.Point)
    }

    /// Rows of copies in one direction, and, for a grid, rows of those in a
    /// second: SolidWorks' Direction 1 and Direction 2.
    public struct Linear: Hashable, Codable, Sendable {
        /// How many along the first direction, the source among them.
        public var count = 2
        /// From one to the next along the first direction, in millimeters.
        /// Negative runs the other way.
        public var spacing = 10.0
        /// The first direction, in radians from the sketch's X.
        public var angle = 0.0
        /// How many rows along the second direction, the first among them.
        /// One for a single row.
        public var rows = 1
        public var rowSpacing = 10.0
        /// The second direction, in radians from the sketch's X: its Y.
        public var rowAngle = Double.pi / 2
        /// Where it fills an outline in place of counting out rows: see
        /// `Fill`. `count` and `rows` then say nothing.
        public var fill: Fill?

        public init(
            count: Int = 2, spacing: Double = 10, angle: Double = 0, rows: Int = 1, rowSpacing: Double = 10,
            rowAngle: Double = .pi / 2, fill: Fill? = nil
        ) {
            self.count = count
            self.spacing = spacing
            self.angle = angle
            self.rows = rows
            self.rowSpacing = rowSpacing
            self.rowAngle = rowAngle
            self.fill = fill
        }
    }

    /// A linear pattern that fills an outline: a copy at every step of its
    /// two directions, either way from what it repeats, that lies wholly
    /// inside the outline, and none that the outline would cut. SolidWorks'
    /// Fill Pattern, in a sketch. The directions need not be square: 60°
    /// apart with one spacing is a honeycomb.
    ///
    /// The copies are worked out from where the outline and what is repeated
    /// are each time the sketch is solved, so a larger outline or a smaller
    /// spacing has more of them. Each is known by its steps, which may be
    /// negative, so one that is there before and after keeps its tag.
    public struct Fill: Hashable, Codable, Sendable {
        /// The pieces the outline is made of, by tag: a circle, an ellipse,
        /// a closed spline, or lines and arcs that close. An outline inside
        /// another is a hole in it.
        public var boundary: [Int]
        /// How far clear of the outline every copy stays, in millimeters.
        public var margin = 0.0

        public init(boundary: [Int], margin: Double = 0) {
            self.boundary = boundary
            self.margin = margin
        }
    }

    /// The most copies a fill makes of what it repeats: past this the
    /// spacing is a slip of the hand, and the sketch would not be usable.
    public static let fillLimit = 4000

    /// Copies turned about a center, shared out evenly over an angle.
    public struct Circular: Hashable, Codable, Sendable {
        public var center = Center.origin
        /// How many, the source among them.
        public var count = 4
        /// The angle they are shared out over, in radians: counter-clockwise,
        /// or clockwise when negative. Over a whole turn, the last is one
        /// step short of coming back round to the source; over less, the
        /// last is at the end of the angle.
        public var angle = 2 * Double.pi

        public init(center: Center = .origin, count: Int = 4, angle: Double = 2 * .pi) {
            self.center = center
            self.count = count
            self.angle = angle
        }

        public var isWholeTurn: Bool { abs(abs(angle) - 2 * .pi) < 1e-9 }

        /// The turn from one copy to the next.
        public var step: Double {
            if isWholeTurn { return angle / Double(max(count, 1)) }
            return count > 1 ? angle / Double(count - 1) : 0
        }
    }

    public enum Kind: Hashable, Codable, Sendable {
        case mirror(Axis)
        case linear(Linear)
        case circular(Circular)
    }

    /// Which repeat a copy is: along the first direction and along the
    /// second, for a linear pattern; round the center, for a circular one;
    /// the image, 1, for a mirror. (0, 0) is the source itself.
    public struct Instance: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
        public var step: Int
        public var row: Int

        public init(_ step: Int, _ row: Int = 0) {
            self.step = step
            self.row = row
        }

        public static func < (a: Instance, b: Instance) -> Bool {
            a.row != b.row ? a.row < b.row : a.step < b.step
        }

        public var description: String { row == 0 ? "\(step)" : "\(step), \(row)" }
    }

    /// Its number in the sketch for good, as a piece's tag is: copies name
    /// their operation by it. -1 until the sketch gives it one.
    public var id: Int
    /// The name the text gave it, where that is not the one the app gives
    /// one of its kind: `fill`.
    public var givenName: String?
    public var kind: Kind
    public var sources: Sources
    /// Repeats left out: a copy deleted on its own is skipped from then on.
    public var skipped: Set<Instance> = []

    public init(id: Int = -1, kind: Kind, sources: Sources, skipped: Set<Instance> = []) {
        self.id = id
        self.kind = kind
        self.sources = sources
        self.skipped = skipped
    }

    public static func mirror(_ sources: Sources = .all, about axis: Axis = .vertical) -> SketchPattern {
        SketchPattern(kind: .mirror(axis), sources: sources)
    }

    public static func linear(_ sources: [Int], _ linear: Linear) -> SketchPattern {
        SketchPattern(kind: .linear(linear), sources: .pieces(sources))
    }

    public static func circular(_ sources: [Int], _ circular: Circular) -> SketchPattern {
        SketchPattern(kind: .circular(circular), sources: .pieces(sources))
    }

    /// What it is called where it is listed: "Mirror", "Linear Pattern 3 × 2",
    /// "Circular Pattern of 6".
    public var title: String {
        switch kind {
        case .mirror: "Mirror"
        case let .linear(linear):
            linear.fill != nil ? "Fill Pattern"
                : linear.rows > 1 ? "Linear Pattern \(linear.count) × \(linear.rows)" : "Linear Pattern of \(linear.count)"
        case let .circular(circular): "Circular Pattern of \(circular.count)"
        }
    }

    /// The name it goes by in the document's text: the name it was written
    /// under, or the one the app gives what it makes, `m2` for a mirror and
    /// `p3` for a pattern.
    public var name: String { givenName ?? madeName }

    /// The name the app gives it.
    var madeName: String {
        if case .mirror = kind { return "m\(id)" }
        return "p\(id)"
    }

    /// The linear pattern's fill, where it has one.
    public var fill: Fill? {
        if case let .linear(linear) = kind { linear.fill } else { nil }
    }

    /// Every repeat it makes besides the source, in order, less the
    /// skipped ones. A fill's depend on where the sketch's pieces are, and
    /// are none here: see `instances(in:positions:repeating:)`.
    public var instances: [Instance] {
        let all: [Instance] = switch kind {
        case .mirror: [Instance(1)]
        case let .linear(linear) where linear.fill != nil: []
        case let .linear(linear):
            (0..<max(linear.rows, 1)).flatMap { row in (0..<max(linear.count, 1)).map { Instance($0, row) } }
                .filter { $0 != Instance(0) }
        case let .circular(circular): circular.count > 1 ? (1..<circular.count).map { Instance($0) } : []
        }
        return all.filter { !skipped.contains($0) }
    }

    /// Every repeat it could make, skipped or not: what a skip can name.
    /// Nil for a fill, which could make any.
    var possibleInstances: Set<Instance>? {
        guard fill == nil else { return nil }
        var whole = self
        whole.skipped = []
        return Set(whole.instances)
    }

    /// Every repeat it makes besides the source with the sketch as it
    /// stands in `geometry`, whose positions by tag are `positions`, of the
    /// pieces at `sources`: `instances`, and for a fill, every step that
    /// keeps those pieces wholly inside its outline.
    func instances(in geometry: [SketchGeometry], positions: [Int: Int], repeating sources: [Int]) -> [Instance] {
        guard case let .linear(linear) = kind, let fill = linear.fill else { return instances }
        return Self.filling(linear, fill, in: geometry, positions: positions, repeating: sources)
            .filter { !skipped.contains($0) }
    }

    /// The steps of `linear`'s two directions, other than none at all, that
    /// put the pieces at `sources` wholly inside `fill`'s outline and its
    /// margin clear of it.
    private static func filling(
        _ linear: Linear, _ fill: Fill, in geometry: [SketchGeometry], positions: [Int: Int], repeating sources: [Int]
    ) -> [Instance] {
        let a = SIMD2(cos(linear.angle), sin(linear.angle)) * linear.spacing
        let b = SIMD2(cos(linear.rowAngle), sin(linear.rowAngle)) * linear.rowSpacing
        let det = a.x * b.y - a.y * b.x
        // Two directions that are one, or a spacing of nothing, fill nothing.
        guard abs(det) > 1e-9 else { return [] }
        // The outline, as chords. Where two of them meet they meet at one
        // point exactly: a circle's last chord ends a hair off where its
        // first began, and a line's end a hair off the arc's it is joined
        // to, and a point level with that gap would be counted outside.
        var edges = [(SIMD2<Double>, SIMD2<Double>)]()
        var joints = [SIMD2<Double>]()
        func joint(_ point: SIMD2<Double>) -> SIMD2<Double> {
            if let there = joints.first(where: { simd_distance($0, point) < 1e-7 }) { return there }
            joints.append(point)
            return point
        }
        for tag in fill.boundary {
            guard let at = positions[tag], geometry.indices.contains(at) else { return [] }
            let line = geometry[at].polyline(segmentsPerTurn: 360).map(joint)
            for (p, q) in zip(line, line.dropFirst()) where p != q { edges.append((p, q)) }
        }
        guard edges.count >= 3 else { return [] }
        // What is repeated, as chords too.
        let runs = sources.filter { geometry.indices.contains($0) }.map { geometry[$0].polyline(segmentsPerTurn: 48) }
        let points = runs.flatMap { $0 }
        guard let first = points.first else { return [] }
        let (low, high) = points.reduce((first, first)) { (simd_min($0.0, $1), simd_max($0.1, $1)) }
        let ends = edges.map(\.0) + edges.map(\.1)
        let (regionLow, regionHigh) = ends.reduce((ends[0], ends[0])) { (simd_min($0.0, $1), simd_max($0.1, $1)) }
        // A shift keeps the pieces' box inside the outline's.
        let (least, most) = (regionLow - low + SIMD2(repeating: fill.margin), regionHigh - high - SIMD2(repeating: fill.margin))
        guard least.x <= most.x + 1e-9, least.y <= most.y + 1e-9 else { return [] }
        // The steps that could come to such a shift: s = i a + j b.
        func steps(_ shift: SIMD2<Double>) -> SIMD2<Double> {
            SIMD2(shift.x * b.y - shift.y * b.x, a.x * shift.y - a.y * shift.x) / det
        }
        let corners = [least, SIMD2(most.x, least.y), most, SIMD2(least.x, most.y)].map(steps)
        let (from, to) = corners.reduce((corners[0], corners[0])) { (simd_min($0.0, $1), simd_max($0.1, $1)) }
        let (lowest, highest) = (from.rounded(.up), to.rounded(.down))
        guard lowest.x <= highest.x, lowest.y <= highest.y,
              (highest.x - lowest.x + 1) * (highest.y - lowest.y + 1) <= Double(fillLimit * 50) else { return [] }
        let (iRange, jRange) = (Int(lowest.x)...Int(highest.x), Int(lowest.y)...Int(highest.y))

        func clearance(_ point: SIMD2<Double>) -> Double {
            var nearest = Double.infinity
            for (p, q) in edges {
                let along = q - p
                let t = max(0, min(1, simd_dot(point - p, along) / simd_length_squared(along)))
                nearest = min(nearest, simd_distance_squared(point, p + along * t))
            }
            return nearest.squareRoot()
        }
        /// Inside the outline, holes left out: a line from the point crosses
        /// it an odd number of times.
        func isInside(_ point: SIMD2<Double>) -> Bool {
            var inside = false
            for (p, q) in edges where (p.y > point.y) != (q.y > point.y) {
                if point.x < p.x + (point.y - p.y) / (q.y - p.y) * (q.x - p.x) { inside.toggle() }
            }
            return inside
        }
        func cross(_ u: SIMD2<Double>, _ v: SIMD2<Double>) -> Double { u.x * v.y - u.y * v.x }
        func crosses(_ p: SIMD2<Double>, _ q: SIMD2<Double>) -> Bool {
            edges.contains { e in
                let (d1, d2) = (cross(e.1 - e.0, p - e.0), cross(e.1 - e.0, q - e.0))
                let (d3, d4) = (cross(q - p, e.0 - p), cross(q - p, e.1 - p))
                return d1 * d2 < 0 && d3 * d4 < 0
            }
        }
        // A circle round the pieces: well clear of the outline, every
        // piece is, and each need not be looked at.
        let middle = (low + high) / 2
        let reach = points.map { simd_distance($0, middle) }.max() ?? 0
        var found = [Instance]()
        for j in jRange {
            for i in iRange where (i, j) != (0, 0) {
                let shift = a * Double(i) + b * Double(j)
                guard shift.x >= least.x - 1e-9, shift.x <= most.x + 1e-9, shift.y >= least.y - 1e-9, shift.y <= most.y + 1e-9
                else { continue }
                if !isInside(middle + shift) || clearance(middle + shift) < reach + fill.margin {
                    guard points.allSatisfy({ isInside($0 + shift) && clearance($0 + shift) >= fill.margin - 1e-9 }),
                          !runs.contains(where: { run in zip(run, run.dropFirst()).contains { crosses($0 + shift, $1 + shift) } })
                    else { continue }
                }
                found.append(Instance(i, j))
                if found.count >= fillLimit { return found }
            }
        }
        return found
    }

    /// The tag of the line a mirror is across, or of the piece a circular
    /// pattern turns about: what it cannot do without.
    public var reference: Int? {
        switch kind {
        case let .mirror(.line(tag)): tag
        case let .circular(circular):
            if case let .point(tag, _) = circular.center { tag } else { nil }
        default: nil
        }
    }

    /// How a repeat is moved from its source, with the sketch as it stands
    /// in `geometry`, whose positions by tag are `positions`. Nil when what
    /// it is measured from is not there.
    func motion(_ instance: Instance, in geometry: [SketchGeometry], positions: [Int: Int]) -> SketchMotion? {
        switch kind {
        case let .mirror(axis):
            switch axis {
            case .horizontal: return .reflection(through: .zero, along: SIMD2(1, 0))
            case .vertical: return .reflection(through: .zero, along: SIMD2(0, 1))
            case let .line(tag):
                guard let at = positions[tag], geometry[at].kind == .line else { return nil }
                let line = geometry[at]
                let along = line.end - line.start
                guard simd_length(along) > 1e-12 else { return nil }
                return .reflection(through: line.start, along: along)
            }
        case let .linear(linear):
            let first = SIMD2(cos(linear.angle), sin(linear.angle)) * linear.spacing * Double(instance.step)
            let second = SIMD2(cos(linear.rowAngle), sin(linear.rowAngle)) * linear.rowSpacing * Double(instance.row)
            return .shift(first + second)
        case let .circular(circular):
            let center: SIMD2<Double>
            switch circular.center {
            case .origin: center = .zero
            case let .point(tag, point):
                guard let at = positions[tag], let location = geometry[at].location(of: point) else { return nil }
                center = location
            }
            return .turn(by: circular.step * Double(instance.step), about: center)
        }
    }
}

extension SketchPattern {
    /// Its lengths that a named value can drive, each by the argument it is
    /// written as: a linear pattern's two spacings, and a fill's margin.
    public var lengths: [(key: String, value: Double)] {
        guard case let .linear(linear) = kind else { return [] }
        return [("spacing", linear.spacing), ("rowSpacing", linear.rowSpacing)] + (linear.fill.map { [("margin", $0.margin)] } ?? [])
    }

    /// Gives the length called `key` a value.
    public mutating func setLength(_ key: String, to value: Double) {
        guard case var .linear(linear) = kind else { return }
        switch key {
        case "spacing": linear.spacing = value
        case "rowSpacing": linear.rowSpacing = value
        case "margin": linear.fill?.margin = value
        default: return
        }
        kind = .linear(linear)
    }

    /// What a formula for the length called `key` is kept under among its
    /// sketch's (`Feature.formulas`): `pattern3Spacing`.
    public func formulaKey(_ key: String) -> String {
        "pattern\(id)" + key.prefix(1).uppercased() + key.dropFirst()
    }
}

/// What a sketch's piece is a copy of: which operation made it, from which
/// piece, and which repeat it is.
public struct SketchCopy: Hashable, Codable, Sendable {
    /// The operation, by its number (`SketchPattern.id`).
    public var pattern: Int
    /// The piece it is a copy of, by tag.
    public var source: Int
    public var instance: SketchPattern.Instance

    public init(pattern: Int, source: Int, instance: SketchPattern.Instance) {
        self.pattern = pattern
        self.source = source
        self.instance = instance
    }
}

/// A move of the sketch's plane that keeps sizes: a turn or a reflection,
/// then a shift.
struct SketchMotion {
    var matrix: simd_double2x2
    var shift: SIMD2<Double>

    var reflects: Bool { simd_determinant(matrix) < 0 }

    func apply(_ point: SIMD2<Double>) -> SIMD2<Double> { matrix * point + shift }

    /// Where a direction, an angle from the sketch's X, points afterwards.
    func turn(_ angle: Double) -> Double {
        let direction = matrix * SIMD2(cos(angle), sin(angle))
        return atan2(direction.y, direction.x)
    }

    /// The move back. The matrix keeps sizes, so it is turned back by its
    /// transpose.
    var inverse: SketchMotion {
        let back = matrix.transpose
        return SketchMotion(matrix: back, shift: -(back * shift))
    }

    static func shift(_ by: SIMD2<Double>) -> SketchMotion {
        SketchMotion(matrix: matrix_identity_double2x2, shift: by)
    }

    static func turn(by angle: Double, about center: SIMD2<Double>) -> SketchMotion {
        let matrix = simd_double2x2(columns: (SIMD2(cos(angle), sin(angle)), SIMD2(-sin(angle), cos(angle))))
        return SketchMotion(matrix: matrix, shift: center - matrix * center)
    }

    /// Across the line through `point` running along `direction`.
    static func reflection(through point: SIMD2<Double>, along direction: SIMD2<Double>) -> SketchMotion {
        let angle = atan2(direction.y, direction.x)
        let (c, s) = (cos(2 * angle), sin(2 * angle))
        let matrix = simd_double2x2(columns: (SIMD2(c, s), SIMD2(s, -c)))
        return SketchMotion(matrix: matrix, shift: point - matrix * point)
    }
}

extension SketchGeometry {
    /// This piece moved by `motion`, or nil for something carried through
    /// from an import that cannot be. A reflected arc runs the other way
    /// round, so its ends change places to stay counter-clockwise.
    func moved(by motion: SketchMotion) -> SketchGeometry? {
        var piece = self
        piece.projection = nil
        switch kind {
        case .line:
            piece.start = motion.apply(start)
            piece.end = motion.apply(end)
        case .point:
            piece.start = motion.apply(start)
            piece.end = piece.start
        case .circle:
            piece.center = motion.apply(center)
        case .arc:
            let middle = motion.apply(center)
            let ends = motion.reflects ? (motion.apply(end), motion.apply(start)) : (motion.apply(start), motion.apply(end))
            let first = SketchAngles.angle(of: ends.0, from: middle)
            piece.center = middle
            piece.startAngle = first
            piece.endAngle = first + sweep
            piece.start = middle + SIMD2(cos(first), sin(first)) * radius
            piece.end = middle + SIMD2(cos(piece.endAngle), sin(piece.endAngle)) * radius
        case .spline:
            piece.points = points.map(motion.apply)
            piece.start = motion.apply(start)
            piece.end = motion.apply(end)
            if var curve = equationCurve {
                curve.poles = curve.poles.map(motion.apply)
                piece.equationCurve = curve
            }
        case .bspline:
            guard var curve = bspline else { return nil }
            curve.poles = curve.poles.map(motion.apply)
            piece.bspline = curve
            piece.start = motion.apply(start)
            piece.end = motion.apply(end)
        case .ellipse:
            piece.center = motion.apply(center)
            piece.start = piece.center
            piece.end = piece.center
            piece.startAngle = motion.turn(startAngle)
        case .other:
            return nil
        }
        return piece
    }

    /// Whether it is the same curve as `other`, whichever way each runs:
    /// a copy that would lie on top of what is already there, as the
    /// mirror of a line across its own axis does.
    func coincides(with other: SketchGeometry, within tolerance: Double = 1e-6) -> Bool {
        guard kind == other.kind else { return false }
        func same(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Bool { simd_distance(a, b) <= tolerance }
        func sameRun(_ a: [SIMD2<Double>], _ b: [SIMD2<Double>]) -> Bool {
            a.count == b.count && (zip(a, b).allSatisfy(same) || zip(a, b.reversed()).allSatisfy(same))
        }
        switch kind {
        case .line:
            return sameRun([start, end], [other.start, other.end])
        case .point:
            return same(start, other.start)
        case .circle:
            return same(center, other.center) && abs(radius - other.radius) <= tolerance
        case .arc:
            return same(center, other.center) && abs(radius - other.radius) <= tolerance
                && same(start, other.start) && same(end, other.end)
        case .ellipse:
            guard same(center, other.center), abs(radius - other.radius) <= tolerance,
                  abs(minorRadius - other.minorRadius) <= tolerance else { return false }
            // A half turn brings an ellipse back onto itself.
            let turn = (startAngle - other.startAngle).truncatingRemainder(dividingBy: .pi)
            return abs(turn) < 1e-9 || abs(abs(turn) - .pi) < 1e-9 || abs(radius - minorRadius) <= tolerance
        case .spline:
            return isClosed == other.isClosed && sameRun(points, other.points)
        case .bspline:
            guard let mine = bspline, let theirs = other.bspline, mine.degree == theirs.degree else { return false }
            return sameRun(mine.poles, theirs.poles)
        case .other:
            return false
        }
    }
}

extension Feature.Sketch {
    // MARK: Operations

    /// The operation numbered `id`.
    public func pattern(_ id: Int) -> SketchPattern? {
        patterns.first { $0.id == id }
    }

    /// Adds an operation, makes its copies and solves. Returns its number.
    /// Throws, leaving the sketch as it was, when the solver cannot hold
    /// the copies where they go with what is constrained to them.
    ///
    /// It is worked out after the operations already there, but before a
    /// mirror of the whole sketch at the end that it does not repeat the
    /// copies of: that mirror then mirrors its copies too, as a mirror of
    /// everything should.
    @discardableResult
    public mutating func addPattern(_ pattern: SketchPattern) throws -> Int {
        var trial = self
        var pattern = pattern
        pattern.id = trial.nextPattern
        trial.nextPattern += 1
        var index = trial.patterns.count
        if case let .pieces(tags) = pattern.sources {
            let named = Set(tags + [pattern.reference].compactMap { $0 })
            let made = Dictionary(trial.geometry.compactMap { piece in piece.copy.map { (piece.tag, $0.pattern) } },
                                  uniquingKeysWith: { a, _ in a })
            while index > 0, trial.patterns[index - 1].sources == .all,
                  !named.contains(where: { made[$0] == trial.patterns[index - 1].id }) {
                index -= 1
            }
        }
        trial.patterns.insert(pattern, at: index)
        guard try !trial.solve(analyze: false).hasConflicts else { throw Refusal.conflicting }
        self = trial
        return pattern.id
    }

    /// Puts `pattern` in place of the operation with its number, and makes
    /// its copies again.
    public mutating func changePattern(_ pattern: SketchPattern) throws {
        guard let index = patterns.firstIndex(where: { $0.id == pattern.id }) else { return }
        var trial = self
        trial.patterns[index] = pattern
        guard try !trial.solve(analyze: false).hasConflicts else { throw Refusal.conflicting }
        self = trial
    }

    /// Takes an operation away, and its copies with it, along with whatever
    /// is constrained to them.
    public mutating func removePattern(_ id: Int) {
        patterns.removeAll { $0.id == id }
        tidyPatterns()
    }

    /// The operation that made the piece at `position`, where it is a copy.
    public func pattern(madeAt position: Int) -> SketchPattern? {
        geometry.indices.contains(position) ? geometry[position].copy.flatMap { pattern($0.pattern) } : nil
    }

    // MARK: Sources

    /// The positions of what the operation numbered `id` repeats, as the
    /// sketch now stands.
    public func pieces(repeatedBy id: Int) -> [Int] {
        guard let index = patterns.firstIndex(where: { $0.id == id }) else { return [] }
        return sources(of: index, positions: positionsByTag())
    }

    /// Positions by tag.
    func positionsByTag() -> [Int: Int] {
        Dictionary(geometry.map { ($0.tag, $0.id) }, uniquingKeysWith: { first, _ in first })
    }

    /// Whether a piece is part of the profile as drawn: not construction
    /// geometry. A copy is whatever its source is, however it is shown.
    private func isProfile(_ piece: SketchGeometry, positions: [Int: Int]) -> Bool {
        var piece = piece
        var seen = Set<Int>()
        while let copy = piece.copy, let at = positions[copy.source], seen.insert(at).inserted {
            piece = geometry[at]
        }
        return !piece.isConstruction && piece.kind != .other
    }

    /// The positions of what the operation at `index` repeats, in order:
    /// pieces drawn, and copies made by operations before it, never its own
    /// or a later one's.
    func sources(of index: Int, positions: [Int: Int]) -> [Int] {
        let pattern = patterns[index]
        let earlier = Set(patterns[..<index].map(\.id))
        func eligible(_ piece: SketchGeometry) -> Bool {
            guard piece.kind != .other, piece.projection == nil else { return false }
            return piece.copy.map { earlier.contains($0.pattern) } ?? true
        }
        switch pattern.sources {
        case .all:
            let outline = Set(pattern.fill?.boundary ?? [])
            return geometry.filter { piece in
                eligible(piece) && isProfile(piece, positions: positions) && piece.tag != pattern.reference
                    && !outline.contains(piece.tag)
            }.map(\.id)
        case let .pieces(tags):
            var seen = Set<Int>()
            return tags.compactMap { positions[$0] }.filter { eligible(geometry[$0]) && seen.insert($0).inserted }
        }
    }

    /// Whether the operation at `index` has what it needs: the line or
    /// point it is measured from, and, for one of chosen pieces, any of
    /// them.
    private func isWhole(_ index: Int, positions: [Int: Int]) -> Bool {
        let pattern = patterns[index]
        if let reference = pattern.reference {
            guard let at = positions[reference] else { return false }
            if case .mirror = pattern.kind, geometry[at].kind != .line { return false }
        }
        // A fill without its outline has nowhere to fill.
        if let fill = pattern.fill, fill.boundary.isEmpty || fill.boundary.contains(where: { positions[$0] == nil }) {
            return false
        }
        if case .pieces = pattern.sources { return !sources(of: index, positions: positions).isEmpty }
        return true
    }

    // MARK: Keeping the copies

    /// Brings the copies in line with the operations: each operation in
    /// turn, so a later one can repeat an earlier one's copies. Copies no
    /// operation makes any more go, with what is constrained to them, and
    /// new ones are made, taking new tags, and put where they go. An
    /// operation that has lost its line or its center goes too, as does one
    /// of chosen pieces that has lost them all.
    mutating func tidyPatterns() {
        guard !patterns.isEmpty || geometry.contains(where: { $0.copy != nil }) else { return }
        var positions = positionsByTag()
        // What is chosen is kept to what is there.
        patterns = patterns.indices.compactMap { index in
            var pattern = patterns[index]
            if case let .pieces(tags) = pattern.sources {
                pattern.sources = .pieces(tags.filter { positions[$0] != nil })
            }
            if let possible = pattern.possibleInstances { pattern.skipped = pattern.skipped.intersection(possible) }
            return pattern
        }
        var index = 0
        while index < patterns.count {
            guard isWhole(index, positions: positions) else {
                patterns.remove(at: index)
                continue
            }
            let pattern = patterns[index]
            let repeated = sources(of: index, positions: positions)
            let instances = pattern.instances(in: geometry, positions: positions, repeating: repeated)
            let wanted = repeated.flatMap { source in
                instances.map { SketchCopy(pattern: pattern.id, source: geometry[source].tag, instance: $0) }
            }
            let wantedSet = Set(wanted)
            // Copies of it no longer wanted, and any second of one.
            var have = Set<SketchCopy>()
            let stale = geometry.filter { piece in
                guard let copy = piece.copy, copy.pattern == pattern.id else { return false }
                return !wantedSet.contains(copy) || !have.insert(copy).inserted
            }.map(\.id)
            if !stale.isEmpty {
                removeGeometry(stale, tidying: false)
                positions = positionsByTag()
            }
            for copy in wanted where !have.contains(copy) {
                guard let at = positions[copy.source] else { continue }
                var piece = geometry[at]
                piece.tag = -1
                piece.givenName = nil
                piece.projection = nil
                piece.copy = copy
                let made = add(piece)
                positions[geometry[made].tag] = made
            }
            index += 1
        }
        // Copies of operations that are no more.
        let ids = Set(patterns.map(\.id))
        let orphans = geometry.filter { $0.copy.map { !ids.contains($0.pattern) } ?? false }.map(\.id)
        if !orphans.isEmpty { removeGeometry(orphans, tidying: false) }
        _ = Self.placeCopies(&geometry, patterns: patterns)
    }

    /// Puts every copy in `geometry` where its operation says, from where
    /// its source is there, and returns whether any moved. A copy that
    /// would lie on top of part of the profile already there, as a line
    /// mirrored across its own axis does, is shown as construction
    /// geometry, so that the profile does not have the one edge twice.
    @discardableResult
    static func placeCopies(_ geometry: inout [SketchGeometry], patterns: [SketchPattern]) -> Bool {
        guard geometry.contains(where: { $0.copy != nil }) else { return false }
        let positions = Dictionary(geometry.map { ($0.tag, $0.id) }, uniquingKeysWith: { first, _ in first })
        let byPattern = Dictionary(grouping: geometry.indices.filter { geometry[$0].copy != nil }) { geometry[$0].copy!.pattern }
        // The profile so far, to find a copy that would double it.
        var profile = geometry.filter { $0.copy == nil && !$0.isConstruction }
        var moved = false
        for pattern in patterns {
            for at in byPattern[pattern.id] ?? [] {
                let copy = geometry[at].copy!
                guard let from = positions[copy.source],
                      let motion = pattern.motion(copy.instance, in: geometry, positions: positions)
                else { continue }
                let source = geometry[from]
                guard var piece = source.moved(by: motion) else { continue }
                piece = piece.keeping(geometry[at])
                piece.copy = copy
                // A copy is construction where its source is, by its own
                // source all the way back.
                var root = source
                var seen = Set<Int>()
                while let earlier = root.copy, let back = positions[earlier.source], seen.insert(back).inserted {
                    root = geometry[back]
                }
                let overlaps = profile.contains { $0.coincides(with: piece) }
                piece.isConstruction = root.isConstruction || overlaps
                if !piece.isConstruction { profile.append(piece) }
                if piece != geometry[at] {
                    geometry[at] = piece
                    moved = true
                }
            }
        }
        return moved
    }

    /// The copies that are construction only because each lies on a piece
    /// of the profile — the mirror of a bolt circle centered on the mirror's
    /// line lands on the bolt circle. They stay in the sketch so that the
    /// copies are all there again when the sources move apart, but they
    /// are the piece under them over again, so the editor draws and picks
    /// that piece and passes over them.
    public static func doubledCopies(in geometry: [SketchGeometry]) -> Set<Int> {
        guard geometry.contains(where: { $0.copy != nil && $0.isConstruction }) else { return [] }
        let positions = Dictionary(geometry.map { ($0.tag, $0.id) }, uniquingKeysWith: { first, _ in first })
        var doubled = Set<Int>()
        for piece in geometry where piece.copy != nil && piece.isConstruction {
            var root = piece
            var seen = Set<Int>()
            while let earlier = root.copy, let back = positions[earlier.source], seen.insert(back).inserted {
                root = geometry[back]
            }
            if !root.isConstruction { doubled.insert(piece.id) }
        }
        return doubled
    }

    /// Where the operations put each copy, from where the sources are in
    /// `geometry`.
    func placingCopies(_ geometry: [SketchGeometry]) -> (geometry: [SketchGeometry], moved: Bool) {
        var placed = geometry
        let moved = Self.placeCopies(&placed, patterns: patterns)
        return (placed, moved)
    }

    /// The copies that can still move: those whose source can, or whose
    /// line or center can, as `free` says of the rest.
    func freeCopies(given free: Set<Int>) -> Set<Int> {
        guard geometry.contains(where: { $0.copy != nil }) else { return [] }
        let positions = positionsByTag()
        var loose = free
        for pattern in patterns {
            let referenceIsFree = pattern.reference.flatMap { positions[$0] }.map { loose.contains($0) } ?? false
            for piece in geometry {
                guard let copy = piece.copy, copy.pattern == pattern.id else { continue }
                if referenceIsFree || positions[copy.source].map(loose.contains) == true { loose.insert(piece.id) }
            }
        }
        return loose.subtracting(free)
    }

    /// Before pieces go: a copy deleted on its own, without its source, is
    /// a repeat skipped from then on, or for a mirror, its source left out.
    mutating func forgetCopies(_ gone: Set<Int>) {
        let positions = positionsByTag()
        let goneTags = Set(gone.compactMap { geometry.indices.contains($0) ? geometry[$0].tag : nil })
        for position in gone.sorted() where geometry.indices.contains(position) {
            guard let copy = geometry[position].copy, !goneTags.contains(copy.source),
                  let index = patterns.firstIndex(where: { $0.id == copy.pattern }) else { continue }
            switch patterns[index].kind {
            case .mirror:
                let tags = sources(of: index, positions: positions).map { geometry[$0].tag }
                patterns[index].sources = .pieces(tags.filter { $0 != copy.source })
            case .linear, .circular:
                patterns[index].skipped.insert(copy.instance)
            }
        }
    }

    // MARK: Dragging a copy

    /// Moves of a copy's points made into moves of its source's, so that a
    /// copy dragged takes its source, and so itself, along: the drag is
    /// undone by the copy's motion, back onto the source. Moves of anything
    /// else are left as they are.
    public func forwarded(_ moves: [SketchMove]) -> [SketchMove] {
        guard geometry.contains(where: { $0.copy != nil }) else { return moves }
        let positions = positionsByTag()
        return moves.map { move in
            var move = move
            var seen = Set<Int>()
            while move.element.geometry >= 0, geometry.indices.contains(move.element.geometry),
                  seen.insert(move.element.geometry).inserted,
                  let copy = geometry[move.element.geometry].copy, let pattern = pattern(copy.pattern),
                  let source = positions[copy.source],
                  let motion = pattern.motion(copy.instance, in: geometry, positions: positions) {
                var point = move.element.point
                // A reflected arc's ends are the other way round.
                if motion.reflects, geometry[source].kind == .arc {
                    point = point == .start ? .end : point == .end ? .start : point
                }
                move = SketchMove(SketchElement(geometry: source, point: point), to: motion.inverse.apply(move.to))
            }
            return move
        }
    }
}

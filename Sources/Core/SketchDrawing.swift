// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// What a drawing gesture means, worked out without a window or a core: where a
// pointer snaps to, which piece of geometry a click picks, and what a tool adds
// to the sketch — the pieces, the constraints that make them one shape, and the
// constraints the snaps along the way imply. The app turns pointer events into
// these calls and hands the plans to the core; the unit tests drive them
// directly.

// MARK: - Looking things up

extension Array where Element == SketchGeometry {
    /// The piece at a position, when there is one there.
    public func piece(at position: Int) -> SketchGeometry? {
        indices.contains(position) && self[position].id == position
            ? self[position]
            : first { $0.id == position }
    }

    /// Where a point element is: one of a piece's points, or the origin.
    public func location(of element: SketchElement) -> SIMD2<Double>? {
        if element == .origin { return .zero }
        return piece(at: element.geometry)?.location(of: element)
    }

    /// A line element as two points along it: one of the sketch's lines, or
    /// one of its axes.
    public func line(of element: SketchElement) -> (start: SIMD2<Double>, end: SIMD2<Double>)? {
        switch element {
        case .horizontalAxis: return (.zero, SIMD2(1, 0))
        case .verticalAxis: return (.zero, SIMD2(0, 1))
        default:
            guard let piece = piece(at: element.geometry) else { return nil }
            if element.point == .leg { return piece.leg(element.index) }
            guard element.point == .curve, piece.kind == .line else { return nil }
            return (piece.start, piece.end)
        }
    }

    /// Whether an element still names what it did: the piece is there, has the
    /// point, and — when a location is given — the point is still there.
    public func stillNames(_ element: SketchElement, at location: SIMD2<Double>? = nil) -> Bool {
        if element.isFixedReference {
            return element == .origin || element == .horizontalAxis || element == .verticalAxis
        }
        guard let piece = piece(at: element.geometry) else { return false }
        if element.point == .curve {
            guard let location else { return true }
            return piece.distance(to: location) < 1e-6
        }
        if element.point == .leg {
            guard let leg = piece.leg(element.index) else { return false }
            guard let location else { return true }
            return SketchConstraintRules.distance(from: location, toLine: leg) < 1e-6
        }
        guard let here = piece.location(of: element) else { return false }
        return location.map { simd_distance($0, here) < 1e-6 } ?? true
    }
}

// MARK: - Picking

public enum SketchHitTest {
    /// The element a click at `point` means, or nil when it lands on nothing.
    ///
    /// Points win over curves: an endpoint sits on its own line, so without
    /// that preference a click aimed at the end would always pick the line,
    /// and coincident — which needs two points — could never be asked for.
    /// The origin and the axes are candidates too, since constraints are
    /// routinely made against them, but they lose to the sketch's own
    /// geometry: a line drawn along an axis should be the line when clicked.
    /// A copy that only doubles a piece of the profile is passed over for
    /// the piece (`Feature.Sketch.doubledCopies`).
    public static func element(
        at point: SIMD2<Double>,
        in geometry: [SketchGeometry],
        tolerance: Double
    ) -> SketchElement? {
        var bestPoint: (SketchElement, Double)?
        func consider(_ element: SketchElement, at location: SIMD2<Double>) {
            let distance = simd_distance(point, location)
            guard distance < tolerance else { return }
            if bestPoint == nil || distance < bestPoint!.1 {
                bestPoint = (element, distance)
            }
        }
        let doubled = Feature.Sketch.doubledCopies(in: geometry)
        for piece in geometry where !doubled.contains(piece.id) {
            for element in piece.pointElements {
                if let location = piece.location(of: element) {
                    consider(element, at: location)
                }
            }
        }
        if let bestPoint { return bestPoint.0 }
        if simd_length(point) < tolerance { return .origin }

        // A B-spline's legs are curves too, but lose to the sketch's own.
        let nearestCurve = geometry
            .filter { $0.kind != .point && !doubled.contains($0.id) }
            .map { ($0.id, $0.distance(to: point)) }
            .filter { $0.1 < tolerance }
            .min { $0.1 < $1.1 }
        if let nearestCurve { return .curve(nearestCurve.0) }
        if let leg = nearestLeg(to: point, in: geometry, within: tolerance) { return leg }

        let toHorizontal = abs(point.y)
        let toVertical = abs(point.x)
        if min(toHorizontal, toVertical) < tolerance {
            return toHorizontal <= toVertical ? .horizontalAxis : .verticalAxis
        }
        return nil
    }

    /// The leg of a B-spline's control polygon nearest `point`, within
    /// `tolerance`.
    static func nearestLeg(to point: SIMD2<Double>, in geometry: [SketchGeometry], within tolerance: Double) -> SketchElement? {
        var best: (SketchElement, Double)?
        for piece in geometry {
            for leg in piece.legElements {
                guard let line = piece.leg(leg.index) else { continue }
                let distance = segmentDistance(from: point, to: line)
                if distance < tolerance, best == nil || distance < best!.1 { best = (leg, distance) }
            }
        }
        return best?.0
    }

    /// How far a point is from a segment, its ends included.
    static func segmentDistance(from point: SIMD2<Double>, to line: (start: SIMD2<Double>, end: SIMD2<Double>)) -> Double {
        let along = line.end - line.start
        let lengthSquared = simd_length_squared(along)
        let t = lengthSquared > 1e-18 ? max(0, min(1, simd_dot(point - line.start, along) / lengthSquared)) : 0
        return simd_distance(point, line.start + along * t)
    }

    /// Everything a click at `point` could mean, and not only what it
    /// does: the one `element(at:in:tolerance:)` gives first, then the
    /// rest in the order that prefers them: the points within reach, the
    /// nearest first, the origin, the curves, the nearest first, and the
    /// axes. Where pieces lie on one another, or ends meet, this is what
    /// tells them apart.
    public static func elements(
        at point: SIMD2<Double>,
        in geometry: [SketchGeometry],
        tolerance: Double
    ) -> [SketchElement] {
        let doubled = Feature.Sketch.doubledCopies(in: geometry)
        let pieces = geometry.filter { !doubled.contains($0.id) }
        var points = [(SketchElement, Double)]()
        for piece in pieces {
            for element in piece.pointElements {
                guard let location = piece.location(of: element) else { continue }
                let distance = simd_distance(point, location)
                if distance < tolerance { points.append((element, distance)) }
            }
        }
        var curves = [(SketchElement, Double)]()
        for piece in pieces where piece.kind != .point {
            let distance = piece.distance(to: point)
            if distance < tolerance { curves.append((.curve(piece.id), distance)) }
        }
        var legs = [(SketchElement, Double)]()
        for piece in pieces {
            for leg in piece.legElements {
                guard let line = piece.leg(leg.index) else { continue }
                let distance = segmentDistance(from: point, to: line)
                if distance < tolerance { legs.append((leg, distance)) }
            }
        }
        // Stable, so that of two as near as each other the one drawn first
        // comes first, as it does for a click.
        func nearestFirst(_ found: [(SketchElement, Double)]) -> [SketchElement] {
            found.enumerated().sorted { ($0.element.1, $0.offset) < ($1.element.1, $1.offset) }.map(\.element.0)
        }
        var found = nearestFirst(points)
        if simd_length(point) < tolerance { found.append(.origin) }
        found += nearestFirst(curves)
        found += nearestFirst(legs)
        let toHorizontal = abs(point.y), toVertical = abs(point.x)
        let axes: [(SketchElement, Double)] = [(.horizontalAxis, toHorizontal), (.verticalAxis, toVertical)]
        found += nearestFirst(axes.filter { $0.1 < tolerance })
        return found
    }
}

// MARK: - Snapping

/// Where a pointer lands once snapped, and what it snapped to.
public struct SketchSnap: Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        /// An existing point: an end, a center, a sketch point, the origin.
        case point(SketchElement)
        /// The middle of a line.
        case midpoint(Int)
        /// Somewhere on a curve, or on one of the axes.
        case curve(SketchElement)
        /// The first vertex of the polyline being drawn, which closes it.
        case pendingStart

        /// How specific it is: a point before a line's middle, and that
        /// before somewhere along a curve, and an axis last.
        var rank: Int {
            switch self {
            case .point, .pendingStart: 3
            case .midpoint: 2
            case .curve(.horizontalAxis), .curve(.verticalAxis): 0
            case .curve: 1
            }
        }
    }

    public var point: SIMD2<Double>
    public var target: Target?

    public init(_ point: SIMD2<Double>, target: Target? = nil) {
        self.point = point
        self.target = target
    }

    /// What the marker should say.
    public var label: String? {
        switch target {
        case .point(.origin): "Origin"
        case .point: "Point"
        case .midpoint: "Midpoint"
        case .curve(.horizontalAxis): "X axis"
        case .curve(.verticalAxis): "Y axis"
        case .curve: "On curve"
        case .pendingStart: "Close"
        case nil: nil
        }
    }

    /// The same snap, with its target dropped when the geometry it named has
    /// moved on — an undo mid-gesture can renumber what it pointed at. The
    /// point stays where it was clicked: only the constraint it implied is
    /// lost.
    public func revalidated(against geometry: [SketchGeometry]) -> SketchSnap {
        switch target {
        case let .point(element) where !geometry.stillNames(element, at: point),
             let .curve(element) where !geometry.stillNames(element, at: point):
            return SketchSnap(point)
        case let .midpoint(line):
            guard let piece = geometry.piece(at: line), piece.kind == .line,
                  simd_distance((piece.start + piece.end) / 2, point) < 1e-6
            else { return SketchSnap(point) }
            return self
        default:
            return self
        }
    }
}

public enum SketchSnapper {
    /// Snaps a pointer to the nearest thing worth snapping to within
    /// `tolerance`.
    ///
    /// In order of preference: existing points (and the start of the polyline
    /// being drawn, which closes it), then the middles of lines, then curves,
    /// then the axes. A point is preferred over a curve passing just as near,
    /// because it is the more specific intent — and a curve's own end would
    /// otherwise be unreachable, the curve being under it.
    ///
    /// What is `held` already is kept until the pointer is `holdFactor`
    /// times as far from it as it was caught from, so a hand at the edge of
    /// its reach does not have it come and go; only something more specific
    /// takes over from it sooner, as a line's end does from the line. `allows`
    /// leaves out what must not be snapped to.
    public static func snap(
        _ pointer: SIMD2<Double>,
        in geometry: [SketchGeometry],
        tolerance: Double,
        pendingStart: SIMD2<Double>? = nil,
        holding held: SketchSnap.Target? = nil,
        where allows: (SketchSnap.Target) -> Bool = { _ in true }
    ) -> SketchSnap {
        let fresh = snap(pointer, in: geometry, tolerance: tolerance, pendingStart: pendingStart, allowing: allows)
        guard let held, allows(held),
              let at = place(of: held, near: pointer, in: geometry, pendingStart: pendingStart),
              simd_distance(pointer, at) < tolerance * holdFactor
        else { return fresh }
        if let target = fresh.target, target.rank > held.rank { return fresh }
        return SketchSnap(at, target: held)
    }

    /// How much further than it is caught from a snap is kept.
    public static let holdFactor = 1.5

    /// Where a target is for a pointer at `pointer`: a point's own place,
    /// or the nearest of a curve.
    static func place(
        of target: SketchSnap.Target, near pointer: SIMD2<Double>,
        in geometry: [SketchGeometry], pendingStart: SIMD2<Double>? = nil
    ) -> SIMD2<Double>? {
        switch target {
        case let .point(element):
            return geometry.location(of: element)
        case let .midpoint(line):
            guard let piece = geometry.piece(at: line), piece.kind == .line else { return nil }
            return (piece.start + piece.end) / 2
        case .curve(.horizontalAxis):
            return SIMD2(pointer.x, 0)
        case .curve(.verticalAxis):
            return SIMD2(0, pointer.y)
        case let .curve(element):
            guard let piece = geometry.piece(at: element.geometry), piece.kind != .point else { return nil }
            return piece.nearestPoint(to: pointer)
        case .pendingStart:
            return pendingStart
        }
    }

    private static func snap(
        _ pointer: SIMD2<Double>,
        in geometry: [SketchGeometry],
        tolerance: Double,
        pendingStart: SIMD2<Double>?,
        allowing allows: (SketchSnap.Target) -> Bool
    ) -> SketchSnap {
        var best: (SketchSnap, Double)?
        func offer(_ snap: SketchSnap) -> Bool {
            guard let target = snap.target, allows(target) else { return false }
            let distance = simd_distance(pointer, snap.point)
            guard distance < tolerance else { return false }
            if best == nil || distance < best!.1 { best = (snap, distance) }
            return true
        }

        if let pendingStart {
            _ = offer(SketchSnap(pendingStart, target: .pendingStart))
        }
        for piece in geometry {
            for position in piece.pointPositions {
                if let location = piece.location(of: position) {
                    _ = offer(SketchSnap(
                        location, target: .point(SketchElement(geometry: piece.id, point: position))
                    ))
                }
            }
        }
        _ = offer(SketchSnap(.zero, target: .point(.origin)))
        if let best { return best.0 }

        for piece in geometry where piece.kind == .line {
            _ = offer(SketchSnap((piece.start + piece.end) / 2, target: .midpoint(piece.id)))
        }
        if let best { return best.0 }

        for piece in geometry where piece.kind != .point {
            _ = offer(SketchSnap(piece.nearestPoint(to: pointer), target: .curve(.curve(piece.id))))
        }
        if let best { return best.0 }

        _ = offer(SketchSnap(SIMD2(pointer.x, 0), target: .curve(.horizontalAxis)))
        _ = offer(SketchSnap(SIMD2(0, pointer.y), target: .curve(.verticalAxis)))
        return best?.0 ?? SketchSnap(pointer)
    }

    /// What a new point placed at `snap` should be constrained by, if
    /// anything: coincident with the point it landed on, on the curve it
    /// landed on, or — at a line's middle — symmetric between its ends.
    public static func constraint(
        placing element: SketchElement, at snap: SketchSnap
    ) -> SketchConstraintSpec? {
        switch snap.target {
        case let .point(existing):
            return SketchConstraintSpec(.coincident, element, existing)
        case let .midpoint(line):
            return SketchConstraintSpec(
                .symmetric,
                SketchElement(geometry: line, point: .start),
                SketchElement(geometry: line, point: .end),
                element
            )
        case let .curve(curve):
            return SketchConstraintSpec(.pointOnObject, element, curve)
        case .pendingStart, nil:
            return nil
        }
    }

    /// How close to level or plumb a drawn line has to be to be taken as
    /// meant to be: about three degrees, which is a wobble rather than a
    /// choice.
    public static let straighteningTolerance = 3 * Double.pi / 180

    /// Horizontal or vertical, when a line from `start` to `end` is within
    /// `straighteningTolerance` of one.
    public static func straightening(from start: SIMD2<Double>, to end: SIMD2<Double>)
        -> SketchConstraintKind?
    {
        let delta = end - start
        guard simd_length(delta) > 1e-9 else { return nil }
        let angle = abs(atan2(delta.y, delta.x))
        if min(angle, .pi - angle) < straighteningTolerance { return .horizontal }
        if abs(angle - .pi / 2) < straighteningTolerance { return .vertical }
        return nil
    }
}

// MARK: - Plans

/// What one drawing gesture adds to a sketch.
///
/// Positions in the constraints are absolute: the plan is made knowing how
/// many pieces the sketch already holds (`base`), which is where the new ones
/// will go — `addGeometry` appends.
public struct SketchDrawPlan: Equatable, Sendable {
    public var geometry: [SketchGeometry]
    /// Constraints that make the pieces one shape — a rectangle's corners and
    /// sides, a polyline's joints. Applied together; if the solver refuses
    /// them, the shape is refused.
    public var constraints: [SketchConstraintSpec]
    /// Constraints the pointer implied along the way — a snap, a line drawn
    /// nearly level. Each is tried on its own and dropped if the solver
    /// refuses it, so a snap can never make a drawing fail.
    public var autoConstraints: [SketchConstraintSpec]
    /// What the pieces are made as one, when they are: the sketch
    /// remembers them as that shape (see SketchShape.swift).
    public var shape: SketchShape.Kind?

    public init(
        geometry: [SketchGeometry],
        constraints: [SketchConstraintSpec] = [],
        autoConstraints: [SketchConstraintSpec] = []
    ) {
        self.geometry = geometry
        self.constraints = constraints
        self.autoConstraints = autoConstraints
    }
}

public enum SketchPlanner {
    /// Shorter than this is a second click on the first, not a shape.
    public static let minimumSize = 1e-6

    public static func line(
        from start: SketchSnap, to end: SketchSnap, base: Int, construction: Bool = false
    ) -> SketchDrawPlan? {
        guard simd_distance(start.point, end.point) > minimumSize else { return nil }
        var auto = [SketchConstraintSpec]()
        let startElement = SketchElement(geometry: base, point: .start)
        let endElement = SketchElement(geometry: base, point: .end)
        if let spec = SketchSnapper.constraint(placing: startElement, at: start) { auto.append(spec) }
        if let spec = SketchSnapper.constraint(placing: endElement, at: end) { auto.append(spec) }
        if let straight = SketchSnapper.straightening(from: start.point, to: end.point) {
            auto.append(SketchConstraintSpec(straight, .curve(base)))
        }
        return SketchDrawPlan(
            geometry: [.line(from: start.point, to: end.point, construction: construction)],
            autoConstraints: auto
        )
    }

    /// Where the far corner of a square goes when the pointer is at `point`
    /// and the square starts from `anchor` — a corner, or for a center
    /// rectangle the middle: as far along each axis as the pointer is along
    /// the one it has gone further on, on the pointer's side of the anchor.
    public static func squareCorner(_ point: SIMD2<Double>, from anchor: SIMD2<Double>) -> SIMD2<Double> {
        let reach = point - anchor
        let side = max(abs(reach.x), abs(reach.y))
        return anchor + SIMD2(reach.x < 0 ? -side : side, reach.y < 0 ? -side : side)
    }

    /// Four lines from one corner to the opposite one, as FreeCAD's rectangle
    /// tool draws them: bottom, right, top, left, each joined end to start,
    /// the bottom and top horizontal and the sides vertical. What is left free
    /// is exactly a rectangle's four numbers — where it is and how big.
    ///
    /// `square` holds it to a square: the opposite corner is taken as
    /// `squareCorner` puts it, and the bottom and the right side are kept
    /// equal, so that it is still a square when one side is given a size or
    /// a corner is dragged.
    public static func rectangle(
        from corner: SketchSnap, to opposite: SketchSnap, base: Int, construction: Bool = false,
        square: Bool = false
    ) -> SketchDrawPlan? {
        var opposite = opposite
        if square {
            // A snap is only kept when it is where the square's corner is.
            let squared = squareCorner(opposite.point, from: corner.point)
            if simd_distance(squared, opposite.point) > minimumSize { opposite = SketchSnap(squared) }
        }
        let a = corner.point
        let c = opposite.point
        guard abs(c.x - a.x) > minimumSize, abs(c.y - a.y) > minimumSize else { return nil }
        let corners = [a, SIMD2(c.x, a.y), c, SIMD2(a.x, c.y)]
        let lines = (0..<4).map { side in
            SketchGeometry.line(
                from: corners[side], to: corners[(side + 1) % 4], construction: construction
            )
        }
        var constraints = (0..<4).map { side in
            SketchConstraintSpec(
                .coincident,
                SketchElement(geometry: base + side, point: .end),
                SketchElement(geometry: base + (side + 1) % 4, point: .start)
            )
        }
        constraints += [
            SketchConstraintSpec(.horizontal, .curve(base)),
            SketchConstraintSpec(.horizontal, .curve(base + 2)),
            SketchConstraintSpec(.vertical, .curve(base + 1)),
            SketchConstraintSpec(.vertical, .curve(base + 3)),
        ]
        if square { constraints.append(SketchConstraintSpec(.equal, .curve(base), .curve(base + 1))) }
        var auto = [SketchConstraintSpec]()
        // The first corner is the bottom's start; the opposite is the right
        // side's end.
        if let spec = SketchSnapper.constraint(
            placing: SketchElement(geometry: base, point: .start), at: corner
        ) { auto.append(spec) }
        if let spec = SketchSnapper.constraint(
            placing: SketchElement(geometry: base + 1, point: .end), at: opposite
        ) { auto.append(spec) }
        return SketchDrawPlan(geometry: lines, constraints: constraints, autoConstraints: auto)
    }

    /// A rectangle from its middle to one corner: the four lines of
    /// `rectangle`, and a construction point in the middle that opposite
    /// corners are held symmetric about — so a size set later grows it both
    /// ways, and the middle is there to put on the origin or anything else.
    /// `square` makes it a square, as `rectangle` does.
    public static func centerRectangle(
        center: SketchSnap, corner: SketchSnap, base: Int, construction: Bool = false, square: Bool = false
    ) -> SketchDrawPlan? {
        var corner = corner
        if square {
            let squared = squareCorner(corner.point, from: center.point)
            if simd_distance(squared, corner.point) > minimumSize { corner = SketchSnap(squared) }
        }
        let half = corner.point - center.point
        let low = SIMD2(center.point.x - abs(half.x), center.point.y - abs(half.y))
        let high = SIMD2(center.point.x + abs(half.x), center.point.y + abs(half.y))
        guard var plan = rectangle(
            from: SketchSnap(low), to: SketchSnap(high), base: base, construction: construction, square: square
        ) else { return nil }
        let middle = base + 4
        plan.geometry.append(.point(center.point, construction: true))
        plan.constraints.append(SketchConstraintSpec(
            .symmetric,
            SketchElement(geometry: base, point: .start), SketchElement(geometry: base + 2, point: .start),
            SketchElement(geometry: middle, point: .start)
        ))
        plan.autoConstraints = []
        if let spec = SketchSnapper.constraint(
            placing: SketchElement(geometry: middle, point: .start), at: center
        ) { plan.autoConstraints.append(spec) }
        // Whichever corner the click was nearest is the one it placed.
        let corners = [low, SIMD2(high.x, low.y), high, SIMD2(low.x, high.y)]
        if let nearest = corners.indices.min(by: {
            simd_distance(corners[$0], corner.point) < simd_distance(corners[$1], corner.point)
        }), let spec = SketchSnapper.constraint(
            placing: SketchElement(geometry: base + nearest, point: .start), at: corner
        ) { plan.autoConstraints.append(spec) }
        return plan
    }

    /// A B-spline on the poles clicked, as FreeCAD's B-spline tool draws
    /// one: cubic, or of one degree less than it has poles where it has
    /// fewer than four, starting on its first pole and ending on its last.
    /// Ending on the first pole closes it into a periodic loop.
    public static func spline(_ vertices: [SketchSnap], base: Int, construction: Bool = false)
        -> SketchDrawPlan?
    {
        var points = [SketchSnap]()
        for vertex in vertices {
            if let last = points.last, simd_distance(last.point, vertex.point) <= minimumSize { continue }
            points.append(vertex)
        }
        let closes = points.count > 1 && points.last?.target == .pendingStart
        if closes { points.removeLast() }
        guard points.count >= (closes ? 3 : 2) else { return nil }
        let curve = SketchBSpline.uniform(
            poles: points.map(\.point), degree: min(3, points.count - 1), periodic: closes
        )
        var piece = SketchGeometry.bspline(curve, construction: construction)
        piece.id = base
        var auto = [SketchConstraintSpec]()
        for (element, snap) in zip(poleNames(of: piece), points) {
            if let spec = SketchSnapper.constraint(placing: element, at: snap) { auto.append(spec) }
        }
        piece.id = -1
        return SketchDrawPlan(geometry: [piece], autoConstraints: auto)
    }

    /// Each pole of a B-spline as a constraint names it: a clamped curve's
    /// first and last as its start and end.
    static func poleNames(of piece: SketchGeometry) -> [SketchElement] {
        guard let curve = piece.bspline else { return [] }
        return curve.poles.indices.map { index in
            if curve.isClamped, index == 0 { return SketchElement(geometry: piece.id, point: .start) }
            if curve.isClamped, index == curve.poles.count - 1 { return SketchElement(geometry: piece.id, point: .end) }
            return .pole(index, of: piece.id)
        }
    }

    /// A circle from its center and a point on its rim.
    public static func circle(
        center: SketchSnap, rim: SketchSnap, base: Int, construction: Bool = false
    ) -> SketchDrawPlan? {
        let radius = simd_distance(center.point, rim.point)
        guard radius > minimumSize else { return nil }
        var auto = [SketchConstraintSpec]()
        if let spec = SketchSnapper.constraint(
            placing: SketchElement(geometry: base, point: .center), at: center
        ) { auto.append(spec) }
        // The rim has no point of its own to constrain, so a rim snapped to an
        // existing point puts that point on the circle instead.
        if case let .point(existing) = rim.target {
            auto.append(SketchConstraintSpec(.pointOnObject, existing, .curve(base)))
        }
        return SketchDrawPlan(
            geometry: [.circle(center: center.point, radius: radius, construction: construction)],
            autoConstraints: auto
        )
    }

    /// An arc from its center, the point it starts at, and the direction it
    /// ends in — FreeCAD's center-and-ends arc.
    ///
    /// The radius is the start point's; the end click sets only where the
    /// arc stops, so the arc ends on the circle through the start rather than
    /// at the pointer. `sweep` is the signed turn the pointer made from start
    /// to end (see `SketchAngles.unwrappedSweep`): positive draws
    /// counter-clockwise, negative clockwise. The Sketcher stores every arc
    /// counter-clockwise, so a clockwise one is stored from the end click
    /// round to the start click — and the clicked points' constraints follow
    /// them to whichever end they became.
    public static func arc(
        center: SketchSnap, start: SketchSnap, end: SketchSnap, sweep: Double,
        base: Int, construction: Bool = false
    ) -> SketchDrawPlan? {
        let radius = simd_distance(center.point, start.point)
        guard radius > minimumSize, abs(sweep) > 1e-6, abs(sweep) < 2 * .pi - 1e-6 else {
            return nil
        }
        let startAngle = SketchAngles.angle(of: start.point, from: center.point)
        let from = sweep > 0 ? startAngle : startAngle + sweep
        let to = sweep > 0 ? startAngle + sweep : startAngle
        let piece = SketchGeometry.arc(
            center: center.point, radius: radius, from: from, to: to, construction: construction
        )
        let clickedStart: SketchElement.Point = sweep > 0 ? .start : .end
        let clickedEnd: SketchElement.Point = sweep > 0 ? .end : .start

        var auto = [SketchConstraintSpec]()
        if let spec = SketchSnapper.constraint(
            placing: SketchElement(geometry: base, point: .center), at: center
        ) { auto.append(spec) }
        if let spec = SketchSnapper.constraint(
            placing: SketchElement(geometry: base, point: clickedStart), at: start
        ) { auto.append(spec) }
        // The end of the arc lies where the end click's direction meets the
        // circle, which is the pointer only when it was on the circle. Only a
        // snap that is actually there is kept.
        if let landed = piece.location(of: clickedEnd),
           simd_distance(landed, end.point) < 1e-6,
           let spec = SketchSnapper.constraint(
               placing: SketchElement(geometry: base, point: clickedEnd), at: end
           )
        {
            auto.append(spec)
        }
        return SketchDrawPlan(geometry: [piece], autoConstraints: auto)
    }

    public static func point(_ at: SketchSnap, base: Int, construction: Bool = false)
        -> SketchDrawPlan
    {
        var auto = [SketchConstraintSpec]()
        if let spec = SketchSnapper.constraint(
            placing: SketchElement(geometry: base, point: .start), at: at
        ) { auto.append(spec) }
        return SketchDrawPlan(
            geometry: [.point(at.point, construction: construction)], autoConstraints: auto
        )
    }

    /// A chain of lines through `vertices`, each joined to the next. When the
    /// last vertex snapped back to the first, the chain closes: the last line
    /// ends on the first's start, joined there too, which is what makes it a
    /// profile a pad can extrude.
    ///
    /// A vertex that repeats the one before — the second click of the
    /// double-click that ends a polyline lands on the first — adds nothing.
    public static func polyline(_ vertices: [SketchSnap], base: Int, construction: Bool = false)
        -> SketchDrawPlan?
    {
        var points = [SketchSnap]()
        for vertex in vertices {
            if let last = points.last, simd_distance(last.point, vertex.point) <= minimumSize {
                continue
            }
            points.append(vertex)
        }
        let closes = points.count > 1 && points.last?.target == .pendingStart
        if closes {
            points[points.count - 1].point = points[0].point
        }
        guard points.count >= 2 else { return nil }
        // Closing after two segments would be one line drawn there and back.
        if closes && points.count < 4 { return nil }

        let count = points.count - 1
        var geometry = [SketchGeometry]()
        var constraints = [SketchConstraintSpec]()
        var auto = [SketchConstraintSpec]()
        for segment in 0..<count {
            let from = points[segment]
            let to = points[segment + 1]
            geometry.append(.line(from: from.point, to: to.point, construction: construction))
            if segment > 0 {
                constraints.append(SketchConstraintSpec(
                    .coincident,
                    SketchElement(geometry: base + segment - 1, point: .end),
                    SketchElement(geometry: base + segment, point: .start)
                ))
            }
            if let straight = SketchSnapper.straightening(from: from.point, to: to.point) {
                auto.append(SketchConstraintSpec(straight, .curve(base + segment)))
            }
        }
        if closes {
            constraints.append(SketchConstraintSpec(
                .coincident,
                SketchElement(geometry: base + count - 1, point: .end),
                SketchElement(geometry: base, point: .start)
            ))
        }
        // Each vertex's own snap, on the line that starts there — or, for the
        // last vertex of an open chain, the line that ends there.
        for (index, vertex) in points.enumerated() {
            let element = index < count
                ? SketchElement(geometry: base + index, point: .start)
                : SketchElement(geometry: base + count - 1, point: .end)
            if closes && index == count { continue }
            if let spec = SketchSnapper.constraint(placing: element, at: vertex) {
                auto.append(spec)
            }
        }
        return SketchDrawPlan(geometry: geometry, constraints: constraints, autoConstraints: auto)
    }
}

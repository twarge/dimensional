#!/usr/bin/env swift
// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC
//
// Dimensional's own symbols, for the features and the things a model is
// made of where the system has nothing that fits: a pad, a pocket, a
// fillet, a part. Each is drawn here as strokes, lines and arcs on a
// grid like the system symbols', and written out as an SF Symbols
// template in Resources/Assets.xcassets/Symbols, where Xcode makes every
// weight and scale of it as it does for its own.
//
//   swift Scripts/make-symbols.swift            all of them
//   swift Scripts/make-symbols.swift pad hole   just these
//
// A template here has nine sources, Ultralight, Regular and Black at each
// of the small, medium and large scales, with the stroke as wide as a
// system symbol's is at each (measured from `square`); Xcode interpolates
// the weights between. Strokes become outlines here, a closed path round
// each line or arc with round ends, so the outlines of one symbol have the
// same points in the same order at every weight and interpolate cleanly.
// They overlap where strokes meet, which fills as one. A layer is primary
// or secondary for hierarchical rendering: what the feature does, and what
// it does it to. A primary layer can clear a gap round itself in what is
// under it, as the system's badges do.
//
// The names are what `Symbol` in Sources/Core/Symbol.swift calls them.

import Foundation

// MARK: - Geometry

struct V {
    var x, y: Double
    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    static func + (a: V, b: V) -> V { V(a.x + b.x, a.y + b.y) }
    static func - (a: V, b: V) -> V { V(a.x - b.x, a.y - b.y) }
    static func * (a: V, s: Double) -> V { V(a.x * s, a.y * s) }
    static prefix func - (a: V) -> V { V(-a.x, -a.y) }
    var length: Double { (x * x + y * y).squareRoot() }
    var unit: V { self * (1 / max(length, 1e-12)) }
    /// A quarter turn counterclockwise, with y up.
    var left: V { V(-y, x) }
    func rotated(_ degrees: Double) -> V {
        let a = degrees * .pi / 180
        return V(x * cos(a) - y * sin(a), x * sin(a) + y * cos(a))
    }
}

func lerp(_ a: V, _ b: V, _ t: Double) -> V { a + (b - a) * t }

/// A curve from t = 0 to 1, in design units with y up.
struct Curve {
    var point: (Double) -> V
    /// Pieces it is drawn in: one for a line, more round a bend.
    var pieces: Int

    static func line(_ a: V, _ b: V) -> Curve { Curve(point: { lerp(a, b, $0) }, pieces: 1) }

    /// An arc of an ellipse with its axes along x and y, between two angles
    /// in degrees, counterclockwise when `to` is the greater.
    static func arc(_ c: V, _ rx: Double, _ ry: Double, from a0: Double, to a1: Double) -> Curve {
        let pieces = max(1, Int((abs(a1 - a0) / (rx == ry ? 45 : 22.5)).rounded(.up)))
        return Curve(point: { t in
            let a = (a0 + (a1 - a0) * t) * .pi / 180
            return c + V(rx * cos(a), ry * sin(a))
        }, pieces: pieces)
    }

    static func circle(_ c: V, _ r: Double, from a0: Double, to a1: Double) -> Curve {
        arc(c, r, r, from: a0, to: a1)
    }

    static func cubic(_ p0: V, _ p1: V, _ p2: V, _ p3: V, pieces: Int = 6) -> Curve {
        Curve(point: { t in
            let s = 1 - t
            return p0 * (s * s * s) + p1 * (3 * s * s * t) + p2 * (3 * s * t * t) + p3 * (t * t * t)
        }, pieces: pieces)
    }

    func derivative(_ t: Double) -> V {
        let e = 1e-5
        return (point(t + e) - point(t - e)) * (1 / (2 * e))
    }

    func normal(_ t: Double) -> V { derivative(t).unit.left }

    func normalDerivative(_ t: Double) -> V {
        let e = 1e-4
        return (normal(t + e) - normal(t - e)) * (1 / (2 * e))
    }

    var start: V { point(0) }
    var end: V { point(1) }
    func reversed() -> Curve { let p = point; return Curve(point: { p(1 - $0) }, pieces: pieces) }
}

/// One cubic Bézier piece of an outline.
struct Piece { var c1, c2, to: V }

/// A closed outline.
struct Contour {
    var start: V
    var pieces: [Piece]

    var area: Double {
        var points = [start]
        for piece in pieces { points += [piece.c1, piece.c2, piece.to] }
        var sum = 0.0
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % points.count]
            sum += a.x * b.y - b.x * a.y
        }
        return sum / 2
    }

    func reversed() -> Contour {
        var out = [Piece]()
        var at = start
        var froms = [V]()
        for piece in pieces { froms.append(at); at = piece.to }
        for (piece, from) in zip(pieces, froms).reversed() { out.append(Piece(c1: piece.c2, c2: piece.c1, to: from)) }
        return Contour(start: at, pieces: out)
    }

    /// Every positive outline turns one way, so that overlapping ones fill as one.
    func clockwise(_ wanted: Bool = true) -> Contour { (area < 0) == wanted ? self : reversed() }

    func mapped(_ f: (V) -> V) -> Contour {
        Contour(start: f(start), pieces: pieces.map { Piece(c1: f($0.c1), c2: f($0.c2), to: f($0.to)) })
    }
}

/// The side of `curve` offset by `h` along its left normal, as Bézier
/// pieces whose handles follow the offset curve's own derivative: each
/// point is the curve's plus a fixed vector times h, so the outline is the
/// same shape of path at every width.
func offsetPieces(_ curve: Curve, _ h: Double) -> (start: V, pieces: [Piece]) {
    let n = curve.pieces
    let dt = 1 / Double(n)
    func at(_ t: Double) -> (V, V) {
        (curve.point(t) + curve.normal(t) * h, curve.derivative(t) + curve.normalDerivative(t) * h)
    }
    var pieces = [Piece]()
    var (p, d) = at(0)
    let start = p
    for i in 1...n {
        let (q, e) = at(Double(i) * dt)
        pieces.append(Piece(c1: p + d * (dt / 3), c2: q - e * (dt / 3), to: q))
        (p, d) = (q, e)
    }
    return (start, pieces)
}

/// Half a circle round `c` from `from`, through `c + through·h`.
func cap(_ c: V, from n: V, through t: V, _ h: Double) -> [Piece] {
    let k = 0.552_284_75 * h
    let a = c + n * h, m = c + t * h, b = c - n * h
    return [Piece(c1: a + t * k, c2: m + n * k, to: m), Piece(c1: m - n * k, c2: b + t * k, to: b)]
}

/// A curve drawn with a pen `2h` wide and round ends.
func strokeOutline(_ curve: Curve, _ h: Double) -> Contour {
    let left = offsetPieces(curve, h)
    let right = offsetPieces(curve.reversed(), h)
    let endTangent = curve.derivative(1).unit, startTangent = curve.derivative(0).unit
    var pieces = left.pieces
    pieces += cap(curve.end, from: curve.normal(1), through: endTangent, h)
    pieces += right.pieces
    pieces += cap(curve.start, from: curve.normal(0) * -1, through: startTangent * -1, h)
    return Contour(start: left.start, pieces: pieces).clockwise()
}

/// A closed curve drawn with a pen `2h` wide: the outside, and the inside
/// turning the other way.
func ringOutline(_ curve: Curve, _ h: Double) -> [Contour] {
    let a = offsetPieces(curve, h), b = offsetPieces(curve, -h)
    let ca = Contour(start: a.start, pieces: a.pieces), cb = Contour(start: b.start, pieces: b.pieces)
    let (outer, inner) = abs(ca.area) > abs(cb.area) ? (ca, cb) : (cb, ca)
    return [outer.clockwise(), inner.clockwise(false)]
}

/// The region inside a closed chain of curves.
func fillOutline(_ curves: [Curve]) -> Contour {
    var start: V?
    var pieces = [Piece]()
    for curve in curves {
        let side = offsetPieces(curve, 0)
        if start == nil { start = side.start } else { pieces.append(Piece(c1: pieces.last!.to, c2: side.start, to: side.start)) }
        pieces += side.pieces
    }
    return Contour(start: start!, pieces: pieces).clockwise()
}

// MARK: - Marks and layers

enum Mark {
    /// A curve drawn with the pen.
    case stroke(Curve)
    /// A closed curve drawn with the pen: a circle, an ellipse.
    case ring(Curve)
    /// The region inside a closed chain of curves, filled, and its edge
    /// drawn with the pen.
    case fill([Curve])
    /// A round dot, `r` in radius more than the pen's.
    case dot(V, Double)

    /// Its outlines with a pen `2h` wide.
    func contours(_ h: Double) -> [Contour] {
        switch self {
        case let .stroke(curve): [strokeOutline(curve, h)]
        case let .ring(curve): ringOutline(curve, h)
        case let .fill(curves): [fillOutline(curves)] + curves.map { strokeOutline($0, h) }
        case let .dot(c, r): [fillOutline([.circle(c, r + h, from: 0, to: 360)])]
        }
    }
}

enum Level: String { case primary, secondary, tertiary }

struct Layer {
    var level: Level
    var marks: [Mark]
    /// Clears a gap round itself in the layers under it.
    var clears = false
    /// Draws nothing, and clears along itself in the layers under it: a
    /// thin line, or as wide a gap as `clears` leaves.
    var erases: Erase?
}

enum Erase { case thin, wide }

/// What a symbol is drawn from, at one weight: `w` is the pen's width in
/// design units, for the few that move things apart as the pen grows.
typealias Design = (_ w: Double) -> [Layer]

// MARK: - Drawing helpers

func line(_ a: V, _ b: V) -> Mark { .stroke(.line(a, b)) }

func polyline(_ points: [V], closed: Bool = false) -> [Mark] {
    var marks = zip(points, points.dropFirst()).map { line($0, $1) }
    if closed, let first = points.first, let last = points.last { marks.append(line(last, first)) }
    return marks
}

func arc(_ c: V, _ r: Double, _ a0: Double, _ a1: Double) -> Mark { .stroke(.circle(c, r, from: a0, to: a1)) }
func ellipseArc(_ c: V, _ rx: Double, _ ry: Double, _ a0: Double, _ a1: Double) -> Mark {
    .stroke(.arc(c, rx, ry, from: a0, to: a1))
}
func circle(_ c: V, _ r: Double) -> Mark { .ring(.circle(c, r, from: 0, to: 360)) }
func ellipse(_ c: V, _ rx: Double, _ ry: Double) -> Mark { .ring(.arc(c, rx, ry, from: 0, to: 360)) }

/// A chevron at `tip`, pointing along `direction`, its arms `size` long.
func head(at tip: V, pointing direction: V, size: Double, spread: Double = 42) -> [Mark] {
    let back = (direction * -1).unit
    return [line(tip, tip + back.rotated(spread) * size), line(tip, tip + back.rotated(-spread) * size)]
}

func arrow(_ from: V, _ to: V, head size: Double) -> [Mark] {
    [line(from, to)] + head(at: to, pointing: to - from, size: size)
}

/// An arc of an ellipse with a chevron at its `a1` end.
func arcArrow(_ c: V, _ rx: Double, _ ry: Double, _ a0: Double, _ a1: Double, head size: Double) -> [Mark] {
    let curve = Curve.arc(c, rx, ry, from: a0, to: a1)
    return [.stroke(curve)] + head(at: curve.end, pointing: curve.derivative(1), size: size)
}

/// `count` dashes along a curve, each `duty` of its share of the length.
func dashes(_ curve: Curve, count: Int, duty: Double = 0.4) -> [Mark] {
    (0..<count).map { i in
        let share = 1 / Double(count)
        let t0 = (Double(i) + (1 - duty) / 2) * share, t1 = t0 + duty * share
        return .stroke(Curve(point: { curve.point(t0 + (t1 - t0) * $0) }, pieces: 1))
    }
}

func roundedRect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, r: Double) -> [Mark] {
    [
        line(V(x0 + r, y0), V(x1 - r, y0)), arc(V(x1 - r, y0 + r), r, 270, 360),
        line(V(x1, y0 + r), V(x1, y1 - r)), arc(V(x1 - r, y1 - r), r, 0, 90),
        line(V(x1 - r, y1), V(x0 + r, y1)), arc(V(x0 + r, y1 - r), r, 90, 180),
        line(V(x0, y1 - r), V(x0, y0 + r)), arc(V(x0 + r, y0 + r), r, 180, 270),
    ]
}

// The view of a solid: x runs off to the right and toward the viewer, y to
// the left and toward the viewer, z up, each of the floor's axes 28° under
// the horizontal; a little flatter than isometric, as the system's cube is.
let isoAngle = 28.0 * .pi / 180
func iso(_ x: Double, _ y: Double, _ z: Double) -> V {
    V((x - y) * cos(isoAngle), z - (x + y) * sin(isoAngle))
}

/// A circle on a level floor, `r` round (x, y, z), seen from above: its
/// angles are the ellipse's, 0 to the right and 90 to the back.
func isoCircle(_ x: Double, _ y: Double, _ z: Double, r: Double, from a0: Double = 0, to a1: Double = 360) -> Curve {
    .arc(iso(x, y, z), r * 2.0.squareRoot() * cos(isoAngle), r * 2.0.squareRoot() * sin(isoAngle), from: a0, to: a1)
}

/// The edges of a box that can be seen: its outline and the three that
/// meet at the corner nearest.
func box(_ x0: Double, _ y0: Double, _ z0: Double, _ x1: Double, _ y1: Double, _ z1: Double,
         inner: Bool = true) -> [Mark] {
    var marks = polyline([
        iso(x0, y0, z1), iso(x1, y0, z1), iso(x1, y0, z0), iso(x1, y1, z0), iso(x0, y1, z0), iso(x0, y1, z1),
    ], closed: true)
    if inner {
        let near = iso(x1, y1, z1)
        marks += [line(near, iso(x1, y0, z1)), line(near, iso(x0, y1, z1)), line(near, iso(x1, y1, z0))]
    }
    return marks
}

/// The top of a box: a level rectangle seen from above.
func floorRect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, z: Double) -> [Mark] {
    polyline([iso(x0, y0, z), iso(x1, y0, z), iso(x1, y1, z), iso(x0, y1, z)], closed: true)
}

/// A cylinder standing on (x, y, z0): its top, its sides, and the front
/// of its foot.
func cylinder(_ x: Double, _ y: Double, _ z0: Double, _ z1: Double, r: Double) -> [Mark] {
    let top = isoCircle(x, y, z1, r: r)
    let rx = r * 2.0.squareRoot() * cos(isoAngle)
    let c0 = iso(x, y, z0), c1 = iso(x, y, z1)
    return [
        .ring(top),
        line(V(c1.x - rx, c1.y), V(c0.x - rx, c0.y)), line(V(c1.x + rx, c1.y), V(c0.x + rx, c0.y)),
        .stroke(isoCircle(x, y, z0, r: r, from: 180, to: 360)),
    ]
}

// MARK: - The symbols

/// Each symbol, by its name in the catalog.
var symbols: [(String, Design)] = []
func symbol(_ name: String, _ design: @escaping Design) { symbols.append((name, design)) }

// A sketch: a pencil drawing on a plane.
symbol("sketch") { _ in
    let plane = floorRect(-24, -24, 24, 24, z: -14)
    // The pencil, its point on the plane.
    let tip = V(-6, -12)
    let along = V(1, 1.15).unit, across = along.left
    let half = 7.5, cone = 15.0, length = 50.0
    let a = tip + along * cone + across * half, b = tip + along * cone - across * half
    let pencil = [
        line(tip, a), line(tip, b), line(a, b),
        line(a, a + along * length), line(b, b + along * length), line(a + along * length, b + along * length),
    ]
    return [Layer(level: .secondary, marks: plane), Layer(level: .primary, marks: pencil, clears: true)]
}

// Pad: a block, and the arrow it was pulled up along.
symbol("pad") { _ in
    let block = box(-20, -20, -24, 20, 20, -4)
    let from = iso(0, 0, -4)
    return [
        Layer(level: .secondary, marks: block),
        Layer(level: .primary, marks: arrow(from, from + V(0, 46), head: 15), clears: true),
    ]
}

// Pocket: a block with a hollow in its top, and the arrow pushing it in.
symbol("pocket") { _ in
    let block = box(-20, -20, -24, 20, 20, 0)
    let hollow = floorRect(-11, -11, 11, 11, z: 0)
        + [line(iso(-11, -11, 0), iso(-11, -11, -9))]
    let tip = iso(0, 0, 0) + V(0, 2)
    return [
        Layer(level: .secondary, marks: block),
        Layer(level: .primary, marks: hollow),
        Layer(level: .primary, marks: arrow(tip + V(0, 40), tip, head: 13), clears: true),
    ]
}

// Revolution: a profile beside an axis, the quarter turn that sweeps it
// round, and a hint of the ring it makes: the top of it going round behind
// the axis, its outer edge and its inner.
symbol("revolution") { _ in
    let axis = dashes(.line(V(-18, -40), V(-18, 40)), count: 4, duty: 0.6)
    let profile = polyline([V(-6, -10), V(22, -10), V(22, 28), V(-6, 28)], closed: true)
    let ring = [ellipseArc(V(-18, 28), 40, 12, 0, 78), ellipseArc(V(-18, 28), 12, 3.6, 0, 78)]
    return [
        Layer(level: .secondary, marks: axis + ring),
        Layer(level: .primary, marks: profile),
        Layer(level: .primary, marks: arcArrow(V(-18, -24), 40, 12, 352, 266, head: 12), clears: true),
    ]
}

// Groove: the same turn about an axis, with the profile cut into the solid
// beside it rather than added.
symbol("groove") { _ in
    let axis = dashes(.line(V(-18, -40), V(-18, 40)), count: 4, duty: 0.6)
    let solid = polyline([V(22, 14), V(22, 32), V(-8, 32), V(-8, -6), V(22, -6), V(22, 6)])
    let notch = polyline([V(22, 14), V(8, 14), V(8, 6), V(22, 6)])
    return [
        Layer(level: .secondary, marks: axis + solid),
        Layer(level: .primary, marks: notch),
        Layer(level: .primary, marks: arcArrow(V(-18, -22), 38, 12, 155, 378, head: 12), clears: true),
    ]
}

// Hole: a plate with a round hole down through it.
symbol("hole") { _ in
    let plate = box(-22, -22, -14, 22, 22, 2)
    let rim = isoCircle(0, 0, 2, r: 14)
    let wall = isoCircle(0, 0, -10, r: 14, from: 28, to: 152)
    return [Layer(level: .secondary, marks: plate), Layer(level: .primary, marks: [.ring(rim), .stroke(wall)], clears: true)]
}

/// The corner of a square `s` from its middle that a fillet or a chamfer
/// `r` long took away, in dots.
func ghostCorner(_ s: Double, _ r: Double) -> [Mark] {
    [.dot(V(s, s), 0), .dot(V(s - r * 0.45, s), 0), .dot(V(s, s - r * 0.45), 0)]
}

// Fillet: a corner rounded off; dots where it was.
symbol("fillet") { _ in
    let s = 31.0, r = 32.0
    let edges = [
        line(V(-s, s), V(s - r, s)), arc(V(s - r, s - r), r, 90, 0), line(V(s, s - r), V(s, -s)),
        line(V(s, -s), V(-s, -s)), line(V(-s, -s), V(-s, s)),
    ]
    return [Layer(level: .secondary, marks: ghostCorner(s, r)), Layer(level: .primary, marks: edges)]
}

// Chamfer: a corner cut off flat.
symbol("chamfer") { _ in
    let s = 31.0, c = 32.0
    let edges = polyline([V(-s, s), V(s - c, s), V(s, s - c), V(s, -s), V(-s, -s)], closed: true)
    return [Layer(level: .secondary, marks: ghostCorner(s, c)), Layer(level: .primary, marks: edges)]
}

// Shell: a block hollowed out, cut through: the walls left standing, and
// the face it opened, dashed.
symbol("shell") { _ in
    let x = 32.0, y0 = -30.0, y1 = 30.0, t = 15.0, r = 10.0
    let walls = [
        line(V(-x, y1), V(-x, y0 + r)), arc(V(-x + r, y0 + r), r, 180, 270), line(V(-x + r, y0), V(x - r, y0)),
        arc(V(x - r, y0 + r), r, 270, 360), line(V(x, y0 + r), V(x, y1)),
        line(V(x, y1), V(x - t, y1)), line(V(x - t, y1), V(x - t, y0 + t)), line(V(x - t, y0 + t), V(-x + t, y0 + t)),
        line(V(-x + t, y0 + t), V(-x + t, y1)), line(V(-x + t, y1), V(-x, y1)),
    ]
    return [
        Layer(level: .secondary, marks: dashes(.line(V(-x + t, y1), V(x - t, y1)), count: 2, duty: 0.3)),
        Layer(level: .primary, marks: walls),
    ]
}

// Draft: a side tilted in from the vertical; dashed, where it stood.
symbol("draft") { _ in
    let x = 30.0, y = 31.0, lean = 20.0
    let block = polyline([V(x, -y), V(-x, -y), V(-x, y), V(x - lean, y), V(x, -y)])
    return [
        Layer(level: .secondary, marks: dashes(.line(V(x, -y + 14), V(x, y)), count: 3, duty: 0.4)),
        Layer(level: .primary, marks: block),
    ]
}

// The booleans: a square and a circle, the circle the tool. What the
// operation leaves is drawn solid; the circle, where it is not part of
// that, dashed.
let boolSquare = (c: V(-9, 9), h: 23.0)
let boolCircle = (c: V(11, -11), r: 23.0)
func boolParts() -> (squareOuter: [Curve], squareInner: [Curve], circleOuter: Curve, circleInner: Curve) {
    // The circle meets the square's right side at p1 and its foot at p2;
    // between them, counterclockwise, it runs inside the square.
    let c = boolCircle.c, r = boolCircle.r, x1 = boolSquare.c.x + boolSquare.h, y0 = boolSquare.c.y - boolSquare.h
    let p1 = V(x1, c.y + (r * r - (x1 - c.x) * (x1 - c.x)).squareRoot())
    let p2 = V(c.x - (r * r - (y0 - c.y) * (y0 - c.y)).squareRoot(), y0)
    let a1 = atan2(p1.y - c.y, p1.x - c.x) * 180 / .pi
    var a2 = atan2(p2.y - c.y, p2.x - c.x) * 180 / .pi
    if a2 < a1 { a2 += 360 }
    let s = boolSquare
    let corners = [p1, V(x1, s.c.y + s.h), V(s.c.x - s.h, s.c.y + s.h), V(s.c.x - s.h, y0), p2]
    let outer = zip(corners, corners.dropFirst()).map { Curve.line($0, $1) }
    let inner = [Curve.line(p1, V(x1, y0)), .line(V(x1, y0), p2)]
    return (outer, inner, .circle(c, r, from: a2, to: a1 + 360), .circle(c, r, from: a1, to: a2))
}

/// Dashes of about the same length and spacing whatever the curve's length,
/// so the tool reads alike in each boolean. The pen's round ends eat into
/// the gaps, so they grow with it and stay open at the heaviest weight.
func boolDashes(_ curve: Curve, _ w: Double) -> [Mark] {
    var length = 0.0, at = curve.start
    for i in 1...64 { let p = curve.point(Double(i) / 64); length += (p - at).length; at = p }
    let dash = 5.0, gap = 4.5 + w
    let count = max(1, Int((length / (dash + gap)).rounded()))
    return dashes(curve, count: count, duty: dash / (dash + gap))
}

symbol("union") { w in
    let p = boolParts()
    return [
        Layer(level: .secondary, marks: boolDashes(p.circleInner, w)),
        Layer(level: .primary, marks: (p.squareOuter + [p.circleOuter]).map { .stroke($0) }),
    ]
}

symbol("subtract") { w in
    let p = boolParts()
    return [
        Layer(level: .secondary, marks: boolDashes(p.circleOuter, w)),
        Layer(level: .primary, marks: (p.squareOuter + [p.circleInner]).map { .stroke($0) }),
    ]
}

symbol("intersect") { w in
    let p = boolParts()
    return [
        Layer(level: .secondary, marks: boolDashes(p.circleOuter, w) + p.squareOuter.flatMap { boolDashes($0, w) }),
        Layer(level: .primary, marks: (p.squareInner + [p.circleInner]).map { .stroke($0) }),
    ]
}

// Mirror: a solid, and the same solid reflected in a plane.
symbol("mirror") { _ in
    let plane = dashes(.line(V(0, -40), V(0, 40)), count: 4, duty: 0.5)
    let left = polyline([V(-9, -30), V(-36, -30), V(-9, 28)], closed: true)
    let right = polyline([V(9, -30), V(36, -30), V(9, 28)], closed: true)
    return [Layer(level: .secondary, marks: plane + left), Layer(level: .primary, marks: right)]
}

// Perpendicular: a line standing square on another, the right angle
// marked in its corner, as a drawing marks one.
symbol("perpendicular") { _ in
    let base = line(V(-36, -30), V(36, -30))
    let upright = line(V(0, -30), V(0, 38))
    let corner = polyline([V(0, -7), V(23, -7), V(23, -30)])
    return [Layer(level: .secondary, marks: [base]), Layer(level: .primary, marks: [upright] + corner)]
}

// Tangent: a circle standing on a line, which touches it at one point
// and does not cross it. The system's `circle.and.line.horizontal` has the
// line through the circle's middle.
symbol("tangent") { _ in
    let flat = line(V(-40, -30), V(40, -30))
    let round = circle(V(0, 2), 32)
    return [Layer(level: .secondary, marks: [flat]), Layer(level: .primary, marks: [round])]
}

// Mirrored: a feature of a solid reflected on the same solid: two ribs on
// one plate.
symbol("mirrored") { _ in
    let plane = dashes(.line(V(0, -24), V(0, 40)), count: 3, duty: 0.5)
    let plate = polyline([V(-36, -22), V(-36, -36), V(36, -36), V(36, -22)], closed: true)
    let left = polyline([V(-9, -22), V(-32, -22), V(-9, 28)], closed: true)
    let right = polyline([V(9, -22), V(32, -22), V(9, 28)], closed: true)
    return [Layer(level: .secondary, marks: plane + plate + left), Layer(level: .primary, marks: right)]
}

// Linear pattern: a feature, and copies of it along a direction.
symbol("pattern.linear") { w in
    let side = 19.0, gap = 7.0 + w * 0.6, step = side + gap
    func square(_ i: Int) -> [Mark] {
        let x = (Double(i) - 1) * step
        return roundedRect(x - side / 2, 2, x + side / 2, 2 + side, r: 3)
    }
    let reach = step + side / 2
    return [
        Layer(level: .secondary, marks: square(0)),
        Layer(level: .primary, marks: square(1) + square(2) + arrow(V(-reach, -18), V(reach, -18), head: 11)),
    ]
}

// Polar pattern: a feature, and copies of it turned round a center.
symbol("pattern.polar") { _ in
    let ring = 27.0, r = 10.0, gap = 24.0
    func at(_ a: Double) -> V { V(cos(a * .pi / 180), sin(a * .pi / 180)) * ring }
    let turns = [90.0, 210.0, 330.0].map { Curve.circle(V(0, 0), ring, from: $0 + gap, to: $0 + 120 - gap) }
    return [
        Layer(level: .secondary, marks: [circle(at(90), r)] + turns.dropFirst().map { .stroke($0) }),
        Layer(level: .primary, marks: [circle(at(210), r), circle(at(330), r), .dot(V(0, 0), 4), .stroke(turns[0])]
            + head(at: turns[0].end, pointing: turns[0].derivative(1), size: 10)),
    ]
}

// Loft: a square below and a circle above, joined.
symbol("loft") { _ in
    let bottom = floorRect(-18, -18, 18, 18, z: -30)
    let top = isoCircle(0, 0, 26, r: 17)
    let rx = 17 * 2.0.squareRoot() * cos(isoAngle)
    let rails = [line(iso(-18, 18, -30), V(-rx, 26)), line(iso(18, -18, -30), V(rx, 26))]
    return [Layer(level: .secondary, marks: rails), Layer(level: .primary, marks: bottom + [.ring(top)])]
}

// Sweep: a round profile carried along a bent path, as a pipe.
symbol("sweep") { _ in
    let c = V(30, -34), r = 50.0, t = 12.0
    let walls = [arc(c, r + t, 180, 90), arc(c, r - t, 180, 90)]
    let start = Curve.arc(c + V(-r, 0), t, t * 0.45, from: 0, to: 360)
    let end = [line(c + V(0, r + t), c + V(0, r - t))]
    return [Layer(level: .secondary, marks: walls + end), Layer(level: .primary, marks: [.ring(start)], clears: true)]
}

// Helix: a coil, its back halves fainter where the front ones cross them.
symbol("helix") { _ in
    let rx = 27.0, ry = 10.5, pitch = 25.0, turns = 2.5
    func half(_ k: Int, _ t0: Double = 0, _ t1: Double = 1) -> Curve {
        // Half a turn, from one side round the front or the back to the other.
        Curve(point: { t in
            let phi = (Double(k) + t0 + (t1 - t0) * t) * .pi
            return V(-rx * cos(phi), -ry * sin(phi) - pitch * phi / (2 * .pi) + pitch * turns / 2)
        }, pieces: 6)
    }
    let halves = Int(turns * 2)
    let fronts = Array(stride(from: 0, to: halves, by: 2)), backs = Array(stride(from: 1, to: halves, by: 2))
    return [
        Layer(level: .secondary, marks: backs.map { .stroke(half($0)) }),
        // Clear the back only where a front crosses it, not where they join.
        Layer(level: .primary, marks: fronts.map { .stroke(half($0, 0.2, 0.8)) }, erases: .wide),
        Layer(level: .primary, marks: fronts.map { .stroke(half($0)) }),
    ]
}

// Part: solids together, three cubes stacked, two on the floor and one on
// them, all three meeting at the top cube's nearest foot; each shaded as
// the body is, with light on every edge between faces.
symbol("part") { _ in
    let a = 22.0, o = -a
    let z0 = -a * (1 + sin(isoAngle) / 2)
    func face(_ points: [V]) -> Mark { .fill(zip(points, points.dropFirst() + [points[0]]).map { Curve.line($0, $1) }) }
    var left: [Mark] = [], right: [Mark] = [], top: [Mark] = [], edges: [Mark] = []
    for (x0, y0, z) in [(o, o, z0 + a), (o, o + a, z0), (o + a, o, z0)] {
        let x1 = x0 + a, y1 = y0 + a, z1 = z + a
        let near = iso(x1, y1, z1)
        left.append(face([iso(x0, y1, z1), near, iso(x1, y1, z), iso(x0, y1, z)]))
        right.append(face([iso(x1, y0, z1), iso(x1, y0, z), iso(x1, y1, z), near]))
        top.append(face([iso(x0, y0, z1), iso(x1, y0, z1), near, iso(x0, y1, z1)]))
        edges += [line(near, iso(x1, y0, z1)), line(near, iso(x0, y1, z1)), line(near, iso(x1, y1, z))]
    }
    // Where the cubes meet: the top one's feet on the two below, and the
    // two below side by side.
    let foot = iso(o + a, o + a, z0 + a)
    edges += [line(foot, iso(o + a, o, z0 + a)), line(foot, iso(o, o + a, z0 + a)), line(foot, iso(o + a, o + a, z0))]
    return [
        Layer(level: .secondary, marks: left),
        Layer(level: .primary, marks: right),
        Layer(level: .tertiary, marks: top),
        Layer(level: .primary, marks: edges, erases: .thin),
    ]
}

// Body: one solid, its faces filled, light on its edges between.
symbol("body") { _ in
    let x0 = -20.0, y0 = -20.0, z0 = -20.0, x1 = 20.0, y1 = 20.0, z1 = 20.0
    func face(_ points: [V]) -> Mark { .fill(zip(points, points.dropFirst() + [points[0]]).map { Curve.line($0, $1) }) }
    let near = iso(x1, y1, z1)
    return [
        Layer(level: .secondary, marks: [face([iso(x0, y1, z1), near, iso(x1, y1, z0), iso(x0, y1, z0)])]),
        Layer(level: .primary, marks: [face([iso(x1, y0, z1), iso(x1, y0, z0), iso(x1, y1, z0), near])]),
        Layer(level: .tertiary, marks: [face([iso(x0, y0, z1), iso(x1, y0, z1), near, iso(x0, y1, z1)])]),
        Layer(level: .primary, marks: [line(near, iso(x1, y0, z1)), line(near, iso(x0, y1, z1)),
                                       line(near, iso(x1, y1, z0))], erases: .thin),
    ]
}

// Instance: a solid shown again elsewhere.
symbol("instance") { _ in
    let back = box(-8, -30, 0, 22, 0, 30)
    let front = box(-22, -8, -32, 8, 22, -2)
    return [Layer(level: .secondary, marks: back), Layer(level: .primary, marks: front, clears: true)]
}

// STEP import: a solid that came in a file.
symbol("step") { _ in
    let page = polyline([V(14, 38), V(-26, 38), V(-26, -38), V(28, -38), V(28, 24), V(14, 38)])
        + polyline([V(14, 38), V(14, 24), V(28, 24)])
    let block = box(-11, -11, -26, 11, 11, -4)
    return [Layer(level: .secondary, marks: page), Layer(level: .primary, marks: block)]
}

// Sheet: a thin plate.
symbol("sheet") { _ in
    let plate = box(-22, -22, -6, 22, 22, 4)
    return [Layer(level: .primary, marks: plate)]
}

// Bend: a sheet with a flange bent up round a radius from its back edge,
// drawn as thin as a sheet is: its two bent edges, and the edges between.
symbol("bend") { _ in
    // The profile: `u` back from the front edge, z up; x along the bend.
    let x0 = -22.0, x1 = 18.0, front = -24.0, start = 0.0, r = 13.0, top = 34.0
    func at(_ x: Double, _ u: Double, _ z: Double) -> V { iso(x, -u, z) }
    func edge(_ x: Double) -> [Mark] {
        [line(at(x, front, 0), at(x, start, 0)),
         .stroke(Curve(point: { s in
             let a = -.pi / 2 + s * .pi / 2
             return at(x, start + r * cos(a), r + r * sin(a))
         }, pieces: 3)),
         line(at(x, start + r, r), at(x, start + r, top))]
    }
    let free = [line(at(x0, front, 0), at(x1, front, 0)), line(at(x0, start + r, top), at(x1, start + r, top))]
    return [Layer(level: .secondary, marks: edge(x0)), Layer(level: .primary, marks: edge(x1) + free)]
}

// Unfold: the sheet laid flat, its bend dashed across it, and the flange
// turned down to lie there.
symbol("unfold") { _ in
    let x0 = -32.0, x1 = 30.0, d = 14.0, bend = 2.0
    let sheet = floorRect(x0, -d, x1, d, z: 0)
    let bendLine = dashes(.line(iso(bend, -d, 0), iso(bend, d, 0)), count: 2, duty: 0.5)
    let swing = Curve(point: { s in
        let a = (86 - s * 66) * .pi / 180
        return iso(bend + 25 * cos(a), 0, 25 * sin(a))
    }, pieces: 4)
    return [
        Layer(level: .secondary, marks: sheet + bendLine),
        Layer(level: .primary, marks: [.stroke(swing)] + head(at: swing.end, pointing: swing.derivative(1), size: 10), clears: true),
    ]
}

// Decal: a picture stuck on, its corner lifting.
symbol("decal") { _ in
    let s = 32.0, fold = 18.0
    let outline = polyline([V(s - fold, -s * 0.8), V(-s, -s * 0.8), V(-s, s * 0.8), V(s, s * 0.8), V(s, -s * 0.8 + fold)])
    let flap = polyline([V(s, -s * 0.8 + fold), V(s - fold, -s * 0.8), V(s - fold + 4, -s * 0.8 + fold - 4), V(s, -s * 0.8 + fold)])
    let picture = polyline([V(-s + 10, -s * 0.8 + 10), V(-8, 6), V(4, -6), V(10, -1)]) + [.dot(V(10, 12), 6)]
    return [Layer(level: .secondary, marks: picture), Layer(level: .primary, marks: outline + flap)]
}

// Section: a solid cut through, the cut face hatched.
symbol("section") { _ in
    let s = 30.0
    let outline = polyline([V(0, s), V(-s, s), V(-s, -s), V(0, -s)])
    let cut = polyline([V(0, s), V(s, s), V(s, -s), V(0, -s)], closed: true)
    let hatch = [line(V(4, -s + 14), V(16, -s + 2)), line(V(4, -2), V(s - 2, -s + 4)), line(V(6, s - 8), V(s - 4, 6))]
    return [Layer(level: .secondary, marks: outline), Layer(level: .primary, marks: cut + hatch)]
}

// Surface finish: the drawing's mark for a surface's texture.
symbol("finish") { _ in
    let base = [line(V(-36, -30), V(36, -30))]
    let mark = polyline([V(-26, -2), V(-12, -30), V(14, 26), V(36, 26)])
    return [Layer(level: .secondary, marks: base), Layer(level: .primary, marks: mark)]
}

// Sphere: a ball, its equator round it.
symbol("sphere") { _ in
    let r = 36.0
    return [
        Layer(level: .secondary, marks: [ellipseArc(V(0, 0), r, r * 0.34, 0, 180)]),
        Layer(level: .primary, marks: [circle(V(0, 0), r), ellipseArc(V(0, 0), r, r * 0.34, 180, 360)]),
    ]
}

// Ellipsoid: a ball drawn out along one axis.
symbol("ellipsoid") { _ in
    let rx = 40.0, ry = 27.0
    return [
        Layer(level: .secondary, marks: [ellipseArc(V(0, 0), rx, ry * 0.34, 0, 180)]),
        Layer(level: .primary, marks: [ellipse(V(0, 0), rx, ry), ellipseArc(V(0, 0), rx, ry * 0.34, 180, 360)]),
    ]
}

// Wedge: a block sloped from its full height down to an edge.
symbol("wedge") { _ in
    let x0 = -26.0, y0 = -12.0, x1 = 22.0, y1 = 18.0, z0 = -20.0, z1 = 22.0
    let marks = polyline([iso(x0, y0, z1), iso(x1, y0, z0), iso(x1, y1, z0), iso(x0, y1, z0), iso(x0, y1, z1)], closed: true)
        + [line(iso(x0, y1, z1), iso(x1, y1, z0))]
    return [Layer(level: .primary, marks: marks)]
}

// The regular solids a box is not, each drawn from its corners: seen so
// that it reads at a glance, a tetrahedron and an octahedron a little from
// above and to one side, a dodecahedron and an icosahedron square on to a
// face. Their corners are `Feature.Polyhedron`'s.

typealias Corner = [Double]

/// The edges of a solid with flat faces about the origin, seen from `eye`
/// with `up` up the page and its farthest corner `reach` from the middle:
/// those round its outline, and those between two faces that are both seen.
func solidEdges(_ corners: [Corner], from eye: Corner, up: Corner, reach: Double) -> (outline: [Mark], inner: [Mark]) {
    func sub(_ a: Corner, _ b: Corner) -> Corner { [a[0] - b[0], a[1] - b[1], a[2] - b[2]] }
    func dot(_ a: Corner, _ b: Corner) -> Double { a[0] * b[0] + a[1] * b[1] + a[2] * b[2] }
    func cross(_ a: Corner, _ b: Corner) -> Corner {
        [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
    }
    func unit(_ a: Corner) -> Corner { let l = dot(a, a).squareRoot(); return [a[0] / l, a[1] / l, a[2] / l] }
    // A face is a plane through three corners that no corner is beyond.
    var faces = [(normal: Corner, on: [Int])]()
    for a in corners.indices { for b in corners.indices where b > a { for c in corners.indices where c > b {
        var n = cross(sub(corners[b], corners[a]), sub(corners[c], corners[a]))
        guard dot(n, n).squareRoot() > 1e-9 else { continue }
        n = unit(n)
        var h = dot(n, corners[a])
        if h < 0 { n = [-n[0], -n[1], -n[2]]; h = -h }
        guard corners.allSatisfy({ dot(n, $0) < h + 1e-9 }) else { continue }
        let on = corners.indices.filter { abs(dot(n, corners[$0]) - h) < 1e-9 }
        if !faces.contains(where: { $0.on == on }) { faces.append((n, on)) }
    } } }
    let w = unit(eye), u = unit(cross(up, w)), v = cross(w, u)
    let far = corners.map { p in (dot(p, u) * dot(p, u) + dot(p, v) * dot(p, v)).squareRoot() }.max() ?? 1
    func flat(_ i: Int) -> V { V(dot(corners[i], u) * reach / far, dot(corners[i], v) * reach / far) }
    var outline = [Mark](), inner = [Mark]()
    for a in corners.indices { for b in corners.indices where b > a {
        // An edge is where two faces share two corners.
        let sides = faces.filter { $0.on.contains(a) && $0.on.contains(b) }
        guard sides.count == 2 else { continue }
        let seen = sides.filter { dot($0.normal, w) > 1e-6 }.count
        if seen == 1 { outline.append(line(flat(a), flat(b))) }
        if seen == 2 { inner.append(line(flat(a), flat(b))) }
    } }
    return (outline, inner)
}

let golden = (1 + 5.0.squareRoot()) / 2

/// (0, ±a, ±b) and the same with the axes moved round twice.
func goldenRectangles(_ a: Double, _ b: Double) -> [Corner] {
    var found = [Corner]()
    for turn in 0..<3 {
        for (y, z) in [(a, b), (a, -b), (-a, b), (-a, -b)] {
            var corner = [0.0, 0.0, 0.0]
            corner[(turn + 1) % 3] = y
            corner[(turn + 2) % 3] = z
            found.append(corner)
        }
    }
    return found
}

/// The way to look from, `azimuth` round from x and `elevation` up, in degrees.
func eye(_ azimuth: Double, _ elevation: Double) -> Corner {
    let a = azimuth * .pi / 180, e = elevation * .pi / 180
    return [cos(e) * cos(a), cos(e) * sin(a), sin(e)]
}

// Tetrahedron: standing on a face, a corner of it toward the eye.
symbol("tetrahedron") { _ in
    let height = (2.0 / 3).squareRoot(), round = 1 / 3.0.squareRoot()
    let base: [Corner] = (0..<3).map { [round * cos(Double($0) * 2 * .pi / 3), round * sin(Double($0) * 2 * .pi / 3), -height / 4] }
    let edges = solidEdges(base + [[0, 0, height * 3 / 4]], from: eye(14, 18), up: [0, 0, 1], reach: 40)
    return [Layer(level: .primary, marks: edges.outline + edges.inner)]
}

// Octahedron: on a corner, the four faces toward the eye.
symbol("octahedron") { _ in
    let corners: [Corner] = [[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1]]
    let edges = solidEdges(corners, from: eye(28, 16), up: [0, 0, 1], reach: 40)
    return [Layer(level: .primary, marks: edges.outline + edges.inner)]
}

// Dodecahedron: square on to one of its pentagons, the five round it behind.
symbol("dodecahedron") { _ in
    var corners = goldenRectangles(1 / golden, golden)
    for x in [1.0, -1.0] { for y in [1.0, -1.0] { for z in [1.0, -1.0] { corners.append([x, y, z]) } } }
    let edges = solidEdges(corners, from: [1, 0, golden], up: [1, 0, 0], reach: 38)
    return [Layer(level: .secondary, marks: edges.inner), Layer(level: .primary, marks: edges.outline)]
}

// Icosahedron: square on to one of its triangles, the nine round it behind.
symbol("icosahedron") { _ in
    let edges = solidEdges(goldenRectangles(1, golden), from: [1, 1, 1], up: [0, 1, golden], reach: 38)
    return [Layer(level: .secondary, marks: edges.inner), Layer(level: .primary, marks: edges.outline)]
}

// Lens: from the side, its left face flat and its right one a part of a
// sphere, with the axis it is on running out either side.
symbol("lens") { w in
    let (flat, edge, front, high) = (-14.0, -4.0, 17.0, 38.0)
    // The circle through both ends of the edge and the front.
    let deep = front - edge, r = (high * high + deep * deep) / (2 * deep), half = asin(high / r) * 180 / .pi
    let outline = [
        line(V(edge, high), V(flat, high)), line(V(flat, high), V(flat, -high)), line(V(flat, -high), V(edge, -high)),
        arc(V(front - r, 0), r, -half, half),
    ]
    let gap = w + 5
    return [
        Layer(level: .secondary, marks: [line(V(-40, 0), V(flat - gap, 0)), line(V(front + gap, 0), V(43, 0))]),
        Layer(level: .primary, marks: outline),
    ]
}

// Cylinder lens: standing on end, the flat face to the left and the round
// one to the right.
symbol("lens.cylinder") { _ in
    let r = 28.0, low = -23.0, high = 23.0
    // Where the flat face meets the round one: near the eye, and behind.
    let (near, back) = (245.0, 130.0)
    func round(_ z: Double, _ a0: Double, _ a1: Double) -> Curve { isoCircle(0, 0, z, r: r, from: a0, to: a1) }
    func at(_ angle: Double, _ z: Double) -> V { round(z, angle, angle + 1).start }
    return [
        Layer(level: .secondary, marks: [line(at(near, high), at(near, low))]),
        Layer(level: .primary, marks: [
            line(at(back, high), at(near, high)), .stroke(round(high, near, back + 360)),
            line(at(back, high), at(back, low)), line(at(back, low), at(near, low)),
            .stroke(round(low, near, 360)), line(at(360, low), at(360, high)),
        ]),
    ]
}

// MARK: - The template

/// Weights and scales the template gives, and how wide the pen is at each,
/// in points at 100 point type: a system symbol's, as `square` draws it.
let weights = ["Ultralight", "Regular", "Black"]
let scales = ["S", "M", "L"]
let pen: [String: [Double]] = ["S": [2.20, 7.03, 14.16], "M": [2.38, 7.85, 17.34], "L": [2.54, 8.64, 19.98]]
/// How much larger the drawing is at each scale than at the small.
let scaleFactor: [String: Double] = ["S": 1, "M": 1.28, "L": 1.657]
/// And how much smaller the heavier weights draw it, inside a heavier pen.
let weightFactor = [1.0, 0.987, 0.956]
let baseline: [String: Double] = ["S": 696, "M": 1126, "L": 1556]
let capHeight = 70.459
let columns: [String: Double] = ["Ultralight": 559.711, "Regular": 1449.84, "Black": 2933.4]

/// How far a clearing layer clears beyond its own edge.
func clearance(_ w: Double) -> Double { 0.55 * w + 1.5 }

func number(_ v: Double) -> String {
    var s = String(format: "%.3f", v)
    while s.hasSuffix("0") { s.removeLast() }
    if s.hasSuffix(".") { s.removeLast() }
    return s == "-0" ? "0" : s
}

func pathData(_ contours: [Contour], _ f: (V) -> V) -> String {
    contours.map { c in
        let m = c.mapped(f)
        var d = "M\(number(m.start.x)) \(number(m.start.y))"
        for p in m.pieces {
            d += "C\(number(p.c1.x)) \(number(p.c1.y)) \(number(p.c2.x)) \(number(p.c2.y)) \(number(p.to.x)) \(number(p.to.y))"
        }
        return d + "Z"
    }.joined()
}

struct Source {
    var name: String
    var left: Double, right: Double, baseline: Double
    var paths: [String]
}

func template(_ name: String, _ design: Design) -> String {
    var sources = [Source]()
    var levels: [(Level, Bool)] = []
    for scale in scales {
        for (wi, weight) in weights.enumerated() {
            let size = scaleFactor[scale]! * weightFactor[wi]
            let w = pen[scale]![wi]
            let wDesign = w / size
            let layers = design(wDesign)
            // A clearing layer goes in under each layer that clears.
            var drawn: [(Level, Bool, [Contour])] = []
            for layer in layers {
                if let erase = layer.erases {
                    let h = erase == .thin ? clearance(wDesign) * 0.6 : wDesign / 2 + clearance(wDesign)
                    drawn.append((.primary, true, layer.marks.flatMap { $0.contours(h) }))
                    continue
                }
                if layer.clears {
                    let h = wDesign / 2 + clearance(wDesign)
                    drawn.append((.primary, true, layer.marks.flatMap { $0.contours(h) }))
                }
                drawn.append((layer.level, false, layer.marks.flatMap { $0.contours(wDesign / 2) }))
            }
            if levels.isEmpty { levels = drawn.map { ($0.0, $0.1) } }
            // Centered on the middle of the cap height, as the system's are.
            let all = drawn.filter { !$0.1 }.flatMap(\.2)
            var minX = Double.infinity, maxX = -Double.infinity, minY = Double.infinity, maxY = -Double.infinity
            for c in all {
                for p in [c.start] + c.pieces.flatMap({ [$0.c1, $0.c2, $0.to] }) {
                    minX = min(minX, p.x); maxX = max(maxX, p.x); minY = min(minY, p.y); maxY = max(maxY, p.y)
                }
            }
            let midX = (minX + maxX) / 2, midY = (minY + maxY) / 2
            let bearing = 10 * scaleFactor[scale]!
            let width = (maxX - minX) * size + 2 * bearing
            let place: (V) -> V = { p in V((p.x - midX) * size + width / 2, -((p.y - midY) * size + capHeight / 2)) }
            let left = columns[weight]! - width / 2
            sources.append(Source(
                name: "\(weight)-\(scale)", left: left, right: left + width, baseline: baseline[scale]!,
                paths: drawn.map { pathData($0.2, place) }
            ))
        }
    }

    var style = ""
    for (i, (level, clears)) in levels.enumerated() {
        let clear = clears ? ";opacity:0.0;-sfsymbols-clear-behind:true" : ""
        let gray = level == .primary ? "#212121" : level == .secondary ? "#8E8E8E" : "#C7C7C7"
        style += ".monochrome-\(i) {fill:\(clears ? "#FFFFFF" : "#000000")\(clear)}\n"
        style += ".multicolor-\(i):tintColor {fill:#007AFF\(clear)}\n"
        style += ".hierarchical-\(i):\(level.rawValue) {fill:\(gray)\(clear)}\n"
    }

    var guides = ""
    for scale in scales {
        let y = baseline[scale]!
        guides += "  <line id=\"Baseline-\(scale)\" style=\"fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;\" x1=\"263\" x2=\"3036\" y1=\"\(number(y))\" y2=\"\(number(y))\"/>\n"
        guides += "  <line id=\"Capline-\(scale)\" style=\"fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;\" x1=\"263\" x2=\"3036\" y1=\"\(number(y - capHeight))\" y2=\"\(number(y - capHeight))\"/>\n"
    }
    var groups = ""
    for s in sources {
        for (side, x) in [("left", s.left), ("right", s.right)] {
            guides += "  <line id=\"\(side)-margin-\(s.name)\" style=\"fill:none;stroke:#00AEEF;stroke-width:0.5;opacity:1.0;\" x1=\"\(number(x))\" x2=\"\(number(x))\" y1=\"\(number(s.baseline - 95))\" y2=\"\(number(s.baseline + 24))\"/>\n"
        }
        groups += "  <g id=\"\(s.name)\" transform=\"matrix(1 0 0 1 \(number(s.left)) \(number(s.baseline)))\">\n"
        for (i, d) in s.paths.enumerated() {
            let level = levels[i].0.rawValue
            groups += "   <path class=\"monochrome-\(i) multicolor-\(i):tintColor hierarchical-\(i):\(level)\" d=\"\(d)\"/>\n"
        }
        groups += "  </g>\n"
    }

    return """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">
    <!-- Made by Scripts/make-symbols.swift: change it there, not here. -->
    <svg version="1.1" xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="3300" height="2200">
     <style>
    \(style)</style>
     <g id="Notes">
      <rect height="2200" id="artboard" style="fill:white;opacity:1" width="3300" x="0" y="0"/>
      <text style="stroke:none;fill:black;font-family:sans-serif;font-size:13;" transform="matrix(1 0 0 1 263 726)">Small</text>
      <text style="stroke:none;fill:black;font-family:sans-serif;font-size:13;" transform="matrix(1 0 0 1 263 1156)">Medium</text>
      <text style="stroke:none;fill:black;font-family:sans-serif;font-size:13;" transform="matrix(1 0 0 1 263 1586)">Large</text>
      <text id="template-version" style="stroke:none;fill:black;font-family:sans-serif;font-size:13;text-anchor:end;" transform="matrix(1 0 0 1 3036 1933)">Template v.4.0</text>
      <text id="descriptive-name" style="stroke:none;fill:black;font-family:sans-serif;font-size:13;text-anchor:end;" transform="matrix(1 0 0 1 3036 1969)">\(name)</text>
     </g>
     <g id="Guides">
    \(guides) </g>
     <g id="Symbols">
    \(groups) </g>
    </svg>

    """
}

// MARK: - Writing

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let folder = root.appendingPathComponent("Resources/Assets.xcassets/Symbols")
let fm = FileManager.default
try fm.createDirectory(at: folder, withIntermediateDirectories: true)
try Data("{\n  \"info\" : {\n    \"author\" : \"xcode\",\n    \"version\" : 1\n  }\n}\n".utf8)
    .write(to: folder.appendingPathComponent("Contents.json"))

let wanted = Set(CommandLine.arguments.dropFirst())
for (name, design) in symbols where wanted.isEmpty || wanted.contains(name) {
    let set = folder.appendingPathComponent("\(name).symbolset")
    try fm.createDirectory(at: set, withIntermediateDirectories: true)
    try Data(template(name, design).utf8).write(to: set.appendingPathComponent("\(name).svg"))
    let contents = """
    {
      "info" : {
        "author" : "xcode",
        "version" : 1
      },
      "symbols" : [
        {
          "filename" : "\(name).svg",
          "idiom" : "universal"
        }
      ]
    }

    """
    try Data(contents.utf8).write(to: set.appendingPathComponent("Contents.json"))
}
// Sets for symbols no longer drawn here go.
if wanted.isEmpty {
    let names = Set(symbols.map { "\($0.0).symbolset" })
    for entry in try fm.contentsOfDirectory(atPath: folder.path) where entry.hasSuffix(".symbolset") && !names.contains(entry) {
        try fm.removeItem(at: folder.appendingPathComponent(entry))
    }
}
print("\(symbols.count) symbols in \(folder.path)")

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A shape made as one: a regular polygon, or a rectangle with its corners
// sharp or rounded. It is several pieces of the sketch held together by
// constraints, and the sketch remembers that it was made as one, so that
// its text says it in one statement, `rect = rectangle(center = [0, 0],
// width = 40, height = 20, radius = 3)`, for as long as it is one.
//
// Its pieces are named after it, `rect_side0`, `rect_corner1`, as they are
// written once it is broken, so that nothing that names one, or a face swept
// from one, changes when it breaks.
//
// Nothing is recognized after the fact: a shape is one because a tool drew
// it or a statement wrote it, and it stays one while every piece it made is
// there, of its kind, construction or not as it made it, one after another
// in the sketch, and every constraint that holds it together is there too.
// Moving it, sizing it, dimensioning it or constraining it to anything else
// leaves it one; deleting, trimming, filleting or chamfering one of its
// pieces, making one of its sides construction, or taking off one of the
// constraints that hold it breaks it, for good. From then on its pieces
// are pieces like any others, written one by one as they always were.
//
// The record is about pieces, and is no piece itself: the solver, regions,
// patterns, exports and drawings see the pieces and nothing else.

/// A shape a sketch was given as one, and still has whole.
public struct SketchShape: Hashable, Codable, Sendable {
    /// What it is: which pieces it makes, and what holds them.
    public enum Kind: Hashable, Codable, Sendable {
        /// Its sides, joined and equal, their starts on a construction
        /// circle about its middle.
        case polygon(sides: Int)
        /// Its four sides, bottom, right, top and left, counter-clockwise,
        /// the bottom and top horizontal and the others vertical; with
        /// `rounded`, an arc at each corner, tangent to the sides it joins,
        /// all four of one radius; and a construction point in its middle
        /// that opposite corners are held symmetric about.
        case rectangle(rounded: Bool)
    }

    /// What its statement is called in the sketch's text, and what its
    /// pieces are named after: `rect`, `rect_side0`, `rect_corner2`.
    public var name: String
    public var kind: Kind
    /// Its pieces, by tag, in the order `Kind.pieces` lists them.
    public var pieces: [Int]

    public init(name: String, kind: Kind, pieces: [Int]) {
        self.name = name
        self.kind = kind
        self.pieces = pieces
    }
}

extension SketchShape.Kind {
    /// What one of its pieces is: a curve of the profile, or construction
    /// that guides it whatever the shape is drawn as.
    public struct Piece: Hashable, Sendable {
        public var kind: SketchGeometry.Kind
        public var guides: Bool
        /// Its name in the shape: `side2`, `corner1`, `center`, or nothing
        /// for a polygon's circle, which goes by the shape's own name.
        public var part: String?
    }

    /// What the piece at `index` of a shape called `shape` is called: the
    /// name it is written under once the shape is written as its pieces,
    /// and what the faces swept from it are named after, whole or broken.
    /// `rect_side0`, `rect_corner1`, `rect_center`; `hex_side2`, and `hex`
    /// for a polygon's circle.
    public func pieceName(_ index: Int, of shape: String) -> String {
        pieces[index].part.map { "\(shape)_\($0)" } ?? shape
    }

    /// Its pieces, in the order it makes them: its sides, then a rounded
    /// rectangle's corners, then what guides it.
    public var pieces: [Piece] {
        switch self {
        case let .polygon(sides):
            return (0..<sides).map { Piece(kind: .line, guides: false, part: "side\($0)") }
                + [Piece(kind: .circle, guides: true, part: nil)]
        case let .rectangle(rounded):
            return (0..<4).map { Piece(kind: .line, guides: false, part: "side\($0)") }
                + (rounded ? (0..<4).map { Piece(kind: .arc, guides: false, part: "corner\($0)") } : [])
                + [Piece(kind: .point, guides: true, part: "center")]
        }
    }

    /// Whether its corners are arcs of their own rather than where its
    /// sides meet.
    public var isRounded: Bool {
        if case .rectangle(true) = self { return true }
        return false
    }

    /// What it is called in the text: `polygon`, `rectangle`.
    public var function: String {
        switch self {
        case .polygon: "polygon"
        case .rectangle: "rectangle"
        }
    }

    /// What a shape of this kind drawn in the app is called, before a
    /// number: `rect0`, `hex1`.
    var stem: String {
        switch self {
        case .rectangle: "rect"
        case .polygon(3): "tri"
        case .polygon(5): "pent"
        case .polygon(6): "hex"
        case .polygon(8): "oct"
        case .polygon: "poly"
        }
    }

    /// The constraints that hold it together, its first piece at `base`:
    /// the same whether a tool drew it or a statement wrote it, and what
    /// the sketch looks for to know it is still whole.
    public func holding(base: Int) -> [SketchConstraintSpec] {
        func end(_ piece: Int) -> SketchElement { SketchElement(geometry: base + piece, point: .end) }
        func start(_ piece: Int) -> SketchElement { SketchElement(geometry: base + piece, point: .start) }
        switch self {
        case let .polygon(sides):
            let circle = base + sides
            var constraints = [SketchConstraintSpec]()
            for index in 0..<sides {
                constraints.append(SketchConstraintSpec(.coincident, end(index), start((index + 1) % sides)))
                constraints.append(SketchConstraintSpec(.pointOnObject, start(index), .curve(circle)))
                if index > 0 { constraints.append(SketchConstraintSpec(.equal, .curve(base), .curve(base + index))) }
            }
            return constraints
        case let .rectangle(rounded):
            var constraints = [SketchConstraintSpec]()
            if rounded {
                // Tangent named by the ends that meet, which joins them too:
                // corner N runs from the end of the side before it to the
                // start of side N.
                for corner in 0..<4 {
                    constraints.append(SketchConstraintSpec(.tangent, end((corner + 3) % 4), start(4 + corner)))
                    constraints.append(SketchConstraintSpec(.tangent, end(4 + corner), start(corner)))
                }
            } else {
                constraints += (0..<4).map { SketchConstraintSpec(.coincident, end($0), start(($0 + 1) % 4)) }
            }
            constraints += [
                SketchConstraintSpec(.horizontal, .curve(base)),
                SketchConstraintSpec(.horizontal, .curve(base + 2)),
                SketchConstraintSpec(.vertical, .curve(base + 1)),
                SketchConstraintSpec(.vertical, .curve(base + 3)),
            ]
            if rounded {
                constraints += (5..<8).map { SketchConstraintSpec(.equal, .curve(base + 4), .curve(base + $0)) }
            }
            // The starts of the bottom and the top are opposite each other
            // across the middle, rounded or not.
            let middle = base + (rounded ? 8 : 4)
            constraints.append(SketchConstraintSpec(
                .symmetric, start(0), start(2), SketchElement(geometry: middle, point: .start)
            ))
            return constraints
        }
    }
}

// MARK: - Plans

extension SketchPlanner {
    /// A rectangle from its lower left corner to its upper right, its
    /// corners rounded to `radius` when that is more than nothing: the
    /// pieces and the constraints of `SketchShape.Kind.rectangle`, which
    /// leave it free to move, to be sized each way and, rounded, to have its
    /// radius changed. Nil when it has no size, or its corners are rounded
    /// to half its narrower side or more.
    public static func rectangle(
        low: SIMD2<Double>, high: SIMD2<Double>, radius: Double, base: Int, construction: Bool = false
    ) -> SketchDrawPlan? {
        let size = high - low
        guard size.x > minimumSize, size.y > minimumSize, radius >= 0 else { return nil }
        let rounded = radius > minimumSize
        guard !rounded || radius < min(size.x, size.y) / 2 - minimumSize else { return nil }
        let corners = [low, SIMD2(high.x, low.y), high, SIMD2(low.x, high.y)]
        // Each corner's arc is about the point `radius` in from it each way.
        let inward = [SIMD2(1.0, 1.0), SIMD2(-1, 1), SIMD2(-1, -1), SIMD2(1, -1)]
        let r = rounded ? radius : 0
        var geometry = (0..<4).map { side -> SketchGeometry in
            let along = simd_normalize(corners[(side + 1) % 4] - corners[side])
            return .line(from: corners[side] + along * r, to: corners[(side + 1) % 4] - along * r, construction: construction)
        }
        if rounded {
            geometry += (0..<4).map { corner in
                let start = Double.pi + Double(corner) * .pi / 2
                return .arc(
                    center: corners[corner] + inward[corner] * r, radius: r, from: start, to: start + .pi / 2,
                    construction: construction
                )
            }
        }
        geometry.append(.point((low + high) / 2, construction: true))
        let kind = SketchShape.Kind.rectangle(rounded: rounded)
        var plan = SketchDrawPlan(geometry: geometry, constraints: kind.holding(base: base))
        plan.shape = kind
        return plan
    }

    /// What the Rectangle tool draws, from one corner to the opposite one:
    /// `rectangle(low:high:radius:base:)`, a square where `square` holds it
    /// to one (the bottom and the right side kept equal, which is the
    /// sketch's own constraint on it and no part of the shape), and the
    /// radius, where it is rounded, as a dimension on its first corner.
    public static func rectangle(
        from corner: SketchSnap, to opposite: SketchSnap, radius: Double, base: Int,
        construction: Bool = false, square: Bool = false
    ) -> SketchDrawPlan? {
        var opposite = opposite
        if square {
            let squared = squareCorner(opposite.point, from: corner.point)
            if simd_distance(squared, opposite.point) > minimumSize { opposite = SketchSnap(squared) }
        }
        let (a, c) = (corner.point, opposite.point)
        let low = SIMD2(min(a.x, c.x), min(a.y, c.y)), high = SIMD2(max(a.x, c.x), max(a.y, c.y))
        guard var plan = rectangle(low: low, high: high, radius: radius, base: base, construction: construction) else {
            return nil
        }
        plan.constraints += extras(plan, base: base, square: square)
        // A sharp corner clicked is where it is; a rounded one has no point
        // there to hold.
        if plan.shape?.isRounded == false {
            plan.autoConstraints = [(corner, a), (opposite, c)].compactMap { snap, at in
                nearestCorner(to: at, low: low, high: high, base: base).flatMap {
                    SketchSnapper.constraint(placing: $0, at: snap)
                }
            }
        }
        return plan
    }

    /// What the Center Rectangle tool draws, from its middle to one corner:
    /// the Rectangle tool's shape, its middle placed where the first click
    /// snapped and, sharp, the corner where the second did.
    public static func centerRectangle(
        center: SketchSnap, corner: SketchSnap, radius: Double, base: Int,
        construction: Bool = false, square: Bool = false
    ) -> SketchDrawPlan? {
        var corner = corner
        if square {
            let squared = squareCorner(corner.point, from: center.point)
            if simd_distance(squared, corner.point) > minimumSize { corner = SketchSnap(squared) }
        }
        let half = SIMD2(abs(corner.point.x - center.point.x), abs(corner.point.y - center.point.y))
        let (low, high) = (center.point - half, center.point + half)
        guard var plan = rectangle(low: low, high: high, radius: radius, base: base, construction: construction) else {
            return nil
        }
        plan.constraints += extras(plan, base: base, square: square)
        let middle = SketchElement(geometry: base + plan.geometry.count - 1, point: .start)
        plan.autoConstraints = [SketchSnapper.constraint(placing: middle, at: center)].compactMap { $0 }
        if plan.shape?.isRounded == false, let at = nearestCorner(to: corner.point, low: low, high: high, base: base),
           let spec = SketchSnapper.constraint(placing: at, at: corner) {
            plan.autoConstraints.append(spec)
        }
        return plan
    }

    /// The constraints a rectangle drawn by a tool has on it besides those
    /// that make it one: the square's, and the radius it was drawn with.
    private static func extras(_ plan: SketchDrawPlan, base: Int, square: Bool) -> [SketchConstraintSpec] {
        var extras = [SketchConstraintSpec]()
        if square { extras.append(SketchConstraintSpec(.equal, .curve(base), .curve(base + 1))) }
        if plan.shape?.isRounded == true {
            extras.append(SketchConstraintSpec(.radius, .curve(base + 4), value: plan.geometry[4].radius))
        }
        return extras
    }

    /// The corner of a sharp rectangle at `point`, as the start of the side
    /// that starts there.
    private static func nearestCorner(
        to point: SIMD2<Double>, low: SIMD2<Double>, high: SIMD2<Double>, base: Int
    ) -> SketchElement? {
        let corners = [low, SIMD2(high.x, low.y), high, SIMD2(low.x, high.y)]
        return corners.indices.min { simd_distance(corners[$0], point) < simd_distance(corners[$1], point) }
            .map { SketchElement(geometry: base + $0, point: .start) }
    }
}

// MARK: - Whole or broken

extension Feature.Sketch {
    /// Where a shape's first piece is, when it is still whole: every piece
    /// it made there, one after another in order, of its kind, and
    /// construction or not as it made it (its sides and corners all one or
    /// all the other, its guides construction), none a copy or a
    /// projection, each called what the shape calls it; and every
    /// constraint that holds it there too, plainly, as `holding` says it.
    /// Nil once it is broken.
    func base(of shape: SketchShape, positions: [Int: Int]) -> Int? {
        let expected = shape.kind.pieces
        guard shape.pieces.count == expected.count, let base = shape.pieces.first.flatMap({ positions[$0] }) else {
            return nil
        }
        var drawn: Bool?
        for (index, tag) in shape.pieces.enumerated() {
            guard positions[tag] == base + index else { return nil }
            let piece = geometry[base + index]
            guard piece.kind == expected[index].kind, piece.copy == nil, piece.projection == nil,
                  piece.name == shape.kind.pieceName(index, of: shape.name) else { return nil }
            if expected[index].guides {
                guard piece.isConstruction else { return nil }
            } else {
                guard drawn.map({ $0 == piece.isConstruction }) ?? true else { return nil }
                drawn = piece.isConstruction
            }
        }
        return holdingPositions(shape.kind, base: base) == nil ? nil : base
    }

    /// The positions of the constraints that hold a shape whose first piece
    /// is at `base`, one for each that `holding` says, or nil when any is
    /// missing. Only one that says no more than it is counted: not named,
    /// driving, with no place for a label, no value, nothing it follows.
    func holdingPositions(_ kind: SketchShape.Kind, base: Int, taken: Set<Int> = []) -> [Int]? {
        var used = taken
        var found = [Int]()
        for spec in kind.holding(base: base) {
            guard let at = constraints.indices.first(where: { index in
                let constraint = constraints[index]
                return !used.contains(index) && constraint.type == spec.kind.rawValue
                    && constraint.elements == spec.elements && constraint.isPlain
            }) else { return nil }
            used.insert(at)
            found.append(at)
        }
        return found
    }

    /// Whether a shape the sketch was given is still whole.
    public func isWhole(_ shape: SketchShape) -> Bool {
        base(of: shape, positions: positionsByTag()) != nil
    }

    /// The shape the piece at `position` is part of, while that is whole.
    public func shape(containing position: Int) -> SketchShape? {
        guard geometry.indices.contains(position) else { return nil }
        let tag = geometry[position].tag
        return shapes.first { $0.pieces.contains(tag) && isWhole($0) }
    }

    /// Lets go of the shapes an edit has broken: their pieces are pieces
    /// like any others from then on, even if the edit is made good. Done
    /// as a sketch is solved, as pieces or constraints are taken out, and
    /// by the app at the end of each edit, so that several pieces made
    /// construction together are judged together.
    public mutating func forgetBrokenShapes() {
        guard !shapes.isEmpty else { return }
        let positions = positionsByTag()
        let whole = shapes.filter { base(of: $0, positions: positions) != nil }
        if whole.count != shapes.count { shapes = whole }
    }

    /// Remembers the pieces at `positions` as a shape of `kind`, under
    /// `name` or, given none, one of its own, `rect0`, `hex1`, and names
    /// its pieces after it.
    mutating func remember(_ kind: SketchShape.Kind, at positions: Range<Int>, name: String? = nil) {
        let name = name ?? freshShapeName(kind)
        for (index, position) in positions.enumerated() { geometry[position].givenName = kind.pieceName(index, of: name) }
        shapes.append(SketchShape(name: name, kind: kind, pieces: positions.map { geometry[$0].tag }))
    }

    /// A name for a shape of `kind` that nothing in the sketch has, nor
    /// anything its pieces would be called.
    mutating func freshShapeName(_ kind: SketchShape.Kind) -> String {
        let taken = Set(shapes.map(\.name) + patterns.map(\.name) + geometry.map(\.name))
        func free(_ name: String) -> Bool {
            !taken.contains(name) && kind.pieces.indices.allSatisfy { !taken.contains(kind.pieceName($0, of: name)) }
        }
        var number = nextShape
        while !free(kind.stem + "\(number)") { number += 1 }
        nextShape = number + 1
        return kind.stem + "\(number)"
    }

    /// The radius of a whole rounded rectangle's corners, which are held
    /// equal: what the inspector offers for all four at once.
    public func cornerRadius(of shape: SketchShape) -> Double? {
        guard shape.kind.isRounded, let base = base(of: shape, positions: positionsByTag()) else { return nil }
        return geometry[base + 4].radius
    }

    /// Gives a whole rounded rectangle's corners the radius `value`: the
    /// dimension already on one of them is changed, or one put on its first,
    /// and the sketch solved. Throws, leaving the sketch alone, when the
    /// sketch cannot take it.
    public mutating func setCornerRadius(_ value: Double, of shape: SketchShape) throws {
        guard shape.kind.isRounded, let base = base(of: shape, positions: positionsByTag()) else { return }
        guard value > 0 else { throw Refusal.unreachable }
        let corners = Set(base + 4..<base + 8)
        var trial = self
        if let index = constraints.indices.first(where: { index in
            let constraint = constraints[index]
            return constraint.kind == .radius && constraint.isDriving && constraint.elements.count == 1
                && corners.contains(constraint.elements[0].geometry) && constraint.elements[0].point == .curve
        }) {
            trial.constraints[index].value = value
            trial.constraints[index].formula = nil
        } else {
            trial.add([SketchConstraintSpec(.radius, .curve(base + 4), value: value)])
        }
        guard try !trial.solve(analyze: false).hasConflicts else { throw Refusal.unreachable }
        self = trial
    }
}

extension SketchConstraint {
    /// Whether it says nothing besides its kind and what it holds.
    var isPlain: Bool {
        name.isEmpty && isDriving && labelOffset == nil && formula == nil && tolerance == nil && equation == nil
            && !isAcrossCenterline && value == 0
    }
}

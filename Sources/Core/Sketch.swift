// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// The plain values a sketch is described in: its geometry, what a constraint
// can name, what a constraint is, and what the solver thought of the result.
// The vocabulary is FreeCAD's — the kinds, the numbering of a piece's points,
// -1 and -2 for the axes — so a FreeCAD sketch imports constraint for
// constraint, and nothing here knows which solver reads it.

/// One piece of a sketch's geometry, in the sketch's own coordinates.
public struct SketchGeometry: Identifiable, Hashable, Sendable, Codable {
    public enum Kind: String, Codable, Sendable {
        case line, circle, arc, point
        /// The smooth curve through `points`, in order.
        case spline
        /// A B-spline said by its poles, as FreeCAD says one: `bspline`.
        case bspline
        /// A whole ellipse about `center`: `radius` along its long axis,
        /// which is turned `startAngle` from the sketch's X, and
        /// `minorRadius` across it. The solver leaves it where it is.
        case ellipse
        /// Something carried through from an import that nothing here draws
        /// or constrains — an ellipse — kept so that the pieces
        /// after it stay where constraints expect them.
        case other
    }

    /// Position in the sketch, which shifts when an earlier piece is
    /// deleted. -1 for a piece not yet in a sketch.
    public var id: Int
    /// Its number for good, by which the sketch's mirrors, patterns and
    /// regions hold it while the document is open: it does not change when
    /// other pieces come and go. -1 until the sketch gives it one. What it
    /// is called, and what the faces swept from it are named after, is
    /// `name`.
    public var tag: Int
    /// The name the text gave it, where that is not `e` and its number:
    /// `rim`, `hex_side2`.
    public var givenName: String?
    public var kind: Kind
    /// A line's ends; an arc's ends, counter-clockwise; a point's position
    /// in `start`. Unused for a circle.
    public var start: SIMD2<Double>
    public var end: SIMD2<Double>
    /// A circle's or an arc's center.
    public var center: SIMD2<Double>
    public var radius: Double
    /// An arc's extent in radians, counter-clockwise from start to end.
    public var startAngle: Double
    public var endAngle: Double
    /// Construction geometry guides the sketch without joining the profile.
    public var isConstruction: Bool
    /// What a spline goes through. An open one's first and last are its
    /// `start` and `end`.
    public var points: [SIMD2<Double>] = []
    /// A spline that runs on from its last point round to its first.
    public var isClosed = false
    /// Half an ellipse's width across its long axis.
    public var minorRadius: Double = 0
    /// A B-spline's poles, weights and knots. Its `start` and `end` are
    /// where the curve starts and ends.
    public var bspline: SketchBSpline?
    /// What in the model it is the projection of, where it is one: it is
    /// then put where that lies on the sketch's plane each time the
    /// history is built, and held there (see SketchProjection.swift).
    public var projection: SketchProjection?
    /// What it is a copy of, where a mirror or a pattern made it: it is
    /// then put where that operation says each time the sketch is solved,
    /// and held there (see SketchPattern.swift).
    public var copy: SketchCopy?
    /// Where an equation holds a spline (an "Equation" constraint), the
    /// curve the equation says between the spline's two ends, as a cubic
    /// B-spline: what is drawn, picked and swept in place of the smooth
    /// curve through its points. Laid out by the solver each time the
    /// sketch is solved, and when it is read; never written.
    public var equationCurve: SketchBSpline?

    public init(
        id: Int = -1,
        tag: Int = -1,
        kind: Kind,
        start: SIMD2<Double> = .zero,
        end: SIMD2<Double> = .zero,
        center: SIMD2<Double> = .zero,
        radius: Double = 0,
        startAngle: Double = 0,
        endAngle: Double = 0,
        isConstruction: Bool = false
    ) {
        self.id = id
        self.tag = tag
        self.kind = kind
        self.start = start
        self.end = end
        self.center = center
        self.radius = radius
        self.startAngle = startAngle
        self.endAngle = endAngle
        self.isConstruction = isConstruction
    }

    /// What it is called, in the text and after it in the faces swept from
    /// it (`pad.rim`): the name the text gave it, or for what the app
    /// draws, `e` and its number (`pad.e3`). It is its for good, written
    /// back as it was read.
    public var name: String { givenName ?? "e\(tag)" }

    /// Names a piece may not have: those of the faces a sweep makes besides
    /// its sides, its ends and a binder's face, which a piece's name would
    /// be taken for, and what a sketch's own text names otherwise.
    public static let reservedNames: Set<String> = ["start", "end", Feature.Binder.face, "ORIGIN", "X", "Y", "all"]
}

/// One constraint on a sketch.
public struct SketchConstraint: Identifiable, Hashable, Sendable, Codable {
    /// Position in the sketch's constraint list. It shifts when an earlier
    /// constraint is deleted.
    public var id: Int
    /// FreeCAD's own name for the kind: "Distance", "Horizontal". A string
    /// rather than `SketchConstraintKind`, so a kind an import carried that
    /// Dimensional cannot make is still kept and shown.
    public var type: String
    /// The user's name, empty when unnamed.
    public var name: String
    /// Millimeters, or radians for an angle. See `displayValue` for what to
    /// show.
    public var value: Double
    /// A reference constraint measures rather than drives, so its value is
    /// an output and cannot be set.
    public var isDriving: Bool
    /// What it constrains, in order: up to three curves or points.
    public var elements: [SketchElement]
    /// Where a dimension's number was dragged to, from the middle of what
    /// it measures; nil while it stands where it is put by default. See
    /// `SketchDimensionLayout`.
    public var labelOffset: SIMD2<Double>?
    /// The expression its value was worked out from, when it was typed
    /// after an `=` and is to be kept.
    public var formula: String?
    /// How far over and under its value the part may be made: `30 ± 0.1`.
    /// In the value's own unit, millimeters or radians. The solver takes
    /// no notice of it; a drawing writes it after the size.
    public var tolerance: SizeTolerance?
    /// What an "Equation" holds its curve to.
    public var equation: SketchEquation?
    /// A "Distance" from a point to a line measured across the line, as a
    /// centerline: from the point to where it would be on the far side,
    /// twice how far it is from the line, as the profile of a turned part
    /// is sized. `distance([p, axis], 50, centerline = true)`; Dimensional's
    /// own, not FreeCAD's.
    public var isAcrossCenterline = false

    public init(
        id: Int = -1, type: String, name: String = "", value: Double = 0,
        isDriving: Bool = true, elements: [SketchElement] = []
    ) {
        self.id = id
        self.type = type
        self.name = name
        self.value = value
        self.isDriving = isDriving
        self.elements = elements
    }

    public init(_ spec: SketchConstraintSpec) {
        self.init(type: spec.kind.rawValue, value: spec.value ?? 0, elements: spec.elements)
        isAcrossCenterline = spec.isAcrossCenterline
    }

    /// What to call it in a list. Most constraints go unnamed, so the kind
    /// and its position stand in — counted from one.
    public var title: String {
        name.isEmpty ? "\(type) \(id + 1)" : name
    }

    /// The kind, when it is one Dimensional knows how to make.
    public var kind: SketchConstraintKind? { SketchConstraintKind(rawValue: type) }

    /// Whether it carries a number that can be changed.
    public var isDimensional: Bool { kind?.isDimensional ?? false }

    /// An angle is kept in radians and shown in degrees; everything else is
    /// shown as it is kept.
    public var isAngle: Bool { type == "Angle" }

    public var unit: String { isAngle ? "deg" : "mm" }

    public var displayValue: Double { isAngle ? value * 180 / .pi : value }

    /// The inverse of `displayValue`: what to hand the solver for a value
    /// typed in the unit shown.
    public func datum(fromDisplay value: Double) -> Double {
        isAngle ? value * .pi / 180 : value
    }

    /// Its tolerance in the unit shown: an angle's in degrees.
    public var displayTolerance: SizeTolerance? { tolerance?.scaled(by: isAngle ? 180 / .pi : 1) }

    /// The inverse of `displayTolerance`: what to keep for one typed in the
    /// unit shown.
    public func tolerance(fromDisplay tolerance: SizeTolerance?) -> SizeTolerance? {
        tolerance?.scaled(by: isAngle ? .pi / 180 : 1)
    }
}

/// The equation an "Equation" constraint holds a spline to: what was
/// written, `y = a*x^2 + c` or `2x^2 + y^2 = a`, in the sketch's own x
/// and y, or two in a t that runs along the curve,
/// `x = r*cos(t), y = r*sin(t)`; and its
/// parameters, the other names in it. The solver works the parameters out
/// with the points, so that the spline's ends, and any point put on it,
/// satisfy the equation, and the spline is then the equation's curve
/// between its ends (`SketchGeometry.equationCurve`). On a curve in t each
/// such point has a t of its own the solver works out too, and the curve
/// runs between its ends' (`ends`).
///
/// Read by the kernel (Kernel/src/equation.rs), with the parser the number
/// fields' calculator has: `+ - * / ^`, brackets, `2x`, the constants `pi`
/// and `e`, and sin, cos, tan, their inverses and hyperbolic forms, exp,
/// ln, log10, log2, sqrt, cbrt and abs. It is `y = f(x)`, `x = f(y)`,
/// `x = f(t), y = g(t)` (a comma or a semicolon between), or any other
/// relation between x and y.
public struct SketchEquation: Hashable, Sendable, Codable {
    public struct Parameter: Hashable, Sendable, Codable {
        public var name: String
        /// Where the solver last left it, or where it is held.
        public var value: Double
        /// Held at `value` rather than worked out: written without `var`.
        public var isHeld: Bool

        public init(name: String, value: Double, isHeld: Bool = false) {
            self.name = name
            self.value = value
            self.isHeld = isHeld
        }

        /// Takes what the solver made of it. One held, or that the solver
        /// left where it was, keeps its value to the last figure, however
        /// small: a coefficient of y^8 may be 5e-13. Otherwise what the
        /// solver leaves of nothing, such as -4e-16, is nothing.
        mutating func settle(at solved: Double) {
            guard !isHeld, abs(solved - value) > 1e-9 * abs(value) else { return }
            value = abs(solved) < 1e-12 ? 0 : solved
        }
    }

    /// How it holds the curve.
    public enum Form: String, Codable, Sendable {
        /// `y = f(x)`: the curve runs over x between its ends.
        case graph
        /// `x = f(y)`: it runs over y.
        case sideways
        /// Any other relation between x and y.
        case implicit
        /// `x = f(t), y = g(t)`: it runs over t.
        case parametric
    }

    public var text: String
    /// In the order they are first written.
    public var parameters: [Parameter]
    /// On a curve in t, where along t its start and its end are, as the
    /// parameters are: worked out with the points, or held. Named for the
    /// Inspector, `startT` and `endT`; empty on any other.
    public var ends: [Parameter] = []
    /// Worked out anew from where the curve's points are, at the next
    /// solve, rather than started from `parameters`' values: set when the
    /// equation is given or changed. Never written.
    public var fits = false

    public init(text: String, parameters: [Parameter]) {
        self.text = text
        self.parameters = parameters
    }

    /// Names a parameter may not have: the arguments `equation(…)` takes
    /// of its own.
    public static let reserved: Set<String> = ["name", "reference", "label"]

    /// What the start's and the end's t are called.
    public static let startT = "t at start", endT = "t at end"

    /// `text` read, its parameters those it names, with the values and
    /// holds `previous` had for the same names, and the rest 1 and worked
    /// out, from where the curve is, at the next solve; on a curve in t, so
    /// are where along t its ends are, unless `previous` was one too.
    public init(_ text: String, keeping previous: SketchEquation? = nil) throws {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let (form, names) = try Self.check(text)
        self.text = text
        parameters = names.map { name in
            previous?.parameters.first { $0.name == name } ?? Parameter(name: name, value: 1)
        }
        if form == .parametric {
            ends = previous?.ends.count == 2 ? previous!.ends : Self.unknownEnds
        }
        fits = true
    }

    /// The ends of a curve in t before anything says where along t they are.
    public static let unknownEnds = [Parameter(name: startT, value: 0), Parameter(name: endT, value: 1)]

    /// How `text` holds a curve, and its parameters' names; or why it is
    /// not an equation a curve can follow.
    public static func check(_ text: String) throws -> (form: Form, parameters: [String]) {
        let (form, names) = try Kernel.checkEquation(text)
        if let clash = names.first(where: { reserved.contains($0) }) {
            throw KernelError("A parameter cannot be called \(clash): call it something else.")
        }
        return (Form(rawValue: form) ?? .implicit, names)
    }

    public var form: Form {
        (try? Self.check(text).form) ?? .implicit
    }

    /// The parameter called `name`, by its place.
    public func parameter(_ name: String) -> Int? {
        parameters.firstIndex { $0.name == name }
    }

    /// Changes the parameter, or the end's t, called `name`; false when
    /// there is none.
    mutating func change(_ name: String, _ body: (inout Parameter) -> Void) -> Bool {
        if let index = parameter(name) {
            body(&parameters[index])
        } else if let index = ends.firstIndex(where: { $0.name == name }) {
            body(&ends[index])
        } else {
            return false
        }
        return true
    }

    /// The parameter, or the end's t, called `name`.
    public func named(_ name: String) -> Parameter? {
        parameters.first { $0.name == name } ?? ends.first { $0.name == name }
    }
}

/// One thing in a sketch a constraint can name: a curve, or one of its points.
///
/// Sketch geometry is addressed by position, which is how FreeCAD numbers it,
/// and positions shift when earlier geometry is deleted — so an element held
/// across an edit has to be looked at again (see `SketchSession.refresh`).
public struct SketchElement: Hashable, Sendable, Codable, CustomStringConvertible {
    /// Which part of the geometry: the solver's own numbering.
    public enum Point: Int32, Sendable, Codable, CaseIterable {
        /// The curve itself.
        case curve = 0
        case start = 1
        case end = 2
        case center = 3
        /// One of a B-spline's poles, `index` the pole, counted from 0:
        /// Dimensional's own, not FreeCAD's, which ties a circle to each.
        /// A clamped curve's first and last poles are its start and end,
        /// and are named so.
        case pole = 4
        /// The straight leg of a B-spline's control polygon from pole
        /// `index` to the next, a line like any other: the first and the
        /// last are the curve's tangent at its ends.
        case leg = 5
    }

    /// A position in the sketch, or -1 / -2 for the fixed references below.
    public var geometry: Int
    public var point: Point
    /// Which pole or leg, for those; 0 for anything else.
    public var index: Int = 0

    public init(geometry: Int, point: Point, index: Int = 0) {
        self.geometry = geometry
        self.point = point
        self.index = point == .pole || point == .leg ? index : 0
    }

    public static func pole(_ index: Int, of geometry: Int) -> SketchElement {
        SketchElement(geometry: geometry, point: .pole, index: index)
    }

    public static func leg(_ index: Int, of geometry: Int) -> SketchElement {
        SketchElement(geometry: geometry, point: .leg, index: index)
    }

    private enum CodingKeys: String, CodingKey { case geometry, point, index }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        geometry = try container.decode(Int.self, forKey: .geometry)
        point = try container.decode(Point.self, forKey: .point)
        index = try container.decodeIfPresent(Int.self, forKey: .index) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(geometry, forKey: .geometry)
        try container.encode(point, forKey: .point)
        if index != 0 { try container.encode(index, forKey: .index) }
    }

    /// As the solver takes it.
    var solverForm: [String: Any] {
        var form: [String: Any] = ["g": geometry, "p": Int(point.rawValue)]
        if index != 0 { form["i"] = index }
        return form
    }

    /// FreeCAD's GeoUndef: what an unused reference in a constraint carries.
    public static let noGeometry: Int32 = -2000

    /// The sketch's origin, its root point.
    public static let origin = SketchElement(geometry: -1, point: .start)
    /// The sketch's own X axis, as a line a constraint can name.
    public static let horizontalAxis = SketchElement(geometry: -1, point: .curve)
    /// The sketch's own Y axis.
    public static let verticalAxis = SketchElement(geometry: -2, point: .curve)

    public static func curve(_ geometry: Int) -> SketchElement {
        SketchElement(geometry: geometry, point: .curve)
    }

    /// Whether this names a point rather than a curve: a leg is a line.
    public var isPoint: Bool { point != .curve && point != .leg }

    /// The origin and the two axes: always there, never deletable.
    public var isFixedReference: Bool { geometry < 0 }

    /// What to call it in a list: the kind of piece and its number, counted
    /// from one as FreeCAD counts them, and which of its points.
    public func describe(in geometry: [SketchGeometry]) -> String {
        if isFixedReference { return description.prefix(1).uppercased() + description.dropFirst() }
        let piece = geometry.first { $0.id == self.geometry }
        let name = switch piece?.kind {
        case .line: "Line"
        case .circle: "Circle"
        case .arc: "Arc"
        case .point: "Point"
        case .spline: "Spline"
        case .bspline: "B-spline"
        case .ellipse: "Ellipse"
        case .other, nil: "Geometry"
        }
        let numbered = "\(name) \(self.geometry + 1)"
        switch point {
        case .curve: return numbered
        case .start: return piece?.kind == .point ? numbered : "\(numbered) start"
        case .end: return "\(numbered) end"
        case .center: return "\(numbered) center"
        case .pole: return "\(numbered) pole \(index + 1)"
        case .leg: return "\(numbered) leg \(index + 1)"
        }
    }

    public var description: String {
        switch self {
        case .origin: "origin"
        case .horizontalAxis: "X axis"
        case .verticalAxis: "Y axis"
        default:
            switch point {
            case .curve: "#\(geometry + 1)"
            case .start: "#\(geometry + 1) start"
            case .end: "#\(geometry + 1) end"
            case .center: "#\(geometry + 1) center"
            case .pole: "#\(geometry + 1) pole \(index + 1)"
            case .leg: "#\(geometry + 1) leg \(index + 1)"
            }
        }
    }
}

/// The constraint kinds Dimensional makes, by FreeCAD's own names for them.
public enum SketchConstraintKind: String, CaseIterable, Sendable {
    case coincident = "Coincident"
    case pointOnObject = "PointOnObject"
    case horizontal = "Horizontal"
    case vertical = "Vertical"
    case parallel = "Parallel"
    case perpendicular = "Perpendicular"
    case tangent = "Tangent"
    case equal = "Equal"
    case symmetric = "Symmetric"
    case block = "Block"
    case distance = "Distance"
    case distanceX = "DistanceX"
    case distanceY = "DistanceY"
    case angle = "Angle"
    case radius = "Radius"
    case diameter = "Diameter"
    /// An open spline held to an equation the user writes (see
    /// `SketchEquation`): Dimensional's own, not FreeCAD's.
    case equation = "Equation"

    /// Whether it carries a number.
    public var isDimensional: Bool {
        switch self {
        case .distance, .distanceX, .distanceY, .angle, .radius, .diameter: true
        default: false
        }
    }
}

/// A constraint to add: its kind, what it names, and — for a dimension — the
/// value it holds, in millimeters or, for an angle, radians.
public struct SketchConstraintSpec: Hashable, Sendable {
    public var kind: SketchConstraintKind
    public var first: SketchElement
    public var second: SketchElement?
    public var third: SketchElement?
    public var value: Double?
    /// A distance from a point to a line measured across the line (see
    /// `SketchConstraint.isAcrossCenterline`).
    public var isAcrossCenterline = false

    public init(
        _ kind: SketchConstraintKind,
        _ first: SketchElement,
        _ second: SketchElement? = nil,
        _ third: SketchElement? = nil,
        value: Double? = nil,
        acrossCenterline: Bool = false
    ) {
        self.kind = kind
        self.first = first
        self.second = second
        self.third = third
        self.value = value
        isAcrossCenterline = acrossCenterline
    }

    public var elements: [SketchElement] { [first, second, third].compactMap { $0 } }
}

/// What the solver made of one "Equation" constraint.
public struct SketchEquationFit: Equatable, Sendable {
    /// Its parameters' values, in `SketchEquation.parameters`' order.
    public var values: [Double]
    /// The curve between the spline's ends.
    public var curve: SketchBSpline?
    /// Why the equation could not be read, or its curve laid out.
    public var problem: String?
    /// On a curve in t, where along t its start and its end are.
    public var ends: [Double] = []

    public init(values: [Double], curve: SketchBSpline?, problem: String?, ends: [Double] = []) {
        self.values = values
        self.curve = curve
        self.problem = problem
        self.ends = ends
    }
}

/// What the solver made of a sketch at its last solve.
public struct SketchSolverState: Equatable, Sendable {
    public var degreesOfFreedom: Int
    public var hasConflicts: Bool
    public var hasRedundancies: Bool
    public var hasPartialRedundancies: Bool
    public var hasMalformedConstraints: Bool
    /// Constraint positions, counted from zero.
    public var conflicting: [Int]
    public var redundant: [Int]
    public var partiallyRedundant: [Int]
    public var malformed: [Int]
    /// Constraints the solver has no equivalent for and left out: kinds an
    /// import carried that Dimensional cannot make.
    public var unsupported: [Int] = []
    /// Pieces that can still move, by position.
    public var free: Set<Int> = []
    /// What became of each "Equation" constraint, by position: its
    /// parameters' values, and the curve it says or why there is none.
    public var equations: [Int: SketchEquationFit] = [:]

    public init(
        degreesOfFreedom: Int,
        hasConflicts: Bool = false,
        hasRedundancies: Bool = false,
        hasPartialRedundancies: Bool = false,
        hasMalformedConstraints: Bool = false,
        conflicting: [Int] = [],
        redundant: [Int] = [],
        partiallyRedundant: [Int] = [],
        malformed: [Int] = []
    ) {
        self.degreesOfFreedom = degreesOfFreedom
        self.hasConflicts = hasConflicts
        self.hasRedundancies = hasRedundancies
        self.hasPartialRedundancies = hasPartialRedundancies
        self.hasMalformedConstraints = hasMalformedConstraints
        self.conflicting = conflicting
        self.redundant = redundant
        self.partiallyRedundant = partiallyRedundant
        self.malformed = malformed
    }

    /// The one-word verdict, in FreeCAD's order of precedence: a sketch that
    /// conflicts is reported as conflicting even when it also has freedom
    /// left, because the freedom count of an unsolvable sketch means little.
    public enum Status: Equatable, Sendable {
        case underConstrained(Int)
        case fullyConstrained
        case overConstrained
        case conflicting
        case redundant
        case malformed
    }

    public var status: Status {
        if hasMalformedConstraints { return .malformed }
        if hasConflicts { return .conflicting }
        if degreesOfFreedom < 0 { return .overConstrained }
        if hasRedundancies { return .redundant }
        return degreesOfFreedom == 0 ? .fullyConstrained : .underConstrained(degreesOfFreedom)
    }

    /// Constraints the user should look at: conflicting first, then the
    /// redundant and malformed ones.
    public var flagged: Set<Int> {
        Set(conflicting + redundant + malformed)
    }
}

// MARK: - Geometry

extension SketchGeometry {

    public static func line(
        from start: SIMD2<Double>, to end: SIMD2<Double>, construction: Bool = false
    ) -> Self {
        Self(kind: .line, start: start, end: end, isConstruction: construction)
    }

    public static func circle(
        center: SIMD2<Double>, radius: Double, construction: Bool = false
    ) -> Self {
        Self(kind: .circle, center: center, radius: radius, isConstruction: construction)
    }

    /// An arc counter-clockwise from `startAngle` to `endAngle`, in radians.
    public static func arc(
        center: SIMD2<Double>, radius: Double, from startAngle: Double, to endAngle: Double,
        construction: Bool = false
    ) -> Self {
        Self(
            kind: .arc,
            start: center + SIMD2(cos(startAngle), sin(startAngle)) * radius,
            end: center + SIMD2(cos(endAngle), sin(endAngle)) * radius,
            center: center, radius: radius, startAngle: startAngle, endAngle: endAngle,
            isConstruction: construction
        )
    }

    public static func point(_ at: SIMD2<Double>, construction: Bool = false) -> Self {
        Self(kind: .point, start: at, end: at, isConstruction: construction)
    }

    public static func ellipse(
        center: SIMD2<Double>, majorRadius: Double, minorRadius: Double, rotation: Double,
        construction: Bool = false
    ) -> Self {
        var piece = Self(
            kind: .ellipse, start: center, end: center, center: center, radius: majorRadius,
            startAngle: rotation, isConstruction: construction
        )
        piece.minorRadius = minorRadius
        return piece
    }

    /// The smooth curve through `points`; closed, it carries on from the
    /// last round to the first.
    public static func spline(
        through points: [SIMD2<Double>], closed: Bool = false, construction: Bool = false
    ) -> Self {
        var piece = Self(
            kind: .spline, start: points.first ?? .zero, end: points.last ?? .zero, isConstruction: construction
        )
        piece.points = points
        piece.isClosed = closed
        return piece
    }

    /// A B-spline on `curve`.
    public static func bspline(_ curve: SketchBSpline, construction: Bool = false) -> Self {
        var piece = Self(kind: .bspline, isConstruction: construction)
        piece.bspline = curve
        piece.isClosed = curve.isPeriodic
        if curve.problem == nil {
            piece.start = curve.start
            piece.end = curve.end
        }
        return piece
    }

    /// The points of this piece a constraint can name, in the solver's order.
    public var pointPositions: [SketchElement.Point] {
        switch kind {
        case .line: [.start, .end]
        case .circle: [.center]
        case .arc: [.start, .end, .center]
        case .point: [.start]
        case .spline: isClosed ? [] : [.start, .end]
        // Its ends are its first and last poles only when it is clamped.
        case .bspline: bspline?.isClamped == true ? [.start, .end] : []
        case .ellipse, .other: []
        }
    }

    /// Where one of its points is, or nil when it has no such point.
    public func location(of point: SketchElement.Point) -> SIMD2<Double>? {
        switch (kind, point) {
        case (.line, .start), (.arc, .start), (.point, .start): start
        case (.line, .end), (.arc, .end): end
        case (.spline, .start) where !isClosed: start
        case (.spline, .end) where !isClosed: end
        case (.bspline, .start) where bspline?.isClamped == true: start
        case (.bspline, .end) where bspline?.isClamped == true: end
        case (.circle, .center), (.arc, .center): center
        default: nil
        }
    }

    /// Where the point an element of this piece names is, a B-spline's
    /// pole among them, or nil when it has no such point.
    public func location(of element: SketchElement) -> SIMD2<Double>? {
        guard element.point == .pole else { return location(of: element.point) }
        guard kind == .bspline, let poles = bspline?.poles, poles.indices.contains(element.index) else { return nil }
        return poles[element.index]
    }

    /// The poles of a B-spline that a constraint names as poles: all but a
    /// clamped curve's first and last, which are its start and end.
    public var poleElements: [SketchElement] {
        guard kind == .bspline, copy == nil, projection == nil, let curve = bspline else { return [] }
        let poles = curve.poles.indices
        let named = curve.isClamped ? Array(poles.dropFirst().dropLast()) : Array(poles)
        return named.map { .pole($0, of: id) }
    }

    /// Every point of this piece a constraint can name: its ends and
    /// center, then a B-spline's poles.
    public var pointElements: [SketchElement] {
        pointPositions.map { SketchElement(geometry: id, point: $0) } + poleElements
    }

    /// The legs of a B-spline's control polygon, each from a pole to the
    /// next, and on a periodic one from the last back to the first.
    public var legElements: [SketchElement] {
        guard kind == .bspline, copy == nil, projection == nil, let curve = bspline, curve.poles.count >= 2 else {
            return []
        }
        let count = curve.isPeriodic ? curve.poles.count : curve.poles.count - 1
        return (0..<count).map { .leg($0, of: id) }
    }

    /// A B-spline's leg `index`, from its pole to the next.
    public func leg(_ index: Int) -> (start: SIMD2<Double>, end: SIMD2<Double>)? {
        guard kind == .bspline, let poles = bspline?.poles, poles.count >= 2, index >= 0 else { return nil }
        let periodic = bspline?.isPeriodic == true
        guard index < (periodic ? poles.count : poles.count - 1) else { return nil }
        return (poles[index], poles[(index + 1) % poles.count])
    }

    /// The elements naming the two poles a leg joins, as a constraint names
    /// them: a clamped curve's first and last as its start and end.
    public func legEnds(_ index: Int) -> (SketchElement, SketchElement)? {
        guard leg(index) != nil, let curve = bspline else { return nil }
        let count = curve.poles.count
        func named(_ pole: Int) -> SketchElement {
            if curve.isClamped, pole == 0 { return SketchElement(geometry: id, point: .start) }
            if curve.isClamped, pole == count - 1 { return SketchElement(geometry: id, point: .end) }
            return .pole(pole, of: id)
        }
        return (named(index), named((index + 1) % count))
    }

    /// The points a spline goes through, or a B-spline's poles: what is
    /// dragged to reshape it.
    public var handles: [SIMD2<Double>] {
        kind == .bspline ? bspline?.poles ?? [] : points
    }

    /// The points a spline goes through, or a B-spline's poles, that no
    /// constraint can name — all but a curve's two ends where they are
    /// points of it — by their place among its `handles`. They are moved by
    /// hand.
    public var loosePoints: [Int] {
        switch kind {
        case .spline:
            return isClosed ? Array(points.indices) : Array(points.indices.dropFirst().dropLast())
        case .bspline:
            let poles = bspline?.poles.indices ?? 0..<0
            return bspline?.isClamped == true ? Array(poles.dropFirst().dropLast()) : Array(poles)
        default:
            return []
        }
    }

    /// The arc's sweep, counter-clockwise from start to end, in (0, 2π].
    public var sweep: Double {
        SketchAngles.counterClockwise(from: startAngle, to: endAngle)
    }

    /// Whether a direction from the center falls within the arc's sweep.
    public func arcContains(angle: Double) -> Bool {
        SketchAngles.counterClockwise(from: startAngle, to: angle) <= sweep + 1e-9
    }

    /// The point on the curve nearest `point` — what a snap onto the curve
    /// lands on, and what a click is measured against.
    public func nearestPoint(to point: SIMD2<Double>) -> SIMD2<Double> {
        switch kind {
        case .line:
            let along = end - start
            let lengthSquared = simd_length_squared(along)
            guard lengthSquared > 1e-12 else { return start }
            // Clamped, so it is the segment and not the infinite line it lies
            // on.
            let t = max(0, min(1, simd_dot(point - start, along) / lengthSquared))
            return start + along * t
        case .circle, .arc:
            let offset = point - center
            let length = simd_length(offset)
            let direction = length > 1e-12 ? offset / length : SIMD2(1, 0)
            let onCircle = center + direction * radius
            guard kind == .arc else { return onCircle }
            if arcContains(angle: atan2(direction.y, direction.x)) {
                return onCircle
            }
            // Past either end, the nearest point is that end.
            return simd_distance(point, start) < simd_distance(point, end) ? start : end
        case .spline, .bspline, .ellipse:
            var best = start
            var least = Double.infinity
            let along = polyline()
            for (a, b) in zip(along, along.dropFirst()) {
                let step = b - a
                let lengthSquared = simd_length_squared(step)
                let t = lengthSquared > 1e-18 ? max(0, min(1, simd_dot(point - a, step) / lengthSquared)) : 0
                let candidate = a + step * t
                let distance = simd_distance_squared(candidate, point)
                if distance < least { (best, least) = (candidate, distance) }
            }
            return best
        case .point, .other:
            return start
        }
    }

    /// How far a point in the sketch is from this piece — what deciding
    /// whether a click meant it comes down to.
    public func distance(to point: SIMD2<Double>) -> Double {
        simd_distance(point, nearestPoint(to: point))
    }

    /// The curve as a polyline, for drawing and for the highlight. A line is
    /// its two ends; a circle and an arc are chords fine enough that the eye
    /// reads a curve.
    public func polyline(segmentsPerTurn: Int = 96) -> [SIMD2<Double>] {
        switch kind {
        case .line:
            return [start, end]
        case .circle:
            return (0...segmentsPerTurn).map { step in
                let angle = Double(step) / Double(segmentsPerTurn) * 2 * .pi
                return center + SIMD2(cos(angle), sin(angle)) * radius
            }
        case .arc:
            let steps = max(2, Int((sweep / (2 * .pi) * Double(segmentsPerTurn)).rounded(.up)))
            return (0...steps).map { step in
                let angle = startAngle + sweep * Double(step) / Double(steps)
                return center + SIMD2(cos(angle), sin(angle)) * radius
            }
        case .spline:
            if let equationCurve { return equationCurve.polyline() }
            return Kernel.splinePolyline(through: points, closed: isClosed)
        case .bspline:
            return bspline?.polyline() ?? [start]
        case .ellipse:
            let (along, across) = (SIMD2(cos(startAngle), sin(startAngle)), SIMD2(-sin(startAngle), cos(startAngle)))
            return (0...segmentsPerTurn).map { step in
                let angle = Double(step) / Double(segmentsPerTurn) * 2 * .pi
                return center + along * (radius * cos(angle)) + across * (minorRadius * sin(angle))
            }
        case .point, .other:
            return [start]
        }
    }

    /// The middle of a line, which is where a label or a constraint glyph
    /// about it goes; the middle of an arc's sweep; a circle's rightmost point.
    public var labelAnchor: SIMD2<Double> {
        switch kind {
        case .line: (start + end) / 2
        case .arc:
            center + SIMD2(cos(startAngle + sweep / 2), sin(startAngle + sweep / 2)) * radius
        case .circle: center + SIMD2(cos(.pi / 4), sin(.pi / 4)) * radius
        case .spline, .bspline:
            { let along = polyline(); return along.isEmpty ? start : along[along.count / 2] }()
        case .ellipse: center + SIMD2(cos(startAngle), sin(startAngle)) * radius
        case .point, .other: start
        }
    }
}

/// Angle arithmetic for arcs.
public enum SketchAngles {
    /// The counter-clockwise turn from one direction to another, in (0, 2π]:
    /// a full turn rather than zero when the two coincide, which is what an
    /// arc from an angle back to itself would be.
    public static func counterClockwise(from start: Double, to end: Double) -> Double {
        var turn = (end - start).truncatingRemainder(dividingBy: 2 * .pi)
        if turn <= 0 { turn += 2 * .pi }
        return turn
    }

    /// The angle of `point` as seen from `center`.
    public static func angle(of point: SIMD2<Double>, from center: SIMD2<Double>) -> Double {
        atan2(point.y - center.y, point.x - center.x)
    }

    /// Tracks a sweep as the pointer moves round a center.
    ///
    /// Each new direction is read as the turn from `start` closest to the
    /// sweep so far, so the sweep grows continuously past a half turn and runs
    /// negative for a clockwise sweep — which a single angle cannot tell
    /// apart, since 270° counterclockwise and 90° clockwise end at the same
    /// place.
    public static func unwrappedSweep(previous: Double, start: Double, current: Double) -> Double {
        var turn = (current - start).truncatingRemainder(dividingBy: 2 * .pi)
        // The representative of the turn nearest the previous sweep.
        let steps = ((previous - turn) / (2 * .pi)).rounded()
        turn += steps * 2 * .pi
        return turn
    }
}

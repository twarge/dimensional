// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// Changing a sketch, and solving it.
//
// Geometry and constraints are addressed by position, as FreeCAD addresses
// them, so everything that changes a sketch goes through here: the positions
// are renumbered, the constraints that named a deleted piece go with it, and
// the ones that named a later piece follow it down.

/// A point being dragged: where the solver should start it from.
public struct SketchMove: Hashable, Sendable {
    public var element: SketchElement
    public var to: SIMD2<Double>

    public init(_ element: SketchElement, to: SIMD2<Double>) {
        self.element = element
        self.to = to
    }
}

extension Feature.Sketch {
    // MARK: Changing

    /// Adds a piece and returns its position. A piece with no tag yet takes
    /// the next one.
    @discardableResult
    public mutating func add(_ piece: SketchGeometry) -> Int {
        var piece = piece
        piece.id = geometry.count
        if piece.tag < 0 { piece.tag = nextTag }
        nextTag = max(nextTag, piece.tag + 1)
        geometry.append(piece)
        return piece.id
    }

    public mutating func add(_ constraint: SketchConstraint) {
        var constraint = constraint
        constraint.id = constraints.count
        constraints.append(constraint)
    }

    public mutating func add(_ specs: [SketchConstraintSpec]) {
        for spec in specs { add(SketchConstraint(spec)) }
    }

    /// Removes pieces, and every constraint that names one of them. A copy
    /// removed without its source is a repeat skipped from then on (see
    /// SketchPattern.swift); the copies of what is removed go with it, and
    /// so does an operation left with nothing to repeat or to be measured
    /// from.
    public mutating func removeGeometry(_ positions: [Int]) {
        removeGeometry(positions, tidying: true)
        forgetBrokenShapes()
    }

    /// Removes pieces, and every constraint that names one of them, and,
    /// `tidying`, what the operations made of them. A tool that takes a
    /// piece out to put it back under the same tag, as trimming does, leaves
    /// that to the next solve, so its copies keep their tags.
    mutating func removeGeometry(_ positions: [Int], tidying: Bool) {
        let gone = Set(positions).filter { geometry.indices.contains($0) }
        guard !gone.isEmpty else { return }
        if tidying, !patterns.isEmpty { forgetCopies(gone) }
        // How far each surviving position moves down.
        var shift = [Int](repeating: 0, count: geometry.count)
        var removed = 0
        for position in geometry.indices {
            if gone.contains(position) { removed += 1 }
            shift[position] = removed
        }
        geometry = geometry.filter { !gone.contains($0.id) }
        for index in geometry.indices { geometry[index].id = index }

        constraints = constraints.compactMap { constraint in
            guard !constraint.elements.contains(where: { gone.contains($0.geometry) }) else { return nil }
            var constraint = constraint
            constraint.elements = constraint.elements.map { element in
                guard element.geometry >= 0 else { return element }
                return SketchElement(geometry: element.geometry - shift[element.geometry], point: element.point)
            }
            return constraint
        }
        for index in constraints.indices { constraints[index].id = index }
        forgetEquationCurves()
        guard tidying, !patterns.isEmpty else { return }
        // An operation whose pieces were all deleted goes, even one of the
        // whole sketch: what was mirrored is gone.
        let positions = positionsByTag()
        let emptied = Set(patterns.indices.filter { sources(of: $0, positions: positions).isEmpty }.map { patterns[$0].id })
        patterns.removeAll { emptied.contains($0.id) }
        tidyPatterns()
    }

    public mutating func removeConstraints(_ positions: [Int]) {
        let gone = Set(positions)
        constraints = constraints.filter { !gone.contains($0.id) }
        for index in constraints.indices { constraints[index].id = index }
        forgetEquationCurves()
        forgetBrokenShapes()
    }

    /// Lets go of the curve an equation laid out for a spline that no
    /// equation holds now: it is the curve through its points again.
    mutating func forgetEquationCurves() {
        let held = Set(constraints.filter { $0.kind == .equation }.compactMap { $0.elements.first?.geometry })
        for index in geometry.indices
        where geometry[index].equationCurve != nil && geometry[index].copy == nil && !held.contains(index) {
            geometry[index].equationCurve = nil
        }
    }

    /// Makes a piece construction geometry, or part of the profile again.
    /// A copy is whatever its source is, so it is left alone; what a mirror
    /// of the whole sketch repeats changes with it.
    public mutating func setConstruction(_ construction: Bool, geometry position: Int) {
        guard geometry.indices.contains(position), geometry[position].copy == nil else { return }
        geometry[position].isConstruction = construction
        tidyPatterns()
    }

    /// Puts one of the points a spline goes through, or one of a
    /// B-spline's poles, somewhere else. The sketch is not solved again
    /// here.
    public mutating func moveSplinePoint(_ index: Int, of position: Int, to point: SIMD2<Double>) {
        guard geometry.indices.contains(position), geometry[position].handles.indices.contains(index) else { return }
        switch geometry[position].kind {
        case .spline:
            var point = point
            // On an equation's curve, a point between its ends slides along
            // it: where it is does not change the curve.
            if let curve = geometry[position].equationCurve, index > 0, index < geometry[position].points.count - 1 {
                var along = geometry[position]
                along.kind = .bspline
                along.bspline = curve
                point = along.nearestPoint(to: point)
            }
            geometry[position].points[index] = point
            if index == 0 { geometry[position].start = point }
            if index == geometry[position].points.count - 1 { geometry[position].end = point }
        case .bspline:
            guard var curve = geometry[position].bspline else { return }
            curve.poles[index] = point
            geometry[position].bspline = curve
            if curve.problem == nil {
                geometry[position].start = curve.start
                geometry[position].end = curve.end
            }
        default:
            break
        }
    }

    /// The weight of a B-spline's pole, above 0: more draws the curve
    /// towards it. The sketch is not solved again here.
    public mutating func setWeight(_ weight: Double, pole index: Int, of position: Int) throws {
        guard geometry.indices.contains(position), var curve = geometry[position].bspline,
              curve.weights.indices.contains(index) else { return }
        guard weight > 0, weight.isFinite else { throw KernelError("A pole's weight is more than 0.") }
        curve.weights[index] = weight
        geometry[position].bspline = curve
        if curve.problem == nil {
            geometry[position].start = curve.start
            geometry[position].end = curve.end
        }
    }

    /// Gives a B-spline with evenly spaced knots another degree, its knots
    /// spaced evenly again for it: a curve of degree 1 is its control
    /// polygon, and each degree more draws it more smoothly past its poles.
    /// The sketch is not solved again here.
    public mutating func setDegree(_ degree: Int, of position: Int) throws {
        guard geometry.indices.contains(position), let curve = geometry[position].bspline,
              curve.degree != degree else { return }
        guard curve.hasUniformKnots else {
            throw KernelError("Its knots are not evenly spaced, so its degree is kept.")
        }
        let changed = SketchBSpline.uniform(
            poles: curve.poles, degree: degree, weights: curve.weights, periodic: curve.isPeriodic
        )
        if let problem = changed.problem { throw KernelError(problem) }
        geometry[position].bspline = changed
        geometry[position].start = changed.start
        geometry[position].end = changed.end
    }

    /// Changes a dimension. The sketch is not solved again here.
    public mutating func setValue(_ value: Double, constraint position: Int) {
        guard constraints.indices.contains(position) else { return }
        constraints[position].value = value
    }

    public mutating func setDriving(_ driving: Bool, constraint position: Int) {
        guard constraints.indices.contains(position) else { return }
        constraints[position].isDriving = driving
    }

    // MARK: Solving

    /// Where the constraints put the geometry, and what the solver made of
    /// them. The geometry comes back unmoved when they cannot all hold.
    ///
    /// `analyze` counts the freedom left, which costs more than the solve
    /// itself; a drag leaves it out until the pointer is let go.
    ///
    /// A copy a mirror or a pattern made is held where it is while the rest
    /// is solved, then put where its source now says, and the sketch solved
    /// once more round it where something is constrained to a copy.
    public func solved(
        moving moves: [SketchMove] = [], analyze: Bool = true
    ) throws -> (geometry: [SketchGeometry], state: SketchSolverState) {
        let moves = forwarded(moves)
        var (current, state) = try solving(geometry, moving: moves, analyze: analyze)
        if !state.hasConflicts {
            var moved: Bool
            (current, moved) = placingCopies(current)
            let tied = Set(geometry.indices.filter { geometry[$0].copy != nil })
            let constrainedToCopy = constraints.contains { $0.elements.contains { tied.contains($0.geometry) } }
            var passes = 0
            while moved, constrainedToCopy, passes < 3 {
                let (again, settled) = try solving(current, moving: moves, analyze: analyze)
                guard !settled.hasConflicts else { break }
                state = settled
                (current, moved) = placingCopies(again)
                passes += 1
            }
        }
        state.free.formUnion(freeCopies(given: state.free))
        return (current, state)
    }

    /// Hands `geometry`, in place of the sketch's own, to the solver with
    /// the sketch's constraints.
    private func solving(
        _ geometry: [SketchGeometry], moving moves: [SketchMove], analyze: Bool
    ) throws -> (geometry: [SketchGeometry], state: SketchSolverState) {
        // A projection is held where the model puts it, as though fixed,
        // without a constraint of its own to be taken off; a copy is held
        // where its operation put it.
        let blocked = Set(constraints.filter { $0.kind == .block }.compactMap { $0.elements.first?.geometry })
        let held = geometry.indices
            .filter { (geometry[$0].projection != nil || geometry[$0].copy != nil) && !blocked.contains($0) }
            .map { SketchConstraint(type: SketchConstraintKind.block.rawValue, elements: [.curve($0)]) }
        let problem: [String: Any] = [
            "geometry": geometry.map(\.solverForm),
            "constraints": (constraints + held).map(\.solverForm),
            "moves": moves.map { move in
                var form = move.element.solverForm
                form["to"] = move.to.array
                return form
            },
            "analyze": analyze,
        ]
        let data = try Kernel.solveSketch(json: Kernel.encode(problem))
        let solution = try JSONDecoder().decode(Solution.self, from: data)
        guard solution.geometry.count == geometry.count else {
            throw KernelError("The solver answered about a different sketch.")
        }
        var moved = zip(geometry, solution.geometry).map { piece, solved in solved.applied(to: piece) }
        var state = SketchSolverState(
            degreesOfFreedom: solution.dof ?? solution.free.count,
            hasConflicts: !solution.converged,
            conflicting: solution.conflicting.filter { $0 < constraints.count }
        )
        state.unsupported = solution.unsupported
        state.free = Set(solution.free)
        state.equations = equationFits(solution.equations ?? [])
        laidOut(&moved, state.equations)
        return (moved, state)
    }

    /// The solver's account of each "Equation" constraint, by position.
    private func equationFits(_ fitted: [Solution.Fitted]) -> [Int: SketchEquationFit] {
        var fits = [Int: SketchEquationFit]()
        for fit in fitted where constraints.indices.contains(fit.constraint) {
            fits[fit.constraint] = SketchEquationFit(
                values: fit.values, curve: fit.shape?.curve, problem: fit.problem, ends: fit.ends ?? []
            )
        }
        return fits
    }

    /// Each spline an equation holds given the curve the equation says,
    /// and the rest none. A copy keeps the moved curve of its source,
    /// which the operation gave it.
    private func laidOut(_ pieces: inout [SketchGeometry], _ fits: [Int: SketchEquationFit]) {
        for index in pieces.indices where pieces[index].equationCurve != nil && pieces[index].copy == nil {
            pieces[index].equationCurve = nil
        }
        for (position, fit) in fits {
            guard let curve = constraints[position].elements.first?.geometry, pieces.indices.contains(curve),
                  pieces[curve].kind == .spline else { continue }
            pieces[curve].equationCurve = fit.curve
        }
    }

    /// Takes in what a solve made of the sketch: where the geometry went,
    /// and the values it gave each equation's parameters.
    mutating func adopt(_ moved: [SketchGeometry], _ state: SketchSolverState) {
        geometry = moved
        for (position, fit) in state.equations where constraints.indices.contains(position) {
            guard var equation = constraints[position].equation, fit.values.count == equation.parameters.count
            else { continue }
            for index in equation.parameters.indices where fit.values[index].isFinite {
                equation.parameters[index].settle(at: fit.values[index])
            }
            if equation.ends.count == 2, fit.ends.count == 2, fit.ends.allSatisfy(\.isFinite) {
                for index in 0..<2 { equation.ends[index].settle(at: fit.ends[index]) }
            }
            equation.fits = false
            constraints[position].equation = equation
        }
    }

    /// Lays out the curves the sketch's equations say between where the
    /// splines' ends are, with the parameters where they are, solving
    /// nothing: what a sketch read from text is drawn and swept with.
    public mutating func formEquations() {
        guard constraints.contains(where: { $0.kind == .equation }) else {
            forgetEquationCurves()
            return
        }
        let problem: [String: Any] = [
            "geometry": geometry.map(\.solverForm),
            "constraints": constraints.map(\.solverForm),
            "shapes_only": true,
        ]
        guard let data = try? Kernel.solveSketch(json: Kernel.encode(problem)),
              let solution = try? JSONDecoder().decode(Solution.self, from: data) else { return }
        laidOut(&geometry, equationFits(solution.equations ?? []))
    }

    /// Solves in place. Returns what the solver said; the geometry only moves
    /// when the constraints hold. The copies are brought in line with the
    /// operations first: made for a piece drawn since, taken away for one
    /// deleted.
    @discardableResult
    public mutating func solve(moving moves: [SketchMove] = [], analyze: Bool = true) throws -> SketchSolverState {
        tidyPatterns()
        forgetBrokenShapes()
        let (moved, state) = try solved(moving: moves, analyze: analyze)
        if !state.hasConflicts {
            adopt(moved, state)
            // A fill's copies are those that fit where its outline and what
            // it repeats now are.
            if patterns.contains(where: { $0.fill != nil }) { tidyPatterns() }
        }
        return state
    }

    // MARK: Edits that solve

    /// Why a change to a sketch was not made.
    public enum Refusal: LocalizedError, Equatable {
        case conflicting
        case redundant
        case unreachable

        public var errorDescription: String? {
            switch self {
            case .conflicting: "That conflicts with constraints the sketch already has."
            case .redundant: "The sketch already holds that; the constraint would add nothing."
            case .unreachable: "The sketch cannot take that value with its other constraints."
            }
        }
    }

    /// Adds constraints and solves, or throws and leaves the sketch as it
    /// was: when they fight what is there, and when they take no freedom
    /// away, which means the sketch held them already.
    public mutating func constrain(_ specs: [SketchConstraintSpec]) throws {
        guard !specs.isEmpty else { return }
        let before = try solved().state
        var trial = self
        trial.add(specs)
        let after = try trial.solve()
        guard !after.hasConflicts else { throw Refusal.conflicting }
        guard after.degreesOfFreedom < before.degreesOfFreedom else { throw Refusal.redundant }
        self = trial
    }

    /// Adds what a drawing tool made: the pieces, the constraints that make
    /// them one shape, and whichever of the constraints the pointer implied
    /// the sketch will take.
    public mutating func draw(_ plan: SketchDrawPlan) throws {
        var trial = self
        let first = trial.geometry.count
        for piece in plan.geometry { trial.add(piece) }
        trial.add(plan.constraints)
        if let kind = plan.shape { trial.remember(kind, at: first..<trial.geometry.count) }
        guard try !trial.solve(analyze: false).hasConflicts else { throw Refusal.conflicting }
        for spec in plan.autoConstraints where spec.elements.allSatisfy({ trial.geometry.stillNames($0) }) {
            try? trial.constrain([spec])
        }
        self = trial
    }

    /// The "Equation" constraint that holds the spline at `curve`, by
    /// position.
    public func equationConstraint(on curve: Int) -> Int? {
        constraints.firstIndex { $0.kind == .equation && $0.elements.first?.geometry == curve }
    }

    /// Why an equation was not given to a curve.
    public enum EquationRefusal: LocalizedError, Equatable {
        case notASpline
        case controlsConstrained
        case notLaidOut(String)
        /// The parameter named is fixed by the curve's points already.
        case fixedAlready(String)

        public var errorDescription: String? {
            switch self {
            case .notASpline: "An equation holds an open spline drawn in this sketch."
            case .controlsConstrained:
                "An equation says the whole curve, so its poles and legs cannot be held as well: take their constraints off first."
            case let .notLaidOut(why): why
            case let .fixedAlready(name): "The curve's points fix \(name) already: holding it would add nothing."
            }
        }
    }

    /// Holds the open spline at `curve` to the equation `text`, in place
    /// of the one it follows if it follows one, and solves. A parameter
    /// the old equation also had keeps its value and whether it is held;
    /// the rest start from those that bring the equation nearest the
    /// spline's points as they are. Throws, and leaves the sketch as it
    /// was, when `text` is not an equation, the sketch's other constraints
    /// fight it, or the curve it says cannot be laid out between the
    /// spline's ends.
    public mutating func setEquation(_ text: String, on curve: Int) throws {
        guard var piece = geometry.piece(at: curve), piece.kind == .spline || piece.kind == .bspline, !piece.isClosed,
              piece.copy == nil, piece.projection == nil else { throw EquationRefusal.notASpline }
        var trial = self
        // A B-spline drawn with the Spline tool, open on its end poles,
        // becomes the spline through points along it, its ends where they
        // were: the equation says the curve between them.
        if piece.kind == .bspline {
            guard let curve = piece.bspline, curve.isClamped, curve.problem == nil else { throw EquationRefusal.notASpline }
            if constraints.contains(where: { $0.elements.contains { $0.geometry == piece.id && ($0.point == .pole || $0.point == .leg) } }) {
                throw EquationRefusal.controlsConstrained
            }
            let count = max(3, curve.poles.count)
            let range = curve.domain
            let along = (0..<count).map { step in
                curve.point(at: range.lowerBound + (range.upperBound - range.lowerBound) * Double(step) / Double(count - 1))
            }
            piece = SketchGeometry.spline(through: along, construction: piece.isConstruction).keeping(piece)
            guard let index = trial.geometry.firstIndex(where: { $0.id == piece.id }) else { throw EquationRefusal.notASpline }
            trial.geometry[index] = piece
        }
        let position: Int
        if let held = equationConstraint(on: curve) {
            position = held
            trial.constraints[held].equation = try SketchEquation(text, keeping: constraints[held].equation)
        } else {
            var constraint = SketchConstraint(type: SketchConstraintKind.equation.rawValue, elements: [.curve(curve)])
            constraint.equation = try SketchEquation(text)
            position = constraints.count
            trial.add(constraint)
        }
        let state = try trial.solve()
        guard !state.hasConflicts else { throw Refusal.conflicting }
        if let why = state.equations[position]?.problem { throw EquationRefusal.notLaidOut(why) }
        self = trial
    }

    /// Holds a parameter of the equation at `position` at `value`, or
    /// where along t one of its curve's ends is (named as
    /// `SketchEquation.ends` are), or, given nil, has the solver work it
    /// out again; and solves. Throws, and leaves the sketch alone, when the
    /// sketch cannot take it, or when what fixes the curve fixes the
    /// parameter already, as a constraint that would add nothing is
    /// refused.
    public mutating func holdParameter(_ name: String, at value: Double?, constraint position: Int) throws {
        guard constraints.indices.contains(position), var equation = constraints[position].equation,
              let wasHeld = equation.named(name)?.isHeld else { return }
        _ = equation.change(name) { parameter in
            parameter.isHeld = value != nil
            if let value { parameter.value = value }
        }
        let before = value != nil && !wasHeld ? try solved().state : nil
        var trial = self
        trial.constraints[position].equation = equation
        let after = try trial.solve()
        guard !after.hasConflicts else { throw Refusal.unreachable }
        if let before, after.degreesOfFreedom >= before.degreesOfFreedom { throw EquationRefusal.fixedAlready(name) }
        self = trial
    }

    /// Puts a dimension's number somewhere, as an offset from the middle
    /// of what it measures; nil puts it back where it stands by default.
    /// Nothing the solver sees changes.
    public mutating func setLabelOffset(_ offset: SIMD2<Double>?, constraint position: Int) {
        guard let index = constraints.firstIndex(where: { $0.id == position }) else { return }
        constraints[index].labelOffset = offset
    }

    /// The lengths from position `first` on that have no place yet, put
    /// off the part (`SketchDimensionLayout.offPart`), each clear of the
    /// ones before it. For a view where a point on screen covers
    /// `unitsPerPoint` of the sketch.
    public mutating func placeOffPart(from first: Int, unitsPerPoint: Double) {
        for index in constraints.indices where index >= first && constraints[index].labelOffset == nil {
            constraints[index].labelOffset = SketchDimensionLayout.offPart(
                constraints[index], in: geometry, among: constraints, unitsPerPoint: unitsPerPoint
            )
        }
    }

    /// Keeps, or with nil forgets, how far over and under its value a
    /// dimension may be made, in the value's own unit. Nothing the solver
    /// sees changes.
    public mutating func setTolerance(_ tolerance: SizeTolerance?, constraint position: Int) {
        guard let index = constraints.firstIndex(where: { $0.id == position }) else { return }
        constraints[index].tolerance = tolerance
    }

    /// Keeps, or with nil forgets, the expression a dimension's value was
    /// worked out from.
    public mutating func setFormula(_ formula: String?, constraint position: Int) {
        guard let index = constraints.firstIndex(where: { $0.id == position }) else { return }
        constraints[index].formula = formula
    }

    /// Changes a dimension and solves, or throws and leaves the sketch alone.
    public mutating func setDatum(_ value: Double, constraint position: Int) throws {
        var trial = self
        trial.setValue(value, constraint: position)
        guard try !trial.solve(analyze: false).hasConflicts else { throw Refusal.unreachable }
        self = trial
    }

    /// The solver's answer, as Kernel/src/solve.rs writes it.
    private struct Solution: Decodable {
        struct Piece: Decodable {
            var t: String
            var a: SIMD2<Double>?
            var b: SIMD2<Double>?
            var c: SIMD2<Double>?
            var p: Position?
            var r: Double?
            var start: Double?
            var end: Double?
            /// A B-spline's weights.
            var w: [Double]?

            func applied(to piece: SketchGeometry) -> SketchGeometry {
                var piece = piece
                switch (piece.kind, t) {
                case (.line, "line"):
                    piece.start = a ?? piece.start
                    piece.end = b ?? piece.end
                case (.circle, "circle"):
                    piece.center = c ?? piece.center
                    piece.radius = r ?? piece.radius
                case (.arc, "arc"):
                    guard let c, let r, let start, let end else { break }
                    piece.center = c
                    piece.radius = r
                    piece.startAngle = start
                    piece.endAngle = end
                    piece.start = c + SIMD2(cos(start), sin(start)) * r
                    piece.end = c + SIMD2(cos(end), sin(end)) * r
                case (.point, "point"):
                    piece.start = p?.one ?? piece.start
                    piece.end = piece.start
                case (.spline, "spline"):
                    guard let moved = p?.many, moved.count == piece.points.count else { break }
                    piece.points = moved
                    piece.start = moved.first ?? piece.start
                    piece.end = moved.last ?? piece.end
                case (.bspline, "bspline"):
                    guard var curve = piece.bspline, let moved = p?.many, moved.count == curve.poles.count else { break }
                    curve.poles = moved
                    if let w, w.count == curve.weights.count { curve.weights = w }
                    piece = .bspline(curve, construction: piece.isConstruction).keeping(piece)
                default:
                    break
                }
                return piece
            }
        }

        /// A point's position, or a spline's points: both are `p`.
        enum Position: Decodable {
            case one(SIMD2<Double>)
            case many([SIMD2<Double>])

            init(from decoder: Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let rows = try? container.decode([[Double]].self) {
                    self = .many(rows.map { SIMD2($0.first ?? 0, $0.dropFirst().first ?? 0) })
                } else {
                    self = .one(try container.decode(SIMD2<Double>.self))
                }
            }

            var one: SIMD2<Double>? { if case let .one(value) = self { value } else { nil } }
            var many: [SIMD2<Double>]? { if case let .many(value) = self { value } else { nil } }
        }

        var geometry: [Piece]
        var converged: Bool
        var dof: Int?
        var conflicting: [Int]
        var unsupported: [Int]
        var free: [Int]
        var equations: [Fitted]?

        /// An "Equation" constraint, after the solve.
        struct Fitted: Decodable {
            var constraint: Int
            var values: [Double]
            var shape: Shape?
            var problem: String?
            var ends: [Double]?
        }

        /// The curve an equation says, as a B-spline.
        struct Shape: Decodable {
            var degree: Int
            var poles: [SIMD2<Double>]
            var knots: [Double]
            var mults: [Int]

            var curve: SketchBSpline? {
                let curve = SketchBSpline(degree: degree, poles: poles, knots: knots, multiplicities: mults)
                return curve.problem == nil ? curve : nil
            }
        }
    }
}

extension SketchGeometry {
    var solverForm: [String: Any] {
        switch kind {
        case .line: ["t": "line", "a": start.array, "b": end.array]
        case .circle: ["t": "circle", "c": center.array, "r": radius]
        case .arc: ["t": "arc", "c": center.array, "r": radius, "start": startAngle, "end": startAngle + sweep]
        case .point: ["t": "point", "p": start.array]
        case .spline: ["t": "spline", "p": points.map(\.array), "closed": isClosed]
        case .bspline:
            if let bspline, bspline.problem == nil {
                [
                    "t": "bspline", "p": bspline.poles.map(\.array), "w": bspline.weights, "degree": bspline.degree,
                    "knots": bspline.knots, "mults": bspline.multiplicities, "periodic": bspline.isPeriodic,
                ]
            } else {
                ["t": "other"]
            }
        case .ellipse, .other: ["t": "other"]
        }
    }

    /// This piece's place in its sketch, its tag, its name and whether it
    /// guides rather than joins the profile, taken from `other`.
    func keeping(_ other: SketchGeometry) -> SketchGeometry {
        var piece = self
        piece.id = other.id
        piece.tag = other.tag
        piece.givenName = other.givenName
        piece.isConstruction = other.isConstruction
        return piece
    }
}

extension SketchConstraint {
    var solverForm: [String: Any] {
        var form: [String: Any] = ["kind": type, "driving": isDriving]
        for (key, element) in zip(["first", "second", "third"], elements) {
            form[key] = element.solverForm
        }
        if elements.isEmpty { form["first"] = ["g": Int(SketchElement.noGeometry), "p": 0] }
        // A dimension's value, or what an internal alignment carries: which
        // pole or knot of its curve.
        if isDimensional || kind == nil { form["value"] = value }
        if isAcrossCenterline { form["centerline"] = true }
        if let equation {
            form["equation"] = [
                "text": equation.text,
                "params": equation.parameters.map { ["name": $0.name, "value": $0.value, "held": $0.isHeld] },
                "fit": equation.fits,
                "ends": equation.ends.map { ["name": $0.name, "value": $0.value, "held": $0.isHeld] },
            ] as [String: Any]
        }
        return form
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

private func fixture(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures").appendingPathComponent(name)
    return try Data(contentsOf: url)
}

private func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool { simd_reduce_max(abs(a - b)) < 1e-3 }

/// `BSplines.FCStd` (see `Tests/Fixtures/bsplines.py`, which prints what
/// FreeCAD measures): sketches whose B-splines carry their pole circles and
/// knot points, padded, pocketed and turned. They come across as live
/// sketches, constraint for constraint, and their features measure as the
/// shapes FreeCAD stored.
@Suite struct FCStdBSplineTests {
    private func feature(_ name: String, in contents: DocumentContents) throws -> Feature {
        try #require(contents.features.first { $0.name == name })
    }

    private func sketch(_ name: String, in contents: DocumentContents) throws -> Feature.Sketch {
        guard case let .sketch(sketch) = try feature(name, in: contents).kind else {
            throw KernelError("\(name) is not a sketch")
        }
        return sketch
    }

    /// What FreeCAD stored for `object`, measured here as the import
    /// measures it.
    private func stored(_ object: String) throws -> SolidInfo {
        let archive = try ZipArchive(data: try fixture("BSplines.FCStd"))
        let brep = try #require(try archive.contents(ofEntryNamed: "\(object).Shape.brp"))
        let step = try Kernel.step(fromBrep: String(decoding: brep, as: UTF8.self), name: object, placed: true)
        return try Kernel.info(try Kernel.run(["op": "step", "text": step, "name": "stored"]))
    }

    @Test func sketchesWithBSplinesComeInLive() throws {
        let imported = try FCStdImport(data: try fixture("BSplines.FCStd"))
        #expect(imported.skipped.isEmpty)
        #expect(imported.approximated.isEmpty, "\(imported.approximated)")
        let contents = imported.contents

        // Each with every constraint FreeCAD had: the pole circles, the
        // knot points and the dimensions on them.
        let expected: [(String, Int, Int, Bool, Bool, Int)] = [
            // sketch, geometry, constraints, periodic, rational, degree
            ("ArchSketch", 10, 24, false, false, 3),
            ("LoopSketch", 14, 30, true, false, 3),
            ("BiteSketch", 9, 21, false, true, 2),
            ("BowlSketch", 10, 25, false, false, 3),
            ("PetalSketch", 12, 25, true, true, 2),
        ]
        for (name, pieces, constraints, periodic, rational, degree) in expected {
            let sketch = try sketch(name, in: contents)
            #expect(sketch.geometry.count == pieces && sketch.constraints.count == constraints, "\(name)")
            let curve = try #require(sketch.geometry.first?.bspline, "\(name) has no B-spline first")
            #expect(curve.isPeriodic == periodic && curve.isRational == rational && curve.degree == degree, "\(name)")
            // Its pole circles are construction geometry, on its poles.
            let circles = sketch.geometry.filter { $0.kind == .circle && $0.isConstruction }
            #expect(circles.count == curve.poles.count)
            for (circle, pole) in zip(circles, curve.poles) {
                #expect(simd_distance(circle.center, pole) < 1e-9)
            }
            // So the canvas drags them by their circles, not by hand.
            #expect(sketch.constraints.tiedPoles(of: 0) == Set(curve.poles.indices))
            let entry = try #require(imported.report.first { $0.object == name })
            #expect(entry.outcome == .translated, "\(name): \(entry.outcome)")
            // Nothing the solver could not take, and nothing moves.
            let (moved, state) = try sketch.solved()
            #expect(state.unsupported.isEmpty && !state.hasConflicts, "\(name): \(state)")
            for (before, after) in zip(sketch.geometry, moved) {
                #expect(zip(before.handles, after.handles).allSatisfy { simd_distance($0, $1) < 1e-6 }, "\(name)")
            }
        }
        // Dimensioned and weighed, they are fully constrained, as in FreeCAD.
        #expect(try sketch("BowlSketch", in: contents).solved().state.degreesOfFreedom == 0)
        #expect(try sketch("BiteSketch", in: contents).solved().state.degreesOfFreedom == 0)

        #expect(try feature("ArchPad", in: contents).kindTitle == "Pad")
        #expect(try feature("Bite", in: contents).kindTitle == "Pocket")
        #expect(try feature("Turned", in: contents).kindTitle == "Revolution")
    }

    /// Each feature measures as the shape FreeCAD stored, measured here;
    /// and as what the script works out exactly (its EXACT lines), within
    /// the box OpenCascade fits round it (its TRUTH lines).
    @Test func featuresMeasureAsFreeCADsStoredShapes() async throws {
        let contents = try FCStdImport(data: try fixture("BSplines.FCStd")).contents
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        let expected: [(String, Double, SIMD3<Double>, SIMD3<Double>)] = [
            ("ArchPad", 675.0, SIMD3(0, 0, 0), SIMD3(20, 9.5356, 5)),
            ("LoopPad", 772.6994, SIMD3(-2.4911, -0.801, 0), SIMD3(14.5185, 13.9445, 4)),
            ("Bite", 2526.7219, SIMD3(0, 0, 0), SIMD3(30, 20, 5)),
            ("Turned", 1017.0495, SIMD3(-6.8864, 0, -6.8864), SIMD3(6.8864, 10, 6.8864)),
            ("PetalPad", 332.0917, SIMD3(-2.3235, -2.3597, 0), SIMD3(10.8242, 9.0956, 3)),
        ]
        for (name, volume, low, high) in expected {
            let info = try #require(evaluation.states[try feature(name, in: contents).id]?.infoInBody, "\(name) is not built")
            let wanted = try stored(name)
            #expect(abs(info.volume - wanted.volume) < 1e-3, "\(name): \(info.volume) where FreeCAD's measures \(wanted.volume)")
            #expect(near(info.min, wanted.min) && near(info.max, wanted.max), "\(name) is at \(info.min) … \(info.max)")
            #expect(abs(info.volume - volume) < 1e-3, "\(name): \(info.volume)")
            #expect(near(info.min, low) && near(info.max, high), "\(name) is at \(info.min) … \(info.max)")
        }
    }

    /// The pole circles are the curve's handles, as in FreeCAD: a pole's
    /// dimension moves the pole, and a circle's weight is the pole's.
    @Test func poleCirclesDriveTheCurve() async throws {
        var contents = try FCStdImport(data: try fixture("BSplines.FCStd")).contents
        let index = try #require(contents.features.firstIndex { $0.name == "ArchSketch" })
        var arch = try sketch("ArchSketch", in: contents)
        let before = try #require(arch.geometry[0].bspline)
        // The second pole's height, 9 from the origin.
        let height = try #require(arch.constraints.firstIndex { $0.type == "DistanceY" && abs($0.value - 9) < 1e-9 })
        try arch.setDatum(12, constraint: height)
        let after = try #require(arch.geometry[0].bspline)
        #expect(simd_distance(after.poles[1], SIMD2(4, 12)) < 1e-6)
        #expect(simd_distance(after.poles[2], before.poles[2]) < 1e-6)
        contents.features[index].kind = .sketch(arch)
        let evaluation = await Evaluator().evaluate(contents)
        let pad = try #require(evaluation.states[try feature("ArchPad", in: contents).id]?.infoInBody)
        #expect(pad.volume > 675 + 1)

        var bite = try sketch("BiteSketch", in: contents)
        let weight = try #require(bite.constraints.firstIndex { $0.type == "Weight" && abs($0.value - 3) < 1e-9 })
        try bite.setDatum(4, constraint: weight)
        #expect(abs((bite.geometry[0].bspline?.weights[1] ?? 0) - 4) < 1e-6)
    }

    /// Said in the text, and read back the same.
    @Test func importedBSplinesComeBackFromTheirText() async throws {
        let contents = try FCStdImport(data: try fixture("BSplines.FCStd")).contents
        let script = contents.script
        #expect(script.contains("e0 = bspline(poles = [[var 0, var 0], [var 4, var 9], [var 12, var 11], [var 18, var 6], [var 20, var 0]], knots = [0, 0.4, 1], multiplicities = [4, 1, 4])"))
        #expect(script.contains("weights = [1, 3, 0.6, 1]"))
        #expect(script.contains("periodic = true"))
        #expect(script.contains(#"constraint("BSplineControlPoint", [e1.center, e0])"#))
        #expect(script.contains(#"constraint("BSplineControlPoint", [e2.center, e0], 1)"#))
        let reopened = try DocumentContents(data: contents.encoded())
        #expect(reopened.script == script)
        let evaluation = await Evaluator().evaluate(reopened)
        #expect(evaluation.failures == 0)
        let pad = try #require(evaluation.states[try feature("PetalPad", in: reopened).id]?.infoInBody)
        #expect(abs(pad.volume - 332.0917) < 1e-3)
    }
}

/// B-splines said by their poles, in a script and in a sketch.
@Suite struct BSplineTests {
    private func info(_ contents: DocumentContents, of name: String) async throws -> SolidInfo {
        let feature = try #require(contents.features.first { $0.name == name })
        let evaluation = await Evaluator().evaluate(contents)
        let state = try #require(evaluation.states[feature.id])
        #expect(state.error == nil, "\(state.error ?? "")")
        return try #require(state.info)
    }

    @Test func aBSplineInAScriptBuilds() async throws {
        let text = """
        arch = sketch(on = XY) {
          curve = bspline(poles = [[0, 0], [4, 9], [12, 11], [18, 6], [20, 0]], knots = [0, 0.4, 1], multiplicities = [4, 1, 4])
          base = line(start = [20, 0], end = [0, 0])
          coincident([curve.end, base.start])
          coincident([base.end, curve.start])
        }
        pad = extrude(arch, length = 5)
        petal = sketch(on = XY) {
          rim = bspline(poles = [[0, 0], [8, -3], [12, 5], [6, 12], [-3, 6]], degree = 2, weights = [1, 2, 1, 0.5, 1.5], periodic = true)
        }
        flower = extrude(petal, length = 3)
        wave = sketch(on = XY) {
          top = bspline(poles = [[0, 10], [10, 16], [20, 4], [30, 10]])
          a = line(start = [30, 10], end = [30, 0])
          b = line(start = [30, 0], end = [0, 0])
          c = line(start = [0, 0], end = [0, 10])
        }
        slab = extrude(wave, length = 1)
        """
        let contents = try DocumentContents(script: text)
        // What FreeCAD's ArchPad and PetalPad measure exactly (see
        // `bsplines.py`).
        #expect(abs(try await info(contents, of: "pad").volume - 675) < 1e-3)
        #expect(abs(try await info(contents, of: "flower").volume - 332.0917) < 1e-3)
        // A cubic Bézier over the four poles: its area under it is the
        // mean of the poles' heights weighted 1, 1, 1, 1 over 4 — 10 high.
        #expect(abs(try await info(contents, of: "slab").volume - 300) < 1e-6)

        // Written the way it was read: knots and weights only where they
        // are not the plain ones.
        let script = contents.script
        #expect(script.contains("bspline(poles = [[var 0, var 10], [var 10, var 16], [var 20, var 4], [var 30, var 10]])"))
        #expect(script.contains("degree = 2, weights = [1, 2, 1, 0.5, 1.5], periodic = true"))
        let again = try DocumentContents(script: script)
        #expect(again.script == script)
    }

    @Test func aBadBSplineIsRefusedWithWhy() {
        let text = """
        bad = sketch(on = XY) {
          curve = bspline(poles = [[0, 0], [4, 9], [12, 11]], knots = [0, 1], multiplicities = [4, 4])
        }
        """
        #expect(throws: ScriptError.self) { try DocumentContents(script: text) }
    }

    /// The curve FreeCAD's B-spline is at a parameter, here as in the
    /// kernel (see the CURVE lines `bsplines.py` prints).
    @Test func pointsAreWhereOpenCascadeHasThem() {
        let loop = SketchBSpline(
            degree: 3, poles: [SIMD2(0, 0), SIMD2(10, -2), SIMD2(16, 6), SIMD2(12, 14), SIMD2(3, 15), SIMD2(-4, 7)],
            knots: [0, 1, 2, 3.5, 4, 5, 6], multiplicities: Array(repeating: 1, count: 7), periodic: true
        )
        #expect(loop.problem == nil && loop.domain == 0...6 && loop.isClosed)
        #expect(simd_distance(loop.point(at: 1.8), SIMD2(12.864229, 11.084343)) < 2e-6)
        #expect(simd_distance(loop.point(at: 4.62), SIMD2(-1.473562, 3.441339)) < 2e-6)
        let bite = SketchBSpline(
            degree: 2, poles: [SIMD2(5, 5), SIMD2(9, 18), SIMD2(20, 16), SIMD2(25, 5)], weights: [1, 3, 0.6, 1],
            knots: [0, 0.5, 1], multiplicities: [3, 1, 3]
        )
        #expect(bite.isRational && bite.isClamped && !bite.isClosed)
        #expect(simd_distance(bite.point(at: 0.77), SIMD2(17.904921, 13.349159)) < 2e-6)
        let piece = SketchGeometry.bspline(bite)
        #expect(piece.start == SIMD2(5, 5) && piece.end == SIMD2(25, 5))
        #expect(piece.pointPositions == [.start, .end] && piece.loosePoints == [1, 2])
        #expect(piece.distance(to: SIMD2(17.904921, 13.349159)) < 0.01)
    }

    /// A pole dragged by hand moves the curve, and its ends with it.
    @Test func aPoleMovesByHand() throws {
        var sketch = Feature.Sketch()
        sketch.add(.bspline(.uniform(poles: [SIMD2(0, 0), SIMD2(5, 10), SIMD2(15, 10), SIMD2(20, 0)])))
        sketch.moveSplinePoint(3, of: 0, to: SIMD2(24, 2))
        #expect(sketch.geometry[0].end == SIMD2(24, 2))
        sketch.moveSplinePoint(1, of: 0, to: SIMD2(5, 14))
        #expect(sketch.geometry[0].bspline?.poles[1] == SIMD2(5, 14))
        // Solving moves nothing that nothing constrains.
        let state = try sketch.solve()
        #expect(state.degreesOfFreedom == 8)
        #expect(sketch.geometry[0].bspline?.poles[1] == SIMD2(5, 14))
    }
}

/// A B-spline's controls as FreeCAD's sketcher has them: its poles points
/// of the sketch, and the legs between them lines, to constrain as any
/// other; its first and last legs its tangent at its ends.
@Suite struct BSplineControlTests {
    private func sketch(_ contents: DocumentContents, _ name: String) throws -> Feature.Sketch {
        let feature = try #require(contents.features.first { $0.name == name })
        guard case let .sketch(sketch) = feature.kind else { throw KernelError("\(name) is not a sketch") }
        return sketch
    }

    /// Its start leg square to a line it starts on, its end joined to an
    /// arc's end tangent to it, a leg level and a pole placed: read, held
    /// by the solver, and written back as read.
    @Test func legsAndPolesAreConstrainedInAScript() throws {
        let text = """
        profile = sketch(on = XY) {
          curve = bspline(poles = [[0, 0], [3, 7], [10, 9], [16, 2]])
          wall = line(start = [-10, 0], end = [0, 0])
          bend = arc(center = [16, -4], start = [19, -9.196152], end = [16, 2])
          coincident([curve.start, wall.end])
          perpendicular([curve.leg0, wall])
          tangent([curve.end, bend.end])
          horizontal(curve.leg1)
          horizontalDistance(curve.pole1, 2)
        }
        """
        let contents = try DocumentContents(script: text)
        let profile = try sketch(contents, "profile")
        let state = try { var s = profile; return try s.solve() }()
        #expect(!state.hasConflicts && state.unsupported.isEmpty, "\(state)")
        let poles = try #require(profile.geometry[0].bspline?.poles)
        let wall = profile.geometry[1], bend = profile.geometry[2]
        #expect(abs(simd_dot(poles[1] - poles[0], wall.end - wall.start)) < 1e-6)
        #expect(abs(poles[1].y - poles[2].y) < 1e-6 && abs(poles[1].x - 2) < 1e-6)
        #expect(simd_distance(poles[3], bend.end) < 1e-6)
        #expect(abs(simd_dot(poles[3] - poles[2], bend.end - bend.center)) < 1e-6)

        let script = contents.script
        #expect(script.contains("perpendicular([curve.leg0, wall])"), "\(script)")
        #expect(script.contains("horizontal(curve.leg1)"), "\(script)")
        #expect(script.contains("curve.pole1"), "\(script)")
        #expect(script.contains("tangent([curve.end, bend.end])"), "\(script)")
        // Nothing is written of the poles but where they are.
        #expect(!script.contains("weights") && !script.contains("degree"), "\(script)")
        #expect(try DocumentContents(script: script).script == script)
    }

    @Test func polesAndLegsAreNamedFromZero() throws {
        let text = """
        s = sketch(on = XY) {
          c = bspline(poles = [[0, 0], [3, 7], [10, 9], [16, 2]])
          parallel([c.leg2, X])
        }
        """
        #expect(throws: Never.self) { try DocumentContents(script: text) }
        // A clamped curve's first pole is its start; there is no fourth leg.
        let start = text.replacingOccurrences(of: "parallel([c.leg2, X])", with: "coincident([c.pole0, ORIGIN])")
        #expect(try DocumentContents(script: start).script.contains("coincident([c.start, ORIGIN])"))
        let past = text.replacingOccurrences(of: "c.leg2", with: "c.leg3")
        #expect(throws: ScriptError.self) { try DocumentContents(script: past) }
    }

    /// The constraint tools take a leg wherever they take a line.
    @Test func theRulesTakeALegAsALine() throws {
        let curve = SketchGeometry.bspline(.uniform(poles: [SIMD2(0, 0), SIMD2(3, 7), SIMD2(10, 9), SIMD2(16, 2)]))
        var geometry = [curve, .line(from: SIMD2(-10, 0), to: SIMD2(0, 0))]
        geometry.append(.arc(center: SIMD2(16, -4), radius: 6, from: -.pi / 3, to: atan2(6, 0)))
        for index in geometry.indices { geometry[index].id = index }
        // The arc's end where the curve ends.
        geometry[2].end = SIMD2(16, 2)
        let leg = SketchElement.leg(0, of: 0), last = SketchElement.leg(2, of: 0)
        #expect(SketchSelectionKind(leg, in: geometry) == .leg)
        #expect(SketchSelectionKind(.pole(1, of: 0), in: geometry) == .point)
        let both = [SketchSelectionKind.leg, .line]
        let offered = SketchConstraintRules.commands(for: both)
        for command in [SketchConstraintCommand.parallel, .perpendicular, .equal, .angle] {
            #expect(offered.contains(command), "\(command)")
        }
        #expect(!offered.contains(.block))
        #expect(SketchConstraintRules.commands(for: [.leg]).contains(.horizontal))
        #expect(SketchConstraintRules.commands(for: [.leg]).contains(.distance))
        #expect(SketchConstraintRules.commands(for: [.leg, .arc]).contains(.tangent))

        let square = try SketchConstraintRules.specs(for: .perpendicular, selection: [leg, .curve(1)], geometry: geometry)
        #expect(square == [SketchConstraintSpec(.perpendicular, leg, .curve(1))])
        // The last leg and an arc ending where the curve does: a smooth join.
        let join = try SketchConstraintRules.specs(for: .tangent, selection: [.curve(2), last], geometry: geometry)
        #expect(join == [SketchConstraintSpec(
            .tangent, SketchElement(geometry: 0, point: .end), SketchElement(geometry: 2, point: .end)
        )])
        // A leg's length, and its ends across.
        let length = try SketchConstraintRules.specs(for: .distance, selection: [leg], geometry: geometry)
        #expect(abs((length.first?.value ?? 0) - simd_length(SIMD2<Double>(3, 7))) < 1e-9)
        let across = try SketchConstraintRules.specs(for: .distanceX, selection: [.leg(1, of: 0)], geometry: geometry)
        #expect(across == [SketchConstraintSpec(.distanceX, .pole(1, of: 0), .pole(2, of: 0), value: 7)])
    }

    /// A click on a pole picks it; on a leg, clear of the curve, the leg.
    @Test func polesAndLegsArePicked() {
        var curve = SketchGeometry.bspline(.uniform(poles: [SIMD2(0, 0), SIMD2(0, 10), SIMD2(10, 10), SIMD2(10, 0)]))
        curve.id = 0
        #expect(SketchHitTest.element(at: SIMD2(0.1, 9.9), in: [curve], tolerance: 0.5) == .pole(1, of: 0))
        #expect(SketchHitTest.element(at: SIMD2(0.1, 0.1), in: [curve], tolerance: 0.5) == SketchElement(geometry: 0, point: .start))
        #expect(SketchHitTest.element(at: SIMD2(5, 9.8), in: [curve], tolerance: 0.5) == .leg(1, of: 0))
        #expect(SketchHitTest.element(at: SIMD2(5, 7.5), in: [curve], tolerance: 0.5) == .curve(0))
    }

    /// The Spline tool's clicks are poles: cubic from four, of one degree
    /// less from fewer, and closed into a periodic loop on the first.
    @Test func theSplineToolPlacesPoles() throws {
        let clicks = [SIMD2<Double>(0, 0), SIMD2(5, 10), SIMD2(15, 10), SIMD2(20, 0)].map { SketchSnap($0) }
        let open = try #require(SketchPlanner.spline(clicks, base: 0))
        let curve = try #require(open.geometry.first?.bspline)
        #expect(open.geometry.first?.kind == .bspline && curve.degree == 3 && curve.isClamped)
        #expect(curve.poles == clicks.map(\.point))
        let three = try #require(SketchPlanner.spline(Array(clicks.prefix(3)), base: 0)?.geometry.first?.bspline)
        #expect(three.degree == 2)
        var looped = Array(clicks.prefix(3))
        looped.append(SketchSnap(SIMD2(0, 0), target: .pendingStart))
        let loop = try #require(SketchPlanner.spline(looped, base: 0)?.geometry.first?.bspline)
        #expect(loop.isPeriodic && loop.poles.count == 3 && loop.degree == 2 && loop.problem == nil)
    }

    /// A pole is dragged by the solver, so what holds it holds it still.
    @Test func aConstrainedPoleIsDragged() throws {
        var sketch = Feature.Sketch()
        sketch.add(.bspline(.uniform(poles: [SIMD2(0, 0), SIMD2(5, 10), SIMD2(15, 10), SIMD2(20, 0)])))
        try sketch.constrain([SketchConstraintSpec(.horizontal, .leg(1, of: 0))])
        _ = try sketch.solve(moving: [SketchMove(.pole(1, of: 0), to: SIMD2(4, 12))])
        let poles = try #require(sketch.geometry[0].bspline?.poles)
        #expect(simd_distance(poles[1], SIMD2(4, 12)) < 1e-6)
        #expect(abs(poles[2].y - 12) < 1e-6)
    }

    /// A spline drawn with the Spline tool can still follow an equation:
    /// it becomes the spline through points along it, its ends kept, unless
    /// its poles or legs are held, which the equation would fight.
    @Test func aDrawnSplineCanFollowAnEquation() throws {
        var sketch = Feature.Sketch()
        let clicks = [SIMD2<Double>(0, 0), SIMD2(1, 2), SIMD2(3, 1), SIMD2(4, 4)].map { SketchSnap($0) }
        try sketch.draw(try #require(SketchPlanner.spline(clicks, base: 0)))
        #expect(SketchSelectionKind(.curve(0), in: sketch.geometry) == .spline)
        var held = sketch
        try held.constrain([SketchConstraintSpec(.horizontal, .leg(1, of: 0))])
        #expect(throws: Feature.Sketch.EquationRefusal.controlsConstrained) { try held.setEquation("y = x^2/4", on: 0) }
        try sketch.setEquation("y = x^2/4", on: 0)
        #expect(sketch.geometry[0].kind == .spline && sketch.geometry[0].tag == 0)
        #expect(simd_distance(sketch.geometry[0].start, .zero) < 1e-6)
        #expect(simd_distance(sketch.geometry[0].end, SIMD2(4, 4)) < 1e-6)
        #expect(sketch.geometry[0].equationCurve != nil)
    }

    /// A pole's weight and the curve's degree are changed, and written
    /// only where they are not the plain ones.
    @Test func weightsAndDegreeAreChanged() throws {
        var sketch = Feature.Sketch()
        sketch.add(.bspline(.uniform(poles: [SIMD2(0, 0), SIMD2(5, 10), SIMD2(15, 10), SIMD2(20, 0)])))
        let middle = try #require(sketch.geometry[0].bspline?.point(at: 0.5))
        try sketch.setWeight(3, pole: 1, of: 0)
        let pulled = try #require(sketch.geometry[0].bspline)
        #expect(pulled.isRational && pulled.weights == [1, 3, 1, 1])
        // Drawn towards the pole it weighs on.
        #expect(simd_distance(pulled.point(at: 0.5), SIMD2(5, 10)) < simd_distance(middle, SIMD2(5, 10)))
        #expect(throws: KernelError.self) { try sketch.setWeight(0, pole: 1, of: 0) }
        try sketch.setDegree(2, of: 0)
        let quadratic = try #require(sketch.geometry[0].bspline)
        #expect(quadratic.degree == 2 && quadratic.hasUniformKnots && quadratic.multiplicities == [3, 1, 3])
        #expect(sketch.geometry[0].end == SIMD2(20, 0))
        #expect(throws: KernelError.self) { try sketch.setDegree(4, of: 0) }
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// A sketch's mirrors and patterns: kept as operations whose copies follow
/// their sources and settings, and are made again when either changes.
@Suite struct SketchPatternTests {
    /// The right half of a house on the Y axis, open along it: its ends on
    /// the axis, so that it and its mirror make one outline. Area 75.
    private func halfHouse() -> Feature.Sketch {
        var sketch = Feature.Sketch()
        sketch.add(.line(from: SIMD2(0, 0), to: SIMD2(10, 0)))
        sketch.add(.line(from: SIMD2(10, 0), to: SIMD2(10, 5)))
        sketch.add(.line(from: SIMD2(10, 5), to: SIMD2(0, 10)))
        return sketch
    }

    /// A circle of radius 3, its center at (20, 0): one bolt hole.
    private func oneHole() -> Feature.Sketch {
        var sketch = Feature.Sketch()
        sketch.add(.circle(center: SIMD2(20, 0), radius: 3))
        return sketch
    }

    private func copies(_ sketch: Feature.Sketch, of pattern: Int? = nil) -> [SketchGeometry] {
        sketch.geometry.filter { piece in piece.copy.map { pattern == nil || $0.pattern == pattern } ?? false }
    }

    private func padded(_ sketch: Feature.Sketch) async throws -> (pad: Feature, built: Evaluation) {
        var contents = DocumentContents()
        let base = contents.add(.sketch(sketch), named: "Sketch")
        let made = contents.sweep(base.id, as: .pad)
        let pad = try #require(made)
        return (pad, await Evaluator().evaluate(contents))
    }

    @Test func aMirrorOfTheWholeSketchCopiesEveryPieceAcrossItsAxis() async throws {
        var sketch = halfHouse()
        // Construction stays behind: it guides, and is not mirrored.
        sketch.add(.line(from: SIMD2(2, 2), to: SIMD2(4, 2), construction: true))
        let mirror = try sketch.addPattern(.mirror(.all, about: .vertical))
        let made = copies(sketch, of: mirror)
        #expect(made.count == 3)
        for (index, source) in sketch.geometry.prefix(3).enumerated() {
            let copy = try #require(made.first { $0.copy?.source == source.tag }, "piece \(index) has no mirror")
            #expect(isClose(copy.start, SIMD2(-source.start.x, source.start.y)))
            #expect(isClose(copy.end, SIMD2(-source.end.x, source.end.y)))
            #expect(!copy.isConstruction)
            #expect(copy.tag != source.tag)
        }
        // The halves are one outline: twice the half's area, padded 10.
        let (pad, built) = try await padded(sketch)
        #expect(built.failures == 0)
        let volume = try #require(built.states[pad.id]?.infoInBody?.volume)
        #expect(abs(volume - 1500) < 1e-6)

        // Drawn after it, a piece is mirrored too: it is a mirror of
        // everything in the profile.
        try sketch.draw(SketchDrawPlan(geometry: [.circle(center: SIMD2(5, 3), radius: 1)], constraints: []))
        let circle = try #require(copies(sketch, of: mirror).first { $0.kind == .circle })
        #expect(isClose(circle.center, SIMD2(-5, 3)))
    }

    @Test func aMirrorAcrossALineFollowsTheLine() throws {
        var sketch = Feature.Sketch()
        sketch.add(.circle(center: SIMD2(5, 0), radius: 1))
        let axis = sketch.add(.line(from: SIMD2(10, -5), to: SIMD2(10, 5), construction: true))
        let mirror = try sketch.addPattern(.mirror(.all, about: .line(sketch.geometry[axis].tag)))
        #expect(isClose(try #require(copies(sketch, of: mirror).first).center, SIMD2(15, 0)))

        // The axis moved, by a dimension from the origin, takes the image.
        sketch.add(SketchConstraint(SketchConstraintSpec(.vertical, .curve(axis))))
        sketch.add(SketchConstraint(SketchConstraintSpec(
            .distanceX, .origin, SketchElement(geometry: axis, point: .start), value: 10
        )))
        try sketch.solve()
        try sketch.setDatum(20, constraint: 1)
        #expect(isClose(try #require(copies(sketch, of: mirror).first).center, SIMD2(35, 0)))

        // Deleting the axis takes the mirror and its image with it.
        sketch.removeGeometry([axis])
        #expect(sketch.patterns.isEmpty)
        #expect(copies(sketch).isEmpty)
        #expect(sketch.geometry.count == 1)
    }

    @Test func aMirroredArcRunsTheOtherWayRound() throws {
        var sketch = Feature.Sketch()
        // A quarter arc from the X axis round to the Y.
        sketch.add(.arc(center: SIMD2(10, 0), radius: 5, from: 0, to: .pi / 2))
        try sketch.addPattern(.mirror(.all, about: .vertical))
        let arc = try #require(copies(sketch).first)
        #expect(isClose(arc.center, SIMD2(-10, 0)))
        // Still counter-clockwise: from the top round to the far side.
        #expect(isClose(arc.start, SIMD2(-10, 5)))
        #expect(isClose(arc.end, SIMD2(-15, 0)))
        #expect(abs(arc.sweep - .pi / 2) < 1e-9)
    }

    @Test func aLinearPatternMakesAGridOfThreeByTwo() async throws {
        var sketch = Feature.Sketch()
        let hole = sketch.add(.circle(center: SIMD2(5, 5), radius: 2))
        let grid = try sketch.addPattern(.linear(
            [sketch.geometry[hole].tag], SketchPattern.Linear(count: 3, spacing: 20, rows: 2, rowSpacing: 15)
        ))
        let centers = copies(sketch, of: grid).map(\.center)
        let wanted: [SIMD2<Double>] = [SIMD2(25, 5), SIMD2(45, 5), SIMD2(5, 20), SIMD2(25, 20), SIMD2(45, 20)]
        #expect(centers.count == 5)
        for center in wanted { #expect(centers.contains { isClose($0, center) }, "nothing at \(center)") }

        // A count of one in the second direction leaves a single row.
        var row = try #require(sketch.pattern(grid))
        row.kind = .linear(SketchPattern.Linear(count: 3, spacing: 20, rows: 1, rowSpacing: 15))
        try sketch.changePattern(row)
        #expect(copies(sketch, of: grid).map(\.center).allSatisfy { abs($0.y - 5) < 1e-9 })
        #expect(copies(sketch, of: grid).count == 2)

        // Six discs, padded.
        row.kind = .linear(SketchPattern.Linear(count: 3, spacing: 20, rows: 2, rowSpacing: 15))
        try sketch.changePattern(row)
        let (pad, built) = try await padded(sketch)
        #expect(built.failures == 0)
        let volume = try #require(built.states[pad.id]?.infoInBody?.volume)
        #expect(abs(volume - 6 * .pi * 4 * 10) < 1e-3)
    }

    @Test func aCircularPatternOfSixIsABoltCircle() async throws {
        var sketch = oneHole()
        let bolts = try sketch.addPattern(.circular([sketch.geometry[0].tag], SketchPattern.Circular(count: 6)))
        let centers = copies(sketch, of: bolts).map(\.center)
        #expect(centers.count == 5)
        for step in 1..<6 {
            let angle = Double(step) * .pi / 3
            #expect(centers.contains { isClose($0, SIMD2(cos(angle), sin(angle)) * 20) }, "no hole at \(step * 60)°")
        }
        #expect(copies(sketch, of: bolts).allSatisfy { abs($0.radius - 3) < 1e-12 })

        // Through a disc of radius 30, drawn round them.
        sketch.add(.circle(center: .zero, radius: 30))
        try sketch.solve()
        let (pad, built) = try await padded(sketch)
        #expect(built.failures == 0)
        let volume = try #require(built.states[pad.id]?.infoInBody?.volume)
        #expect(abs(volume - (900 - 6 * 9) * .pi * 10) < 1e-3)
    }

    @Test func aCircularPatternOverLessThanATurnEndsAtItsAngle() throws {
        var sketch = oneHole()
        try sketch.addPattern(.circular([sketch.geometry[0].tag], SketchPattern.Circular(count: 3, angle: .pi / 2)))
        let centers = copies(sketch).map(\.center)
        #expect(centers.contains { isClose($0, SIMD2(cos(.pi / 4), sin(.pi / 4)) * 20) })
        #expect(centers.contains { isClose($0, SIMD2(0, 20)) })
    }

    @Test func copiesFollowTheirSourceAndKeepTheirTags() async throws {
        var sketch = oneHole()
        let bolts = try sketch.addPattern(.circular([sketch.geometry[0].tag], SketchPattern.Circular(count: 6)))
        let tags = copies(sketch, of: bolts).sorted { $0.copy!.instance < $1.copy!.instance }.map(\.tag)

        // Dragged: the copies go round with it.
        try sketch.solve(moving: [SketchMove(SketchElement(geometry: 0, point: .center), to: SIMD2(25, 0))])
        #expect(isClose(sketch.geometry[0].center, SIMD2(25, 0)))
        let opposite = try #require(copies(sketch, of: bolts).first { $0.copy?.instance == SketchPattern.Instance(3) })
        #expect(isClose(opposite.center, SIMD2(-25, 0)))

        // Resized by a dimension: so are they.
        sketch.add(SketchConstraint(SketchConstraintSpec(.diameter, .curve(0), value: 6)))
        try sketch.setDatum(8, constraint: 0)
        #expect(copies(sketch, of: bolts).allSatisfy { abs($0.radius - 4) < 1e-6 })

        // Eight now: the five there before keep their tags, so the faces
        // swept from them keep their names.
        var more = try #require(sketch.pattern(bolts))
        more.kind = .circular(SketchPattern.Circular(count: 8))
        try sketch.changePattern(more)
        let now = copies(sketch, of: bolts).sorted { $0.copy!.instance < $1.copy!.instance }
        #expect(now.count == 7)
        #expect(Array(now.prefix(5).map(\.tag)) == tags)
        #expect(Set(now.map(\.tag)).count == 7)
        #expect(isClose(now[1].center, SIMD2(0, 25)))

        let (pad, built) = try await padded(sketch)
        #expect(built.failures == 0)
        let names = Set(try #require(built.states[pad.id]?.topology?.faces).flatMap(\.names))
        for tag in tags { #expect(names.contains("\(pad.name).e\(tag)"), "no face named after e\(tag)") }
    }

    @Test func aCopyDraggedTakesItsSourceAlong() throws {
        var sketch = halfHouse()
        try sketch.addPattern(.mirror(.all, about: .vertical))
        let copy = try #require(sketch.geometry.firstIndex { $0.copy?.source == sketch.geometry[1].tag })
        // The mirror of the right wall, dragged left, pushes the wall right.
        try sketch.solve(moving: [
            SketchMove(SketchElement(geometry: copy, point: .start), to: SIMD2(-12, 0)),
            SketchMove(SketchElement(geometry: copy, point: .end), to: SIMD2(-12, 5)),
        ])
        #expect(isClose(sketch.geometry[1].start, SIMD2(12, 0)))
        #expect(isClose(sketch.geometry[copy].start, SIMD2(-12, 0)))
    }

    @Test func deletingTakesCopiesAndOperationsAway() throws {
        var sketch = oneHole()
        let bolts = try sketch.addPattern(.circular([sketch.geometry[0].tag], SketchPattern.Circular(count: 6)))

        // One copy deleted on its own is a repeat skipped from then on.
        let third = try #require(sketch.geometry.firstIndex { $0.copy?.instance == SketchPattern.Instance(3) })
        sketch.removeGeometry([third])
        #expect(sketch.pattern(bolts)?.skipped == [SketchPattern.Instance(3)])
        #expect(copies(sketch, of: bolts).count == 4)
        try sketch.solve()
        #expect(copies(sketch, of: bolts).count == 4)

        // The operation deleted takes its copies.
        var again = sketch
        again.removePattern(bolts)
        #expect(again.geometry.count == 1)

        // The source deleted takes the operation and its copies.
        sketch.removeGeometry([0])
        #expect(sketch.geometry.isEmpty)
        #expect(sketch.patterns.isEmpty)
    }

    @Test func aMirrorOfAPieceOnItsAxisAddsNothingToTheProfile() async throws {
        // A rectangle across the Y axis mirrors onto itself.
        var sketch = Feature.Sketch()
        let corners: [SIMD2<Double>] = [SIMD2(-5, 0), SIMD2(5, 0), SIMD2(5, 4), SIMD2(-5, 4)]
        for index in 0..<4 { sketch.add(.line(from: corners[index], to: corners[(index + 1) % 4])) }
        try sketch.addPattern(.mirror(.all, about: .vertical))
        #expect(copies(sketch).count == 4)
        #expect(copies(sketch).allSatisfy { $0.isConstruction })
        #expect(sketch.segments.count == 4)
        // They are the rectangle's sides over again: the editor draws and
        // picks the sides, and passes over them.
        #expect(Feature.Sketch.doubledCopies(in: sketch.geometry) == Set(copies(sketch).map(\.id)))
        #expect(SketchHitTest.element(at: SIMD2(0, 4), in: sketch.geometry, tolerance: 0.5)?.geometry == 2)
        let (pad, built) = try await padded(sketch)
        #expect(built.failures == 0)
        #expect(abs((built.states[pad.id]?.infoInBody?.volume ?? 0) - 400) < 1e-6)
    }

    @Test func aPatternOfAMirrorRepeatsTheMirroredCopies() throws {
        var sketch = Feature.Sketch()
        sketch.add(.circle(center: SIMD2(5, 0), radius: 1))
        let mirror = try sketch.addPattern(.mirror(.all, about: .vertical))
        let image = try #require(copies(sketch, of: mirror).first)
        let row = try sketch.addPattern(.linear(
            [sketch.geometry[0].tag, image.tag], SketchPattern.Linear(count: 2, spacing: 0, rows: 2, rowSpacing: 10)
        ))
        let centers = copies(sketch, of: row).map(\.center)
        #expect(centers.contains { isClose($0, SIMD2(5, 10)) } && centers.contains { isClose($0, SIMD2(-5, 10)) })

        // The source moved: the mirror and the row of it follow.
        try sketch.solve(moving: [SketchMove(SketchElement(geometry: 0, point: .center), to: SIMD2(7, 0))])
        let moved = copies(sketch, of: row).map(\.center)
        #expect(moved.contains { isClose($0, SIMD2(-7, 10)) })
    }

    @Test func theTextSaysTheOperationsAndReadsThemBack() throws {
        var sketch = halfHouse()
        let hole = sketch.add(.circle(center: SIMD2(5, 3), radius: 1))
        let axis = sketch.add(.line(from: SIMD2(0, -2), to: SIMD2(0, 12), construction: true))
        try sketch.addPattern(.mirror(.all, about: .line(sketch.geometry[axis].tag)))
        let grid = try sketch.addPattern(.linear(
            [sketch.geometry[hole].tag], SketchPattern.Linear(count: 3, spacing: 2, angle: .pi / 6, rows: 2, rowSpacing: 3)
        ))
        try sketch.addPattern(.circular(
            [sketch.geometry[hole].tag], SketchPattern.Circular(center: .point(sketch.geometry[2].tag, .end), count: 4, angle: .pi)
        ))
        var skipping = try #require(sketch.pattern(grid))
        skipping.skipped = [SketchPattern.Instance(1, 1)]
        try sketch.changePattern(skipping)

        var contents = DocumentContents()
        contents.add(.sketch(sketch), named: "Sketch")
        let text = contents.script
        #expect(text.contains("m0 = mirror(all, axis = e4)"))
        #expect(text.contains("p1 = linearPattern([e3], instances = [3, 2], spacing = [2, 3], angle = [30deg, 90deg], skip = [[1, 1]])"))
        #expect(text.contains("p2 = circularPattern([e3], instances = 4, center = e2.end, angle = 180deg)"))
        #expect(text.contains("copy = [m0, e0, 1]"))
        #expect(text.contains("copy = [p1, e3, 2, 1]"))

        let read = try DocumentContents(script: text)
        #expect(read.script == text)
        guard case let .sketch(back) = read.features.first?.kind else {
            Issue.record("No sketch read back")
            return
        }
        #expect(back.patterns.map(\.id) == sketch.patterns.map(\.id))
        #expect(back.patterns.map(\.sources) == sketch.patterns.map(\.sources))
        #expect(back.patterns.map(\.skipped) == sketch.patterns.map(\.skipped))
        #expect(back.patterns.map(\.title) == sketch.patterns.map(\.title))
        #expect(back.geometry.count == sketch.geometry.count)
        for (a, b) in zip(back.geometry, sketch.geometry) {
            #expect(a.tag == b.tag && a.copy == b.copy && a.kind == b.kind)
            #expect(isClose(a.start, b.start) && isClose(a.end, b.end) && isClose(a.center, b.center))
        }
    }

    @Test func anOperationWrittenWithoutItsCopiesMakesThem() throws {
        let text = """
        bolts = sketch(on = XY) {
          e0 = circle(center = [var 20, var 0], radius = var 3)
          p0 = circularPattern([e0], instances = 6)
        }
        """
        let read = try DocumentContents(script: text)
        guard case let .sketch(sketch) = read.features.first?.kind else {
            Issue.record("No sketch read")
            return
        }
        #expect(copies(sketch).count == 5)
        #expect(Set(sketch.geometry.map(\.tag)) == Set(0...5))
        #expect(read.script.contains("copy = [p0, e0, 5]"))
    }

    // MARK: Filling an outline

    /// The corners of a hexagon 22 across its flats, its flats above and
    /// below, about the origin.
    private var corners: [SIMD2<Double>] {
        (0..<6).map { SIMD2(cos(Double($0) * .pi / 3), sin(Double($0) * .pi / 3)) * (22 / 3.0.squareRoot()) }
    }

    /// That hexagon, e0 to e5, and a circle of `radius` about it, drawn as
    /// construction.
    private func cell(in radius: Double) -> Feature.Sketch {
        var sketch = Feature.Sketch()
        for k in 0..<6 { sketch.add(.line(from: corners[k], to: corners[(k + 1) % 6])) }
        sketch.add(.circle(center: .zero, radius: radius, construction: true))
        return sketch
    }

    /// A honeycomb's steps: `pitch` apart straight up, and 30° from the X.
    private func honeycomb(_ pitch: Double, in sketch: Feature.Sketch, margin: Double = 0) -> SketchPattern {
        .linear(sketch.geometry.prefix(6).map(\.tag), SketchPattern.Linear(
            spacing: pitch, angle: .pi / 2, rowSpacing: pitch, rowAngle: .pi / 6,
            fill: SketchPattern.Fill(boundary: [sketch.geometry[6].tag], margin: margin)
        ))
    }

    /// How many hexagons of a honeycomb of `pitch` lie wholly within
    /// `reach` of the origin, the one at the origin among them.
    private func whole(_ pitch: Double, within reach: Double) -> Int {
        var count = 0
        for i in -20...20 {
            for j in -20...20 {
                let at = SIMD2(0, pitch) * Double(i) + SIMD2(cos(.pi / 6), sin(.pi / 6)) * pitch * Double(j)
                if corners.allSatisfy({ simd_length($0 + at) <= reach }) { count += 1 }
            }
        }
        return count
    }

    @Test func aFillMakesEveryCopyThatLiesWhollyInsideItsOutline() throws {
        var sketch = cell(in: 96)
        let fill = try sketch.addPattern(honeycomb(25, in: sketch))
        let made = copies(sketch, of: fill)
        // No hexagon comes within a hundredth of the circle, so its chords
        // decide nothing.
        let expected = whole(25, within: 96)
        #expect(expected == whole(25, within: 95.99) && expected > 30)
        #expect(made.count == 6 * (expected - 1))
        #expect(made.allSatisfy { simd_length($0.start) <= 96 && simd_length($0.end) <= 96 })
        // Each is the hexagon moved by its steps, either way from it.
        let steps = Set(made.compactMap(\.copy?.instance))
        #expect(steps.count == expected - 1 && steps.contains(SketchPattern.Instance(-1, 0)))
        #expect(!steps.contains(SketchPattern.Instance(0, 0)))
        for piece in made {
            let copy = try #require(piece.copy)
            let source = try #require(sketch.geometry.first { $0.tag == copy.source })
            let shift = SIMD2(0, 25) * Double(copy.instance.step) + SIMD2(cos(.pi / 6), sin(.pi / 6)) * 25 * Double(copy.instance.row)
            #expect(isClose(piece.start, source.start + shift) && isClose(piece.end, source.end + shift))
        }
        #expect(sketch.pattern(fill)?.title == "Fill Pattern")

        // A margin keeps them that far clear of the outline.
        var clear = cell(in: 96)
        let kept = try clear.addPattern(honeycomb(25, in: clear, margin: 10))
        #expect(copies(clear, of: kept).count == 6 * (whole(25, within: 86) - 1))
        #expect(whole(25, within: 86) < expected)

        // One deleted on its own is left out from then on.
        let gone = try #require(made.first { $0.copy?.instance == SketchPattern.Instance(1, 0) })
        sketch.removeGeometry([gone.id])
        #expect(sketch.pattern(fill)?.skipped == [SketchPattern.Instance(1, 0)])
        #expect(copies(sketch, of: fill).count == 6 * (expected - 2))
    }

    @Test func aFillFollowsItsOutlineAndItsSpacingAndIsWrittenAndRead() throws {
        let text = """
        cells = sketch(on = XY) {
          e0 = line(start = [12.701706, 0], end = [6.350853, 11])
          e1 = line(start = [6.350853, 11], end = [-6.350853, 11])
          e2 = line(start = [-6.350853, 11], end = [-12.701706, 0])
          e3 = line(start = [-12.701706, 0], end = [-6.350853, -11])
          e4 = line(start = [-6.350853, -11], end = [6.350853, -11])
          e5 = line(start = [6.350853, -11], end = [12.701706, 0])
          e6 = circle(center = [0, 0], radius = 96, construction = true)
          p0 = linearPattern([e0, e1, e2, e3, e4, e5], within = [e6], spacing = var 25 <= pitch, angle = [90deg, 30deg], margin = var 2 <= edge)
          coincident([e6.center, ORIGIN])
          radius(e6, var 96 <= reach)
        }
        """
        var contents = try DocumentContents(script: text)
        contents.values = "pitch = 25 mm\nedge = 2 mm\nreach = 96 mm"
        #expect(!contents.resolveValues().hasProblems)
        func hexagons() throws -> Int {
            guard case let .sketch(sketch) = contents.features[0].kind else { throw KernelError("no sketch") }
            return 1 + copies(sketch).count / 6
        }
        #expect(try hexagons() == whole(25, within: 94))

        // Written as it was said, with every copy, and read back the same.
        let script = contents.script
        #expect(script.contains(
            "p0 = linearPattern([e0, e1, e2, e3, e4, e5], within = [e6], spacing = var 25 <= pitch, angle = [90deg, 30deg], margin = var 2 <= edge)"
        ))
        #expect(script.contains("copy = [p0, e0, -1]"))
        var again = try DocumentContents(script: script)
        #expect(again.script == script)
        again.values = contents.values
        #expect(!again.resolveValues().hasProblems)
        #expect(again.script == script)

        // A wider spacing, a wider margin and a smaller outline each leave
        // fewer.
        contents.values = "pitch = 30 mm\nedge = 2 mm\nreach = 96 mm"
        #expect(!contents.resolveValues().hasProblems)
        #expect(try hexagons() == whole(30, within: 94))
        contents.values = "pitch = 30 mm\nedge = 6 mm\nreach = 96 mm"
        #expect(!contents.resolveValues().hasProblems)
        #expect(try hexagons() == whole(30, within: 90))
        contents.values = "pitch = 30 mm\nedge = 6 mm\nreach = 60 mm"
        #expect(!contents.resolveValues().hasProblems)
        #expect(try hexagons() == whole(30, within: 54))
        #expect(whole(30, within: 54) < whole(30, within: 90) && whole(30, within: 90) < whole(25, within: 94))

        // A count says how many, which a fill does not take.
        #expect(throws: (any Error).self) {
            try DocumentContents(script: text.replacingOccurrences(of: "within = [e6],", with: "within = [e6], count = 3,"))
        }
    }

    @Test func aPocketGoesUpToAFaceThatIsNotFlat() async throws {
        // A window through the middle of a rod, out to 2 beneath its side.
        let text = """
        Rod = body() {
          rod = cylinder(radius = 10, height = 20)
          window = sketch(on = XZ) {
            e0 = line(start = [-2, -2], end = [2, -2])
            e1 = line(start = [2, -2], end = [2, 2])
            e2 = line(start = [2, 2], end = [-2, 2])
            e3 = line(start = [-2, 2], end = [-2, -2])
          }
          slot = extrudeCut(window, to = rod.side, offset = 2)
        }
        """
        let contents = try DocumentContents(script: text)
        let built = await Evaluator().evaluate(contents)
        #expect(built.failures == 0)
        let slot = try #require(contents.features.first { $0.name == "slot" })
        let volume = try #require(built.states[slot.id]?.infoInBody?.volume)
        // A strip of a disc of radius 8, 2 either side of its middle, 4 deep.
        let strip = 4 * 2 * (60.0.squareRoot() + 32 * asin(0.25))
        #expect(abs(volume - (.pi * 100 * 20 - strip)) < 1e-3)
        #expect(contents.script.contains("to = rod.side, offset = 2"))
    }
}

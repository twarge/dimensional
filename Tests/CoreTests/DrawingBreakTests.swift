// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import Testing
import simd
@testable import DimensionalCore

/// A bar 100 long, with a hole down through it near each end and one in
/// the middle, which a break from 30 to 70 leaves out.
private let bar = """
Body = body() {
  block = box(length = 100, width = 20, height = 10, position = [50, 10, 5])
  left = cylinder(radius = 3, height = 10, position = [10, 10, 5], union = false)
  right = cylinder(radius = 3, height = 10, position = [90, 10, 5], union = false)
  middle = cylinder(radius = 3, height = 10, position = [50, 10, 5], union = false)
  bar = cut([left, right, middle])
}
"""

/// Broken views: a stretch of the model left out of the views, the pieces
/// closed up.
@Suite struct DrawingBreakTests {
    private func drawing() async throws -> (DocumentContents, Drawing, [DrawingSource]) {
        let contents = try DocumentContents(script: bar)
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let id = try #require(contents.features.first { $0.name == "bar" }?.id)
        let sources = await evaluator.drawingSources([id], in: contents)
        #expect(sources.count == 1)
        var document = contents
        var drawing = document.addDrawing(
            of: sources.map(\.feature), projections: [.front, .top, .right], extents: SIMD3(100, 20, 10)
        )
        drawing.scale = 1
        drawing.isAutomatic = false
        drawing.rearrange(extents: SIMD3(100, 20, 10))
        // At that scale and where they are, and not laid out anew.
        drawing.keepLayout()
        return (document, drawing, sources)
    }

    /// The left and right ends of what a view draws on the sheet.
    private func reach(_ sheet: SheetDrawing, of view: UUID, weight: SheetDrawing.Weight = .visible) -> (Double, Double) {
        let xs = sheet.strokes.filter { $0.view == view && $0.weight == weight }.flatMap { $0.points.map(\.x) }
        return (xs.min() ?? 0, xs.max() ?? 0)
    }

    // MARK: The map

    @Test func whatIsLeftIsClosedUpAndStaysInTheMiddle() {
        let map = BreakMap(
            axis: 0, cuts: [.init(a: -20, b: 20, style: .curve, id: UUID())], gap: 6, low: -50, high: 50
        )
        // 40 left out and 6 put back: 66 across, about the same middle.
        #expect(abs((map.forward(-50) ?? 0) + 33) < 1e-9)
        #expect(abs((map.forward(50) ?? 0) - 33) < 1e-9)
        // Each end of the cut is on its own side of the gap.
        #expect(abs((map.forward(-20) ?? 0) + 3) < 1e-9)
        #expect(abs((map.forward(20) ?? 0) - 3) < 1e-9)
        #expect(map.forward(0) == nil)
        #expect(map.isLeftOut(0) && !map.isLeftOut(-20) && !map.isLeftOut(25))
        // Clamped, a place left out goes to the nearer end.
        #expect(abs(map.clamped(-15) + 3) < 1e-9)
        #expect(abs(map.clamped(15) - 3) < 1e-9)
        // And back again, but not from the gap.
        for value in [-50.0, -30, -20, 20, 31, 50] {
            let there = map.forward(value) ?? .nan
            #expect(abs((map.backward(there) ?? .nan) - value) < 1e-9)
        }
        #expect(map.backward(0) == nil)
    }

    @Test func overlappingCutsAreOne() {
        let map = BreakMap(
            axis: 1,
            cuts: [.init(a: 0, b: 10, style: .curve, id: UUID()), .init(a: 5, b: 20, style: .zigzag, id: UUID())],
            gap: 2, low: -30, high: 30
        )
        #expect(map.cuts.count == 1)
        #expect(map.cuts[0].a == 0 && map.cuts[0].b == 20)
        #expect(map.lines.count == 1)
    }

    @Test func aLineIsCutWhereItIsLeftOutAndMovedUp() {
        let maps = [BreakMap(axis: 0, cuts: [.init(a: -20, b: 20, style: .curve, id: UUID())], gap: 6, low: -50, high: 50)]
        let runs = maps.cut([SIMD2(-50, 0), SIMD2(50, 0)])
        #expect(runs.count == 2)
        #expect(simd_distance(runs[0][0], SIMD2(-33, 0)) < 1e-9)
        #expect(simd_distance(runs[0][1], SIMD2(-3, 0)) < 1e-9)
        #expect(simd_distance(runs[1][0], SIMD2(3, 0)) < 1e-9)
        #expect(simd_distance(runs[1][1], SIMD2(33, 0)) < 1e-9)
        // A line wholly in the stretch is gone; one across the other way
        // only moves.
        #expect(maps.cut([SIMD2(-10, -5), SIMD2(10, 5)]).isEmpty)
        let upright = maps.cut([SIMD2(40, -5), SIMD2(40, 5)])
        #expect(upright.count == 1 && simd_distance(upright[0][0], SIMD2(23, -5)) < 1e-9)
    }

    @Test func aCutOutlineIsClosedAgainAlongTheBreakAndHatchedOnlyEitherSide() {
        let maps = [BreakMap(axis: 0, cuts: [.init(a: -20, b: 20, style: .curve, id: UUID())], gap: 6, low: -50, high: 50)]
        // A tube's section: an outer square and a hole in it.
        func square(_ half: Double) -> [ProjectedSegment] {
            let corners = [SIMD2(-50, -half), SIMD2(50, -half), SIMD2(50, half), SIMD2(-50, half)]
            return (0..<4).map { ProjectedSegment(from: corners[$0], to: corners[($0 + 1) % 4]) }
        }
        let outline = maps.cut(outline: square(10) + square(4).map {
            ProjectedSegment(from: $0.from * SIMD2(0.8, 1), to: $0.to * SIMD2(0.8, 1))
        })
        // Closed: every point is the end of an even number of pieces.
        var ends = [SIMD2<Int64>: Int]()
        for piece in outline {
            for point in [piece.from, piece.to] {
                ends[SIMD2(Int64((point.x * 1e6).rounded()), Int64((point.y * 1e6).rounded())), default: 0] += 1
            }
        }
        #expect(ends.values.allSatisfy { $0 % 2 == 0 })
        let hatching = Drawing.hatch(outline, angle: .pi / 4, spacing: 1)
        #expect(!hatching.isEmpty)
        for line in hatching {
            // None in the gap, and none in the hole, which once moved up
            // is from 3 to 23 either side.
            for point in [line.from, line.to] { #expect(point.x <= -3 + 1e-6 || point.x >= 3 - 1e-6) }
            let middle = (line.from + line.to) / 2
            #expect(!(abs(middle.y) < 4 - 1e-6 && abs(middle.x) < 23 - 1e-6))
        }
    }

    @Test func aGentleSStartsAndEndsSquareAndStaysOutOfTheGap() {
        let line = Drawing.breakLine(from: -10, to: 10, style: .curve, scale: 1, gap: 6, seed: UUID())
        #expect(line.first == SIMD2(0, -10) && line.last == SIMD2(0, 10))
        let widest = line.map { abs($0.x) }.max() ?? 0
        #expect(widest > 0.5 && widest < 3)
        // Out one way, then the other.
        #expect(line.contains { $0.x > 0.5 } && line.contains { $0.x < -0.5 })
        // Freehand, the same each time.
        let id = UUID()
        #expect(
            Drawing.breakLine(from: 0, to: 20, style: .jagged, scale: 1, gap: 6, seed: id)
                == Drawing.breakLine(from: 0, to: 20, style: .jagged, scale: 1, gap: 6, seed: id)
        )
    }

    // MARK: On the sheet

    @Test func aBreakShortensTheViewsInLineAndTheyStayInLine() async throws {
        let (_, start, sources) = try await drawing()
        var drawing = start
        let front = try #require(drawing.view(showing: .front))
        let top = try #require(drawing.view(showing: .top))
        let right = try #require(drawing.view(showing: .right))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        let whole = drawing.rendered(geometry)
        let before = reach(whole, of: front.id)
        #expect(abs(before.1 - before.0 - 100) < 1e-6)

        // Along x, from Front: Top shows x and is in line with it; Right
        // shows y and z and is not.
        #expect(drawing.breakAxes(of: front.id) == [.x, .z])
        #expect(drawing.breakAxes(of: right.id) == [.y, .z])
        let made = drawing.addBreak(on: front.id, along: .x, from: 30, to: 70)
        #expect(made?.views == [front.id, top.id])
        #expect(made?.style == .curve)

        let sheet = drawing.rendered(geometry)
        let after = reach(sheet, of: front.id)
        // 40 left out, 6 put back, about the same middle.
        #expect(abs(after.1 - after.0 - 66) < 1e-6)
        #expect(abs((after.0 + after.1) / 2 - (before.0 + before.1) / 2) < 1e-6)
        let above = reach(sheet, of: top.id)
        #expect(abs(above.0 - after.0) < 1e-6 && abs(above.1 - after.1) < 1e-6)
        #expect(reach(sheet, of: right.id) == reach(whole, of: right.id))
        // Nothing of the part in the gap, but where a break line bows
        // into it and the part's lines with it.
        let middle = front.position.x
        for stroke in sheet.strokes where stroke.view == front.id && stroke.weight != .breakLine {
            for point in stroke.points { #expect(abs(point.x - middle) >= 3 - 1.5) }
        }
        // Two break lines on each view broken, either side of the gap,
        // dashed, across the part and well past it.
        for view in [front.id, top.id] {
            let lines = sheet.strokes.filter { $0.view == view && $0.weight == .breakLine }
            #expect(lines.count == 2)
            for line in lines {
                #expect(line.points.count > 8)
                let x = line.points[0].x
                #expect(abs(abs(x - middle) - 3) < 1e-6)
            }
        }
        let frontLine = try #require(sheet.strokes.first { $0.view == front.id && $0.weight == .breakLine })
        let ys = frontLine.points.map(\.y)
        #expect(abs((ys.max() ?? 0) - (ys.min() ?? 0) - 18) < 1e-6)
        #expect(SheetDrawing.Weight.breakLine.dashes == [4, 1.5])
        // The view's room on the sheet is what is drawn.
        let extent = try #require(sheet.extents[front.id])
        #expect(abs(extent.size.x - 66) < 1e-6)
        // Exported, the break lines are a kind of line of their own.
        #expect(sheet.svg().contains("<g id=\"break\""))
    }

    @Test func aDimensionAcrossABreakSaysTheWholeLengthWhereTheViewIsShort() async throws {
        let (_, start, sources) = try await drawing()
        var drawing = start
        let front = try #require(drawing.view(showing: .front))
        drawing.addBreak(on: front.id, along: .x, from: 30, to: 70)
        var length = Drawing.Dimension(
            name: "length", kind: .horizontal, view: front.id, anchors: [.side(.left), .side(.right)],
            labelOffset: SIMD2(0, -20)
        )
        length.id = UUID()
        drawing.dimensions = [length]
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        let measure = try #require(geometry.measure(length, on: front))
        #expect(abs(measure.value - 100) < 1e-6)
        let sheet = drawing.rendered(geometry)
        #expect(sheet.labels.contains { $0.view == length.id && $0.text.hasPrefix("100") })
        // Drawn from end to end of the view as it is now.
        let arrows = sheet.fills.filter { $0.view == length.id }.map(\.points[0].x)
        #expect(abs((arrows.max() ?? 0) - (arrows.min() ?? 0) - 66) < 1e-6)
    }

    @Test func aDimensionAcrossABreakWearsASmallSBesideItsFigures() async throws {
        let (_, start, sources) = try await drawing()
        var drawing = start
        let front = try #require(drawing.view(showing: .front))
        drawing.addBreak(on: front.id, along: .x, from: 30, to: 70)
        var across = Drawing.Dimension(
            name: "length", kind: .horizontal, view: front.id, anchors: [.side(.left), .side(.right)],
            labelOffset: SIMD2(0, -20)
        )
        across.id = UUID()
        // From the left end to the left hole's center: no break between.
        var short = Drawing.Dimension(
            name: "short", kind: .horizontal, view: front.id, anchors: [.point(SIMD3(0, 10, 5)), .point(SIMD3(10, 10, 5))],
            labelOffset: SIMD2(-28, -12)
        )
        short.id = UUID()
        drawing.dimensions = [across, short]
        let sheet = drawing.rendered(DrawingGeometry.build(drawing, sources: sources))
        let marks = sheet.strokes.filter { $0.view == across.id && $0.points.count == 17 }
        // Two S's standing across the line, as the view's break lines do.
        #expect(marks.count == 2)
        let ys = marks.flatMap { $0.points.map(\.y) }
        #expect(abs((ys.max() ?? 0) - (ys.min() ?? 0) - Drawing.breakMarkHeight) < 1e-6)
        let middles = marks.map { ($0.points[8].x) }.sorted()
        #expect(abs(middles[1] - middles[0] - Drawing.breakMarkGap) < 1e-6)
        let xs = marks.flatMap { $0.points.map(\.x) }
        // The gap is under the figures, so they stand beside them.
        let figures = try #require(sheet.dimensions[across.id])
        #expect((xs.max() ?? 0) < figures.low.x || (xs.min() ?? 0) > figures.high.x)
        // The line ends at each S, where it crosses it.
        let line = (ys.max()! + ys.min()!) / 2
        let level = sheet.strokes.filter { $0.view == across.id && $0.points.count == 2 && abs($0.points[0].y - $0.points[1].y) < 1e-9 }
        #expect(level.contains { abs($0.points[1].x - middles[0]) < 1e-6 && abs($0.points[1].y - line) < 1e-6 })
        #expect(level.contains { abs($0.points[0].x - middles[1]) < 1e-6 })
        // Nothing of the line between them.
        #expect(!level.contains { $0.points.map(\.x).min()! < middles[1] - 1e-6 && $0.points.map(\.x).max()! > middles[0] + 1e-6 })
        #expect(!sheet.strokes.contains { $0.view == short.id && $0.points.count == 17 })
    }

    @Test func aBrokenViewIsDimensionedOnWhatIsLeftAndItsFiguresStayBesideIt() async throws {
        let (_, start, sources) = try await drawing()
        var drawing = start
        let front = try #require(drawing.view(showing: .front))
        let top = try #require(drawing.view(showing: .top))
        drawing.addBreak(on: front.id, along: .x, from: 30, to: 70)
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(views: [front.id, top.id], in: geometry, makingRoom: false)
        #expect(!drawing.dimensions.isEmpty)
        var overall = false
        for dimension in drawing.dimensions {
            let view = try #require(drawing.view(dimension.view))
            let measure = try #require(geometry.measure(dimension, on: view))
            if case let .linear(axis, from, to) = measure, axis == 0 {
                // Nothing measured to the middle hole, which is left out.
                #expect(abs(from.at) > 1e-6 && abs(to.at) > 1e-6)
                if abs(measure.value - 100) < 1e-6 { overall = true }
                // Its figures are over the view as it is, not as it was.
                #expect(abs(dimension.labelOffset.x) < 33 + 12)
            }
        }
        #expect(overall)
    }

    @Test func movingABreakKeepsAFigureByThePartWhereItWas() async throws {
        let (_, start, sources) = try await drawing()
        var drawing = start
        let front = try #require(drawing.view(showing: .front))
        // Over the right hole, at x 90 in the model: 40 from the middle.
        var hole = Drawing.Dimension(
            name: "hole", kind: .diameter, view: front.id, anchors: [.point(SIMD3(90, 10, 5))], labelOffset: SIMD2(40, 15)
        )
        hole.id = UUID()
        drawing.dimensions = [hole]
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.changeBreaks(in: geometry) { $0.addBreak(on: front.id, along: .x, from: 30, to: 70) }
        // The right piece moved back 17.
        #expect(simd_distance(drawing.dimensions[0].labelOffset, SIMD2(23, 15)) < 1e-6)
        drawing.changeBreaks(in: geometry) { $0.breaks[0].to = 60 }
        // 30 left out and 6 put back: moved back 12.
        #expect(simd_distance(drawing.dimensions[0].labelOffset, SIMD2(28, 15)) < 1e-6)
        drawing.changeBreaks(in: geometry) { $0.breaks = [] }
        #expect(simd_distance(drawing.dimensions[0].labelOffset, SIMD2(40, 15)) < 1e-6)
    }

    @Test func aSectionInLineIsBrokenAndItsCuttingLineSpansWhatIsLeft() async throws {
        let (_, start, sources) = try await drawing()
        var drawing = start
        let front = try #require(drawing.view(showing: .front))
        // Cut along the bar, looking down on the cut, as A–A is.
        let cutMade = drawing.addSection(of: front.id, axis: .z, position: 5, at: SIMD2(200, 230))
        let section = try #require(cutMade)
        let breakMade = drawing.addBreak(on: front.id, along: .x, from: 30, to: 70)
        let made = try #require(breakMade)
        #expect(made.views.contains(section.id))
        let sheet = drawing.rendered(DrawingGeometry.build(drawing, sources: sources))
        let hatching = sheet.strokes.filter { $0.view == section.id && $0.weight == .thin }
        #expect(!hatching.isEmpty)
        for line in hatching {
            for point in line.points { #expect(abs(point.x - section.position.x) >= 3 - 2) }
        }
        let cutting = try #require(sheet.strokes.first { $0.view == front.id && $0.weight == .cutting })
        let xs = cutting.points.map(\.x)
        // Across the 66 that are left, and 8 past either end.
        #expect(abs((xs.max() ?? 0) - (xs.min() ?? 0) - 82) < 1e-6)
    }

    @Test func aDetailAcrossABreakShowsTheBreak() async throws {
        let (_, start, sources) = try await drawing()
        var drawing = start
        let front = try #require(drawing.view(showing: .front))
        drawing.addBreak(on: front.id, along: .x, from: 30, to: 70)
        // About the gap: at x 30 in the model, which is now its left side.
        let detailMade = drawing.addDetail(of: front.id, center: SIMD3(30, 10, 5), radius: 6, scale: 2, at: SIMD2(300, 60))
        let detail = try #require(detailMade)
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        #expect(simd_distance(drawing.detailCenter(try #require(detail.detail), in: geometry), SIMD2(-3, 0)) < 1e-6)
        let projected = try #require(geometry.views[detail.id])
        #expect(projected.lines.contains { $0.kind == .breakLine })
        let sheet = drawing.rendered(geometry)
        // Thin, as the parent's are.
        #expect(sheet.strokes.contains { $0.view == detail.id && $0.weight == .breakLine })
    }

    @Test func aBreakIsTakenHoldOfByItsBandAndThePlacesEitherSideAreFoundThroughIt() async throws {
        let (_, start, sources) = try await drawing()
        var drawing = start
        let front = try #require(drawing.view(showing: .front))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        // Made from the rail, between the holes at 10 and 50, where the bar
        // is plain, a tenth of that kept clear at either end.
        let added = drawing.addBreak(on: front.id, along: .x, in: geometry)
        let made = try #require(added)
        #expect(abs(made.from - 16.4) < 1e-6 && abs(made.to - 43.6) < 1e-6)

        drawing.breaks = [Drawing.Break(axis: .x, from: 30, to: 70, views: made.views)]
        let id = drawing.breaks[0].id
        let sheet = drawing.rendered(geometry)
        let bands = sheet.breakBands.filter { $0.id == id }
        #expect(bands.count == made.views.count)
        let band = try #require(sheet.breakBand(at: front.position))
        #expect(band.id == id && band.view == front.id && band.axis == 0)
        // From one line to the other, as far as they bow, and a little
        // either side.
        #expect(band.extent.size.x > 9 && band.extent.size.x < 13)
        for stroke in sheet.strokes where stroke.view == front.id && stroke.weight == .breakLine {
            for point in stroke.points { #expect(point.x > band.extent.low.x && point.x < band.extent.high.x) }
        }
        #expect(sheet.breakBand(at: front.position + SIMD2(20, 0)) == nil)

        // The view's own millimeters are about the part's middle: the hole
        // at x 10 is at -40 of the part whole, and 17 nearer once 40 is
        // left out and 6 put back.
        #expect(drawing.inView(front.position, of: front, in: geometry) == nil)
        let hole = try #require(drawing.inView(front.position + SIMD2(-23, 0), of: front, in: geometry))
        #expect(simd_distance(hole, SIMD2(-40, 0)) < 1e-6)
        #expect(simd_distance(drawing.onSheet(SIMD2(-40, 0), of: front, in: geometry), front.position + SIMD2(-23, 0)) < 1e-6)
        // A place left out is shown at the nearer end of its stretch.
        #expect(simd_distance(drawing.onSheet(SIMD2(-15, 0), of: front, in: geometry), front.position + SIMD2(-3, 0)) < 1e-6)
        #expect(simd_distance(drawing.inViewNearest(front.position + SIMD2(1, 0), of: front, in: geometry), SIMD2(20, 0)) < 1e-6)
        #expect(drawing.sense(of: .x, across: 0, on: front) == 1)
        #expect(drawing.sense(of: .x, across: 1, on: front) == 0)
    }

    @Test func whatIsDrawnOfThePartEndsOnItsBreakLines() async throws {
        let (_, start, sources) = try await drawing()
        var drawing = start
        let front = try #require(drawing.view(showing: .front))
        let cutMade = drawing.addSection(of: front.id, axis: .z, position: 5, at: SIMD2(200, 230))
        let section = try #require(cutMade)
        drawing.addBreak(on: front.id, along: .x, from: 30, to: 70)
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        for view in [front, section] {
            let shown = try #require(drawing.shown(view, in: geometry))
            let breakLines = shown.lines.filter { $0.kind == .breakLine }
            #expect(breakLines.count == 2)
            // A curve reaches past the part, 4 on the sheet either side.
            let projected = try #require(geometry.views[view.id])
            for line in breakLines {
                let ys = line.points.map(\.y)
                #expect(abs((ys.min() ?? 0) - (projected.low.y - 4)) < 1e-6)
                #expect(abs((ys.max() ?? 0) - (projected.high.y + 4)) < 1e-6)
            }
            // Every line that comes to the gap ends on a break line, which
            // bows out of square: some end off the square place.
            func distance(_ point: SIMD2<Double>, to line: [SIMD2<Double>]) -> Double {
                zip(line, line.dropFirst()).map { a, b in
                    let t = Swift.min(Swift.max(simd_dot(point - a, b - a) / simd_length_squared(b - a), 0), 1)
                    return simd_distance(point, a + (b - a) * t)
                }.min() ?? .infinity
            }
            var ending = 0
            for line in shown.lines where line.kind != .breakLine {
                for end in [line.points[0], line.points[line.points.count - 1]] where abs(end.x) < 6 {
                    ending += 1
                    #expect(breakLines.contains { distance(end, to: $0.points) < 1e-6 })
                }
            }
            #expect(ending >= 4)
            // A section's outline is closed along its break lines, so it
            // is hatched up to them.
            for outline in shown.cuts {
                var count = [SIMD2<Double>: Int]()
                func key(_ p: SIMD2<Double>) -> SIMD2<Double> { (p * 1e6).rounded(.toNearestOrAwayFromZero) / 1e6 }
                for segment in outline {
                    count[key(segment.from), default: 0] += 1
                    count[key(segment.to), default: 0] += 1
                }
                #expect(count.values.allSatisfy { $0 % 2 == 0 })
            }
        }
    }

    // MARK: Fit and finish

    @Test func thePlainStretchIsTheLongestWhereNothingBeginsOrEnds() async throws {
        let (_, drawing, sources) = try await drawing()
        let front = try #require(drawing.view(showing: .front))
        let right = try #require(drawing.view(showing: .right))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        let plain = try #require(drawing.plainStretch(of: front.id, along: .x, in: geometry))
        #expect(abs(plain.lowerBound - 16.4) < 1e-6 && abs(plain.upperBound - 43.6) < 1e-6)
        // Up the bar, 10 high, nothing begins or ends but its faces.
        let up = try #require(drawing.plainStretch(of: right.id, along: .z, in: geometry))
        #expect(abs(up.lowerBound - 1) < 1e-3 && abs(up.upperBound - 9) < 1e-3)
    }

    @Test func viewsAreLaidOutAsLongAsTheirBreaksLeaveThem() async throws {
        let (_, start, _) = try await drawing()
        var drawing = start
        let extents = SIMD3(100.0, 20, 10)
        let front = try #require(drawing.view(showing: .front))
        let right = try #require(drawing.view(showing: .right))
        let before = drawing.defaultPosition(of: .right, extents: extents)
        drawing.addBreak(on: front.id, along: .x, from: 30, to: 70)
        #expect(drawing.shownExtents(of: front, extents: extents) == SIMD3(66, 20, 10))
        #expect(drawing.shownExtents(of: right, extents: extents) == extents)
        // Front is 34 shorter, so Right comes 17 nearer it.
        let after = drawing.defaultPosition(of: .right, extents: extents)
        #expect(abs(abs(before.x - front.position.x) - abs(after.x - front.position.x) - 17) < 1e-6)
        #expect(before.y == after.y)
        #expect(abs(drawing.room(of: front, extents: extents).size.x - 66) < 1e-6)
    }

    @Test func breakingToFitGoesUpToALargerScaleAndLeavesOutNoMoreThanItMust() async throws {
        let (_, start, sources) = try await drawing()
        var drawing = start
        let front = try #require(drawing.view(showing: .front))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        let extents = geometry.extents
        // The largest scale it fits at whole.
        var whole = drawing
        whole.scale = Drawing.standardScales.first { scale in
            var trial = drawing
            trial.scale = scale
            trial.rearrange(extents: extents)
            return trial.fitsSheet(extents: extents)
        } ?? 1
        let fitted = drawing.breakToFit(front.id, along: .x, in: geometry)
        let scale = try #require(fitted)
        #expect(scale > whole.scale)
        #expect(drawing.scale == scale)
        #expect(drawing.fitsSheet(extents: extents))
        let made = try #require(drawing.breaks.first)
        let plain = try #require(start.plainStretch(of: front.id, along: .x, in: geometry))
        #expect(made.from >= plain.lowerBound - 1e-6 && made.to <= plain.upperBound + 1e-6)
        #expect(made.views.contains(front.id))
        // Two millimeters less and it would not fit.
        var less = drawing
        less.breaks[0].from += 1
        less.breaks[0].to -= 1
        less.rearrange(extents: extents)
        #expect(!less.fitsSheet(extents: extents))
        // Again, it makes its break again rather than another.
        var again = drawing
        again.breakToFit(front.id, along: .x, in: geometry)
        #expect(again.breaks.count <= 1)
    }

    @Test func aPictureAcrossABreakIsDrawnInPiecesEitherSide() {
        let decal = ProjectedDecal(
            id: UUID(), low: SIMD2(-30, -5), high: SIMD2(30, 5), clip: nil, width: 1, height: 1,
            pixels: Data([255, 0, 0, 255])
        )
        var view = ProjectedView()
        view.lines = [ProjectedLine(points: [SIMD2(-50, -5), SIMD2(50, -5)], kind: .edge, isHidden: false, source: 0, edge: 0)]
        view.decals = [decal]
        view.low = SIMD2(-50, -5)
        view.high = SIMD2(50, 5)
        let map = BreakMap(axis: 0, cuts: [.init(a: -10, b: 10, style: .curve, id: UUID())], gap: 6, low: -50, high: 50)
        let broken = view.broken(by: [map])
        #expect(broken.decals.count == 2)
        let left = try? #require(broken.decals.first { $0.low.x < 0 && ($0.clip?.high.x ?? 0) < 0 })
        let right = try? #require(broken.decals.first { ($0.clip?.low.x ?? 0) > 0 })
        // Each the whole picture moved as its side is, shown on its side.
        #expect(abs((left?.low.x ?? 0) - (-30 + 7)) < 1e-6 && abs((left?.clip?.high.x ?? 0) - (-3)) < 1e-6)
        #expect(abs((left?.clip?.low.x ?? 0) - (-23)) < 1e-6)
        #expect(abs((right?.high.x ?? 0) - (30 - 7)) < 1e-6 && abs((right?.clip?.low.x ?? 0) - 3) < 1e-6)
        #expect(left?.clip?.low.y == -5 && left?.clip?.high.y == 5)
        // One wholly to a side is moved whole, and shown whole.
        var aside = view
        aside.decals[0].low = SIMD2(15, -5)
        aside.decals[0].high = SIMD2(40, 5)
        let moved = aside.broken(by: [map])
        #expect(moved.decals.count == 1 && moved.decals[0].clip == nil && abs(moved.decals[0].low.x - 8) < 1e-6)
        // Drawn with its clip on the sheet, in the file as well.
        var sheet = SheetDrawing(size: SIMD2(100, 100))
        sheet.pictures = broken.decals.map { decal in
            SheetDrawing.Picture(
                decal: decal, low: decal.low + 50, high: decal.high + 50, view: nil,
                clip: decal.clip.map { SheetDrawing.Extent(low: $0.low + 50, high: $0.high + 50) }
            )
        }
        #expect(sheet.svg().components(separatedBy: "clip-path=").count == 3)
    }

    @Test func theSAcrossABreakCanBeLeftOff() async throws {
        let (document, start, sources) = try await drawing()
        var drawing = start
        let front = try #require(drawing.view(showing: .front))
        drawing.addBreak(on: front.id, along: .x, from: 30, to: 70)
        var across = Drawing.Dimension(
            name: "length", kind: .horizontal, view: front.id, anchors: [.side(.left), .side(.right)],
            labelOffset: SIMD2(0, -20)
        )
        across.id = UUID()
        drawing.dimensions = [across]
        drawing.marksBrokenDimensions = false
        let sheet = drawing.rendered(DrawingGeometry.build(drawing, sources: sources))
        #expect(!sheet.strokes.contains { $0.view == across.id && $0.points.count == 17 })
        let text = drawing.script { id in document.feature(id)?.name ?? "" }
        #expect(text.contains("marks = false"))
    }

    @Test func removingAViewTakesItOutOfItsBreaksAndABreakWithNoneGoes() async throws {
        let (_, start, _) = try await drawing()
        var drawing = start
        let front = try #require(drawing.view(showing: .front))
        let top = try #require(drawing.view(showing: .top))
        drawing.addBreak(on: front.id, along: .x, from: 30, to: 70)
        drawing.remove(view: top.id)
        #expect(drawing.breaks.first?.views == [front.id])
        drawing.remove(view: front.id)
        #expect(drawing.breaks.isEmpty)
    }

    // MARK: As text

    @Test func aBreakIsSavedAsTextAndReadsBack() async throws {
        let (document, start, sources) = try await drawing()
        var drawing = start
        let front = try #require(drawing.view(showing: .front))
        drawing.addBreak(on: front.id, along: .x, from: 30, to: 70)
        drawing.addBreak(on: front.id, along: .x, from: 80, to: 85, style: .zigzag)
        drawing.breakGap = 8
        var contents = document
        contents.drawings = [drawing]
        let text = contents.script
        #expect(text.contains("  break(along = X, from = 30, to = 70, on = [front, top])\n"))
        #expect(text.contains("  break(along = X, from = 80, to = 85, on = [front, top], style = zigzag)\n"))
        #expect(text.contains(", gap = 8"))
        let read = try DocumentContents(script: text)
        #expect(read.script == text)
        let again = try #require(read.drawings.first)
        #expect(again.breaks.count == 2)
        #expect(again.breaks[0].views == again.views.prefix(2).map(\.id))
        #expect(again.breakGap == 8)

        // In a package it is a file of its own, and reads back the same.
        let package = DocumentPackage(contents)
        let file = try #require(package.files["Drawings/\(drawing.fileName).cadmium"].map { String(decoding: $0, as: UTF8.self) })
        #expect(file.hasPrefix("@cadmium(version = 1)\n") && file.contains("  break(along = X"))
        #expect(try package.contents().script == text)
        // The same sheet is drawn from what was read.
        let sheet = again.rendered(DrawingGeometry.build(again, sources: sources))
        #expect(sheet.strokes.filter { $0.weight == .breakLine }.count == 8)
        let pdf = try #require(sheet.pdf())
        #expect(pdf.prefix(5) == Data("%PDF-".utf8))
    }

    @Test func aBreakWrittenByHandIsReadAndItsMistakesSaid() throws {
        let read = try DocumentContents(script: bar + """

        Sheet = drawing(of = [Body.bar], size = A3, scale = "1:1", projection = third) {
          front = view(front, at = [150, 150])
          break(along = X, from = 3cm, to = 7cm, on = [front], style = straight)
        }
        """)
        let item = try #require(read.drawings.first?.breaks.first)
        #expect(item.from == 30 && item.to == 70 && item.style == .straight)

        func failure(_ body: String) -> String {
            do {
                _ = try DocumentContents(script: bar + "\nSheet = drawing(of = [Body.bar]) {\n" + body + "\n}\n")
                return ""
            } catch {
                return "\(error)"
            }
        }
        #expect(failure("  right = view(right)\n  break(along = X, from = 1, to = 2, on = [right])").contains("shorten"))
        #expect(failure("  front = view(front)\n  break(along = X, from = 2, to = 1, on = [front])").contains("past"))
        #expect(failure("  front = view(front)\n  break(along = X, from = 1, to = 2, on = [front], style = wavy)").contains("is one of curve, zigzag"))
        #expect(failure("  front = view(front)\n  break(along = X, from = 1, to = 2, on = [top])").contains("no view named"))
    }
}

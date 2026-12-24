// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import Testing
import simd
@testable import DimensionalCore

/// A block 40 long, 20 deep and 10 high, with a hole down through it.
private let plate = """
Body = body() {
  block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])
  drill = cylinder(radius = 3, height = 10, position = [20, 10, 5], union = false)
  plate = cut(drill)
}
"""

private let extents = SIMD3<Double>(40, 20, 10)

private func isNear(_ a: SIMD2<Double>, _ b: SIMD2<Double>, tolerance: Double = 1e-4) -> Bool {
    simd_length(a - b) <= tolerance
}

/// Turning the part on a drawing in quarter turns: the views look at it
/// from elsewhere, and are placed, scaled, cut, detailed and dimensioned
/// as it is turned, while the model stays where it is.
@Suite struct DrawingTurnTests {
    private func sources() async throws -> (DocumentContents, [DrawingSource]) {
        let contents = try DocumentContents(script: plate)
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let id = try #require(contents.features.first { $0.name == "plate" }?.id)
        let sources = await evaluator.drawingSources([id], in: contents)
        #expect(sources.count == 1)
        return (contents, sources)
    }

    // MARK: The orientation

    @Test func fourQuarterTurnsComeBackAndOppositesUndoEachOther() {
        for turn in DrawingOrientation.Turn.allCases {
            var orientation = DrawingOrientation.standard
            for _ in 0..<4 {
                orientation = orientation.turned(turn)
                #expect(orientation.isValid)
            }
            #expect(orientation.isStandard)
        }
        let pairs: [(DrawingOrientation.Turn, DrawingOrientation.Turn)] = [
            (.up, .down), (.left, .right), (.clockwise, .counterclockwise),
        ]
        let start = DrawingOrientation.standard.turned(.right).turned(.up)
        for (one, other) in pairs {
            #expect(start.turned(one).turned(other) == start)
            #expect(start.turned(other).turned(one) == start)
        }
    }

    @Test func eachTurnTakesTheFaceAtTheFrontWhereItSays() {
        var drawing = Drawing(name: "Sheet")
        drawing.views = DrawingProjection.allCases.map { Drawing.View(name: $0.rawValue, kind: .projection($0)) }
        let standard = Dictionary(uniqueKeysWithValues: DrawingProjection.allCases.map { ($0, $0.frame.toward) })
        // Where the face that was at the front now is, by the view that
        // looks at it now.
        let wanted: [DrawingOrientation.Turn: DrawingProjection] = [
            .up: .top, .down: .bottom, .left: .left, .right: .right, .clockwise: .front, .counterclockwise: .front,
        ]
        for (turn, now) in wanted {
            var turned = drawing
            turned.turn(turn, extents: extents)
            let view = turned.view(showing: now)
            #expect(view.map { simd_length(turned.baseFrame(of: $0).toward - standard[.front]!) < 1e-12 } == true)
        }
        // Spun clockwise, what was up Front is now to its right.
        var spun = drawing
        spun.turn(.clockwise, extents: extents)
        let front = spun.view(showing: .front)
        #expect(front.map { spun.baseFrame(of: $0).right } == SIMD3(0, 0, 1))
        // The turned part's extents along the standard axes.
        #expect(spun.orientation.extents(extents) == SIMD3(10, 20, 40))
        // The model's direction the standard views see as their X, and back.
        let direction = SIMD3<Double>(0.25, -0.5, 0.75)
        #expect(simd_length(spun.orientation.unapply(spun.orientation.apply(direction)) - direction) < 1e-12)
    }

    // MARK: The views

    @Test func theViewsAreProjectedAfreshAndTheModelStays() async throws {
        let (contents, sources) = try await sources()
        var document = contents
        var drawing = document.addDrawing(of: sources.map(\.feature), projections: [.front, .top, .right], extents: extents)
        drawing.isAutomatic = false
        var geometry = DrawingGeometry.build(drawing, sources: sources)
        let front = try #require(drawing.view(showing: .front))
        let top = try #require(drawing.view(showing: .top))
        let size = { (geometry: DrawingGeometry, view: Drawing.View) -> SIMD2<Double>? in
            geometry.views[view.id].map { $0.high - $0.low }
        }
        #expect(size(geometry, front).map { isNear($0, SIMD2(40, 10)) } == true)
        #expect(size(geometry, top).map { isNear($0, SIMD2(40, 20)) } == true)

        // Spun a quarter turn clockwise: Front is on its end.
        var spun = drawing
        spun.turn(.clockwise, extents: extents)
        geometry = DrawingGeometry.build(spun, sources: sources, reusing: geometry)
        #expect(size(geometry, front).map { isNear($0, SIMD2(10, 40)) } == true)
        // Seen from above it is its end: as high as it stood, as deep as before.
        #expect(size(geometry, top).map { isNear($0, SIMD2(10, 20)) } == true)
        // The model is where it was: the views are about the same middle.
        #expect(abs(geometry.origin.x - 20) < 1e-4 && abs(geometry.origin.z - 5) < 1e-4)

        // Tipped up: Front looks up at the bottom, where the hole is a circle.
        var tipped = drawing
        tipped.turn(.up, extents: extents)
        geometry = DrawingGeometry.build(tipped, sources: sources)
        #expect(size(geometry, front).map { isNear($0, SIMD2(40, 20)) } == true)
        #expect(geometry.shapes[front.id]?.contains { $0.isWholeCircle } == true)
        #expect(geometry.shapes[top.id]?.contains { $0.isWholeCircle } == false)
    }

    @Test func theViewsArePlacedAndScaledAsThePartIsTurned() async throws {
        let (contents, sources) = try await sources()
        var document = contents
        var drawing = document.addDrawing(of: sources.map(\.feature), extents: extents)
        drawing.isAutomatic = false
        // Stood on its end, the long part is fitted again.
        drawing.turn(.clockwise, extents: extents)
        #expect(drawing.scale == Drawing.fittingScale(extents: SIMD3(10, 20, 40), on: drawing.sheet))
        #expect(drawing.scale == drawing.fittingScale(extents: extents))
        let front = try #require(drawing.view(showing: .front))
        let top = try #require(drawing.view(showing: .top))
        let right = try #require(drawing.view(showing: .right))
        // Each in line with Front, clear of it by the gap, as turned.
        #expect(top.position.x == front.position.x)
        #expect(right.position.y == front.position.y)
        let sizes = (front: drawing.size(of: .front, extents: extents), top: drawing.size(of: .top, extents: extents))
        #expect(isNear(sizes.front, SIMD2(10, 40)))
        #expect(abs(abs(top.position.y - front.position.y) - ((sizes.front.y + sizes.top.y) * drawing.scale / 2 + Drawing.gap)) < 1e-9)

        // Laid out just as a part that was that shape to begin with is.
        var fresh = try DocumentContents(script: plate)
        let made = fresh.addDrawing(of: drawing.sources, extents: SIMD3(10, 20, 40))
        #expect(made.scale == drawing.scale)
        for projection in DrawingProjection.allCases {
            let mine = drawing.view(showing: projection)?.position, theirs = made.view(showing: projection)?.position
            #expect((mine == nil) == (theirs == nil))
            if let mine, let theirs { #expect(isNear(mine, theirs, tolerance: 1e-9)) }
        }
    }

    @Test func aSectionAndADetailFollowTheTurn() async throws {
        let (contents, sources) = try await sources()
        var document = contents
        var drawing = document.addDrawing(of: sources.map(\.feature), projections: [.front, .top], extents: extents)
        drawing.isAutomatic = false
        let front = try #require(drawing.view(showing: .front))
        let top = try #require(drawing.view(showing: .top))
        let cut = drawing.addSection(of: front.id, axis: .x, position: 20)
        let section = try #require(cut)
        let circled = drawing.addDetail(of: front.id, center: SIMD3(20, 10, 5), radius: 4)
        let detail = try #require(circled)

        // Spun, Front still shows the plane edge on, now as a level line.
        var spun = drawing
        spun.turn(.clockwise, extents: extents)
        #expect(spun.view(section.id)?.section?.parent == front.id)
        #expect(spun.view(section.id).map { simd_length(spun.baseFrame(of: $0).toward - SIMD3(1, 0, 0)) < 1e-12 } == true)
        var geometry = DrawingGeometry.build(spun, sources: sources)
        var sheet = spun.rendered(geometry)
        let level = try #require(sheet.strokes.first { $0.weight == .cutting && $0.view == front.id })
        #expect(abs(level.points[0].y - level.points[1].y) < 1e-6)
        #expect(sheet.strokes.contains { $0.weight == .thin && $0.view == section.id })
        // The detail looks as Front now does, at the same place of the model.
        #expect(spun.view(detail.id).map { spun.frame(of: $0) } == spun.baseFrame(of: front))
        #expect(geometry.views[detail.id]?.isEmpty == false)

        // Turned to the right, Front looks along the plane's axis, so the
        // section is moved to Top, which shows it edge on.
        var turned = drawing
        turned.turn(.right, extents: extents)
        #expect(turned.view(section.id)?.section?.parent == top.id)
        geometry = DrawingGeometry.build(turned, sources: sources)
        sheet = turned.rendered(geometry)
        #expect(sheet.strokes.contains { $0.weight == .cutting && $0.view == top.id })
        #expect(sheet.strokes.contains { $0.weight == .thin && $0.view == section.id })

        // With no view to show it, it is taken off, and Undo is the turn back.
        var alone = drawing
        alone.remove(view: top.id)
        alone.turn(.right, extents: extents)
        #expect(alone.view(section.id) == nil)
        #expect(alone.view(detail.id) != nil)
    }

    @Test func theAutomaticDimensionsMeasureThePartAsTurned() async throws {
        let (contents, sources) = try await sources()
        var document = contents
        var drawing = document.addDrawing(of: sources.map(\.feature), projections: [.front, .top], extents: extents)
        #expect(drawing.isAutomatic)
        let front = try #require(drawing.view(showing: .front))
        let top = try #require(drawing.view(showing: .top))
        func said(_ drawing: Drawing, on view: Drawing.View) -> [String] {
            let geometry = DrawingGeometry.build(drawing, sources: sources)
            return drawing.resolved(in: geometry).dimensions.filter { $0.view == view.id }.compactMap { dimension in
                geometry.measure(dimension, on: view).map { Drawing.text(of: dimension, measuring: $0) }
            }
        }
        #expect(said(drawing, on: top).contains("⌀6"))
        #expect(!said(drawing, on: front).contains("⌀6"))
        // Tipped up, the hole is sized where it is now seen as a circle.
        drawing.turn(.up, extents: extents)
        #expect(drawing.isAutomatic)
        #expect(said(drawing, on: front).contains("⌀6"))
        #expect(!said(drawing, on: top).contains("⌀6"))
    }

    // MARK: The text

    @Test func theTurnIsSavedAsTextAndReadsBack() async throws {
        var contents = try DocumentContents(script: plate)
        let id = try #require(contents.features.first { $0.name == "plate" }?.id)
        var drawing = contents.addDrawing(of: [id], extents: extents, date: "2026-12-08")
        contents.drawings = [drawing]
        // As the model has it, nothing is said.
        #expect(!contents.script.contains("orientation"))
        #expect(DocumentPackage(contents).files["Drawings/Drawing.cadmium"].map {
            String(decoding: $0, as: UTF8.self).hasPrefix("@cadmium(version = 1)\n\nDrawing = drawing(")
        } == true)

        drawing.turn(.clockwise, extents: extents)
        drawing.turn(.up, extents: extents)
        contents.drawings = [drawing]
        let text = contents.script
        let orientation = drawing.orientation
        #expect(orientation == DrawingOrientation(right: SIMD3(0, 0, 1), up: SIMD3(0, -1, 0)))
        #expect(text.contains(", orientation = [[0, 0, 1], [0, -1, 0]]"))
        let read = try DocumentContents(script: text)
        #expect(read.script == text)
        #expect(read.drawings.first?.orientation == orientation)

        // In a package it opens again the same.
        let package = DocumentPackage(contents)
        let file = try #require(package.files["Drawings/Drawing.cadmium"].map { String(decoding: $0, as: UTF8.self) })
        #expect(file.contains("orientation = [[0, 0, 1], [0, -1, 0]]"))
        let opened = try package.contents()
        #expect(opened.drawings.first?.orientation == orientation)
        #expect(DocumentPackage(opened).files == package.files)
    }

    @Test func anOrientationThatIsNoQuarterTurnIsRefused() {
        for said in ["[[1, 0, 0], [1, 0, 0]]", "[[1, 1, 0], [0, 0, 1]]", "[[1, 0, 0]]", "[[0.5, 0, 0], [0, 0, 1]]"] {
            #expect(throws: ScriptError.self) {
                _ = try DocumentContents(script: plate + "\nSheet = drawing(of = [Body.plate], orientation = \(said)) {}")
            }
        }
        let read = try? DocumentContents(script: plate + "\nSheet = drawing(of = [Body.plate], orientation = [[0, -1, 0], [0, 0, 1]]) {}")
        #expect(read?.drawings.first?.orientation == DrawingOrientation(right: SIMD3(0, -1, 0), up: SIMD3(0, 0, 1)))
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import Testing
import simd
@testable import DimensionalCore

/// A block with a hole down through it.
private let plate = """
Body = body() {
  block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])
  drill = cylinder(radius = 3, height = 10, position = [20, 10, 5], union = false)
  plate = cut(drill)
}
"""

/// Detail views: a circle on a view, and what is in it drawn larger.
@Suite struct DrawingDetailTests {
    private func sources(_ text: String = plate, of name: String = "plate") async throws -> (DocumentContents, [DrawingSource]) {
        let contents = try DocumentContents(script: text)
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let id = try #require(contents.features.first { $0.name == name }?.id)
        let sources = await evaluator.drawingSources([id], in: contents)
        #expect(sources.count == 1)
        return (contents, sources)
    }

    /// A drawing of the plate at 1:1 with Front and Top, and its lines.
    private func drawing() async throws -> (DocumentContents, Drawing, [DrawingSource]) {
        let (contents, sources) = try await sources()
        var document = contents
        var drawing = document.addDrawing(of: sources.map(\.feature), projections: [.front, .top], extents: SIMD3(40, 20, 10))
        drawing.scale = 1
        drawing.isAutomatic = false
        drawing.rearrange(extents: SIMD3(40, 20, 10))
        // At that scale and where they are, and not laid out anew.
        drawing.keepLayout()
        return (document, drawing, sources)
    }

    // MARK: Geometry

    @Test func aLineIsCutOffAtTheCircle() {
        // Straight through: what is inside, from edge to edge.
        let through = Drawing.clip([SIMD2(-10, 0), SIMD2(10, 0)], to: .zero, radius: 2)
        #expect(through.count == 1)
        #expect(simd_distance(through[0][0], SIMD2(-2, 0)) < 1e-9)
        #expect(simd_distance(through[0][1], SIMD2(2, 0)) < 1e-9)
        // Wholly outside, nothing; wholly inside, all of it.
        #expect(Drawing.clip([SIMD2(-10, 5), SIMD2(10, 5)], to: .zero, radius: 2).isEmpty)
        let inside = [SIMD2(-0.5, 0), SIMD2(0, 0.5), SIMD2(0.5, 0)]
        #expect(Drawing.clip(inside, to: .zero, radius: 2) == [inside])
        // A line that goes in, out and back in is two pieces, and a corner
        // inside stays a corner of one piece.
        let zigzag = Drawing.clip(
            [SIMD2(-3, 0), SIMD2(0, 1), SIMD2(0, 5), SIMD2(1, 5), SIMD2(1, -5)], to: .zero, radius: 2
        )
        #expect(zigzag.count == 2)
        #expect(zigzag[0].count == 3)
        #expect(simd_distance(zigzag[0][1], SIMD2(0, 1)) < 1e-9)
        #expect(simd_distance(zigzag[0][2], SIMD2(0, 2)) < 1e-9)
        for piece in zigzag {
            for point in piece { #expect(simd_length(point) <= 2 + 1e-9) }
        }
    }

    @Test func aDetailIsWhatItsParentShowsInsideTheCircleMovedToItsMiddle() async throws {
        let (_, start, sources) = try await drawing()
        var drawing = start
        let front = try #require(drawing.view(showing: .front))
        // The top right corner of the hole as Front shows it: X 23, Z 10.
        let made = drawing.addDetail(of: front.id, center: SIMD3(23, 10, 10), radius: 2)
        let detail = try #require(made)
        #expect(detail.name == "A")
        // Twice the parent's scale at the least, up to five times it.
        #expect(detail.scale == 5)

        let geometry = DrawingGeometry.build(drawing, sources: sources)
        #expect(simd_distance(drawing.detailCenter(try #require(detail.detail), in: geometry), SIMD2(3, 5)) < 1e-6)
        let projected = try #require(geometry.views[detail.id])
        #expect(projected.low == SIMD2(-2, -2) && projected.high == SIMD2(2, 2))
        for line in projected.lines {
            for point in line.points { #expect(simd_length(point) <= 2 + 1e-6) }
        }
        // The top of the plate, seen, runs right across the middle; the
        // hole's side, hidden, runs down from it.
        let top = projected.visible.filter { $0.points.allSatisfy { abs($0.y) < 1e-6 } }
        #expect(abs(top.reduce(0) { $0 + $1.length } - 4) < 1e-6)
        let side = projected.hidden.filter { $0.points.allSatisfy { abs($0.x) < 1e-6 } }
        #expect(abs(side.reduce(0) { $0 + $1.length } - 2) < 1e-6)
        // In Front each side of the hole runs the whole thickness of the
        // plate: neither end stops short of the rim, whichever way the
        // facets of the hole's wall are cut across.
        let sides = try #require(geometry.views[front.id]).hidden.filter { $0.kind == .outline }
        #expect(sides.count == 2)
        #expect(sides.allSatisfy { abs($0.length - 10) < 1e-9 })
    }

    @Test func theParentShowsTheCircleAndTheDetailItsCaption() async throws {
        let (_, start, sources) = try await drawing()
        var drawing = start
        let front = try #require(drawing.view(showing: .front))
        let detailMade = drawing.addDetail(of: front.id, center: SIMD3(23, 10, 10), radius: 2, at: SIMD2(300, 200))
        let detail = try #require(detailMade)
        let sheet = drawing.rendered(DrawingGeometry.build(drawing, sources: sources))

        // On Front, a chain circle about the corner, at Front's scale, and
        // a leader to the letter.
        let circle = try #require(sheet.strokes.first { $0.weight == .cutting && $0.view == front.id })
        let middle = front.position + SIMD2(3, 5)
        for point in circle.points { #expect(abs(simd_distance(point, middle) - 2) < 1e-6) }
        #expect(sheet.labels.contains { $0.text == "A" && $0.view == front.id })
        #expect(sheet.fills.contains { $0.view == front.id })

        // The detail: inside its own circle, five times as large, with its
        // letter and its scale under it.
        let lines = sheet.strokes.filter { $0.view == detail.id && ($0.weight == .visible || $0.weight == .hidden) }
        #expect(lines.contains { $0.weight == .visible })
        #expect(lines.contains { $0.weight == .hidden })
        for stroke in lines {
            for point in stroke.points { #expect(simd_distance(point, SIMD2(300, 200)) <= 10 + 1e-6) }
        }
        let border = try #require(sheet.strokes.first { $0.weight == .thin && $0.view == detail.id })
        for point in border.points { #expect(abs(simd_distance(point, SIMD2(300, 200)) - 10) < 1e-6) }
        let caption = sheet.labels.filter { $0.view == detail.id }.map(\.text)
        #expect(caption == ["A", "SCALE 5:1"])
        let extent = try #require(sheet.extents[detail.id])
        #expect(extent.high == SIMD2(310, 210))
        #expect(extent.low.y < 190 - 2 * Drawing.figureHeight)
        // A press inside the circle picks the detail, not what is behind.
        #expect(sheet.view(at: SIMD2(300, 200)) == detail.id)
    }

    @Test func aDetailOfASectionIsHatchedAsTheSectionIsAndNoFurther() async throws {
        let (_, start, sources) = try await drawing()
        var drawing = start
        let front = try #require(drawing.view(showing: .front))
        let sectionMade = drawing.addSection(of: front.id, axis: .x, position: 15, at: SIMD2(300, 150))
        let section = try #require(sectionMade)
        // In the section, which looks along X, the cut face is Y by Z.
        let detailMade = drawing.addDetail(of: section.id, center: SIMD3(15, 10, 5), radius: 3, at: SIMD2(300, 60))
        let detail = try #require(detailMade)
        let sheet = drawing.rendered(DrawingGeometry.build(drawing, sources: sources))
        let hatching = sheet.strokes.filter { $0.weight == .thin && $0.view == detail.id && $0.points.count == 2 }
        #expect(!hatching.isEmpty)
        let reach = 3 * (detail.scale ?? 0)
        for line in hatching {
            for point in line.points { #expect(simd_distance(point, SIMD2(300, 60)) <= reach + 1e-6) }
        }
        // Hatched as closely as the section is, and not more so.
        #expect(hatching.count < Int(2 * reach / Drawing.hatchSpacing) + 3)
    }

    // MARK: Placement

    @Test func aDetailAddedFromTheSheetGoesBesideTheViewsAndMovesAnywhere() async throws {
        let (_, start, sources) = try await drawing()
        var drawing = start
        let front = try #require(drawing.view(showing: .front))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        // Pressed at the hole's corner on the sheet and dragged out 4 mm.
        let at = front.position + SIMD2(3, 5)
        let addedMade = drawing.addDetail(of: front.id, at: at, radius: 4, in: geometry)
        let added = try #require(addedMade)
        let detail = try #require(added.detail)
        #expect(simd_distance(detail.center, SIMD3(23, 10, 10)) < 1e-9)
        #expect(abs(detail.radius - 4) < 1e-9)
        #expect(added.scale == 5)
        // Clear of every view, and inside the frame.
        let sheet = drawing.rendered(DrawingGeometry.build(drawing, sources: sources))
        let own = try #require(sheet.extents[added.id])
        for view in drawing.views where view.id != added.id {
            let other = try #require(sheet.extents[view.id])
            let apart = own.low.x > other.high.x || own.high.x < other.low.x || own.low.y > other.high.y
                || own.high.y < other.low.y
            #expect(apart)
        }
        #expect(own.low.x > DrawingSheet.margin && own.low.y > DrawingSheet.margin)
        #expect(own.high.x < drawing.sheet.extent.x - DrawingSheet.margin)
        #expect(own.high.y < drawing.sheet.extent.y - DrawingSheet.margin)

        // It goes wherever it is put, and nothing goes with it.
        let before = drawing.views.filter { $0.id != added.id }.map(\.position)
        drawing.move(view: added.id, to: SIMD2(80, 220))
        #expect(drawing.view(added.id)?.position == SIMD2(80, 220))
        #expect(drawing.views.filter { $0.id != added.id }.map(\.position) == before)

        // A detail is not drawn from another, and goes with its parent.
        #expect(drawing.addDetail(of: added.id, center: .zero, radius: 1) == nil)
        drawing.remove(view: front.id)
        #expect(drawing.view(added.id) == nil)
    }

    @Test func theDefaultScaleIsAStandardOneLargerThanTheParents() async throws {
        var drawing = Drawing(name: "probe")
        drawing.scale = 0.5
        let view = Drawing.View(name: "front", kind: .projection(.front))
        // A small circle is enlarged as far as five times; a large one twice.
        #expect(drawing.detailScale(of: view, radius: 1) == 2)
        #expect(drawing.detailScale(of: view, radius: 100) == 1)
        drawing.scale = 1
        #expect(drawing.detailScale(of: view, radius: 5) == 5)
        #expect(drawing.detailScale(of: view, radius: 8) == 3)
        #expect(Drawing.standardScales.contains(drawing.detailScale(of: view, radius: 6.5)))
    }

    // MARK: Text

    @Test func aDetailIsSavedAsTextAndReadsBack() async throws {
        let (document, start, sources) = try await drawing()
        var drawing = start
        let front = try #require(drawing.view(showing: .front))
        drawing.addDetail(of: front.id, center: SIMD3(23, 10, 10), radius: 2.5, scale: 4, at: SIMD2(320, 210))
        var contents = document
        contents.drawings = [drawing]
        let text = contents.script
        #expect(text.contains("  A = detail(front, center = [23, 10, 10], radius = 2.5, at = [320, 210], scale = \"4:1\")"))
        let read = try DocumentContents(script: text)
        #expect(read.script == text)
        let again = try #require(read.drawings.first?.views.last)
        #expect(again.detail?.parent == read.drawings.first?.views.first?.id)
        #expect(again.detail?.center == SIMD3(23, 10, 10))
        #expect(again.detail?.radius == 2.5)
        #expect(again.scale == 4)

        // In a package it is a file of its own, and reads back the same.
        let package = DocumentPackage(contents)
        let file = try #require(package.files["Drawings/\(drawing.fileName).cadmium"].map { String(decoding: $0, as: UTF8.self) })
        #expect(file.hasPrefix("@cadmium(version = 1)\n") && file.contains(" = detail(front, "))
        #expect(try package.contents().script == text)
        // The same sheet is drawn from what was read.
        let sheet = try #require(read.drawings.first).rendered(DrawingGeometry.build(try #require(read.drawings.first), sources: sources))
        #expect(sheet.labels.contains { $0.text == "SCALE 4:1" })

        // Exported, the caption is in the file.
        let svg = sheet.svg()
        #expect(svg.contains(">SCALE 4:1</text>"))
        let pdf = try #require(sheet.pdf())
        #expect(pdf.prefix(5) == Data("%PDF-".utf8))
    }

    @Test func aDetailWrittenByHandIsReadAndItsMistakesSaid() throws {
        let read = try DocumentContents(script: plate + """

        Sheet = drawing(of = [Body.plate], size = A3, scale = "1:1", projection = third) {
          front = view(front, at = [150, 150])
          B = detail(front, center = [2cm, 1cm, 1cm], radius = 3)
        }
        """)
        let detail = try #require(read.drawings.first?.views.last)
        #expect(detail.detail?.center == SIMD3(20, 10, 10))
        #expect(detail.detail?.radius == 3)
        // Not given a scale, it is drawn larger than its parent all the same.
        #expect(detail.scale == 5)

        func failure(_ body: String) -> String {
            do {
                _ = try DocumentContents(script: plate + "\nSheet = drawing(of = [Body.plate]) {\n" + body + "\n}\n")
                return ""
            } catch {
                return "\(error)"
            }
        }
        #expect(failure("  front = view(front)\n  B = detail(front, center = [0, 0, 0])").contains("radius"))
        #expect(failure("  front = view(front)\n  B = detail(front, center = [0, 0, 0], radius = 0)").contains("more than nothing"))
        #expect(failure(
            "  front = view(front)\n  B = detail(front, center = [0, 0, 0], radius = 1)\n  C = detail(B, center = [0, 0, 0], radius = 1)"
        ).contains("not from another detail"))
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// A bracket: a plate 60 by 30 and 2 thick, its upper face `end`, with a
/// wall bent up off its right end (90° about 2 inside, 20 long) and one
/// bent down off its left end (90° about 1 inside, 15 long). `hole` goes in
/// the plate's sketch: a cutout that crosses no bend.
private func bracket(hole: String = "", drawing: String) -> String {
    """
    Body = body() {
      Outline = sketch(on = XY) {
        e0 = line(start = [var 0, var 0], end = [var 60, var 0])
        e1 = line(start = [var 60, var 0], end = [var 60, var 30])
        e2 = line(start = [var 60, var 30], end = [var 0, var 30])
        e3 = line(start = [var 0, var 30], end = [var 0, var 0])
    \(hole)  }
      Base = sheet(Outline, thickness = 2)
      Up = bend(edge = edge(Base.e1, Base.end), angle = 90deg, radius = 2, length = 20)
      Down = bend(edge = edge(Base.e3, Base.end), angle = -90deg, radius = 1, length = 15)
    }
    \(drawing)
    """
}

private let flatSheet = """
Sheet = drawing(of = [Body], scale = "1:1", dimensions = none) {
  front = view(front, at = [140, 220])
  flat = flat(kFactor = 0.4, at = [150, 110])
}
"""

/// A sheet-metal part's flat pattern on a drawing: the blank, its bend
/// lines and what each bend is, from the bends themselves.
@Suite struct DrawingFlatTests {
    private func drawn(_ text: String) async throws -> (DocumentContents, Drawing, DrawingGeometry) {
        let contents = try DocumentContents(script: text)
        let evaluator = Evaluator()
        let evaluation = await evaluator.evaluate(contents)
        #expect(evaluation.failures == 0)
        let drawing = try #require(contents.drawings.first)
        let sources = await evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents)
        return (contents, drawing, DrawingGeometry.build(drawing, sources: sources))
    }

    /// The plate, each bend's arc at the K-factor's depth into the 2 of
    /// thickness, and each wall.
    private let blank = 60 + (2 + 0.4 * 2) * Double.pi / 2 + 20 + (1 + 0.4 * 2) * Double.pi / 2 + 15

    @Test func aBracketLaidFlatIsAsLongAsItsBendsAtItsKFactor() async throws {
        let (contents, drawing, geometry) = try await drawn(bracket(drawing: flatSheet))
        let flat = try #require(drawing.flatViews.first)
        #expect(flat.flat?.kFactor == 0.4 && flat.flat?.body == nil && flat.showsHidden == false)
        #expect(geometry.flatProblems[flat.id] == nil)
        let projected = try #require(geometry.views[flat.id])
        let size = projected.high - projected.low
        // Seen from above the plate, as Top sees it: the blank's length
        // across and its width up.
        #expect(abs(size.x - blank) < 1e-3, "\(size)")
        #expect(abs(size.y - 30) < 1e-3, "\(size)")

        let pattern = try #require(geometry.flats[flat.id])
        #expect(abs(pattern.thickness - 2) < 1e-9 && pattern.kFactor == 0.4)
        // Numbered as the history makes them.
        #expect(pattern.bends.map(\.feature) == ["Up", "Down"])
        let (up, down) = (pattern.bends[0], pattern.bends[1])
        #expect(up.isUp && !down.isUp)
        #expect(abs(up.angle - 90) < 1e-9 && abs(down.angle - 90) < 1e-9)
        #expect(abs(up.radius - 2) < 1e-9 && abs(down.radius - 1) < 1e-9)
        // Each line runs up the view, the whole width of the blank, down
        // the middle of the strip its bend lays flat as: the Down wall's
        // from the blank's left, past its 15 and half its bend; the Up
        // wall's past the plate.
        let left = projected.low.x
        for bend in [up, down] {
            #expect(abs(bend.from.x - bend.to.x) < 1e-6 && abs(abs(bend.from.y - bend.to.y) - 30) < 1e-6)
        }
        let downArc = (1 + 0.4 * 2) * Double.pi / 2, upArc = (2 + 0.4 * 2) * Double.pi / 2
        #expect(abs(down.from.x - left - (15 + downArc / 2)) < 1e-6, "\(down.from.x - left)")
        #expect(abs(up.from.x - left - (15 + downArc + 60 + upArc / 2)) < 1e-6, "\(up.from.x - left)")
        // Its tangent lines either side, as far apart as the arc is long.
        #expect(abs(abs(up.tangents[1][0].x - up.tangents[0][0].x) - upArc) < 1e-6)

        // On the sheet: a bend line of its own kind where each bend is, and
        // a note on it.
        let sheet = drawing.rendered(geometry)
        let bends = sheet.strokes.filter { $0.view == flat.id && $0.weight == .bend }
        #expect(bends.count == 2)
        #expect(!sheet.strokes.contains { $0.view == flat.id && $0.weight == .bendTangent })
        let notes = sheet.labels.filter { $0.view == flat.id }.map(\.text)
        #expect(notes.contains("UP 90° R2") && notes.contains("DOWN 90° R1"), "\(notes)")
        #expect(notes.contains("FLAT PATTERN") && notes.contains("THICKNESS 2  K-FACTOR 0.4"), "\(notes)")

        // And it reads and writes back as it was.
        let text = contents.script
        #expect(text.contains("  flat = flat(kFactor = 0.4, at = [150, 110])\n"), "\(text)")
        #expect(try DocumentContents(script: text).script == text)
    }

    @Test func aCutoutThatCrossesNoBendIsCutFromTheBlank() async throws {
        let hole = "    e4 = circle(center = [var 30, var 15], radius = var 6)\n"
        let (_, drawing, geometry) = try await drawn(bracket(hole: hole, drawing: flatSheet))
        let flat = try #require(drawing.flatViews.first)
        let projected = try #require(geometry.views[flat.id])
        #expect(abs(projected.high.x - projected.low.x - blank) < 1e-3)
        // The hole is a circle 12 across, in the middle of the plate's 30,
        // the Down wall and its bend to the left of it.
        let lines = projected.visible.filter { $0.kind != .bend && $0.kind != .bendTangent }
        let round = lines.filter { line in
            let xs = line.points.map(\.x), ys = line.points.map(\.y)
            return abs((xs.max()! - xs.min()!) - 12) < 0.05 && abs((ys.max()! - ys.min()!) - 12) < 0.05
        }
        let ring = lines.flatMap(\.points).filter { point in
            let middle = SIMD2(projected.low.x + 15 + (1 + 0.4 * 2) * Double.pi / 2 + 30, (projected.low.y + projected.high.y) / 2)
            return abs(simd_distance(point, middle) - 6) < 0.05
        }
        #expect(!round.isEmpty || ring.count > 8, "\(lines.count) lines")
        // Its bends as before, the hole crossing neither.
        let pattern = try #require(geometry.flats[flat.id])
        #expect(pattern.bends.count == 2 && pattern.bends[0].isUp && !pattern.bends[1].isUp)
        let sheet = drawing.rendered(geometry)
        #expect(sheet.strokes.filter { $0.view == flat.id && $0.weight == .bend }.count == 2)
    }

    @Test func aFlatViewSaysItsBendsInATableAndDrawsTheirExtents() async throws {
        let text = flatSheet.replacingOccurrences(of: "kFactor = 0.4,", with: "kFactor = 0.4, bends = table, tangents = true,")
        let (contents, drawing, geometry) = try await drawn(bracket(drawing: text))
        let flat = try #require(drawing.flatViews.first)
        #expect(flat.flat?.bends == .table && flat.flat?.showsTangents == true)
        let sheet = drawing.rendered(geometry)
        let words = sheet.labels.filter { $0.view == flat.id }.map(\.text)
        // Numbers on the lines, and a table of what each is.
        for said in ["BEND", "DIRECTION", "ANGLE", "RADIUS", "1", "2", "UP", "DOWN", "90°", "R2", "R1"] {
            #expect(words.contains(said), "\(said) in \(words)")
        }
        #expect(!words.contains("UP 90° R2"))
        // Each bend's two tangent lines.
        #expect(sheet.strokes.filter { $0.view == flat.id && $0.weight == .bendTangent }.count == 4)
        #expect(contents.script.contains("  flat = flat(kFactor = 0.4, bends = table, tangents = true, at = [150, 110])\n"))
        #expect(try DocumentContents(script: contents.script).script == contents.script)
    }

    @Test func aFlatViewDimensionsItselfAsABlank() async throws {
        let text = flatSheet.replacingOccurrences(of: ", dimensions = none", with: "")
        let (read, drawing, geometry) = try await drawn(bracket(drawing: text))
        #expect(drawing.isAutomatic)
        let flat = try #require(drawing.flatViews.first)
        let shown = drawing.resolved(in: geometry)
        let own = shown.dimensions.filter { $0.view == flat.id }
        func size(_ name: String) -> Double? {
            own.first { $0.name == name }.flatMap { geometry.measure($0, on: flat) }?.value
        }
        #expect(abs((size("blank width") ?? 0) - blank) < 1e-3, "\(own.map(\.name))")
        #expect(abs((size("blank height") ?? 0) - 30) < 1e-3)
        let downArc = (1 + 0.4 * 2) * Double.pi / 2, upArc = (2 + 0.4 * 2) * Double.pi / 2
        #expect(abs((size("bend1") ?? 0) - (15 + downArc + 60 + upArc / 2)) < 1e-3)
        #expect(abs((size("bend2") ?? 0) - (15 + downArc / 2)) < 1e-3)
        // A dimension to a bend is written by its number, and read back.
        var byHand = shown
        byHand.isAutomatic = false
        var contents = read
        contents.drawings = [byHand]
        #expect(contents.script.contains("between = [left, bend(1)]"), "\(contents.script)")
        let again = try DocumentContents(script: contents.script)
        #expect(again.drawings.first?.dimensions.contains { $0.anchors.contains(.bend(1)) } == true)
    }

    @Test func aFlatViewOnADrawingInInchesSaysItsBendsAndBlankInInches() async throws {
        let text = flatSheet.replacingOccurrences(of: ", dimensions = none", with: ", units = in")
        let (contents, drawing, geometry) = try await drawn(bracket(drawing: text))
        let figures = drawing.figures
        #expect(figures.units == .inch)
        let flat = try #require(drawing.flatViews.first)
        let words = drawing.rendered(geometry).labels.filter { $0.view == flat.id }.map(\.text)
        // Each radius, the thickness and the blank's size in inches, as
        // the drawing writes any length; the K-factor is a ratio.
        #expect(figures.length(2) != "2" && figures.length(1) != "1")
        #expect(words.contains("UP 90° R\(figures.length(2))") && words.contains("DOWN 90° R\(figures.length(1))"), "\(words)")
        #expect(words.contains("THICKNESS \(figures.length(2))  K-FACTOR 0.4"), "\(words)")
        // A note longer in inches than its line, the blank's 30 at 1:1, is
        // drawn smaller to keep within it.
        let notes = drawing.rendered(geometry).labels.filter { $0.view == flat.id && $0.text.hasPrefix("DOWN") }
        let down = try #require(notes.first)
        #expect(down.height < 2.5 && SheetDrawing.width(of: down.text, height: down.height) <= 28 + 1e-6, "\(down.height)")
        // The blank's length, which only the flat view has, among the
        // sheet's figures.
        let all = drawing.rendered(geometry).labels.map(\.text)
        #expect(all.contains(figures.length(blank)) && !all.contains(Drawing.Figures().length(blank)), "\(all)")
        #expect(try DocumentContents(script: contents.script).script == contents.script)
    }

    @Test func aDrawingOfNoSheetMetalHasNoFlatPatternToShow() async throws {
        let text = """
        Body = body() {
          block = box(length = 10, width = 10, height = 10)
        }
        Sheet = drawing(of = [Body], dimensions = none) {
          flat = flat(at = [100, 100])
        }
        """
        let (contents, drawing, geometry) = try await drawn(text)
        let flat = try #require(drawing.flatViews.first)
        #expect(geometry.flatProblems[flat.id] != nil)
        #expect(geometry.views[flat.id]?.isEmpty != false)
        #expect(!contents.isSheetMetal(try #require(contents.features.first { $0.name == "block" }).id))
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// A rectangle, a rounded one and a polygon are each one statement in a
/// sketch, and stay one through saving and reading for as long as nothing
/// has broken them: see SketchShape.swift.
@Suite struct SketchShapeTests {
    /// A rounded rectangle 40 by 20 with corners of 3, about the origin,
    /// extruded 5, its right side's top edge rounded by 1: the face swept
    /// from that side is named after it, `plate.rect_side1`.
    static let rounded = """
    Plate = body() {
      outline = sketch(on = XY) {
        rect = rectangle(center = [1, 2], width = 36, height = 18, radius = 2)
        coincident([rect_center, ORIGIN])
        horizontalDistance([rect_corner0.center, rect_corner1.center], 34)
        verticalDistance([rect_corner1.center, rect_corner2.center], 14)
        radius(rect_corner0, 3)
      }
      plate = extrude(outline, length = 5)
      rounded = fillet(radius = 1, edges = [edge(plate.rect_side1, plate.end)])
    }
    """

    /// Its volume: the plate less what the round takes off. The round
    /// follows the edge on round the corners it is tangent to, so it takes
    /// its cross-section, (1 − π/4)·1², along the 96 of straight edge and,
    /// by Pappus, a whole turn about the corners' axes, where its middle
    /// is (10 − 3π) / (3(4 − π)) in from the outside.
    static let roundedVolume: Double = {
        let section = 1 - Double.pi / 4
        let inset = (10 - 3 * Double.pi) / (3 * (4 - Double.pi))
        return (40.0 * 20 - (4 - Double.pi) * 9) * 5 - section * (96 + 2 * Double.pi * (3 - inset))
    }()

    private func sketch(_ contents: DocumentContents, _ name: String = "outline") throws -> Feature.Sketch {
        guard case let .sketch(sketch) = try #require(contents.features.first { $0.name == name }).kind else {
            throw KernelError("\(name) is not a sketch")
        }
        return sketch
    }

    private func replacing(_ sketch: Feature.Sketch, in contents: DocumentContents, _ name: String = "outline") throws
        -> DocumentContents
    {
        var contents = contents
        let index = try #require(contents.features.firstIndex { $0.name == name })
        contents.features[index].kind = .sketch(sketch)
        return contents
    }

    private func volume(_ contents: DocumentContents, of name: String) async throws -> Double {
        let built = await Evaluator().evaluate(contents)
        let feature = try #require(contents.features.first { $0.name == name })
        let state = try #require(built.states[feature.id])
        #expect(state.error == nil, "\(name): \(state.error ?? "")")
        return try #require(state.info?.volume)
    }

    /// The text saved, read back and saved again the same, and the sketch
    /// read back the sketch that was saved: its pieces, their names and
    /// kinds, and its shapes.
    @discardableResult
    private func roundTrip(_ contents: DocumentContents, _ name: String = "outline") throws -> (String, Feature.Sketch) {
        let saved = contents.script
        let read = try DocumentContents(script: saved)
        #expect(read.script == saved)
        let before = try sketch(contents, name), after = try sketch(read, name)
        #expect(after.geometry.map(\.name) == before.geometry.map(\.name))
        #expect(after.geometry.map(\.kind) == before.geometry.map(\.kind))
        #expect(after.geometry.map(\.isConstruction) == before.geometry.map(\.isConstruction))
        #expect(after.shapes.map(\.name) == before.shapes.map(\.name) && after.shapes.map(\.kind) == before.shapes.map(\.kind))
        #expect(Set(after.constraints.map { "\($0.type) \($0.elements)" }) == Set(before.constraints.map { "\($0.type) \($0.elements)" }))
        return (saved, after)
    }

    @Test func aRectangleIsOneStatementAndSavesAsOne() async throws {
        let text = """
        Plate = body() {
          outline = sketch(on = XY) {
            rect = rectangle(center = [1, 1], width = 30, height = 18)
            coincident([rect.center, ORIGIN])
            distance(rect.side0, 40)
            distance(rect_side1, 20)
          }
          plate = extrude(outline, length = 5)
        }
        """
        let contents = try DocumentContents(script: text)
        var outline = try sketch(contents)
        #expect(outline.geometry.map(\.kind) == [.line, .line, .line, .line, .point])
        #expect(outline.geometry.map(\.isConstruction) == [false, false, false, false, true])
        #expect(outline.shapes == [SketchShape(name: "rect", kind: .rectangle(rounded: false), pieces: [0, 1, 2, 3, 4])])
        // Its pieces are named after it, and the parts' names read too.
        #expect(outline.geometry.map(\.name) == ["rect_side0", "rect_side1", "rect_side2", "rect_side3", "rect_center"])
        #expect(try outline.solve().status == .fullyConstrained)
        #expect(abs(try await volume(contents, of: "plate") - 4000) < 1e-6)

        let (saved, _) = try roundTrip(contents)
        #expect(saved.contains("    rect = rectangle(center = [0, 0], width = 40, height = 20)\n"))
        #expect(saved.contains("    coincident([rect_center, ORIGIN])\n    distance(rect_side0, 40)\n"))
        #expect(!saved.contains("line(") && !saved.contains("horizontal("))
    }

    @Test func aRoundedRectangleIsOneStatementAndItsFacesKeepTheirNames() async throws {
        let contents = try DocumentContents(script: Self.rounded)
        var outline = try sketch(contents)
        #expect(outline.geometry.map(\.kind) == Array(repeating: .line, count: 4) + Array(repeating: .arc, count: 4) + [.point])
        #expect(try outline.solve().status == .fullyConstrained)
        #expect(outline.geometry[4...7].allSatisfy { abs($0.radius - 3) < 1e-9 })
        let made = try await volume(contents, of: "rounded")
        #expect(abs(made - Self.roundedVolume) < 1e-3, "\(made)")

        let (saved, _) = try roundTrip(contents)
        #expect(saved.contains("    rect = rectangle(center = [0, 0], width = 40, height = 20, radius = 3)\n"))
        #expect(saved.contains("radius(rect_corner0, 3)") && saved.contains("[rect_corner0.center, rect_corner1.center]"))
        #expect(saved.contains("edge(plate.rect_side1, plate.end)"))
        #expect(!saved.contains("arc(") && !saved.contains("tangent("))
    }

    @Test func aShapesNamesSurviveNeighborsComingAndGoing() async throws {
        let contents = try DocumentContents(script: Self.rounded)
        let names = try sketch(contents).geometry.map(\.name)

        // A piece drawn after it is called what the app calls what it
        // draws; the rectangle's pieces and the face rounded keep theirs.
        var outline = try sketch(contents)
        outline.add(.line(from: SIMD2(-30, -30), to: SIMD2(30, -30), construction: true))
        var after = try replacing(outline, in: contents)
        var (saved, read) = try roundTrip(after)
        #expect(saved.contains("    rect = rectangle(") && saved.contains("e9 = line("))
        #expect(Array(read.geometry.map(\.name).prefix(9)) == names)
        #expect(abs(try await volume(after, of: "rounded") - Self.roundedVolume) < 1e-3)

        // Drawn by the tool after another piece, which is then taken away:
        // named for itself, and nothing about it says where it was drawn.
        var drawn = Feature.Sketch()
        drawn.add(.line(from: SIMD2(-30, -30), to: SIMD2(30, -30), construction: true))
        try drawn.draw(try #require(SketchPlanner.rectangle(
            low: SIMD2(-20, -10), high: SIMD2(20, 10), radius: 3, base: 1
        )))
        #expect(drawn.geometry.map(\.name) == ["e0"] + names.map { $0.replacingOccurrences(of: "rect_", with: "rect0_") })
        drawn.removeGeometry([0])
        #expect(drawn.isWhole(drawn.shapes[0]))
        after = try replacing(drawn, in: contents)
        (saved, read) = try roundTrip(after)
        #expect(saved.contains("    rect0 = rectangle(center = [0, 0], width = 40, height = 20, radius = 3)\n"))
        #expect(!saved.contains("first"))

        // Written by hand with a piece ahead of it: the round is where it was.
        let handWritten = Self.rounded.replacingOccurrences(
            of: "    rect = rectangle(", with: "    guide = line(start = [-30, -30], end = [30, -30], construction = true)\n    rect = rectangle("
        )
        let read2 = try DocumentContents(script: handWritten)
        #expect(try sketch(read2).shapes.count == 1)
        #expect(abs(try await volume(read2, of: "rounded") - Self.roundedVolume) < 1e-3)
        try roundTrip(read2)

        // A piece called what one of its pieces is, or what it is, is refused.
        for clash in ["    rect_corner2 = point(at = [0, 0])", "    rect = point(at = [0, 0])"] {
            #expect(throws: ScriptError.self) {
                try DocumentContents(script: Self.rounded.replacingOccurrences(of: "radius = 2)", with: "radius = 2)\n" + clash))
            }
        }
    }

    /// A block mated to the rounded rectangle's right side, `plate.rect_side1`, is
    /// put against it, there at x = 20, whatever is written ahead of the
    /// rectangle, and after it is saved and read again.
    @Test func aMateOnAShapesFaceFindsTheSameFace() async throws {
        let mated = Self.rounded + """

        Block = body(position = [60, 0, 30]) {
          cover = box(length = 4, width = 4, height = 2, position = [2, 2, 1])
        }

        Anchored = anchored(Plate)
        Seat = mateTouching([Block.cover.start, Plate.plate.rect_side1])
        """
        let ahead = mated.replacingOccurrences(
            of: "    rect = rectangle(", with: "    guide = line(start = [-30, -30], end = [30, -30], construction = true)\n    rect = rectangle("
        )
        for text in [mated, ahead] {
            for contents in [try DocumentContents(script: text), try DocumentContents(script: try DocumentContents(script: text).script)] {
                let cover = try #require(contents.features.first { $0.name == "cover" }).id
                let built = await Evaluator().evaluate(settling: contents)
                #expect(built.isSettled && built.moved == [.body(cover)])
                let ids = Set(built.evaluation.partIDs(of: cover))
                let bounds = try #require(built.evaluation.model.parts.first { ids.contains($0.id) }).bounds
                #expect(abs(bounds.min.x - 20) < 1e-4, "\(bounds)")
            }
        }
    }

    @Test func whatBreaksAShapeLeavesItsPartsWrittenAsTheyWere() async throws {
        let contents = try DocumentContents(script: Self.rounded)
        let whole = try sketch(contents)
        let tangent = try #require(whole.constraints.firstIndex { $0.kind == .tangent })
        let equal = try #require(whole.constraints.firstIndex { $0.kind == .equal })
        let edits: [(String, (inout Feature.Sketch) throws -> Void)] = [
            ("a side deleted", { $0.removeGeometry([0]) }),
            ("a corner deleted", { $0.removeGeometry([5]) }),
            ("a side trimmed away", { try $0.trim(at: SIMD2(0, -10), tolerance: 0.5) }),
            ("a side made construction", { $0.setConstruction(true, geometry: 2) }),
            ("a tangent released", { $0.removeConstraints([tangent]) }),
            ("the corners let differ", { $0.removeConstraints([equal]) }),
        ]
        for (what, edit) in edits {
            var edited = whole
            try edit(&edited)
            _ = try edited.solve()
            #expect(edited.shapes.isEmpty, "\(what)")
            let (saved, read) = try roundTrip(try replacing(edited, in: contents))
            // Each piece left is written under the name it had.
            #expect(!saved.contains("rectangle(") && saved.contains("rect_side3 = line("), "\(what)")
            #expect(read.geometry.map(\.name) == edited.geometry.map(\.name), "\(what)")
        }
        // A corner deleted takes its name with it, and no piece is given it.
        var cornerless = whole
        cornerless.removeGeometry([5])
        cornerless.add(.line(from: SIMD2(-30, -30), to: SIMD2(30, -30)))
        let (cornerlessText, _) = try roundTrip(try replacing(cornerless, in: contents))
        #expect(!cornerlessText.contains("rect_corner1") && cornerlessText.contains("rect_corner2 = arc("))

        // Broken, what comes after it reads as it did: the round on the
        // face swept from its right side is the same round.
        var loosened = whole
        loosened.removeConstraints([tangent])
        let releasedContents = try replacing(loosened, in: contents)
        #expect(releasedContents.script.contains("rounded = fillet(radius = 1, edges = [edge(plate.rect_side1, plate.end)])"))
        #expect(abs(try await volume(releasedContents, of: "rounded") - Self.roundedVolume) < 1e-3)

        // A sharp corner rounded or cut off by the sketch's own tools.
        var sharp = try sketch(try DocumentContents(script: "s = sketch(on = XY) {\n  r = rectangle(center = [0, 0], width = 20, height = 10)\n}"), "s")
        var filleted = sharp, chamfered = sharp
        try filleted.fillet(cornerAt: SIMD2(-10, -5), radius: 2)
        try chamfered.chamfer([try chamfered.geometry.corner(at: SIMD2(10, 5))], distance: 2)
        #expect(filleted.shapes.isEmpty && chamfered.shapes.isEmpty)
        #expect(!sharp.shapes.isEmpty)
        _ = try sharp.solve()
        #expect(!sharp.shapes.isEmpty)

        // Breaking is for good: the edit undone by hand leaves it broken.
        var again = whole
        let released = again.constraints[tangent]
        again.removeConstraints([tangent])
        again.add(released)
        _ = try again.solve()
        #expect(again.shapes.isEmpty)
    }

    @Test func whatLeavesAShapeWholeKeepsItOneStatement() throws {
        let contents = try DocumentContents(script: Self.rounded)
        let whole = try sketch(contents)
        let edits: [(String, (inout Feature.Sketch) throws -> Void)] = [
            ("moved", { _ = try $0.solve(moving: [SketchMove(SketchElement(geometry: 8, point: .start), to: SIMD2(5, 5))]) }),
            ("a dimension taken off", { $0.removeConstraints([$0.constraints.count - 1]) }),
            ("its corners given another radius", { try $0.setCornerRadius(4, of: $0.shapes[0]) }),
            ("made construction whole", { sketch in for index in 0..<8 { sketch.setConstruction(true, geometry: index) } }),
            ("constrained to something else", { sketch in
                let line = sketch.add(.line(from: SIMD2(-30, -20), to: SIMD2(30, -20)))
                try sketch.constrain([SketchConstraintSpec(.pointOnObject, SketchElement(geometry: line, point: .start), .curve(0))])
            }),
            ("repeated by a pattern", { try $0.addPattern(.linear([0, 1, 2, 3, 4, 5, 6, 7], SketchPattern.Linear(count: 2, spacing: 50))) }),
        ]
        for (what, edit) in edits {
            var edited = whole
            try edit(&edited)
            _ = try edited.solve()
            #expect(edited.shapes.count == 1, "\(what)")
            let (saved, read) = try roundTrip(try replacing(edited, in: contents))
            #expect(saved.contains("rect = rectangle("), "\(what)")
            #expect(read.shapes.count == 1, "\(what)")
        }
        var bigger = whole
        try bigger.setCornerRadius(4, of: bigger.shapes[0])
        #expect(bigger.cornerRadius(of: bigger.shapes[0]).map { abs($0 - 4) < 1e-9 } == true)
        #expect(bigger.constraints.filter { $0.kind == .radius }.count == 1)

        // A pattern of it names its pieces as they are called, and `[rect]`
        // reads as all of them.
        var repeated = whole
        try repeated.addPattern(.linear(Array(0...7), SketchPattern.Linear(count: 2, spacing: 50)))
        let (saved, _) = try roundTrip(try replacing(repeated, in: contents))
        let sources = (0..<4).map { "rect_side\($0)" } + (0..<4).map { "rect_corner\($0)" }
        #expect(saved.contains("p0 = linearPattern([" + sources.joined(separator: ", ") + "], instances = 2, spacing = 50)"))
        #expect(saved.contains("copy = [p0, rect_side0, 1]"))
        let byName = try DocumentContents(script: saved.replacingOccurrences(of: sources.joined(separator: ", "), with: "rect"))
        #expect(byName.script == saved)
    }

    @Test func aPolygonStaysOneStatementUntilItIsBroken() throws {
        let text = """
        s = sketch(on = XY) {
          hex = polygon(sides = 6, center = [0, 0], radius = 10)
          coincident([hex.center, ORIGIN])
          horizontal(hex.side1)
          radius(hex, 10)
        }
        """
        let contents = try DocumentContents(script: text)
        var hex = try sketch(contents, "s")
        #expect(hex.shapes == [SketchShape(name: "hex", kind: .polygon(sides: 6), pieces: Array(0...6))])
        #expect(hex.geometry.map(\.name) == (0..<6).map { "hex_side\($0)" } + ["hex"])
        #expect(try hex.solve().status == .fullyConstrained)
        var (saved, _) = try roundTrip(contents, "s")
        #expect(saved.contains("  hex = polygon(sides = 6, center = [0, 0], radius = 10)\n"))
        #expect(saved.contains("horizontal(hex_side1)") && saved.contains("radius(hex, 10)"))

        // Drawn after another piece, with that piece then deleted.
        var drawn = Feature.Sketch()
        drawn.add(.point(SIMD2(20, 0)))
        try drawn.draw(try #require(SketchPlanner.polygon(center: SketchSnap(.zero), corner: SketchSnap(SIMD2(5, 0)), sides: 5, base: 1)))
        #expect(drawn.shapes.map(\.name) == ["pent0"])
        #expect(drawn.geometry.map(\.name) == ["e0"] + (0..<5).map { "pent0_side\($0)" } + ["pent0"])
        drawn.removeGeometry([0])
        var drawnContents = DocumentContents()
        _ = drawnContents.add(.sketch(drawn), named: "s")
        (saved, _) = try roundTrip(drawnContents, "s")
        #expect(saved.contains("  pent0 = polygon(sides = 5, center = [0, 0], radius = 5)\n"))

        // A side deleted, or the sides let differ: lines from then on.
        for edit: (inout Feature.Sketch) -> Void in [
            { $0.removeGeometry([3]) },
            { $0.removeConstraints([$0.constraints.firstIndex { $0.kind == .equal }!]) },
        ] {
            var broken = hex
            edit(&broken)
            #expect(broken.shapes.isEmpty)
            (saved, _) = try roundTrip(try replacing(broken, in: contents, "s"), "s")
            #expect(!saved.contains("polygon(") && saved.contains("  hex = circle(") && saved.contains("  hex_side0 = line("))
        }
    }

    @Test func aRoundedRectangleDrawnIsOneWrittenAndMistakesAreSaid() throws {
        // The Center Rectangle tool with a radius of 3, from the origin to
        // a corner.
        var drawn = Feature.Sketch()
        try drawn.draw(try #require(SketchPlanner.centerRectangle(
            center: SketchSnap(.zero, target: .point(.origin)), corner: SketchSnap(SIMD2(20, 10)), radius: 3, base: 0
        )))
        // And the Rectangle tool, from corner to corner: the same shape,
        // with nothing at its rounded corners to snap.
        var cornered = Feature.Sketch()
        try cornered.draw(try #require(SketchPlanner.rectangle(
            from: SketchSnap(SIMD2(-20, -10)), to: SketchSnap(SIMD2(20, 10)), radius: 3, base: 0
        )))
        let written = try sketch(try DocumentContents(script: """
        s = sketch(on = XY) {
          rect0 = rectangle(center = [0, 0], width = 40, height = 20, radius = 3)
          radius(rect0_corner0, 3)
          coincident([rect0_center, ORIGIN])
        }
        """), "s")
        for other in [drawn, cornered] {
            #expect(other.shapes == written.shapes)
            #expect(other.geometry.map(\.kind) == written.geometry.map(\.kind))
            #expect(other.geometry.map(\.name) == written.geometry.map(\.name))
            #expect(zip(other.geometry, written.geometry).allSatisfy {
                simd_distance($0.start, $1.start) < 1e-9 && simd_distance($0.end, $1.end) < 1e-9
            })
        }
        #expect(drawn.constraints.map(\.type) == written.constraints.map(\.type))
        #expect(drawn.constraints.map(\.elements) == written.constraints.map(\.elements))

        // Shift held makes it a rounded square: its straight sides held
        // equal, which with its corners of one radius makes it square. That
        // is said after it, not part of it, so the square is let go of
        // without breaking the rectangle.
        var square = Feature.Sketch()
        try square.draw(try #require(SketchPlanner.centerRectangle(
            center: SketchSnap(.zero, target: .point(.origin)), corner: SketchSnap(SIMD2(20, 12)), radius: 3, base: 0, square: true
        )))
        let squareText = try DocumentContents(script: "s = sketch(on = XY) {\n}").replacing(sketch: square)
        let (squareSaved, squareRead) = try roundTrip(squareText, "s")
        #expect(squareSaved.contains("rect0 = rectangle(center = [0, 0], width = 40, height = 40, radius = 3)"))
        #expect(squareSaved.contains("equalLength([rect0_side0, rect0_side1])"))
        var sized = squareRead
        try sized.constrain([SketchConstraintSpec(.distance, .curve(0), value: 30)])
        #expect(try sized.solve().status == .fullyConstrained)
        #expect(abs(simd_distance(sized.geometry[1].start, sized.geometry[1].end) - 30) < 1e-9)
        #expect(sized.shapes.count == 1)
        var unsquared = squareRead
        unsquared.removeConstraints([try #require(unsquared.constraints.firstIndex { $0.kind == .equal && !$0.isPlainHolding(in: unsquared) })])
        _ = try unsquared.solve()
        #expect(unsquared.shapes.count == 1)

        func refusal(_ statement: String) -> String? {
            do {
                _ = try DocumentContents(script: "s = sketch(on = XY) {\n  \(statement)\n}")
                return nil
            } catch { return (error as? ScriptError)?.message }
        }
        #expect(refusal("r = rectangle(center = [0, 0], width = 10)")?.contains("its height") == true)
        #expect(refusal("r = rectangle(center = [0, 0], width = 10, height = 4, radius = 2)")?.contains("half its narrower") == true)
        #expect(refusal("e3 = rectangle(center = [0, 0], width = 10, height = 4)")?.contains("how the app names") == true)
        #expect(refusal("rectangle(center = [0, 0], width = 10, height = 4)")?.contains("needs a name") == true)
        // What it does not take, and what it is told twice.
        #expect(refusal("r = rectangle(center = [0, 0], width = 10, height = 4, depth = 2)")?.contains("depth") == true)
        #expect(refusal("r = rectangle(center = [0, 0], width = 10, height = 4, first = e4)")?.contains("first") == true)
        #expect(refusal("r = rectangle(center = [0, 0], width = 10, width = 12, height = 4)")?.contains("said twice") == true)
        #expect(refusal("r = rectangle(center = [0, 0], width = 10, height = 4, radius = 1, radius = 1)")?.contains("said twice") == true)
        #expect(refusal("r = rectangle([0, 0], width = 10, height = 4)") != nil)
        #expect(refusal("r = rectangle(center = [0, 0], width = 10, height = 4, construction = yes)") != nil)
        #expect(refusal("r = rectangle(center = [0, 0], width = 10, height = 4)\n  horizontal(r.side4)") != nil)
        #expect(refusal("r = rectangle(center = [0, 0], width = 10, height = 4)\n  horizontal(r.center.start)") != nil)
    }

    @Test func aRectangleInAnInchDocumentSavesAsWritten() throws {
        let text = """
        @settings(defaultLengthUnit = in)
        s = sketch(on = XY) {
          r = rectangle(center = [0.5, 0.25], width = 1.5, height = 0.75, radius = 0.125)
          distance(r_side0, 1.25)
        }
        """
        let contents = try DocumentContents(script: text)
        let read = try sketch(contents, "s")
        #expect(abs(simd_distance(read.geometry[0].start, read.geometry[0].end) - 31.75) < 1e-9)
        #expect(abs(read.geometry[4].radius - 3.175) < 1e-9)
        let saved = contents.script
        #expect(saved.contains("  r = rectangle(center = [0.5, 0.25], width = 1.5, height = 0.75, radius = 0.125)\n"), "\(saved)")
        #expect(saved.contains("  distance(r_side0, 1.25)\n"))
        #expect(try DocumentContents(script: saved).script == saved)
    }
}

private extension DocumentContents {
    /// The same, its first feature's sketch replaced by `sketch`.
    func replacing(sketch: Feature.Sketch) -> DocumentContents {
        var contents = self
        contents.features[0].kind = .sketch(sketch)
        return contents
    }
}

private extension SketchConstraint {
    /// Whether it is one of the constraints that hold a shape of the
    /// sketch as made.
    func isPlainHolding(in sketch: Feature.Sketch) -> Bool {
        sketch.shapes.contains { shape in
            guard let base = sketch.geometry.firstIndex(where: { $0.tag == shape.pieces[0] }) else { return false }
            return sketch.holdingPositions(shape.kind, base: base)?.contains(id) == true
        }
    }
}

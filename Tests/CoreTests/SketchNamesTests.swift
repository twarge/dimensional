// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// A sketch is found by what the text calls it, which is how the command
/// line's `render --sketch` and the MCP server's `render` are told which
/// one to draw: see SketchNames.swift.
@Suite struct SketchNamesTests {
    /// Two bodies with a sketch each called the same, a third sketch
    /// called something of its own, and a body whose name is not plain.
    static let text = """
    Plate = body() {
      Outline = sketch(on = XY) {
        rim = circle(center = [var 0, var 0], radius = var 10)
      }
      Slab = extrude(Outline, length = 4)
      Holes = sketch(on = Slab.end) {
        bore = circle(center = [var 0, var 0], radius = var 2)
      }
    }
    `Cover (top)` = body() {
      Outline = sketch(on = offsetPlane(XY, offset = 20)) {
        rim = circle(center = [var 0, var 0], radius = var 12)
      }
      Lid = extrude(Outline, length = 2)
    }
    """

    @Test func sketchesAreNamedAsTheTextNamesThem() throws {
        let contents = try DocumentContents(script: Self.text, settling: false)
        #expect(contents.sketchNames.map(\.name) == ["Plate.Outline", "Plate.Holes", "`Cover (top)`.Outline"])
    }

    @Test func aSketchIsFoundByItsWholeName() throws {
        let contents = try DocumentContents(script: Self.text, settling: false)
        let names = Dictionary(uniqueKeysWithValues: contents.sketchNames.map { ($0.id, $0.name) })
        func found(_ wanted: String) -> String? { contents.sketch(named: wanted).flatMap { names[$0.id] } }
        #expect(found("Plate.Outline") == "Plate.Outline")
        #expect(found("Plate.Holes") == "Plate.Holes")
        // With the backquotes of a name that is not plain, or without:
        // a shell makes them awkward to give.
        #expect(found("`Cover (top)`.Outline") == "`Cover (top)`.Outline")
        #expect(found("Cover (top).Outline") == "`Cover (top)`.Outline")
    }

    @Test func theEndOfANameFindsTheOnlySketchThatEndsSo() throws {
        let contents = try DocumentContents(script: Self.text, settling: false)
        let names = Dictionary(uniqueKeysWithValues: contents.sketchNames.map { ($0.id, $0.name) })
        #expect(contents.sketch(named: "Holes").flatMap { names[$0.id] } == "Plate.Holes")
        // Two sketches end in Outline: neither is taken for the other.
        #expect(contents.sketch(named: "Outline") == nil)
    }

    @Test func whatIsNotASketchIsNotFound() throws {
        let contents = try DocumentContents(script: Self.text, settling: false)
        #expect(contents.sketch(named: "Plate.Slab") == nil)
        #expect(contents.sketch(named: "Plate") == nil)
        #expect(contents.sketch(named: "Plate.Missing") == nil)
        #expect(contents.sketch(named: "") == nil)
        // A name is not found by part of a word of it.
        #expect(contents.sketch(named: "utline") == nil)
    }

    /// A sketch on a face is where the face is as the history was built,
    /// which is where its picture looks at it from; one on a plane of its
    /// own is where that says.
    @Test func aSketchOnAFaceStandsWhereTheFaceWasBuilt() async throws {
        let contents = try DocumentContents(script: Self.text, settling: false)
        let evaluation = await Evaluator().evaluate(contents, fileName: "Names")
        func plane(_ name: String) throws -> Placement {
            let feature = try #require(contents.sketch(named: name))
            guard case let .sketch(sketch) = feature.kind else { throw KernelError("\(name) is not a sketch") }
            return contents.frame(of: feature.id).then(evaluation.plane(of: sketch, id: feature.id))
        }
        // The slab is 4 high, and its end face is its top.
        #expect(abs(try plane("Plate.Holes").position.z - 4) < 1e-6)
        #expect(abs(try plane("Plate.Outline").position.z) < 1e-6)
        #expect(abs(try plane("Cover (top).Outline").position.z - 20) < 1e-6)
    }
}

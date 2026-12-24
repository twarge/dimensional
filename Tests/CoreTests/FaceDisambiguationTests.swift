// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// A rectangle from `low` to `high`, as the lines of a sketch.
private func rectangle(_ low: SIMD2<Double>, _ high: SIMD2<Double>) -> String {
    """
      e0 = line(start = [\(low.x), \(low.y)], end = [\(high.x), \(low.y)])
      e1 = line(start = [\(high.x), \(low.y)], end = [\(high.x), \(high.y)])
      e2 = line(start = [\(high.x), \(high.y)], end = [\(low.x), \(high.y)])
      e3 = line(start = [\(low.x), \(high.y)], end = [\(low.x), \(low.y)])
    """
}

/// Faces that carry the same names told apart: a pattern's copies, the
/// walls of a hollow, the pieces of a face cut in two. And a reference that
/// has come to mean several says so.
@Suite struct FaceDisambiguationTests {
    private func build(_ text: String) async throws -> (DocumentContents, Evaluation) {
        let contents = try DocumentContents(script: text)
        let saved = contents.script
        #expect(try DocumentContents(script: saved).script == saved)
        return (contents, await Evaluator().evaluate(contents))
    }

    private func state(_ name: String, in built: (DocumentContents, Evaluation)) throws -> Evaluation.State {
        let feature = try #require(built.0.features.first { $0.name == name })
        return try #require(built.1.states[feature.id])
    }

    private func volume(_ name: String, in built: (DocumentContents, Evaluation)) throws -> Double {
        try #require(try state(name, in: built).info).volume
    }

    /// Where the one face `reference` means on `topology` is.
    private func place(_ reference: FaceReference, on topology: SolidTopology) throws -> SIMD3<Double> {
        guard case let .one(number) = topology.resolve(reference) else {
            Issue.record("\(reference.title) is \(topology.resolve(reference))")
            return SIMD3(repeating: .nan)
        }
        return try #require(topology.faces[number - 1].at)
    }

    private func pins(_ rest: String = "") -> String {
        """
        Body = body() {
          base = box(length = 40, width = 10, height = 2, position = [15, 0, -1])
          post = sketch(on = XY) {
          \(rectangle(SIMD2(-1, -1), SIMD2(1, 1)))
          }
          pin = extrude(post, length = 5)
          pins = linearPattern([pin], instances = 3, spacing = 10, axis = [1, 0, 0])
          \(rest)
        }
        """
    }

    @Test func aPatternsCopiesAreToldFromTheOriginal() async throws {
        let built = try await build(pins())
        let topology = try #require(try state("pins", in: built).topology)
        // The name alone is the top of every pin.
        #expect(topology.resolve("pin.end").numbers.count == 3)
        // Each copy carries the pattern's name for it.
        let second = FaceReference(names: ["pin.end", "pins.copy2"])
        #expect(abs(try place(second, on: topology).x - 20) < 1e-9)
        #expect(abs(try place(FaceReference(names: ["pin.end", "pins.copy1"]), on: topology).x - 10) < 1e-9)
        // And the original is the one that carries none.
        let original = FaceReference(names: ["pin.end"], disambiguator: .init(isOriginal: true))
        #expect(abs(try place(original, on: topology).x) < 1e-9)

        // A face picked is said so that it is found again, and no other.
        for number in topology.resolve("pin.end").numbers {
            let picked = try #require(topology.reference(toFace: number))
            #expect(topology.resolve(picked) == .one(number))
            #expect(picked.disambiguator?.near == nil, "a copy is told by its name, not by where it is")
        }
        let firstTop = try #require(topology.resolve(original).numbers.first)
        #expect(topology.reference(toFace: firstTop) == original)

        // More copies leave the ones there were called what they were.
        let more = try await build(pins().replacingOccurrences(of: "instances = 3", with: "instances = 5"))
        let longer = try #require(try state("pins", in: more).topology)
        #expect(abs(try place(second, on: longer).x - 20) < 1e-9)
        #expect(longer.resolve("pin.end").numbers.count == 5)
    }

    @Test func aMirroredCopyCarriesItsFeaturesName() async throws {
        let built = try await build("""
        Body = body() {
          base = box(length = 40, width = 10, height = 2, position = [0, 0, -1])
          post = sketch(on = XY) {
          \(rectangle(SIMD2(9, -1), SIMD2(11, 1)))
          }
          pin = extrude(post, length = 5)
          both = mirrorFeatures([pin], origin = [0, 0, 0], normal = [1, 0, 0])
        }
        """)
        let topology = try #require(try state("both", in: built).topology)
        #expect(abs(try place(FaceReference(names: ["pin.end", "both.copy1"]), on: topology).x + 10) < 1e-9)
        let original = FaceReference(names: ["pin.end"], disambiguator: .init(isOriginal: true))
        #expect(abs(try place(original, on: topology).x - 10) < 1e-9)
    }

    @Test func aReferenceThatHasComeToMeanSeveralSaysSo() async throws {
        // One name, which the pattern has since put on three faces.
        let wide = try await build(pins("""
        polish = surface(faces = [pin.end], texture = polished)
        """))
        let polish = try state("polish", in: wide)
        #expect(polish.error == nil)
        #expect(polish.references == ["pin.end": .many(3)])
        #expect(polish.warning == "pin.end now matches 3 faces.")
        #expect(wide.1.model.parts.last?.finishes.count == 3)

        // Said in full it is one face, and nothing is wrong.
        let one = try await build(pins("""
        polish = surface(faces = [face(pin.end, pins.copy1)], texture = polished)
        """))
        #expect(try state("polish", in: one).warning == nil)
        #expect(try state("polish", in: one).references == ["pin.end + pins.copy1": .found])
        #expect(one.1.model.parts.last?.finishes.count == 1)
        #expect(one.0.script.contains("faces = [face(pin.end, pins.copy1)]"))

        let first = try await build(pins("""
        polish = surface(faces = [face(pin.end, original = true)], texture = polished)
        """))
        #expect(try state("polish", in: first).warning == nil)
        #expect(first.1.model.parts.last?.finishes.count == 1)
    }

    @Test func aBlendOnOneCopyLeavesTheOthers() async throws {
        // A fillet of radius r along an edge of length l takes (1 − π/4) r² l.
        let one = (1 - Double.pi / 4) * 0.25 * 2
        let whole = try await build(pins())
        let copy = try await build(pins("""
        round = fillet(radius = 0.5, edges = [edge(face(pin.end, pins.copy1), face(pin.e1, pins.copy1))])
        """))
        #expect(try state("round", in: copy).error == nil)
        #expect(try state("round", in: copy).warning == nil)
        #expect(abs(try volume("pins", in: whole) - (try volume("round", in: copy)) - one) < 1e-6)

        // Two names alone are that edge of every pin, as they always were,
        // and now it is said.
        let every = try await build(pins("""
        round = fillet(radius = 0.5, edges = [edge(pin.end, pin.e1)])
        """))
        #expect(try state("round", in: every).error == nil)
        #expect(abs(try volume("pins", in: whole) - (try volume("round", in: every)) - 3 * one) < 1e-6)
        #expect(try state("round", in: every).warning == "pin.end × pin.e1 now matches 3 edges.")
    }

    /// A block with a slot across its top: `rest` goes on working on it, in
    /// its body's braces, and `after` is written outside them.
    private func slotted(length: Double, _ rest: String = "", then after: String = "") -> String {
        """
        Body = body() {
          block = box(length = \(length), width = 20, height = 10, position = [\(length / 2), 10, 5])
          across = sketch(on = offsetPlane(XY, offset = 10)) {
          \(rectangle(SIMD2(8, -5), SIMD2(12, 25)))
          }
          slot = extrudeCut(across, length = 6, symmetric = true, reversed = false)
          \(rest)
        }
        \(after)
        """
    }

    @Test func thePiecesOfAFaceCutInTwoAreToldApart() async throws {
        let built = try await build(slotted(length: 20))
        let topology = try #require(try state("slot", in: built).topology)
        let pieces = topology.resolve("block.end").numbers
        #expect(pieces.count == 2)
        var picked = [FaceReference]()
        for number in pieces {
            let reference = try #require(topology.reference(toFace: number))
            #expect(topology.resolve(reference) == .one(number))
            // By a neighbor the other piece does not have, and by where it is.
            #expect(reference.disambiguator?.beside.isEmpty == false && reference.disambiguator?.near != nil)
            picked.append(reference)
        }
        #expect(picked[0] != picked[1])
        let left = try #require(picked.first { ($0.disambiguator?.near?.x ?? 100) < 8 })
        let right = try #require(picked.first { ($0.disambiguator?.near?.x ?? 0) > 12 })

        // A longer block moves the middle of the right piece well away from
        // where it was: its neighbor still says which it is.
        let longer = try await build(slotted(length: 60))
        let stretched = try #require(try state("slot", in: longer).topology)
        #expect(try place(left, on: stretched).x < 8)
        #expect(try place(right, on: stretched).x > 12)

        // With the neighbors forgotten, where it was decides.
        var nearOnly = left
        nearOnly.disambiguator?.beside = []
        #expect(try place(nearOnly, on: topology).x < 8)

        // Written and read back as it was.
        let script = try await build(slotted(length: 20, """
        polish = surface(faces = [\(ScriptName.face(left))], texture = polished)
        """))
        guard case let .surface(surface)? = script.0.features.last?.kind else {
            Issue.record("the last feature is the finish")
            return
        }
        #expect(surface.faces == [left])
        #expect(try state("polish", in: script).warning == nil)
        #expect(script.1.model.parts.last?.finishes.count == 1)
    }

    @Test func aNameOnBothPiecesSaysItIsTwo() async throws {
        let built = try await build(slotted(length: 20, """
        polish = surface(faces = [Body.block.end], texture = polished)
        lean = draft(faces = [Body.block.end, Body.block.u_min], angle = 2deg)
        """))
        #expect(try state("polish", in: built).warning == "block.end now matches 2 faces.")
        #expect(try state("lean", in: built).references == ["block.end": .many(2), "block.u_min": .found])
        #expect(try state("lean", in: built).warning == "block.end now matches 2 faces.")
        // An extrusion up to it goes by its plane, which the pieces share.
        let pegged = try await build(slotted(length: 20, then: """
        top = sketch(on = offsetPlane(XY, offset = 30)) {
        \(rectangle(SIMD2(2, 2), SIMD2(4, 4)))
        }
        peg = extrude(top, to = Body.block.end)
        """))
        #expect(try state("peg", in: pegged).error == nil)
        #expect(try state("peg", in: pegged).warning == nil)
    }

    @Test func theWallsOfAHollowAreToldApartByWhereTheyAre() async throws {
        func hollow(height: Double) -> String {
            """
            Body = body() {
              block = box(length = 20, width = 20, height = \(height), position = [10, 10, \(height / 2)])
              open = shell(thickness = 2, faces = [block.end])
            }
            """
        }
        let built = try await build(hollow(height: 10))
        let topology = try #require(try state("open", in: built).topology)
        // Five walls inside, all called by the shell's one name for them.
        let inside = topology.resolve("open.inner").numbers
        #expect(inside.count == 5)
        var floor: FaceReference?
        for number in inside {
            let reference = try #require(topology.reference(toFace: number))
            #expect(topology.resolve(reference) == .one(number))
            if let at = topology.faces[number - 1].at, abs(at.z - 2) < 1e-9 { floor = reference }
        }
        // The wall outside is its own name and no more.
        let outside = try #require(topology.resolve("block.start").numbers.first)
        #expect(topology.reference(toFace: outside) == "block.start")

        // A taller block has the same floor.
        let taller = try await build(hollow(height: 30))
        let grown = try #require(try state("open", in: taller).topology)
        #expect(abs(try place(try #require(floor), on: grown).z - 2) < 1e-9)
    }
}

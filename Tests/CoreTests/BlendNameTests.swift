// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// The faces a fillet or a chamfer makes are called by the faces their
/// edges lie between, so that taking an edge out of the blend leaves the
/// others called what they were.
@Suite struct BlendNameTests {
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

    private func edge(_ wall: String) -> String { "edge(block.end, block.\(wall))" }

    private func rounded(_ walls: [String], _ rest: String = "", blend: String = "fillet", size: String = "radius") -> String {
        """
        Body = body() {
          block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          round = \(blend)(\(size) = 2, edges = [\(walls.map(edge).joined(separator: ", "))])
          \(rest)
        }
        """
    }

    /// Where the one face called `name` is along x.
    private func x(of name: String, in built: (DocumentContents, Evaluation), on feature: String = "round") throws -> Double {
        let topology = try #require(try state(feature, in: built).topology)
        guard case let .one(number) = topology.resolve(FaceReference(name)) else {
            Issue.record("\(name) is \(topology.resolve(FaceReference(name)))")
            return .nan
        }
        return try #require(topology.faces[number - 1].at).x
    }

    @Test func shapedBlendsAreCalledByTheFacesTheirEdgesLieBetweenToo() async throws {
        for (blend, word) in [
            ("fillet(radius = 2, radii = [2, 3]", "round"),
            ("fillet(radius = 2, rho = 0.5", "round"),
            ("fillet(radius = 2, middleRadius = 1.4", "round"),
            ("chamfer(length = 1, lengths = [1, 2]", "bevel"),
        ] {
            let built = try await build("""
            Body = body() {
              block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
              round = \(blend), edges = [\(edge("u_min")), \(edge("u_max"))])
            }
            """)
            #expect(try state("round", in: built).error == nil, "\(blend)")
            #expect(try x(of: "round.\(word)_block_end_block_u_min", in: built) < 3, "\(blend)")
            #expect(try x(of: "round.\(word)_block_end_block_u_max", in: built) > 17, "\(blend)")
        }
        // One edge, its radius running along it.
        let running = try await build("""
        Body = body() {
          block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          round = fillet(radius = 2, endRadius = 4, edges = [\(edge("u_max"))])
        }
        """)
        #expect(try x(of: "round.round_block_end_block_u_max", in: running) > 15)
    }

    @Test func aRoundIsCalledByTheFacesItsEdgeLiesBetween() async throws {
        let both = try await build(rounded(["u_min", "u_max"]))
        #expect(try state("round", in: both).error == nil)
        #expect(try x(of: "round.round_block_end_block_u_min", in: both) < 2)
        #expect(try x(of: "round.round_block_end_block_u_max", in: both) > 18)
        // Nothing is called by its place in the list any more.
        let topology = try #require(try state("round", in: both).topology)
        #expect(topology.resolve("round.round_0").isLost && topology.resolve("round.round_1").isLost)

        // Whichever way round the edge's faces are said.
        let turned = try await build("""
        Body = body() {
          block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          round = fillet(radius = 2, edges = [edge(block.u_max, block.end)])
        }
        """)
        #expect(try x(of: "round.round_block_end_block_u_max", in: turned) > 18)
    }

    @Test func takingAnEdgeOutLeavesTheOthersCalledWhatTheyWere() async throws {
        let finish = "polish = surface(faces = [round.round_block_end_block_u_max], texture = polished)"
        let both = try await build(rounded(["u_min", "u_max"], finish))
        #expect(try state("polish", in: both).references == ["round.round_block_end_block_u_max": .found])
        #expect(both.1.model.parts.last?.finishes.count == 1)

        // The first edge taken out: the second was `round_1` and would be
        // `round_0` by its place, and the finish would have lost it.
        let one = try await build(rounded(["u_max"], finish))
        #expect(try state("polish", in: one).references == ["round.round_block_end_block_u_max": .found])
        #expect(try state("polish", in: one).error == nil)
        #expect(try x(of: "round.round_block_end_block_u_max", in: one, on: "polish") > 18)
        #expect(one.1.model.parts.last?.finishes.count == 1)

        // And an edge put in before it.
        let three = try await build(rounded(["v_min", "u_min", "u_max"], finish))
        #expect(try state("round", in: three).error == nil)
        #expect(try x(of: "round.round_block_end_block_u_max", in: three, on: "polish") > 18)
    }

    @Test func aBevelIsCalledTheSameWay() async throws {
        let built = try await build(rounded(["u_min", "u_max"], blend: "chamfer", size: "length"))
        #expect(try state("round", in: built).error == nil)
        #expect(try x(of: "round.bevel_block_end_block_u_min", in: built) < 2)
        #expect(try x(of: "round.bevel_block_end_block_u_max", in: built) > 18)
    }

    @Test func anOldDocumentsNumberIsTheEdgeItWas() async throws {
        // Written when a round was called by its edge's place in the list.
        let old = rounded(["u_min", "u_max"], """
        polish = surface(faces = [round.round_1], texture = polished)
        lean = draft(faces = [round.round_7], angle = 2deg)
        """)
        let contents = try DocumentContents(script: old)
        guard case let .surface(surface) = contents.features[2].kind else {
            Issue.record("the third feature is the finish")
            return
        }
        #expect(surface.faces == ["round.round_block_end_block_u_max"])
        #expect(contents.script.contains("faces = [round.round_block_end_block_u_max]"))
        // A number the blend has no edge for means nothing, and stays.
        #expect(contents.script.contains("faces = [round.round_7]"))
        #expect(try DocumentContents(script: contents.script).script == contents.script)

        let built = (contents, await Evaluator().evaluate(contents))
        #expect(try state("polish", in: built).references == ["round.round_block_end_block_u_max": .found])
        #expect(built.1.model.parts.last?.finishes.count == 1)
        #expect(try state("lean", in: built).references == ["round.round_7": .lost])
    }

    @Test func edgesBetweenFacesOfTheSameNamesAreNumberedAmongThemselves() {
        let piece = { (x: Double) in
            FaceReference(names: ["block.end"], disambiguator: .init(near: SIMD3(x, 0, 10)))
        }
        let blend = Feature.Blend(target: UUID(), edges: [
            EdgeReference(a: "Pad.e1", b: "Pad.end"),
            EdgeReference(a: piece(2), b: "slot.e1"),
            EdgeReference(a: "slot.e1", b: piece(18)),
            EdgeReference(a: FaceReference(names: ["pin.end", "pins.copy2"]), b: "pin.e1"),
        ])
        #expect(blend.faceKeys == [
            "Pad_e1_Pad_end", "block_end_slot_e1", "block_end_slot_e1_2", "pin_e1_pin_end_pins_copy2",
        ])
    }

    /// A chamfer too big for its face says so, and what to change, in
    /// place of the kernel's own words; what is built on it says to fix it
    /// first; and a failure of another kind keeps the kernel's detail.
    @Test func tooBigSaysSoPlainly() async throws {
        let built = try await build("""
        Body = body() {
          block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          cut = chamfer(length = 15, faces = [block.end])
          lid = fillet(radius = 1, edges = [edge(block.start, block.e0)])
        }
        """)
        let chamfer = try state("cut", in: built)
        let said = try #require(chamfer.error)
        #expect(said.hasPrefix("It is too big for its face: two of its chamfers, 15 mm wide each"), "\(said)")
        #expect(said.contains("Make it smaller"), "\(said)")
        let after = try #require(try state("lid", in: built).error)
        #expect(after == "It is built on cut, which did not build: fix that first.", "\(after)")

        let feature = Feature(name: "f", kind: .chamfer(Feature.Blend(target: UUID())))
        let other = BuildProblem.explained("numerical failure: projection did not converge", for: feature)
        #expect(other.hasPrefix("A calculation in the kernel did not settle."))
        #expect(other.hasSuffix("The kernel says: Projection did not converge."))
        #expect(BuildProblem.explained("Its axis is a datum that did not build.", for: feature)
            == "Its axis is a datum that did not build.")
    }
}

/// A fillet or a chamfer of a face taken whole, `faces = [Pad.end]`: every
/// edge round the face as it stands when the blend is built, which is what
/// picking the face and choosing Chamfer means.
@Suite struct BlendFaceTests {
    private let block = "block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])\n"

    /// A body of `statements`, each working on the body as the one before
    /// left it. Its own line is the first, so theirs are counted from 2.
    private func body(_ statements: String) -> String { "Body = body() {\n" + statements + "\n}\n" }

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

    private func volume(_ text: String, of name: String = "bevel") async throws -> Double {
        let built = try await build(text)
        let state = try state(name, in: built)
        #expect(state.error == nil, "\(name): \(state.error ?? "")")
        return try #require(state.info?.volume)
    }

    private func failure(_ text: String) -> ScriptError? {
        do {
            _ = try DocumentContents(script: text)
            return nil
        } catch {
            return error as? ScriptError
        }
    }

    private func edge(_ wall: String) -> String { "edge(block.end, block.\(wall))" }

    @Test func aFaceIsWrittenAsItWasPicked() throws {
        let text = body(block + "bevel = chamfer(length = 2, faces = [block.end])")
        let contents = try DocumentContents(script: text)
        guard case let .chamfer(blend) = contents.features[1].kind else {
            Issue.record("the second feature is the chamfer")
            return
        }
        #expect(blend.faces == ["block.end"] && blend.edges.isEmpty)
        // No `edges`, and no edge of the face counted out.
        #expect(contents.script.contains("bevel = chamfer(length = 2, faces = [block.end])"))
        #expect(!contents.script.contains("edge("))
        #expect(try DocumentContents(script: contents.script).script == contents.script)

        // With edges listed besides, both are written, the faces first.
        let both = try DocumentContents(script: body(block + "bevel = fillet(radius = 2, edges = [\(edge("u_min"))], faces = [block.start])"))
        #expect(both.script.contains("faces = [block.start], edges = [\(edge("u_min"))])"))
        #expect(try DocumentContents(script: both.script).script == both.script)
    }

    @Test func everyEdgeRoundTheFaceIsBeveled() async throws {
        let whole = try await volume(body(block + "bevel = chamfer(length = 2, faces = [block.end])"))
        // The slab the bevels are in, less what is left of it: a frustum
        // from 20 square to 16 square, 2 high.
        let left = 2.0 / 3 * (400 + 256 + 320)
        #expect(abs(whole - (4000 - (800 - left))) < 0.01, "\(whole)")
        // As the four edges listed one by one are.
        let listed = try await volume(
            body(block + "bevel = chamfer(length = 2, edges = [\(["u_min", "u_max", "v_min", "v_max"].map(edge).joined(separator: ", "))])")
        )
        #expect(abs(whole - listed) < 1e-6, "\(whole) against \(listed)")
    }

    @Test func theBevelsAreCalledAsThoseOfListedEdgesAre() async throws {
        let built = try await build(body(block + "bevel = chamfer(length = 2, faces = [block.end])"))
        let state = try state("bevel", in: built)
        let topology = try #require(state.topology)
        for wall in ["u_min", "u_max", "v_min", "v_max"] {
            #expect(!topology.resolve(FaceReference("bevel.bevel_block_end_block_\(wall)")).isLost, "\(wall)")
        }
        #expect(state.references == ["block.end": .found])
        #expect(state.warning == nil)
    }

    @Test func aFaceThatGainsASideHasThatEdgeTakenToo() async throws {
        // A plate of `sides` sides, its top face rounded whole.
        func rounds(sides: Int) async throws -> Int {
            let corners = (0..<sides).map { index -> (Double, Double) in
                let turn = 2 * Double.pi * Double(index) / Double(sides)
                return ((20 * cos(turn) * 1000).rounded() / 1000, (20 * sin(turn) * 1000).rounded() / 1000)
            }
            var lines = "", joins = ""
            for index in 0..<sides {
                let (from, to) = (corners[index], corners[(index + 1) % sides])
                lines += "  l\(index) = line(start = [\(from.0), \(from.1)], end = [\(to.0), \(to.1)])\n"
                joins += "  coincident([l\(index).end, l\((index + 1) % sides).start])\n"
            }
            let built = try await build("""
            Body = body() {
              outline = sketch(on = XY) {
              \(lines)\(joins)}
              plate = extrude(outline, length = 6)
              round = fillet(radius = 1, faces = [plate.end])
            }
            """)
            let state = try state("round", in: built)
            #expect(state.error == nil, "\(sides) sides: \(state.error ?? "")")
            let topology = try #require(state.topology)
            // Each round is called by the edge it is along.
            return Set(topology.faces.flatMap(\.names).filter { $0.hasPrefix("round.round_") }).count
        }
        #expect(try await rounds(sides: 4) == 4)
        // The same line of text, and the side the sketch gained is rounded.
        #expect(try await rounds(sides: 5) == 5)
    }

    @Test func aSecondLengthIsOnTheFacesBesideTheOneNamed() async throws {
        let v = try await volume(body(block + "bevel = chamfer(length = 1, secondLength = 3, faces = [block.end])"))
        // 1 back on the top, which is left 18 square, and 3 down the walls.
        let left = 3.0 / 3 * (400 + 324 + 360)
        #expect(abs(v - (4000 - (1200 - left))) < 0.01, "\(v)")
    }

    @Test func anEdgeListedAsWellIsTakenOnce() async throws {
        let whole = try await volume(body(block + "bevel = chamfer(length = 2, faces = [block.end])"))
        let both = try await volume(
            body(block + "bevel = chamfer(length = 2, faces = [block.end], edges = [edge(block.u_min, block.end)])")
        )
        #expect(abs(whole - both) < 1e-6, "\(whole) against \(both)")
        // And one that is not round the face is taken besides.
        let more = try await volume(
            body(block + "bevel = chamfer(length = 2, faces = [block.end], edges = [edge(block.u_min, block.start)])")
        )
        #expect(more < whole - 30, "\(more) against \(whole)")
    }

    @Test func edgesRoundAFaceAreSaidWithTheFaceFirst() {
        let topology = SolidTopology(
            faces: [.init(names: ["Pad.end"]), .init(names: ["Pad.e0"]), .init(names: ["Pad.e1"]), .init(names: [])],
            edges: [
                .init(faces: [2, 1]), .init(faces: [2, 3]), .init(faces: [1, 3]),
                // A seam, and an edge of a face with no name.
                .init(faces: [1, 1]), .init(faces: [1, 4]),
            ]
        )
        #expect(topology.edges(round: ["Pad.end"]) == [
            EdgeReference(a: "Pad.end", b: "Pad.e0"), EdgeReference(a: "Pad.end", b: "Pad.e1"),
        ])
        // Between two faces named, the one named first is first.
        #expect(topology.edges(round: ["Pad.e1", "Pad.end"]) == [
            EdgeReference(a: "Pad.end", b: "Pad.e0"), EdgeReference(a: "Pad.e1", b: "Pad.e0"),
            EdgeReference(a: "Pad.e1", b: "Pad.end"),
        ])
        #expect(topology.edges(round: ["Pad.gone"]).isEmpty)

        // What is built has the edges and no faces, each edge once.
        let blend = Feature.Blend(
            target: UUID(), edges: [EdgeReference(a: "Pad.e0", b: "Pad.end")], faces: ["Pad.end"], size: 1
        )
        let built = blend.resolved(on: topology)
        #expect(built.faces.isEmpty)
        #expect(built.edges == [EdgeReference(a: "Pad.e0", b: "Pad.end"), EdgeReference(a: "Pad.end", b: "Pad.e1")])
    }

    @Test func takingAFaceWholeLetsGoOfItsListedEdges() {
        // As a chamfer made of a face's four edges was written before.
        let round = ["e0", "e1", "e2", "e3"].map { EdgeReference(a: "Pad.end", b: FaceReference("Pad.\($0)")) }
        let other = EdgeReference(a: "Pad.start", b: "Pad.e0")
        let loose = EdgeReference(a: "Pad.end", b: "Slot.e1", exact: false)
        var blend = Feature.Blend(target: UUID(), edges: round + [other, loose], size: 2)
        blend.take(whole: "Pad.end")
        #expect(blend.faces == ["Pad.end"])
        #expect(blend.edges == [other, loose])
        // Taken again, nothing changes.
        blend.take(whole: "Pad.end")
        #expect(blend.faces == ["Pad.end"] && blend.edges == [other, loose])

        // A chamfer of two sizes keeps an edge the face is second of: its
        // first size is on the other face.
        var uneven = Feature.Blend(target: UUID(), edges: [
            EdgeReference(a: "Pad.end", b: "Pad.e0"), EdgeReference(a: "Pad.e1", b: "Pad.end"),
        ], size: 1)
        uneven.secondSize = 3
        uneven.take(whole: "Pad.end")
        #expect(uneven.edges == [EdgeReference(a: "Pad.e1", b: "Pad.end")])
    }

    @Test func whatIsOfEdgesCountedOutIsNotOfAFace() async throws {
        #expect(failure(body(block + "bevel = chamfer(length = 1)"))
            == ScriptError(line: 3, "'chamfer' needs 'faces = …' or 'edges = …'."))
        #expect(failure(body(block + "bevel = chamfer(length = 1, lengths = [1, 2], faces = [block.end])"))
            == ScriptError(line: 3, "A length for each edge is of edges listed in 'edges', not of whole faces."))
        #expect(failure(body(block + "round = fillet(radius = 1, endRadius = 2, faces = [block.end])"))
            == ScriptError(line: 3, "A radius that runs along its edge is of one edge."))

        // A face the solid has not got is said, and marked lost.
        let built = try await build(body(block + "bevel = chamfer(length = 1, faces = [block.lid])"))
        let state = try state("bevel", in: built)
        #expect(state.error?.contains("no face named block.lid") == true, "\(state.error ?? "built")")
        #expect(state.references == ["block.lid": .lost])
    }
}

/// What springrep can do that a feature now says: blends of each edge's
/// own size, of a size that runs along the edge, of a conic's or a smooth
/// section; a rounded wall; a draft from a parting line; a twisted sweep;
/// a loft on to a point and a developable one. Each built, measured, and
/// written back as it was read.
@Suite struct KernelOptionTests {
    private let block = "block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])\n"

    /// A body of `statements`, each working on the body as the one before
    /// left it.
    private func body(_ statements: String) -> String { "Body = body() {\n" + statements + "\n}\n" }

    private func volume(_ text: String, of name: String) async throws -> Double {
        try await info(text, of: name).volume
    }

    private func info(_ text: String, of name: String) async throws -> SolidInfo {
        let contents = try DocumentContents(script: text)
        let saved = contents.script
        #expect(try DocumentContents(script: saved).script == saved)
        let evaluation = await Evaluator().evaluate(contents)
        let feature = try #require(contents.features.first { $0.name == name })
        let state = try #require(evaluation.states[feature.id])
        #expect(state.error == nil, "\(name): \(state.error ?? "")")
        return try #require(state.info)
    }

    private func edge(_ wall: String) -> String { "edge(block.end, block.\(wall))" }

    @Test func aFilletRoundsEachEdgeAtItsOwnRadius() async throws {
        let v = try await volume(body(block + "round = fillet(radius = 2, radii = [2, 3], edges = [\(edge("u_min")), \(edge("u_max"))])"), of: "round")
        // A quarter round of radius r takes (1 − π/4)·r² from each length.
        let taken = (1 - Double.pi / 4) * (4 + 9) * 20
        #expect(abs(v - (4000 - taken)) < 0.5, "\(v)")
    }

    @Test func aFilletsRadiusRunsAlongItsEdge() async throws {
        let v = try await volume(body(block + "round = fillet(radius = 2, endRadius = 4, edges = [\(edge("u_min"))])"), of: "round")
        // r runs evenly from 2 to 4: ∫ r² over the edge is 20·(4 + 8 + 16)/3.
        let taken = (1 - Double.pi / 4) * 20 * 28 / 3
        #expect(abs(v - (4000 - taken)) < 0.5, "\(v)")
    }

    @Test func aFilletsSectionMayBeAConicOrSmooth() async throws {
        for shape in ["rho = 0.5", "middleRadius = 1.4"] {
            let v = try await volume(body(block + "round = fillet(radius = 2, \(shape), edges = [\(edge("u_min"))])"), of: "round")
            // Less than a chamfer at the same setback takes, and something.
            #expect(v > 4000 - 40 && v < 4000 - 1, "\(shape): \(v)")
        }
    }

    @Test func aChamferBevelsEachEdgeAtItsOwnDistanceOrOneThatRuns() async throws {
        let each = try await volume(body(block + "bevel = chamfer(length = 1, lengths = [1, 2], edges = [\(edge("u_min")), \(edge("u_max"))])"), of: "bevel")
        #expect(abs(each - (4000 - 10 - 40)) < 0.5, "\(each)")
        let running = try await volume(body(block + "bevel = chamfer(length = 1, endLength = 3, edges = [\(edge("u_min"))])"), of: "bevel")
        // d runs from 1 to 3: ∫ d²/2 over the edge is 20·(1 + 3 + 9)/6.
        #expect(abs(running - (4000 - 20 * 13 / 6)) < 0.5, "\(running)")
    }

    @Test func aRoundedWallIsTheSameThicknessAllRound() async throws {
        let inward = try await volume(body(block + "hollow = shell(thickness = 1, faces = [block.end], rounded = true)"), of: "hollow")
        // A box has no concave edge to round inside: as a plain shell.
        #expect(abs(inward - (4000 - 18 * 18 * 9)) < 0.5, "\(inward)")
        let sharp = try await volume(body(block + "hollow = shell(thickness = 1, faces = [block.end], outward = true)"), of: "hollow")
        let round = try await volume(body(block + "hollow = shell(thickness = 1, faces = [block.end], outward = true, rounded = true)"), of: "hollow")
        #expect(round < sharp - 1, "\(round) against \(sharp)")
    }

    @Test func aPartedDraftNarrowsBothWaysFromTheLine() async throws {
        let draft = "tilted = draft(angle = 3deg, faces = [block.u_min], origin = [0, 0, 5], pull = [0, 0, 1]"
        let plain = try await volume(body(block + draft + ")"), of: "tilted")
        let parted = try await volume(body(block + draft + ", parted = true)"), of: "tilted")
        // Plainly, what one half loses the other gains; parted, both lose
        // a wedge 5 high and 5·tan 3° deep.
        let wedge = 0.5 * 5 * 5 * tan(3 * Double.pi / 180) * 20
        #expect(abs(plain - 4000) < 0.5, "\(plain)")
        #expect(abs(parted - (4000 - 2 * wedge)) < 0.5, "\(parted)")
    }

    @Test func aSweepTwistsAlongOneLine() async throws {
        let twisted = try await info("""
        profile = sketch(on = XY) {
          e0 = line(start = [-2, -2], end = [2, -2])
          e1 = line(start = [2, -2], end = [2, 2])
          e2 = line(start = [2, 2], end = [-2, 2])
          e3 = line(start = [-2, 2], end = [-2, -2])
        }
        route = sketch(on = XZ) {
          e0 = line(start = [0, 0], end = [0, 20])
        }
        twisted = sweep(profile, path = route, twist = 90deg)
        """, of: "twisted")
        // Turning the square does not change how much there is of it, but
        // half way along, turned 45°, its corners reach out 2√2.
        #expect(abs(twisted.volume - 16 * 20) < 0.5, "\(twisted.volume)")
        #expect(twisted.max.x > 2.7 && twisted.max.y > 2.7, "\(twisted.max)")
    }

    @Test func aSolidIsOffsetAllRound() async throws {
        let grown = try await volume(body(block + "bigger = offset(distance = 1)"), of: "bigger")
        // Each face out by 1, a quarter cylinder along each edge and an
        // eighth of a ball at each corner.
        let expected = 4000 + 1600 + Double.pi / 4 * 200 + 4 / 3 * Double.pi
        #expect(abs(grown - expected) < 1, "\(grown)")
        let shrunk = try await volume(body(block + "smaller = offset(distance = -1)"), of: "smaller")
        #expect(abs(shrunk - 18 * 18 * 8) < 0.5, "\(shrunk)")
    }

    @Test func facesAreMovedOrThickenedIntoASlab() async throws {
        let pulled = try await volume(body(block + "taller = moveFaces(distance = 3, faces = [block.end])"), of: "taller")
        #expect(abs(pulled - 20 * 20 * 13) < 0.5, "\(pulled)")
        let pushed = try await volume(body(block + "lower = moveFaces(distance = -2, faces = [block.end])"), of: "lower")
        #expect(abs(pushed - 20 * 20 * 8) < 0.5, "\(pushed)")

        let text = block + "slab = thicken(block, thickness = 2, faces = [block.end])"
        #expect(abs(try await volume(text, of: "slab") - 800) < 0.5)
        // The slab is beside the block, which stays as it was.
        let contents = try DocumentContents(script: text)
        let evaluation = await Evaluator().evaluate(contents)
        let block = try #require(contents.features.first { $0.name == "block" })
        let kept = try #require(evaluation.states[block.id])
        #expect(!kept.isConsumed)
    }

    @Test func aCornerIsSetBack() async throws {
        let corner = "edges = [edge(block.end, block.u_min), edge(block.end, block.v_min), "
            + "edge(block.u_min, block.v_min)]"
        let plain = try await volume(body(block + "round = fillet(radius = 2, \(corner))"), of: "round")
        let setBack = try await volume(body(block + "round = fillet(radius = 2, setback = 4, \(corner))"), of: "round")
        // Rounds along 50 of edge take about (1 − π/4)·4·50; the corners
        // differ a little.
        #expect(setBack > 4000 - 50 && setBack < 4000 - 30, "\(setBack)")
        #expect(abs(setBack - plain) > 1e-3 && abs(setBack - plain) < 5, "\(setBack) against \(plain)")
    }

    @Test func aRibsEndIsMadeAFullRound() async throws {
        let v = try await volume("""
        Body = body() {
          rib = box(length = 20, width = 4, height = 10, position = [10, 2, 5])
          end = fullRound(faces = [rib.v_min, rib.end, rib.v_max])
        }
        """, of: "end")
        // The 4 by 2 end of its section a half circle of radius 2 instead.
        let taken = 20 * (8 - Double.pi * 2)
        #expect(abs(v - (800 - taken)) < 0.5, "\(v)")
    }

    @Test func aHelixGrowsOutEachTurn() async throws {
        let square = """
        square = sketch(on = XZ) {
          a = line(start = [5, 0], end = [6, 0])
          b = line(start = [6, 0], end = [6, 1])
          c = line(start = [6, 1], end = [5, 1])
          d = line(start = [5, 1], end = [5, 0])
        }

        """
        let coil = try await info(square + "coil = helix(square, axis = Y, pitch = 4, turns = 1, growth = 2)", of: "coil")
        // Its middle runs out from 5.5 to 7.5 in the turn: about 2π·6.5 long.
        #expect(abs(coil.volume - 2 * Double.pi * 6.5) < 2, "\(coil.volume)")
        #expect(coil.max.x > 7.6, "\(coil.max)")
        let flat = try await info(square + "flat = helix(square, axis = Y, pitch = 0, turns = 2, growth = 2)", of: "flat")
        #expect(flat.max.x > 9.6 && flat.max.z - flat.min.z < 1.5, "\(flat.min) \(flat.max)")
    }

    @Test func aSpiralKeepsItsProfileAsItStandsToTheAxis() async throws {
        // A flat strip, 2 out from the axis and 0.4 high: screwed, its top
        // edge is 0.4 above where it starts all the way up.
        let strip = """
        strip = sketch(on = XZ) {
          a = line(start = [5, 0], end = [7, 0])
          b = line(start = [7, 0], end = [7, 0.4])
          c = line(start = [7, 0.4], end = [5, 0.4])
          d = line(start = [5, 0.4], end = [5, 0])
        }

        """
        let screwed = try await info(strip + "coil = helix(strip, axis = Y, pitch = 4, turns = 3)", of: "coil")
        // Hardly growing, it is carried along the spiral instead, which
        // would turn the strip up on edge over three turns without the
        // twist that keeps it flat.
        let carried = try await info(strip + "coil = helix(strip, axis = Y, pitch = 4, turns = 3, growth = 0.001)", of: "coil")
        #expect(abs(carried.max.z - screwed.max.z) < 0.1, "\(carried.max) against \(screwed.max)")
        #expect(abs(carried.min.z - screwed.min.z) < 0.1, "\(carried.min) against \(screwed.min)")
        #expect(abs(carried.volume - screwed.volume) < screwed.volume * 0.02, "\(carried.volume) against \(screwed.volume)")
    }

    @Test func aSweepTwistsRoundABend() async throws {
        let twisted = try await info("""
        profile = sketch(on = XY) {
          e0 = line(start = [-0.5, -2], end = [0.5, -2])
          e1 = line(start = [0.5, -2], end = [0.5, 2])
          e2 = line(start = [0.5, 2], end = [-0.5, 2])
          e3 = line(start = [-0.5, 2], end = [-0.5, -2])
        }
        route = sketch(on = XZ) {
          up = line(start = [0, 0], end = [0, 10])
          bend = arc(start = [5, 15], end = [0, 10], center = [5, 10])
          across = line(start = [5, 15], end = [15, 15])
        }
        twisted = sweep(profile, path = route, twist = 90deg)
        """, of: "twisted")
        #expect(abs(twisted.volume - 4 * (20 + 2.5 * Double.pi)) < 0.5, "\(twisted.volume)")
        // At the end, turned the whole quarter turn, the 4 long side
        // stands up: 2 above the path at 15.
        #expect(twisted.max.z > 16.8, "\(twisted.max)")
    }

    @Test func aLoftRunsOnToAPointOrUnrollsFlat() async throws {
        let sections = """
        bottom = sketch(on = XY) {
          c = circle(center = [0, 0], radius = 5)
        }
        top = sketch(on = offsetPlane(XY, offset = 10)) {
          c = circle(center = [0, 0], radius = 3)
        }

        """
        let pointed = try await volume(sections + "tip = loft([bottom, top], ruled = true, apex = [0, 0, 20])", of: "tip")
        // A frustum and the cone on it to the point.
        let frustum = Double.pi * 10 / 3 * (25 + 15 + 9), cone = Double.pi * 9 * 10 / 3
        #expect(abs(pointed - (frustum + cone)) < frustum * 0.01, "\(pointed)")
        let developable = try await volume(sections + "duct = loft([bottom, top], developable = true)", of: "duct")
        // Two circles about one axis: the hull is the frustum.
        #expect(abs(developable - frustum) < frustum * 0.01, "\(developable)")
    }
}

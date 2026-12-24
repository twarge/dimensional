// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// A square of `side` with a corner at `corner`, as the lines of a sketch.
private func square(_ side: Double, at corner: SIMD2<Double> = .zero) -> String {
    let (x0, y0, x1, y1) = (corner.x, corner.y, corner.x + side, corner.y + side)
    return """
      e0 = line(start = [\(x0), \(y0)], end = [\(x1), \(y0)])
      e1 = line(start = [\(x1), \(y0)], end = [\(x1), \(y1)])
      e2 = line(start = [\(x1), \(y1)], end = [\(x0), \(y1)])
      e3 = line(start = [\(x0), \(y1)], end = [\(x0), \(y0)])
    """
}

/// A face said by every name it carries and what tells it from the others,
/// and the one place that turns that into faces.
@Suite struct FaceReferenceTests {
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

    /// A box with a hollow: a floor outside and one inside carrying its
    /// name, a lid cut in two, and a wall.
    private var hollow: SolidTopology {
        SolidTopology(
            faces: [
                .init(names: ["box.start"], id: 10, at: SIMD3(0, 0, 0)),
                .init(names: ["box.start", "shell.inner"], id: 11, at: SIMD3(0, 0, 2)),
                .init(names: ["box.end"], id: 12, at: SIMD3(-5, 0, 10)),
                .init(names: ["box.end"], id: 13, at: SIMD3(5, 0, 10)),
                .init(names: ["box.u_min"], id: 14, at: SIMD3(-10, 0, 5)),
                .init(names: ["box.u_max"], id: 15, at: SIMD3(10, 0, 5)),
            ],
            edges: [
                .init(faces: [3, 5]), .init(faces: [4, 6]), .init(faces: [3, 4]),
                .init(faces: [1, 5]), .init(faces: [1, 6]),
            ]
        )
    }

    @Test func aNameAloneIsEveryFaceCarryingIt() {
        #expect(hollow.resolve("box.u_min") == .one(5))
        #expect(hollow.resolve("box.start") == .many([1, 2]))
        #expect(hollow.resolve("box.end") == .many([3, 4]))
        #expect(hollow.resolve("box.lid") == .lost)
        #expect(hollow.resolve("box.lid").isLost)
    }

    @Test func everyNameOfAFaceSinglesItOut() {
        // The hollow's floor carries a name the floor outside does not.
        #expect(hollow.resolve(FaceReference(names: ["box.start", "shell.inner"])) == .one(2))
        #expect(hollow.reference(toFace: 2)?.names == ["box.start", "shell.inner"])
        #expect(hollow.reference(toFace: 5) == "box.u_min")
        #expect(hollow.kernelID(ofFace: 2) == 11)
        // A name the face has since lost is one it is not found by.
        #expect(hollow.resolve(FaceReference(names: ["box.start", "pocket.e1"])) == .lost)
    }

    @Test func whatElseIsSaidNarrowsTheFaces() {
        let original = FaceReference(names: ["box.start"], disambiguator: .init(isOriginal: true))
        #expect(hollow.resolve(original) == .one(1))
        let beside = FaceReference(names: ["box.end"], disambiguator: .init(beside: ["box.u_max"]))
        #expect(hollow.resolve(beside) == .one(4))
        let near = FaceReference(names: ["box.end"], disambiguator: .init(near: SIMD3(-4, 1, 10)))
        #expect(hollow.resolve(near) == .one(3))
        // A neighbor that has gone decides nothing, and the place does.
        let moved = FaceReference(
            names: ["box.end"], disambiguator: .init(beside: ["rib.e9"], near: SIMD3(6, 0, 10))
        )
        #expect(hollow.resolve(moved) == .one(4))
    }

    @Test func anEdgeIsWhereItsFacesMeet() {
        #expect(hollow.resolve(EdgeReference(a: "box.end", b: "box.u_min")) == .one(1))
        // The floor outside is said to be the one the name was given to.
        let floor = FaceReference(names: ["box.start"], disambiguator: .init(isOriginal: true))
        #expect(hollow.edgeReference(4) == EdgeReference(a: floor, b: "box.u_min"))
        #expect(hollow.resolve(EdgeReference(a: floor, b: "box.u_min")) == .one(4))
        // Two pieces of the lid meet two walls: two edges, and two meetings.
        let wide = EdgeReference(a: "box.end", b: FaceReference(names: ["box.u_min"]))
        #expect(hollow.meetings(of: wide).count == 1)
        #expect(hollow.resolve(EdgeReference(a: "box.lid", b: "box.u_min")) == .lost)
    }

    @Test func aReferenceIsWrittenAsANameWhereThatIsAllItIs() throws {
        let plain: FaceReference = "Pad.e3"
        #expect(String(decoding: try JSONEncoder().encode([plain]), as: UTF8.self) == "[\"Pad.e3\"]")
        // What a document held before there were references is a name.
        #expect(try JSONDecoder().decode([FaceReference].self, from: Data("[\"Pad.e3\"]".utf8)) == [plain])
        let old = Data(#"{"a":"Pad.e1","b":"Pad.end","exact":true}"#.utf8)
        #expect(try JSONDecoder().decode(EdgeReference.self, from: old) == EdgeReference(a: "Pad.e1", b: "Pad.end"))

        let full = FaceReference(
            names: ["Pad.e3", "Shell.inner"],
            disambiguator: .init(isOriginal: true, beside: ["Slot.e2"], near: SIMD3(1, 2, 3))
        )
        let data = try JSONEncoder().encode(full)
        #expect(try JSONDecoder().decode(FaceReference.self, from: data) == full)
        #expect(ScriptName.face(plain) == "Pad.e3")
        #expect(ScriptName.face(full)
            == "face(Pad.e3, Shell.inner, original = true, beside = [Slot.e2], near = [1, 2, 3])")
    }

    @Test func aFaceOfAHollowIsToldFromTheOthers() async throws {
        func peg(_ shell: String, to face: String) -> String {
            """
            Body = body() {
              block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
              open = shell(thickness = 2, faces = [block.end]\(shell))
            }
            top = sketch(on = offsetPlane(XY, offset = 20)) {
            \(square(4, at: SIMD2(8, 8)))
            }
            peg = extrude(top, to = \(face))
            """
        }
        // The walls of a hollow cut into a solid all carry the shell's one
        // name, so its floor is the one of them nearest where the floor is.
        let inside = try await build(peg("", to: "face(Body.open.inner, near = [10, 10, 2])"))
        let pegged = try state("peg", in: inside)
        #expect(pegged.error == nil)
        #expect(abs(try volume("peg", in: inside) - 16 * 18) < 1e-6)
        #expect(pegged.references == ["open.inner": .found])
        #expect(inside.0.script.contains("peg = extrude(top, to = face(Body.open.inner, near = [10, 10, 2]))"))
        let wall = try await build(peg("", to: "face(Body.open.inner, near = [10, 2, 6])"))
        #expect(try state("peg", in: wall).error?.contains("square to the sketch") == true)
        let any = try await build(peg("", to: "Body.open.inner"))
        #expect(try state("peg", in: any).references == ["open.inner": .many(5)])

        // A wall added outside leaves the faces where they were, each with
        // its name and the shell's: both names are the floor inside.
        let grown = try await build(peg(", outward = true", to: "face(Body.block.start, Body.open.inner)"))
        #expect(try state("peg", in: grown).error == nil)
        #expect(abs(try volume("peg", in: grown) - 16 * 20) < 1e-6)
        #expect(try state("peg", in: grown).references == ["block.start + open.inner": .found])
    }

    @Test func aBlendTakesAnEdgeBetweenFacesSaidInFull() async throws {
        func rounded(_ face: String) -> String {
            """
            Body = body() {
              block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
              round = fillet(radius = 2, edges = [edge(\(face), block.u_max)])
            }
            """
        }
        let plain = try await build(rounded("block.end"))
        let full = try await build(rounded("face(block.end, original = true)"))
        #expect(try state("round", in: full).error == nil)
        let (was, now) = (try volume("round", in: plain), try volume("round", in: full))
        #expect(abs(now - was) < 1e-6)
        #expect(now < 4000 - 1)
    }

    @Test func aLostReferenceIsMarkedAsOne() async throws {
        let built = try await build("""
        Body = body() {
          block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          open = shell(thickness = 2, faces = [block.end, block.lid])
        }
        round = body(from = Body.block) {
          round = fillet(radius = 2, edges = [edge(face(Body.block.end, pocket.e1), Body.block.u_max)])
        }
        """)
        let shell = try state("open", in: built)
        #expect(shell.error?.contains("no face named block.lid") == true)
        #expect(shell.references == ["block.end": .found, "block.lid": .lost])
        let blend = try state("round", in: built)
        #expect(blend.error != nil)
        #expect(blend.references == ["block.end + pocket.e1 × block.u_max": .lost])
    }

    @Test func aSolidSaysItsFacesWithoutBeingDrawn() async throws {
        let solid = try Kernel.run([
            "op": "block", "frame": Placement.identity.frame, "size": [20.0, 20.0, 10.0], "name": "block",
        ])
        let topology = try Kernel.topology(solid)
        #expect(topology.faces.count == 6 && topology.edges.count == 12)
        #expect(topology.faces.allSatisfy { $0.id != nil && $0.at != nil })
        // The same faces, by the same numbers, as the drawing of it has.
        let drawn = try Kernel.mesh(solid).topology
        #expect(Set(drawn.faces.map(\.id)) == Set(topology.faces.map(\.id)))
        let top = try #require(topology.resolve("block.end").numbers.first)
        let at = try #require(topology.faces[top - 1].at)
        #expect(abs(at.z - 10) < 1e-9)
    }
}

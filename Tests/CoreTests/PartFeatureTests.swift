// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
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

/// Shell, draft, sweep, loft and extruding up to a face: each read from
/// text, built by the kernel, measured, and written back as it was read.
@Suite struct PartFeatureTests {
    private func build(_ text: String) async throws -> (DocumentContents, Evaluation) {
        let contents = try DocumentContents(script: text)
        // What is written reads back as the same text.
        let saved = contents.script
        #expect(try DocumentContents(script: saved).script == saved)
        return (contents, await Evaluator().evaluate(contents))
    }

    private func state(_ name: String, in built: (DocumentContents, Evaluation)) throws -> Evaluation.State {
        let feature = try #require(built.0.features.first { $0.name == name })
        return try #require(built.1.states[feature.id])
    }

    private func volume(_ name: String, in built: (DocumentContents, Evaluation)) throws -> Double {
        let state = try state(name, in: built)
        #expect(state.error == nil)
        return try #require(state.info?.volume)
    }

    @Test func shellHollowsASolidAndOpensFaces() async throws {
        let built = try await build("""
        Body = body() {
          block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          open = shell(thickness = 2, faces = [block.end])
        }
        Body 2 = body() {
          other = box(length = 20, width = 20, height = 10, position = [50, 10, 5])
          closed = shell(thickness = 2, faces = [])
        }
        Body 3 = body() {
          third = box(length = 20, width = 20, height = 10, position = [90, 10, 5])
          grown = shell(thickness = 1, faces = [third.end], outward = true)
        }
        """)
        #expect(abs(try volume("open", in: built) - (4000 - 16 * 16 * 8)) < 1e-6)
        #expect(abs(try volume("closed", in: built) - (4000 - 16 * 16 * 6)) < 1e-6)
        #expect(abs(try volume("grown", in: built) - (22 * 22 * 11 - 4000)) < 1e-6)
        #expect(built.0.script.contains("open = shell(thickness = 2, faces = [block.end])"))
        #expect(built.0.script.contains("grown = shell(thickness = 1, faces = [third.end], outward = true)"))
        // The box is the shell's raw material now.
        #expect(try state("block", in: built).isConsumed)
    }

    @Test func shellSaysWhichFaceIsMissing() async throws {
        let built = try await build("""
        Body = body() {
          block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          open = shell(thickness = 2, faces = [block.lid])
        }
        """)
        let error = try #require(try state("open", in: built).error)
        #expect(error.contains("no face named block.lid"))
    }

    @Test func draftTiltsFacesAboutTheNeutralPlane() async throws {
        let built = try await build("""
        Body = body() {
          block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          tapered = draft(angle = 5deg, faces = [block.u_min, block.u_max, block.v_min, block.v_max], origin = [0, 0, 0], pull = [0, 0, 1])
        }
        """)
        // A frustum of a pyramid: the base stays, the top is narrower all round.
        let top = 20 - 2 * 10 * tan(5 * Double.pi / 180)
        let expected = 10.0 / 3 * (400 + top * top + 20 * top)
        #expect(abs(try volume("tapered", in: built) - expected) < 1e-6)

        // Hinged at the top instead, it is the base that grows.
        let hinged = try await build("""
        Body = body() {
          block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          tapered = draft(angle = 5deg, faces = [block.u_min, block.u_max, block.v_min, block.v_max], origin = [0, 0, 10])
        }
        """)
        let base = 20 + 2 * 10 * tan(5 * Double.pi / 180)
        #expect(abs(try volume("tapered", in: hinged) - 10.0 / 3 * (400 + base * base + 20 * base)) < 1e-6)
        #expect(hinged.0.script.contains("origin = [0, 0, 10], pull = [0, 0, 1])"))
    }

    @Test func sweepCarriesAProfileAlongAPath() async throws {
        // A 2 by 2 square about the origin, carried up 10, round a quarter
        // turn of radius 5 and on another 10.
        let sketches = """
        section = sketch(on = XY) {
        \(square(2, at: SIMD2(-1, -1)))
        }
        route = sketch(on = XZ) {
          up = line(start = [0, 0], end = [0, 10])
          bend = arc(start = [5, 15], end = [0, 10], center = [5, 10])
          across = line(start = [5, 15], end = [15, 15])
        }
        """
        let swept = 4 * (20 + 2.5 * Double.pi)
        let alone = try await build(sketches + "\npipe = sweep(section, path = route)\n")
        #expect(abs(try volume("pipe", in: alone) - swept) < 1e-6)
        #expect(alone.0.script.contains("pipe = sweep(section, path = route)"))

        let added = try await build(
            "Body = body() {\nbase = box(length = 10, width = 10, height = 2, position = [0, 0, -1])\n" + sketches
                + "\npipe = sweep(section, path = route)\n}\n"
        )
        #expect(abs(try volume("pipe", in: added) - (200 + swept)) < 1e-6)
        #expect(try state("base", in: added).isConsumed)

        let cut = try await build(
            "Body = body() {\nbase = box(length = 40, width = 10, height = 30, position = [10, 0, 10])\n" + sketches
                + "\nduct = sweepCut(section, path = route)\n}\n"
        )
        #expect(abs(try volume("duct", in: cut) - (12000 - swept)) < 1e-6)
    }

    @Test func sweepSaysWhatIsWrongWithAPath() async throws {
        let built = try await build("""
        section = sketch(on = XY) {
        \(square(2, at: SIMD2(-1, -1)))
        }
        route = sketch(on = XZ) {
          up = line(start = [0, 3], end = [0, 10])
        }
        pipe = sweep(section, path = route)
        """)
        let error = try #require(try state("pipe", in: built).error)
        #expect(error.contains("does not start on the profile's plane"))
    }

    @Test func loftRunsThroughItsSections() async throws {
        let sketches = """
        bottom = sketch(on = XY) {
        \(square(10))
        }
        middle = sketch(on = offsetPlane(XY, offset = 12)) {
        \(square(4))
        }
        top = sketch(on = offsetPlane(XY, offset = 24)) {
        \(square(10))
        }
        """
        let frustum = 12.0 / 3 * (100 + 16 + 40)
        let ruled = try await build(sketches + "\nhorn = loft([bottom, middle], ruled = true)\n")
        #expect(abs(try volume("horn", in: ruled) - frustum) < 1e-6)
        #expect(ruled.0.script.contains("horn = loft([bottom, middle], ruled = true)"))

        // Smooth through three, a side runs along a parabola from 10 to 4
        // and back, whose square integrates to this.
        let smooth = try await build(sketches + "\nvase = loft([bottom, middle, top])\n")
        #expect(abs(try volume("vase", in: smooth) - 940.8) < 1e-6)

        let cut = try await build(
            "Body = body() {\nblock = box(length = 20, width = 20, height = 14, position = [5, 5, 6])\n" + sketches
                + "\nhollow = loftCut([bottom, middle], ruled = true)\n}\n"
        )
        #expect(abs(try volume("hollow", in: cut) - (5600 - frustum)) < 1e-6)

        let added = try await build(
            "Body = body() {\nblock = box(length = 10, width = 10, height = 3, position = [5, 5, -1.5])\n" + sketches
                + "\nspire = loft([bottom, middle], ruled = true)\n}\n"
        )
        #expect(abs(try volume("spire", in: added) - (300 + frustum)) < 1e-6)
    }

    @Test func extrudeStopsAtANamedFace() async throws {
        let built = try await build("""
        Body = body() {
          block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          beside = sketch(on = offsetPlane(XY, offset = 30)) {
          \(square(4, at: SIMD2(10, 10)))
          }
          post = extrude(beside, to = block.end)
        }
        above = sketch(on = offsetPlane(XY, offset = 25)) {
        \(square(4, at: SIMD2(2, 2)))
        }
        peg = extrude(above, to = Body.block.end)
        """)
        // A solid of its own measures to the box and leaves it where it is.
        #expect(abs(try volume("peg", in: built) - 16 * 15) < 1e-6)
        #expect(abs(try volume("post", in: built) - (4000 + 16 * 20)) < 1e-6)
        #expect(built.0.script.contains("peg = extrude(above, to = Body.block.end)"))
        #expect(built.0.script.contains("post = extrude(beside, to = block.end)"))

        // From below, the same face is reached going the other way, and
        // what lies behind the sketch plane is added to it.
        let below = try await build("""
        block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
        under = sketch(on = offsetPlane(XY, offset = -5)) {
        \(square(4, at: SIMD2(2, 2)))
        }
        peg = extrude(under, to = block.start, lengthBehind = 1)
        """)
        #expect(abs(try volume("peg", in: below) - 16 * 6) < 1e-6)
        #expect(try state("block", in: below).isConsumed == false)
    }

    @Test func extrudeStopsAtATiltedFace() async throws {
        // The drafted face is the plane x + z = 20. A square in the YZ
        // plane, from z = 2 to 6, reaches it between x = 14 and x = 18.
        let built = try await build("""
        Body = body() {
          block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          leaning = draft(angle = 45deg, faces = [block.u_max], origin = [0, 0, 0], pull = [0, 0, 1])
        }
        side = sketch(on = YZ) {
        \(square(4, at: SIMD2(8, 2)))
        }
        wedge = extrude(side, to = Body.block.u_max)
        """)
        #expect(abs(try volume("wedge", in: built) - 16 * 16) < 1e-6)
        #expect(try state("leaning", in: built).isConsumed == false)
    }

    /// How far a solid reaches along Z.
    private func heights(_ name: String, in built: (DocumentContents, Evaluation)) throws -> [Double] {
        let state = try state(name, in: built)
        #expect(state.error == nil, "\(state.error ?? "")")
        let info = try #require(state.info)
        return [info.min.z, info.max.z].map { ($0 * 1e6).rounded() / 1e6 }
    }

    @Test func extrudeStartsOnFromItsSketch() async throws {
        // Begun 5 on from its sketch, the way it runs: up from 5, or
        // reversed down from -5; symmetric about there; its taper counted
        // from there; and what is behind is behind there.
        let built = try await build("""
        outline = sketch(on = XY) {
        \(square(4))
        }
        raised = extrude(outline, length = 4, startOffset = 5)
        sunk = extrude(outline, length = 4, startOffset = 5, reversed = true)
        both = extrude(outline, length = 4, startOffset = 5, symmetric = true)
        flared = extrude(outline, length = 4, startOffset = 5, taper = 10deg)
        back = extrude(outline, length = 4, lengthBehind = 2, startOffset = -1)
        aslant = extrude(outline, length = 4, startOffset = 5, direction = [1, 0, 1])
        """)
        #expect(try heights("raised", in: built) == [5, 9])
        #expect(abs(try volume("raised", in: built) - 64) < 1e-6)
        #expect(try heights("sunk", in: built) == [-9, -5])
        #expect(try heights("both", in: built) == [3, 7])
        #expect(try heights("flared", in: built) == [5, 9])
        // The outline is the sketch's where it starts, and widens from there.
        let flared = try #require(try state("flared", in: built).info)
        #expect(abs(flared.min.x + 4 * tan(10 * Double.pi / 180)) < 1e-4, "\(flared.min.x)")
        #expect(abs(flared.volume - 16 * 4) > 1)
        #expect(try heights("back", in: built) == [-3, 3])
        #expect(abs(try volume("back", in: built) - 96) < 1e-6)
        // Aslant, it starts further along its own way: 5 up is 5 across.
        let aslant = try #require(try state("aslant", in: built).info)
        #expect(try heights("aslant", in: built) == [5, 9])
        #expect(abs(aslant.min.x - 5) < 1e-6 && abs(aslant.max.x - 13) < 1e-6, "\(aslant.min.x) \(aslant.max.x)")
        let saved = built.0.script
        #expect(saved.contains("raised = extrude(outline, length = 4, startOffset = 5)"), "\(saved)")
        #expect(saved.contains("sunk = extrude(outline, length = 4, startOffset = 5, reversed = true)"), "\(saved)")
        #expect(saved.contains("back = extrude(outline, length = 4, lengthBehind = 2, startOffset = -1)"), "\(saved)")

        // A drawing's length is from where it starts, and the offset is a
        // size of its own, from the sketch's plane.
        let raised = try #require(built.0.features.first { $0.name == "raised" })
        let drivers = built.0.drawingDrivers(of: raised.id)
        let length = try #require(drivers.first { $0.id == "raised/length" })
        #expect(length.ends.map(\.at.z) == [5, 9] && length.value == 4)
        let offset = try #require(drivers.first { $0.id == "raised/startOffset" })
        #expect(offset.ends.map(\.at.z) == [0, 5] && offset.value == 5)
    }

    @Test func extrudeGoesTwoSided() async throws {
        // A length one way and a second the other, from where it starts;
        // reversed, the two swap; right through one way, the second is
        // still its own length the other.
        let built = try await build("""
        outline = sketch(on = XY) {
        \(square(4))
        }
        both = extrude(outline, length = 6, lengthBehind = 2)
        turned = extrude(outline, length = 6, lengthBehind = 2, reversed = true)
        lifted = extrude(outline, length = 6, lengthBehind = 2, startOffset = 10)
        Body = body() {
          block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          hole = sketch(on = offsetPlane(XY, offset = 4)) {
          \(square(2, at: SIMD2(10, 10)))
          }
          slot = extrudeCut(hole, lengthBehind = 1, reversed = false)
        }
        """)
        #expect(try heights("both", in: built) == [-2, 6])
        #expect(abs(try volume("both", in: built) - 16 * 8) < 1e-6)
        #expect(try heights("turned", in: built) == [-6, 2])
        #expect(try heights("lifted", in: built) == [8, 16])
        // Through the top from 4 up, and 1 down from there: 2 by 2 by 7.
        #expect(abs(try volume("slot", in: built) - (20 * 20 * 10 - 4 * 7)) < 1e-6)
        let saved = built.0.script
        #expect(saved.contains("both = extrude(outline, length = 6, lengthBehind = 2)"), "\(saved)")
        #expect(saved.contains("turned = extrude(outline, length = 6, lengthBehind = 2, reversed = true)"), "\(saved)")

        // On a drawing each side is a dimension of its own, from where it starts.
        let both = try #require(built.0.features.first { $0.name == "both" })
        let drivers = built.0.drawingDrivers(of: both.id)
        let length = try #require(drivers.first { $0.id == "both/length" })
        #expect(length.ends.map(\.at.z) == [0, 6] && length.value == 6)
        let second = try #require(drivers.first { $0.id == "both/lengthBehind" })
        #expect(second.ends.map(\.at.z) == [0, -2] && second.value == 2)
        let lifted = try #require(built.0.features.first { $0.name == "lifted" })
        let raised = try #require(built.0.drawingDrivers(of: lifted.id).first { $0.id == "lifted/lengthBehind" })
        #expect(raised.ends.map(\.at.z) == [10, 8])
    }

    @Test func extrudeSecondSideHasItsOwnExtent() async throws {
        // The second side goes to a face, found or named, or right through,
        // as the first may; and symmetric up to a face is as far each way.
        let built = try await build("""
        floor = box(length = 20, width = 20, height = 5, position = [10, 10, -17.5])
        roof = box(length = 20, width = 20, height = 5, position = [10, 10, 22.5])
        outline = sketch(on = XY) {
        \(square(4, at: SIMD2(2, 2)))
        }
        down = extrude(outline, length = 3, toBehind = floor.end)
        under = extrude(outline, length = 3, toBehind = floor.end, offsetBehind = 1)
        turned = extrude(outline, length = 3, toBehind = roof.start, reversed = true)
        span = extrude(outline, to = roof.start, toBehind = floor.end)
        mirror = extrude(outline, to = roof.start, symmetric = true)
        Body = body() {
          block = box(length = 20, width = 20, height = 10, position = [50, 10, 5])
          hole = sketch(on = offsetPlane(XY, offset = 4)) {
          \(square(2, at: SIMD2(50, 10)))
          }
          bore = extrudeCut(hole, length = 1, extentBehind = throughAll)
        }
        Deck = body() {
          slab = box(length = 20, width = 20, height = 10, position = [90, 10, 5])
          pit = sketch(on = offsetPlane(XY, offset = 4)) {
          \(square(2, at: SIMD2(90, 10)))
          }
          sink = extrudeCut(pit, length = 1, extentBehind = toFirst, reversed = false)
        }
        Pier = body() {
          pier = box(length = 20, width = 20, height = 10, position = [130, 10, 5])
          well = sketch(on = offsetPlane(XY, offset = 4)) {
          \(square(2, at: SIMD2(130, 10)))
          }
          shaft = extrudeCut(well, extent = toFirst, extentBehind = toLast, offsetBehind = 2)
        }
        """)
        // 3 up, and down to the floor's top at -15, or 1 beneath it.
        #expect(try heights("down", in: built) == [-15, 3])
        #expect(try heights("under", in: built) == [-16, 3])
        #expect(try state("down", in: built).references["floor.end"] == .found)
        #expect(try state("floor", in: built).isConsumed == false)
        // Reversed, 3 down and up to the roof's underside.
        #expect(try heights("turned", in: built) == [-3, 20])
        // From one face to another, and both ways as far as the one.
        #expect(try heights("span", in: built) == [-15, 20])
        #expect(try heights("mirror", in: built) == [-20, 20])
        // A cut goes into its solid, here 1 down from 4, and the other way
        // right through the top: 2 by 2 by 7.
        #expect(abs(try volume("bore", in: built) - (4000 - 28)) < 1e-6)
        // 1 up from 4, and down to the first face that way, the underside.
        #expect(abs(try volume("sink", in: built) - (4000 - 20)) < 1e-6)
        // Down to the underside, and up to 2 beneath the top, inside: 2 by 2 by 8.
        #expect(abs(try volume("shaft", in: built) - (4000 - 32)) < 1e-6)
        let saved = built.0.script
        #expect(saved.contains("down = extrude(outline, length = 3, toBehind = floor.end)"), "\(saved)")
        #expect(saved.contains("under = extrude(outline, length = 3, toBehind = floor.end, offsetBehind = 1)"), "\(saved)")
        #expect(saved.contains("span = extrude(outline, to = roof.start, toBehind = floor.end)"), "\(saved)")
        #expect(saved.contains("bore = extrudeCut(hole, length = 1, extentBehind = throughAll)"), "\(saved)")
        #expect(saved.contains("sink = extrudeCut(pit, length = 1, extentBehind = toFirst, reversed = false)"), "\(saved)")
        #expect(saved.contains("shaft = extrudeCut(well, extent = toFirst, extentBehind = toLast, offsetBehind = 2)"), "\(saved)")
        // A second side that is not a length is no dimension on a drawing.
        let down = try #require(built.0.features.first { $0.name == "down" })
        #expect(!built.0.drawingDrivers(of: down.id).contains { $0.id == "down/lengthBehind" })
        // A length and something to go to are not both said.
        #expect(throws: (any Error).self) {
            _ = try DocumentContents(script: """
            outline = sketch(on = XY) {
            \(square(4))
            }
            both = extrude(outline, length = 3, lengthBehind = 2, extentBehind = throughAll)
            """)
        }
    }

    @Test func extrudeGoesUpToAPlane() async throws {
        // Up to a datum plane, which is no face of anything: above or
        // beneath, with an offset on past it, a second side down to one,
        // both ways, and a plane given outright.
        let built = try await build("""
        block = box(length = 20, width = 20, height = 2, position = [50, 10, 1])
        above = datumPlane([block.end], offset = 5)
        below = datumPlane([block.end], offset = -6)
        outline = sketch(on = XY) {
        \(square(4))
        }
        up = extrude(outline, to = above)
        past = extrude(outline, to = above, offset = 1)
        down = extrude(outline, to = below, offset = 1)
        both = extrude(outline, length = 3, toBehind = below, offsetBehind = -1)
        twin = extrude(outline, to = above, symmetric = true)
        given = extrude(outline, to = { origin = [0, 0, 10], normal = [1, 0, 1] })
        """)
        #expect(try heights("up", in: built) == [0, 7])
        #expect(try heights("past", in: built) == [0, 8])
        #expect(try heights("down", in: built) == [-5, 0])
        #expect(try heights("both", in: built) == [-3, 3])
        #expect(try heights("twin", in: built) == [-7, 7])
        // The plane x + z = 10 is 10 - x above the square, 8 on average.
        #expect(abs(try volume("given", in: built) - 16 * 8) < 1e-6)
        let saved = built.0.script
        #expect(saved.contains("up = extrude(outline, to = above)"), "\(saved)")
        #expect(saved.contains("both = extrude(outline, length = 3, toBehind = below, offsetBehind = -1)"), "\(saved)")
        #expect(saved.contains("given = extrude(outline, to = { origin = [0, 0, 10], normal = [1, 0, 1] })"), "\(saved)")
        // The datum is among what it is built from.
        let up = try #require(built.0.features.first { $0.name == "up" })
        let above = try #require(built.0.features.first { $0.name == "above" })
        #expect(up.datumInputs == [above.id])
    }

    @Test func extrudeGoesUpToAFaceAlongItsOwnDirection() async throws {
        // A slab and a lid 6 above it, and pads from the slab along (1, 0, 2):
        // up to the first face, up to the lid's underside by name and 1 into
        // it, and a second side up to the first face the other way.
        let built = try await build("""
        Body = body() {
          slab = box(length = 40, width = 20, height = 4, position = [20, 10, 2])
          lid = box(length = 40, width = 20, height = 2, position = [20, 10, 11], union = false)
          both = union(lid)
          foot = sketch(on = offsetPlane(XY, offset = 4)) {
          \(square(4, at: SIMD2(10, 10)))
          }
          strut = extrude(foot, extent = toFirst, direction = [1, 0, 2])
          heel = sketch(on = offsetPlane(XY, offset = 4)) {
          \(square(4, at: SIMD2(24, 10)))
          }
          brace = extrude(heel, to = lid.start, offset = 1, direction = [1, 0, 2])
          waist = sketch(on = offsetPlane(XY, offset = 7)) {
          \(square(2, at: SIMD2(34, 4)))
          }
          tie = extrude(waist, length = 1, extentBehind = toFirst, direction = [1, 0, 2])
        }
        """)
        let before = 3200.0 + 1600
        // 6 high between the two, whatever way it leans.
        #expect(abs(try volume("strut", in: built) - (before + 16 * 6)) < 1e-6)
        // The same again: what goes 1 into the lid is in the lid already.
        #expect(abs(try volume("brace", in: built) - (before + 2 * 16 * 6)) < 1e-6)
        // 3 down to the slab and 1 up.
        #expect(abs(try volume("tie", in: built) - (before + 2 * 16 * 6 + 4 * 4)) < 1e-6)
        let saved = built.0.script
        #expect(saved.contains("strut = extrude(foot, extent = toFirst, direction = [1, 0, 2])"), "\(saved)")
    }

    @Test func extrudeGoesUpToTheShape() async throws {
        // Up to the solid itself, whatever faces are there: down onto a
        // block and the riser on half of it, and out of a block's material.
        let built = try await build("""
        Body = body() {
          block = box(length = 20, width = 20, height = 4, position = [10, 10, 2])
          riser = box(length = 10, width = 20, height = 4, position = [15, 10, 6], union = false)
          stepped = union(riser)
          over = sketch(on = offsetPlane(XY, offset = 12)) {
          \(square(8, at: SIMD2(6, 6)))
          }
          drop = extrude(over, extent = toShape, reversed = true)
        }
        Deck = body() {
          slab = box(length = 20, width = 20, height = 10, position = [50, 10, 5])
          pit = sketch(on = offsetPlane(XY, offset = 6)) {
          \(square(2, at: SIMD2(50, 10)))
          }
          vent = extrudeCut(pit, extent = toShape, reversed = false)
        }
        Pier = body() {
          pier = box(length = 20, width = 20, height = 4, position = [90, 10, 2])
          high = sketch(on = offsetPlane(XY, offset = 10)) {
          \(square(4, at: SIMD2(88, 8)))
          }
          post = extrude(high, extent = toShape, lengthBehind = 2, reversed = true)
        }
        """)
        // 8 down onto the block over 4 of its width, and 4 down onto the riser over the other 4.
        #expect(abs(try volume("drop", in: built) - (1600 + 800 + 4 * 8 * 8 + 4 * 8 * 4)) < 1e-6)
        // From 6 up and out through the top at 10: 2 by 2 by 4.
        #expect(abs(try volume("vent", in: built) - (4000 - 16)) < 1e-6)
        // 6 down onto the block, and 2 up the other way.
        #expect(abs(try volume("post", in: built) - (1600 + 16 * 8)) < 1e-6)
        let saved = built.0.script
        #expect(saved.contains("drop = extrude(over, extent = toShape, reversed = true)"), "\(saved)")
        #expect(saved.contains("vent = extrudeCut(pit, extent = toShape, reversed = false)"), "\(saved)")
        #expect(saved.contains("post = extrude(high, extent = toShape, lengthBehind = 2, reversed = true)"), "\(saved)")
    }

    @Test func extrudeStartsAtAFaceOrAPlane() async throws {
        let built = try await build("""
        Body = body() {
          block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          on = sketch(on = XY) {
          \(square(4, at: SIMD2(10, 10)))
          }
          boss = extrude(on, length = 3, start = block.end)
        }
        roof = box(length = 20, width = 20, height = 5, position = [10, 10, 22.5])
        above = datumPlane([Body.block.end], offset = 5)
        outline = sketch(on = offsetPlane(XY, offset = -30)) {
        \(square(4, at: SIMD2(2, 2)))
        }
        peg = extrude(outline, length = 3, start = Body.block.end)
        stud = extrude(outline, length = 3, start = Body.block.end, startOffset = 2, reversed = true)
        reach = extrude(outline, to = roof.start, start = Body.block.end)
        lifted = extrude(outline, length = 2, start = above, startOffset = 1)
        given = extrude(outline, length = 2, start = { origin = [0, 0, 7], normal = [0, 0, 1] })
        """)
        // On the body it joins, from the body's own top.
        #expect(abs(try volume("boss", in: built) - (4000 + 48)) < 1e-6)
        #expect(try heights("boss", in: built) == [0, 13])
        // A solid of its own starts at the face and leaves the face's solid.
        #expect(try heights("peg", in: built) == [10, 13])
        #expect(try state("boss", in: built).isConsumed == false)
        #expect(try state("peg", in: built).references["block.end"] == .found)
        // Its offset goes the way it runs, from the face.
        #expect(try heights("stud", in: built) == [5, 8])
        // From one solid's face up to another's.
        #expect(try heights("reach", in: built) == [10, 20])
        #expect(abs(try volume("reach", in: built) - 160) < 1e-6)
        #expect(try state("roof", in: built).isConsumed == false)
        #expect(try heights("lifted", in: built) == [16, 18])
        #expect(try heights("given", in: built) == [7, 9])
        let saved = built.0.script
        #expect(saved.contains("boss = extrude(on, length = 3, start = block.end)"), "\(saved)")
        #expect(saved.contains("stud = extrude(outline, length = 3, start = Body.block.end, startOffset = 2, reversed = true)"), "\(saved)")
        #expect(saved.contains("reach = extrude(outline, to = roof.start, start = Body.block.end)"), "\(saved)")
        #expect(saved.contains("lifted = extrude(outline, length = 2, start = above, startOffset = 1)"), "\(saved)")
        #expect(saved.contains("given = extrude(outline, length = 2, start = { origin = [0, 0, 7], normal = [0, 0, 1] })"), "\(saved)")

        // A drawing's length is from the face, where the build found it.
        let peg = try #require(built.0.features.first { $0.name == "peg" })
        let planes = built.1.states.compactMapValues(\.plane)
        let length = try #require(built.0.drawingDrivers(of: peg.id, planes: planes).first { $0.id == "peg/length" })
        #expect(length.ends.map(\.at.z) == [10, 13])
        // Not found, it is not guessed at.
        #expect(built.0.drawingDrivers(of: peg.id).allSatisfy { $0.id != "peg/length" })

        // The face is the second block's where all of it comes a second
        // time: the start follows it, each named through its own body.
        var merged = built.0
        merged.merge(built.0)
        #expect(merged.script.contains("  peg = extrude(outline, length = 3, start = Body 2.block.end)\n"), "\(merged.script)")
        let again = try #require(merged.features.last { $0.label == "peg" })
        #expect(again.name == "peg~2" && merged.features.contains { $0.name == "block~2" })
        #expect(try DocumentContents(script: merged.script).script == merged.script)
    }

    @Test func extrudeStartsAtATiltedFace() async throws {
        // The drafted face is the plane x + z = 20. A square on the ground
        // from x = 12 to 16 meets it between z = 4 and z = 8: both ends of
        // the sweep are tilted as it is, its length apart.
        let built = try await build("""
        Body = body() {
          block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          leaning = draft(angle = 45deg, faces = [block.u_max], origin = [0, 0, 0], pull = [0, 0, 1])
        }
        ground = sketch(on = XY) {
        \(square(4, at: SIMD2(12, 2)))
        }
        ramp = extrude(ground, length = 3, start = Body.block.u_max)
        under = extrude(ground, length = 3, start = Body.block.u_max, startOffset = 1, reversed = true)
        lid = box(length = 40, width = 40, height = 2, position = [10, 10, 31])
        column = extrude(ground, to = lid.start, start = Body.block.u_max)
        flared = extrude(ground, length = 3, start = Body.block.u_max, taper = 5deg)
        edgeways = extrude(ground, length = 3, start = Body.block.v_min)
        lost = extrude(ground, length = 3, start = Body.block.nowhere)
        """)
        #expect(abs(try volume("ramp", in: built) - 48) < 1e-6)
        #expect(try heights("ramp", in: built) == [4, 11])
        #expect(try state("leaning", in: built).isConsumed == false)
        // Reversed, 1 on from the face the way it runs, which is down.
        #expect(abs(try volume("under", in: built) - 48) < 1e-6)
        #expect(try heights("under", in: built) == [0, 7])
        // From the tilted face up to a level one: 30 less 6 on average.
        #expect(abs(try volume("column", in: built) - 16 * 24) < 1e-6)
        #expect(try heights("column", in: built) == [4, 30])
        #expect(try state("flared", in: built).error?.contains("straight sides") == true)
        #expect(try state("edgeways", in: built).error?.contains("square to its sketch") == true)
        let lost = try state("lost", in: built)
        #expect(lost.error?.contains("no face named block.nowhere") == true, "\(lost.error ?? "")")
        #expect(lost.references["block.nowhere"] == .lost)
    }

    @Test func faceNamesFollowARenamedFeature() throws {
        let text = """
        Body = body() {
          block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          open = shell(thickness = 2, faces = [block.end])
          tapered = draft(angle = 2deg, faces = [block.u_min], origin = [0, 0, 0], pull = [0, 0, 1])
        }
        above = sketch(on = offsetPlane(XY, offset = 25)) {
        \(square(4, at: SIMD2(2, 2)))
        }
        peg = extrude(above, to = Body.block.start)
        """
        var contents = try DocumentContents(script: text)
        contents.merge(try DocumentContents(script: text))
        let merged = contents.script
        // Each body has its own block, called what it was: in its braces
        // the faces are named as they were, and from outside through it.
        let block = "  block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])\n"
        let rest = "  open = shell(thickness = 2, faces = [block.end])\n  tapered = draft(angle = 2deg, faces = [block.u_min],"
        #expect(merged.contains("\nBody = body() {\n" + block + rest), "\(merged)")
        #expect(merged.contains("\nBody 2 = body() {\n" + block + rest), "\(merged)")
        #expect(merged.contains("\npeg = extrude(above, to = Body.block.start)\n"))
        #expect(merged.contains("\n  peg = extrude(above, to = Body 2.block.start)\n"))
        // To the kernel each is one feature's name, and the faces its own.
        #expect(contents.features.map(\.name).filter { $0.hasPrefix("block") } == ["block", "block~2"])
        let read = try DocumentContents(script: merged)
        #expect(read.script == merged)
        #expect(read.features.map(\.name).filter { $0.hasPrefix("block") } == ["block", "block~2"])
    }

    @Test func patternsRepeatASweep() async throws {
        let built = try await build("""
        Body = body() {
          base = box(length = 40, width = 10, height = 2, position = [15, 0, -1])
          section = sketch(on = XY) {
          \(square(2, at: SIMD2(-1, -1)))
          }
          route = sketch(on = XZ) {
            up = line(start = [0, 0], end = [0, 10])
          }
          pin = sweep(section, path = route)
          pins = linearPattern([pin], instances = 3, spacing = 10, axis = [1, 0, 0])
        }
        """)
        #expect(abs(try volume("pins", in: built) - (800 + 3 * 40)) < 1e-6)
    }
}

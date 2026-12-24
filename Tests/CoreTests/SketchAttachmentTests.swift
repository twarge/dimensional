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

/// A sketch on a face of a solid: read from text, put where the face is
/// each time the history is built, and written back as it was read.
@Suite struct SketchAttachmentTests {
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

    private func close(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool { simd_length(a - b) < 1e-9 }

    private func block(height: Double) -> String {
        """
        Body = body() {
          block = box(length = 20, width = 20, height = \(height), position = [10, 10, \(height / 2)])
          top = sketch(on = block.end) {
          \(square(4, at: SIMD2(2, 2)))
          }
          boss = extrude(top, length = 3)
        }
        """
    }

    @Test func aSketchFollowsItsFace() async throws {
        let built = try await build(block(height: 10))
        let plane = try #require(try state("top", in: built).plane)
        #expect(close(plane.position, SIMD3(0, 0, 10)))
        #expect(close(plane.xAxis, SIMD3(1, 0, 0)) && close(plane.zAxis, SIMD3(0, 0, 1)))
        #expect(abs(try volume("boss", in: built) - (4000 + 48)) < 1e-6)
        #expect(built.0.script.contains("top = sketch(on = block.end)"))
        // The solid it lies on is looked at, and is the boss's to use up.
        #expect(try state("top", in: built).error == nil)

        // A taller block carries the sketch, and what is built from it, up.
        let taller = try await build(block(height: 14))
        #expect(close(try #require(try state("top", in: taller).plane).position, SIMD3(0, 0, 14)))
        #expect(abs(try volume("boss", in: taller) - (5600 + 48)) < 1e-6)
    }

    @Test func theSameEvaluatorMovesWhatIsBuiltFromIt() async throws {
        // An edit upstream, as the app makes one: the kept results of the
        // sketch and the boss are not taken for the new ones.
        let evaluator = Evaluator()
        var contents = try DocumentContents(script: block(height: 10))
        _ = await evaluator.evaluate(contents)
        guard case var .box(box) = contents.features[0].kind else {
            Issue.record("the first feature is the box")
            return
        }
        // From the face it stands on, which stays where it is.
        let corner = box.corner
        box.height = 6
        box.corner = corner
        contents.features[0].kind = .box(box)
        let again = await evaluator.evaluate(contents)
        #expect(close(try #require(again.states[contents.features[1].id]?.plane).position, SIMD3(0, 0, 6)))
        #expect(abs(try #require(again.states[contents.features[2].id]?.info).volume - (2400 + 48)) < 1e-6)
    }

    @Test func aFaceIsWhereItsSolidHasGotTo() async throws {
        // The boss's own top, on the solid the boss was joined to; a side,
        // looked at from outside; and a plane held off a face.
        let built = try await build(block(height: 10) + """

        cap = sketch(on = Body.boss.end) {
        \(square(2, at: SIMD2(3, 3)))
        }
        side = sketch(on = Body.block.u_max) {
        \(square(2))
        }
        off = sketch(on = offsetPlane(Body.block.start, offset = 2)) {
        \(square(2))
        }
        """)
        #expect(close(try #require(try state("cap", in: built).plane).position, SIMD3(0, 0, 13)))
        let side = try #require(try state("side", in: built).plane)
        #expect(close(side.zAxis, SIMD3(1, 0, 0)) && close(side.position, SIMD3(20, 0, 0)))
        // Level across, and up the way the document's Z is.
        #expect(close(side.xAxis, SIMD3(0, 1, 0)) && close(side.yAxis, SIMD3(0, 0, 1)))
        let off = try #require(try state("off", in: built).plane)
        #expect(close(off.zAxis, SIMD3(0, 0, -1)) && close(off.position, SIMD3(0, 0, -2)))
        #expect(built.0.script.contains("off = sketch(on = offsetPlane(Body.block.start, offset = 2))"))
    }

    @Test func aPlaceOfItsOwnOnTheFaceIsKept() async throws {
        let built = try await build("""
        block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
        turned = sketch(on = facePlane(block.end, position = [1, 2, 0], axis = [0, 0, 1], angle = 90deg)) {
        \(square(2))
        }
        """)
        let plane = try #require(try state("turned", in: built).plane)
        #expect(close(plane.position, SIMD3(1, 2, 10)))
        #expect(close(plane.xAxis, SIMD3(0, 1, 0)) && close(plane.zAxis, SIMD3(0, 0, 1)))
    }

    @Test func aLostFaceIsSaid() async throws {
        let built = try await build("""
        block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
        rod = cylinder(radius = 5, height = 10, position = [40, 0, 5])
        gone = sketch(on = block.lid) {
        \(square(2))
        }
        peg = extrude(gone, length = 3)
        round = sketch(on = rod.side) {
        \(square(2))
        }
        early = sketch(on = later.end) {
        \(square(2))
        }
        later = box(length = 1, width = 1, height = 1, position = [0.5, 0.5, 0.5])
        nowhere = sketch(on = nothing.end) {
        \(square(2))
        }
        """)
        #expect(try state("gone", in: built).error?.contains("no face named block.lid") == true)
        #expect(try state("gone", in: built).plane == nil)
        #expect(try state("peg", in: built).error?.contains("did not build") == true)
        #expect(try state("round", in: built).error?.contains("not flat") == true)
        // Outside a body's braces a name may be used before the line that
        // gives it: the box is made first, and the sketch lies on it.
        #expect(try state("early", in: built).error == nil)
        // A face of a solid that nothing makes is not there to lie on.
        #expect(try state("nowhere", in: built).error == "There is no solid built by a feature named nothing before it.")
    }

    @Test func theFaceNameFollowsARenamedFeature() throws {
        let text = block(height: 10)
        var contents = try DocumentContents(script: text)
        contents.merge(try DocumentContents(script: text))
        // The second body has a block and a sketch on it of its own, each
        // called what it was and the kernel's own all the same.
        let second = try #require(contents.features.last { $0.isSketch })
        #expect(second.label == "top" && second.attachment?.source == "block~2")
        #expect(contents.script.contains("Body 2 = body() {\n  block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])\n\n  top = sketch(on = block.end) {"), "\(contents.script)")
        #expect(try DocumentContents(script: contents.script).script == contents.script)
    }

    // MARK: FreeCAD

    private static func object(_ name: String, _ properties: String) -> String {
        "<Object name=\"\(name)\"><Properties>\(properties)</Properties></Object>"
    }

    private static func property(_ name: String, _ value: String) -> String {
        "<Property name=\"\(name)\">\(value)</Property>"
    }

    private static func float(_ name: String, _ value: Double) -> String {
        property(name, "<Float value=\"\(value)\"/>")
    }

    private static func placement(_ name: String, _ position: SIMD3<Double>) -> String {
        property(name, "<PropertyPlacement Px=\"\(position.x)\" Py=\"\(position.y)\" Pz=\"\(position.z)\" Q0=\"0\" Q1=\"0\" Q2=\"0\" Q3=\"1\"/>")
    }

    /// A box with a sketch FreeCAD had on a face of it, the sketch at `at`.
    private static func document(sketchAt at: SIMD3<Double>, offset: SIMD3<Double> = .zero) -> Data {
        let types = [("Part::Box", "Box"), ("Sketcher::SketchObject", "Sketch")]
        let circle = "<GeometryList count=\"1\"><Geometry type=\"Part::GeomCircle\"><Circle CenterX=\"3\" CenterY=\"3\" CenterZ=\"0\" NormalX=\"0\" NormalY=\"0\" NormalZ=\"1\" Radius=\"2\"/></Geometry></GeometryList>"
        let data = [
            object("Box", float("Length", 20) + float("Width", 20) + float("Height", 5)),
            object("Sketch", property("Geometry", circle) + placement("Placement", at)
                + placement("AttachmentOffset", offset)
                + property("AttachmentSupport", "<LinkSubList count=\"1\"><Link obj=\"Box\" sub=\"Face6\"/></LinkSubList>")),
        ]
        let xml = "<Document SchemaVersion=\"4\" ProgramVersion=\"1.0.0\"><Objects Count=\"\(types.count)\">"
            + types.map { "<Object type=\"\($0.0)\" name=\"\($0.1)\"/>" }.joined()
            + "</Objects><ObjectData Count=\"\(types.count)\">" + data.joined() + "</ObjectData></Document>"
        return Data(xml.utf8)
    }

    private func attachment(_ contents: DocumentContents) -> Feature.Sketch.Attachment? {
        contents.features.first { $0.name == "Sketch" }?.attachment
    }

    @Test func aFreeCADSketchOnAFaceIsAttachedToTheFaceItLiesIn() async throws {
        // On the top of the box, where FreeCAD drew it from a corner of
        // its own choosing: the face is found by its plane, and the sketch
        // keeps the origin it had there.
        var contents = try FCStdImport(documentXML: Self.document(sketchAt: SIMD3(4, 5, 5))).contents
        let found = try #require(attachment(contents))
        #expect(found.face == "Box.end")
        #expect(close(found.placement.position, SIMD3(4, 5, 0)))
        let before = await Evaluator().evaluate(contents)
        let sketch = try #require(contents.features.first { $0.name == "Sketch" })
        #expect(close(try #require(before.states[sketch.id]?.plane).position, SIMD3(4, 5, 5)))

        // And follows the face from then on.
        guard case var .box(box) = contents.features[0].kind else {
            Issue.record("the first feature is the box")
            return
        }
        // From the face it stands on, which stays where it is.
        let corner = box.corner
        box.height = 9
        box.corner = corner
        contents.features[0].kind = .box(box)
        let after = await Evaluator().evaluate(contents)
        #expect(close(try #require(after.states[sketch.id]?.plane).position, SIMD3(4, 5, 9)))
    }

    @Test func aFreeCADSketchHeldOffItsFaceKeepsItsOffset() throws {
        let contents = try FCStdImport(
            documentXML: Self.document(sketchAt: SIMD3(0, 0, 7), offset: SIMD3(0, 0, 2))
        ).contents
        let found = try #require(attachment(contents))
        #expect(found.face == "Box.end" && abs(found.offset - 2) < 1e-9)
    }

    @Test func aFreeCADSketchOnNoFaceOfItsSupportStaysWhereItWas() throws {
        // Nothing of the box lies at this height: placed, as before.
        let contents = try FCStdImport(documentXML: Self.document(sketchAt: SIMD3(0, 0, 3))).contents
        #expect(attachment(contents) == nil)
        guard case let .sketch(sketch) = contents.features.first(where: { $0.name == "Sketch" })?.kind else {
            Issue.record("the sketch came across")
            return
        }
        #expect(close(sketch.plane.position, SIMD3(0, 0, 3)))
    }
}

/// Flip Sides: a sketch put on the other side of its face, its datum plane
/// or its own plane, as FreeCAD's MapReversed puts one.
@Suite struct SketchFlipTests {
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

    private func sketch(_ name: String, in contents: DocumentContents) throws -> Feature.Sketch {
        guard case let .sketch(sketch) = try #require(contents.features.first { $0.name == name }).kind else {
            throw KernelError("\(name) is not a sketch")
        }
        return sketch
    }

    private func close(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool { simd_length(a - b) < 1e-9 }

    private func onTop(_ on: String) -> String {
        """
        Body = body() {
          block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          top = sketch(\(on)) {
          \(square(4, at: SIMD2(2, 2)))
          }
          boss = extrude(top, length = 3)
        }
        """
    }

    @Test func aSketchFlippedOnAFaceFacesIntoTheSolid() async throws {
        let built = try await build(onTop("on = block.end, flipped = true"))
        #expect(built.0.script.contains("top = sketch(on = block.end, flipped = true)"))
        #expect(try sketch("top", in: built.0).attachment?.isFlipped == true)
        let plane = try #require(try state("top", in: built).plane)
        // Turned over about its Y: X and the normal the other way.
        #expect(close(plane.position, SIMD3(0, 0, 10)))
        #expect(close(plane.xAxis, SIMD3(-1, 0, 0)) && close(plane.yAxis, SIMD3(0, 1, 0)))
        #expect(close(plane.zAxis, SIMD3(0, 0, -1)))
        // What is drawn is mirrored across the sketch's Y, the square from
        // x = -6 to -2, off the block's edge, and the pad from it goes the
        // other way, down from the top, beside the block.
        let boss = try #require(try state("boss", in: built).info)
        #expect(abs(boss.volume - (4000 + 48)) < 1e-6)
        #expect(abs(boss.min.x + 6) < 1e-6 && abs(boss.max.z - 10) < 1e-6 && abs(boss.min.z) < 1e-6)
        #expect(try state("boss", in: built).error == nil)
    }

    @Test func anOffsetFromAFlippedFaceIsOutFromItsOtherSide() async throws {
        let built = try await build(onTop("on = offsetPlane(block.end, offset = 2), flipped = true"))
        #expect(built.0.script.contains("top = sketch(on = offsetPlane(block.end, offset = 2), flipped = true)"))
        let plane = try #require(try state("top", in: built).plane)
        #expect(close(plane.position, SIMD3(0, 0, 8)) && close(plane.zAxis, SIMD3(0, 0, -1)))
    }

    @Test func aSketchFlippedOnADatumPlane() async throws {
        let text = """
        block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
        above = datumPlane([block.end], offset = 5)
        top = sketch(on = above, flipped = true) {
        \(square(4, at: SIMD2(2, 2)))
        }
        post = extrude(top, length = 3)
        """
        let built = try await build(text)
        #expect(built.0.script.contains("top = sketch(on = above, flipped = true)"))
        #expect(try sketch("top", in: built.0).datum?.isFlipped == true)
        let plane = try #require(try state("top", in: built).plane)
        #expect(close(plane.position, SIMD3(0, 0, 15)))
        #expect(close(plane.xAxis, SIMD3(-1, 0, 0)) && close(plane.zAxis, SIMD3(0, 0, -1)))
        // Down from the plane, to 12, where unflipped it went up to 18.
        let post = try #require(try state("post", in: built).info)
        #expect(abs(post.min.z - 12) < 1e-6 && abs(post.max.z - 15) < 1e-6)
    }

    @Test func aSketchOnAPlaneOfItsOwnIsTurnedOver() async throws {
        let built = try await build("""
        top = sketch(on = offsetPlane(XZ, offset = 3), flipped = true) {
        \(square(4))
        }
        """)
        #expect(built.0.script.contains("top = sketch(on = offsetPlane(XZ, offset = 3), flipped = true)"))
        let read = try sketch("top", in: built.0)
        #expect(read.attachment == nil && read.datum == nil && read.isFlipped)
        // XZ's normal is -Y: turned over, +Y, through the same origin.
        #expect(close(read.plane.position, SIMD3(0, -3, 0)))
        #expect(close(read.plane.zAxis, SIMD3(0, 1, 0)) && close(read.plane.xAxis, SIMD3(-1, 0, 0)))
    }

    @Test func flippingTwiceIsWhereItWas() throws {
        var contents = try DocumentContents(script: onTop("on = block.end"))
        var top = try sketch("top", in: contents)
        #expect(!top.isFlipped)
        top.flipSides()
        #expect(top.isFlipped && top.attachment?.isFlipped == true)
        top.flipSides()
        #expect(!top.isFlipped && top.attachment?.isFlipped == false)

        // A plane of its own at a slant: away from the origin plane it is
        // nearest, and back.
        var free = Feature.Sketch()
        free.plane = Placement(position: SIMD3(1, 2, 3), axis: SIMD3(1, 0.3, 0), angle: 30)
        #expect(!free.isFlipped)
        free.flipSides()
        #expect(free.isFlipped && close(free.plane.position, SIMD3(1, 2, 3)))
        free.flipSides()
        #expect(!free.isFlipped)
        #expect(close(free.plane.xAxis, Placement(axis: SIMD3(1, 0.3, 0), angle: 30).xAxis))
        #expect(close(free.plane.zAxis, Placement(axis: SIMD3(1, 0.3, 0), angle: 30).zAxis))
        // Written as it is, with no flip to say.
        let index = try #require(contents.features.firstIndex { $0.name == "top" })
        contents.features[index].kind = .sketch(free)
        #expect(!contents.script.contains("flipped"))
    }

    // MARK: FreeCAD

    private static func object(_ name: String, _ properties: String) -> String {
        "<Object name=\"\(name)\"><Properties>\(properties)</Properties></Object>"
    }

    private static func property(_ name: String, _ value: String) -> String {
        "<Property name=\"\(name)\">\(value)</Property>"
    }

    /// A box 5 high with a circle sketched on its top, flipped there, as
    /// FreeCAD saves it: its placement turned over about Y, its offset
    /// `offset` taken along the normal turned over, and MapReversed set.
    private static func flipped(offset: Double = 0, reversed: Bool = true) -> Data {
        let types = [("Part::Box", "Box"), ("Sketcher::SketchObject", "Sketch")]
        let circle = "<GeometryList count=\"1\"><Geometry type=\"Part::GeomCircle\"><Circle CenterX=\"3\" CenterY=\"3\" CenterZ=\"0\" NormalX=\"0\" NormalY=\"0\" NormalZ=\"1\" Radius=\"2\"/></Geometry></GeometryList>"
        let float = { (name: String, value: Double) in property(name, "<Float value=\"\(value)\"/>") }
        let data = [
            object("Box", float("Length", 20) + float("Width", 20) + float("Height", 5)),
            object("Sketch", property("Geometry", circle)
                + property("Placement", "<PropertyPlacement Px=\"0\" Py=\"0\" Pz=\"\(5 - offset)\" Q0=\"0\" Q1=\"1\" Q2=\"0\" Q3=\"0\"/>")
                + property("AttachmentOffset", "<PropertyPlacement Px=\"0\" Py=\"0\" Pz=\"\(offset)\" Q0=\"0\" Q1=\"0\" Q2=\"0\" Q3=\"1\"/>")
                + property("MapReversed", "<Bool value=\"\(reversed)\"/>")
                + property("AttachmentSupport", "<LinkSubList count=\"1\"><Link obj=\"Box\" sub=\"Face6\"/></LinkSubList>")),
        ]
        let xml = "<Document SchemaVersion=\"4\" ProgramVersion=\"1.0.0\"><Objects Count=\"\(types.count)\">"
            + types.map { "<Object type=\"\($0.0)\" name=\"\($0.1)\"/>" }.joined()
            + "</Objects><ObjectData Count=\"\(types.count)\">" + data.joined() + "</ObjectData></Document>"
        return Data(xml.utf8)
    }

    @Test func aFreeCADSketchWithMapReversedComesInFlipped() async throws {
        for offset in [0.0, 1.5] {
            let contents = try FCStdImport(documentXML: Self.flipped(offset: offset)).contents
            let top = try sketch("Sketch", in: contents)
            let found = try #require(top.attachment)
            #expect(found.face == "Box.end" && found.isFlipped)
            // The offset is as FreeCAD gave it, out from the face's other side.
            #expect(abs(found.offset - offset) < 1e-9 && found.placement.isIdentity == (offset == 0))
            #expect(contents.script.contains("flipped = true"))
            // Where FreeCAD had it, and following the face from there.
            let built = await Evaluator().evaluate(contents)
            let id = try #require(contents.features.first { $0.name == "Sketch" }?.id)
            let plane = try #require(built.states[id]?.plane)
            #expect(close(plane.position, SIMD3(0, 0, 5 - offset)))
            #expect(close(plane.xAxis, SIMD3(-1, 0, 0)) && close(plane.zAxis, SIMD3(0, 0, -1)))
        }
    }
}

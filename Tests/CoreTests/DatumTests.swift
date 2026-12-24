// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

private func close(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ tolerance: Double = 1e-6) -> Bool {
    simd_length(a - b) < tolerance
}

private func square(_ side: Double, at corner: SIMD2<Double> = .zero) -> String {
    let (x0, y0, x1, y1) = (corner.x, corner.y, corner.x + side, corner.y + side)
    return """
      e0 = line(start = [\(x0), \(y0)], end = [\(x1), \(y0)])
      e1 = line(start = [\(x1), \(y0)], end = [\(x1), \(y1)])
      e2 = line(start = [\(x1), \(y1)], end = [\(x0), \(y1)])
      e3 = line(start = [\(x0), \(y1)], end = [\(x0), \(y0)])
    """
}

/// The geometry of each way a datum is made, from primitives alone.
@Suite struct DatumGeometryTests {
    typealias Datum = Feature.Datum

    private func make(_ kind: Datum.Kind, _ primitives: [DatumPrimitive], _ edit: (inout Datum) -> Void = { _ in }) throws -> DatumGeometry {
        var datum = Datum(kind: kind, references: [])
        edit(&datum)
        return try datum.geometry(from: primitives, scale: 100)
    }

    @Test func theMethodIsReadOffTheReferences() {
        let plane = DatumPrimitive.plane(origin: .zero, normal: SIMD3(0, 0, 1))
        let line = DatumPrimitive.line(origin: .zero, direction: SIMD3(1, 0, 0), ends: nil)
        let point = DatumPrimitive.point(.zero)
        let circle = DatumPrimitive.circle(center: .zero, axis: SIMD3(0, 0, 1), radius: 2, start: SIMD3(2, 0, 0), end: SIMD3(2, 0, 0))
        let cylinder = DatumPrimitive.cylinder(origin: .zero, axis: SIMD3(0, 0, 1), radius: 2, span: 0...10)
        #expect(Datum.methods(.plane, for: [plane]) == [.offset])
        #expect(Datum.methods(.plane, for: [line, plane]).first == .angle)
        #expect(Datum.methods(.plane, for: [point, point, point]) == [.threePoints])
        #expect(Datum.methods(.plane, for: [circle, point]) == [.normal])
        #expect(Datum.methods(.plane, for: [plane, plane]) == [.midplane])
        #expect(Datum.methods(.plane, for: [cylinder]) == [.tangent])
        #expect(Datum.methods(.axis, for: [point, point]) == [.twoPoints])
        #expect(Datum.methods(.axis, for: [line]) == [.edge])
        #expect(Datum.methods(.axis, for: [cylinder]) == [.cylinderAxis])
        #expect(Datum.methods(.axis, for: [plane, plane]) == [.intersection])
        #expect(Datum.methods(.point, for: [point]) == [.vertex])
        #expect(Datum.methods(.point, for: [circle]) == [.center, .midpoint])
        #expect(Datum.methods(.point, for: [line, plane]) == [.crossing])
        #expect(Datum.methods(.point, for: [plane]).isEmpty)
        // One it allows is taken; one it does not is passed over.
        var datum = Datum(kind: .point, references: [])
        datum.method = .midpoint
        #expect(datum.method(for: [circle]) == .midpoint)
        #expect(datum.method(for: [line]) == .midpoint)
        datum.method = .threePoints
        #expect(datum.method(for: [circle]) == .center)
    }

    @Test func planes() throws {
        let top = DatumPrimitive.plane(origin: SIMD3(5, 5, 10), normal: SIMD3(0, 0, 1))
        // Offset, flipped.
        let offset = try make(.plane, [top]) { $0.offset = 4 }
        #expect(close(offset.direction, SIMD3(0, 0, 1)) && close(offset.center, SIMD3(5, 5, 14)))
        #expect(close(offset.frame.position, SIMD3(0, 0, 14)) && close(offset.frame.xAxis, SIMD3(1, 0, 0)))
        let flipped = try make(.plane, [top]) { $0.offset = 4; $0.isFlipped = true }
        #expect(close(flipped.direction, SIMD3(0, 0, -1)) && close(flipped.center, SIMD3(5, 5, 6)))

        // At 90° about the X axis from XY: square to it, the normal turned
        // from +Z towards -Y.
        let edge = DatumPrimitive.line(origin: .zero, direction: SIMD3(1, 0, 0), ends: [.zero, SIMD3(10, 0, 0)])
        let xy = DatumPrimitive.plane(origin: .zero, normal: SIMD3(0, 0, 1))
        let angled = try make(.plane, [edge, xy]) { $0.angle = 90 }
        #expect(close(angled.direction, SIMD3(0, -1, 0)))
        #expect(close(angled.center, SIMD3(5, 0, 0)))
        let tilted = try make(.plane, [xy, edge]) { $0.angle = 30 }
        #expect(close(tilted.direction, SIMD3(0, -sin(.pi / 6), cos(.pi / 6))))

        // Through three points, right-handed in the order given.
        let three = try make(.plane, [.point(.zero), .point(SIMD3(1, 0, 0)), .point(SIMD3(0, 1, 0))])
        #expect(close(three.direction, SIMD3(0, 0, 1)))
        #expect(throws: KernelError.self) {
            try make(.plane, [.point(.zero), .point(SIMD3(1, 0, 0)), .point(SIMD3(2, 0, 0))])
        }

        // Normal to a circle at the point nearest the point given.
        let circle = DatumPrimitive.circle(center: .zero, axis: SIMD3(0, 0, 1), radius: 5, start: SIMD3(5, 0, 0), end: SIMD3(5, 0, 0))
        let normal = try make(.plane, [circle, .point(SIMD3(0, 9, 3))])
        #expect(close(normal.center, SIMD3(0, 5, 0)) && close(normal.direction, SIMD3(-1, 0, 0)))

        // Midway between two parallel faces, and bisecting two that meet.
        let mid = try make(.plane, [.plane(origin: SIMD3(0, 0, 2), normal: SIMD3(0, 0, -1)), .plane(origin: SIMD3(0, 0, 8), normal: SIMD3(0, 0, 1))])
        #expect(abs(mid.center.z - 5) < 1e-9 && abs(abs(mid.direction.z) - 1) < 1e-9)
        let corner = try make(.plane, [.plane(origin: SIMD3(10, 5, 0), normal: SIMD3(1, 0, 0)), .plane(origin: SIMD3(5, 10, 0), normal: SIMD3(0, 1, 0))])
        #expect(close(corner.direction, SIMD3(1, -1, 0) / 2.0.squareRoot()))
        #expect(abs(simd_dot(corner.center - SIMD3(10, 10, 0), corner.direction)) < 1e-9)

        // Tangent to a cylinder, round from its reference direction, and on
        // the side of a point.
        let cylinder = DatumPrimitive.cylinder(origin: .zero, axis: SIMD3(0, 0, 1), radius: 3, span: 0...10)
        let tangent = try make(.plane, [cylinder])
        #expect(close(tangent.direction, SIMD3(1, 0, 0)) && close(tangent.center, SIMD3(3, 0, 5)))
        let turned = try make(.plane, [cylinder]) { $0.angle = 90 }
        #expect(close(turned.direction, SIMD3(0, 1, 0)))
        let towards = try make(.plane, [cylinder, .point(SIMD3(0, -20, 1))])
        #expect(close(towards.direction, SIMD3(0, -1, 0)) && close(towards.center, SIMD3(0, -3, 5)))
    }

    @Test func axes() throws {
        let two = try make(.axis, [.point(SIMD3(0, 0, 0)), .point(SIMD3(0, 0, 10))])
        #expect(close(two.direction, SIMD3(0, 0, 1)) && close(two.center, SIMD3(0, 0, 5)))
        let edge = try make(.axis, [.line(origin: SIMD3(1, 2, 3), direction: SIMD3(0, 2, 0), ends: [SIMD3(1, 2, 3), SIMD3(1, 8, 3)])])
        #expect(close(edge.direction, SIMD3(0, 1, 0)) && close(edge.center, SIMD3(1, 5, 3)))
        let cylinder = try make(.axis, [.cylinder(origin: SIMD3(4, 4, 0), axis: SIMD3(0, 0, 1), radius: 2, span: 0...6)])
        #expect(close(cylinder.direction, SIMD3(0, 0, 1)) && close(cylinder.center, SIMD3(4, 4, 3)))
        let meeting = try make(.axis, [.plane(origin: SIMD3(0, 0, 5), normal: SIMD3(0, 0, 1)), .plane(origin: SIMD3(3, 0, 0), normal: SIMD3(1, 0, 0))])
        #expect(abs(abs(meeting.direction.y) - 1) < 1e-9)
        #expect(abs(meeting.center.x - 3) < 1e-9 && abs(meeting.center.z - 5) < 1e-9)
        #expect(throws: KernelError.self) {
            try make(.axis, [.plane(origin: .zero, normal: SIMD3(0, 0, 1)), .plane(origin: SIMD3(0, 0, 1), normal: SIMD3(0, 0, 1))])
        }
        let flipped = try make(.axis, [.point(.zero), .point(SIMD3(0, 0, 10))]) { $0.isFlipped = true }
        #expect(close(flipped.direction, SIMD3(0, 0, -1)))
    }

    @Test func points() throws {
        #expect(close(try make(.point, [.point(SIMD3(1, 2, 3))]).frame.position, SIMD3(1, 2, 3)))
        let line = DatumPrimitive.line(origin: .zero, direction: SIMD3(1, 0, 0), ends: [.zero, SIMD3(10, 0, 0)])
        #expect(close(try make(.point, [line]).frame.position, SIMD3(5, 0, 0)))
        let arc = DatumPrimitive.circle(center: SIMD3(0, 0, 1), axis: SIMD3(0, 0, 1), radius: 4, start: SIMD3(4, 0, 1), end: SIMD3(0, 4, 1))
        #expect(close(try make(.point, [arc]).frame.position, SIMD3(0, 0, 1)))
        let middle = try make(.point, [arc]) { $0.method = .midpoint }
        #expect(close(middle.frame.position, SIMD3(4 / 2.0.squareRoot(), 4 / 2.0.squareRoot(), 1)))
        let plane = DatumPrimitive.plane(origin: SIMD3(3, 0, 0), normal: SIMD3(1, 0, 0))
        #expect(close(try make(.point, [line, plane]).frame.position, SIMD3(3, 0, 0)))
        let circle = DatumPrimitive.circle(center: .zero, axis: SIMD3(0, 0, 1), radius: 5, start: SIMD3(5, 0, 0), end: SIMD3(5, 0, 0))
        let crossing = try make(.point, [circle, .plane(origin: .zero, normal: SIMD3(0, 1, 0))]).frame.position
        #expect(abs(crossing.y) < 1e-6 && abs(abs(crossing.x) - 5) < 1e-3)
        let skew = try make(.point, [
            .line(origin: .zero, direction: SIMD3(1, 0, 0), ends: nil), .line(origin: SIMD3(0, 0, 2), direction: SIMD3(0, 1, 0), ends: nil),
        ])
        #expect(close(skew.frame.position, SIMD3(0, 0, 1)))
        #expect(close(try make(.point, [plane, .point(SIMD3(9, 9, 9))]).frame.position, SIMD3(3, 9, 9)))
    }
}

/// Datums in a document: found from the model when the history is built,
/// followed when it changes, used by what is built on them, and said in
/// the script.
@Suite struct DatumTests {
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

    private func block(height: Double, then rest: String = "") -> String {
        """
        block = box(length = 20, width = 20, height = \(height), position = [10, 10, \(height / 2)])
        \(rest)
        """
    }

    @Test func anOffsetPlaneFollowsItsFace() async throws {
        let text = { (height: Double) in
            self.block(height: height, then: """
            above = datumPlane([block.end], offset = 5)
            top = sketch(on = above) {
            \(square(4, at: SIMD2(2, 2)))
            }
            post = extrude(top, length = 3)
            """)
        }
        let built = try await build(text(10))
        let plane = try #require(try state("above", in: built).datum)
        #expect(plane.kind == .plane && close(plane.direction, SIMD3(0, 0, 1)) && abs(plane.center.z - 15) < 1e-9)
        #expect(close(try #require(try state("top", in: built).plane).position, SIMD3(0, 0, 15)))
        let post = try #require(try state("post", in: built).info)
        #expect(abs(post.min.z - 15) < 1e-6 && abs(post.max.z - 18) < 1e-6)
        #expect(try state("above", in: built).references["block.end"] == .found)
        // A datum is drawn, as a sketch is, and is not used up by the
        // sketch on it.
        #expect(try state("above", in: built).isConsumed == false)
        let datumPart = try #require(built.1.model.parts.first { $0.id == (try? state("above", in: built).partID) })
        #expect(datumPart.isSketch && !datumPart.mesh.indices.isEmpty)
        #expect(built.0.script.contains("above = datumPlane([block.end], offset = 5)"))
        #expect(built.0.script.contains("top = sketch(on = above)"))

        // A taller block carries the plane, the sketch and the post up.
        let taller = try await build(text(16))
        #expect(close(try #require(try state("top", in: taller).plane).position, SIMD3(0, 0, 21)))
        #expect(abs(try #require(try state("post", in: taller).info).min.z - 21) < 1e-6)
    }

    @Test func theSameEvaluatorRebuildsWhatIsOnAMovedDatum() async throws {
        let evaluator = Evaluator()
        var contents = try DocumentContents(script: block(height: 10, then: """
        above = datumPlane([block.end], offset = 5)
        top = sketch(on = above) {
        \(square(4, at: SIMD2(2, 2)))
        }
        post = extrude(top, length = 3)
        """))
        _ = await evaluator.evaluate(contents)
        guard case var .box(box) = contents.features[0].kind else { return }
        // From the face it stands on, which stays where it is.
        let corner = box.corner
        box.height = 4
        box.corner = corner
        contents.features[0].kind = .box(box)
        let again = await evaluator.evaluate(contents)
        #expect(abs(try #require(again.states[contents.features[3].id]?.info).min.z - 9) < 1e-6)
    }

    @Test func aPlaneAtAnAngleAndAMirrorInIt() async throws {
        // A plane through the block's front edge at 45° from its top, and a
        // plane midway between its sides that a mirror uses.
        let built = try await build(block(height: 10, then: """
        tilt = datumPlane([edge(block.v_min, block.end), block.end], angle = 45deg)
        middle = datumPlane([block.u_max, block.u_min])
        Body = body() {
          side = sketch(on = XY) {
          \(square(2, at: SIMD2(30, 0)))
          }
          peg = extrude(side, length = 2)
          copy = mirror(plane = middle)
        }
        """))
        let tilt = try #require(try state("tilt", in: built).datum)
        #expect(abs(abs(tilt.direction.y) - 0.5.squareRoot()) < 1e-6 && abs(abs(tilt.direction.z) - 0.5.squareRoot()) < 1e-6)
        let middle = try #require(try state("middle", in: built).datum)
        #expect(abs(abs(middle.direction.x) - 1) < 1e-9 && abs(middle.center.x - 10) < 1e-6)
        // The peg is from x = 30 to 32; mirrored in x = 10 it is from -12 to -10.
        let copy = try #require(try state("copy", in: built).info)
        #expect(abs(copy.min.x + 12) < 1e-6 && abs(copy.max.x + 10) < 1e-6)
        #expect(built.0.script.contains("copy = mirror(plane = middle)"))
    }

    @Test func axesOfACylinderAndARevolutionAboutOne() async throws {
        let built = try await build("""
        base = sketch(on = XY) {
          c = circle(center = [10, 0], radius = 3)
        }
        pin = extrude(base, length = 8)
        spindle = datumAxis([pin.c])
        corner = datumPoint([edge(pin.c, pin.end)])
        profile = sketch(on = XZ) {
        \(square(1, at: SIMD2(12, 2)))
        }
        ring = revolve(profile, axis = spindle, angle = 360deg)
        """)
        let axis = try #require(try state("spindle", in: built).datum)
        #expect(abs(abs(axis.direction.z) - 1) < 1e-9 && close(SIMD3(axis.center.x, axis.center.y, 0), SIMD3(10, 0, 0)))
        #expect(abs(axis.center.z - 4) < 1e-6)
        let corner = try #require(try state("corner", in: built).datum)
        #expect(close(corner.frame.position, SIMD3(10, 0, 8)))
        // The square from x = 12 to 13 turned about x = 10: a ring of
        // radii 2 and 3, 1 high.
        let ring = try #require(try state("ring", in: built).info)
        #expect(try state("ring", in: built).error == nil)
        #expect(abs(ring.volume - Double.pi * (9 - 4)) < 1e-3)
        #expect(built.0.script.contains("ring = revolve(profile, axis = spindle, angle = 360deg)"))
    }

    @Test func aDatumOfDatumsAndTheOrigin() async throws {
        let built = try await build(block(height: 10, then: """
        lifted = datumPlane([XY], offset = 3)
        upright = datumPlane([YZ], offset = 7)
        crease = datumAxis([lifted, upright])
        spot = datumPoint([crease, XZ])
        """))
        let crease = try #require(try state("crease", in: built).datum)
        #expect(abs(abs(crease.direction.y) - 1) < 1e-9)
        let spot = try #require(try state("spot", in: built).datum)
        #expect(close(spot.frame.position, SIMD3(7, 0, 3)))
    }

    @Test func aLostReferenceFailsTheDatumAndWhatIsOnIt() async throws {
        let built = try await build(block(height: 10, then: """
        nowhere = datumPlane([block.gone])
        top = sketch(on = nowhere) {
        \(square(4))
        }
        """))
        let datum = try state("nowhere", in: built)
        #expect(datum.error?.localizedCaseInsensitiveContains("block.gone") == true)
        #expect(datum.references["block.gone"] == .lost)
        #expect(try state("top", in: built).error?.contains("did not build") == true)
    }

    @Test func referencesThatMakeNoDatumSaySo() async throws {
        let built = try await build(block(height: 10, then: "lonely = datumPoint([block.end])"))
        #expect(try state("lonely", in: built).error?.contains("A point cannot be made from a plane") == true)
    }

    @Test func deletingADatumLetsGoOfWhatIsOnIt() throws {
        var contents = try DocumentContents(script: block(height: 10, then: """
        above = datumPlane([block.end], offset = 5)
        beside = datumPlane([above], offset = 1)
        top = sketch(on = beside) {
        \(square(4))
        }
        post = extrude(top, length = 3)
        """))
        let above = try #require(contents.features.first { $0.name == "above" })
        contents.remove([above.id])
        // The datum made from it goes; the sketch and the post stay, the
        // sketch on the plane it was last given.
        #expect(Set(contents.features.map(\.name)) == ["block", "top", "post"])
        guard case let .sketch(sketch)? = contents.features.first(where: { $0.name == "top" })?.kind else {
            Issue.record("the sketch stays")
            return
        }
        #expect(sketch.datum == nil)
    }

    @Test func aRenamedFeatureIsFollowedAndItsNameKept() throws {
        var contents = try DocumentContents(script: block(height: 10, then: "above = datumPlane([block.end], offset = 5)"))
        #expect(contents.referredNames.contains("block"))
        contents.features[1].renameFaces(["block": "slab"])
        #expect(contents.features[1].datum?.references == [.face(FaceReference("slab.end"))])
    }

    @Test func everyArgumentIsWrittenBack() throws {
        let text = block(height: 10, then: """
        a = datumPlane([block.end], offset = 2.5, flipped = true, size = 30)
        b = datumPlane([edge(block.v_min, block.end)], angle = 15deg, method = normal)
        c = datumPlane([vertex(block.v_min, block.u_max, block.end), vertex(block.u_max, block.v_max, block.end), vertex(block.v_max, block.u_min, block.start)])
        d = datumAxis([X], hidden = true)
        e = datumPoint([ORIGIN])
        Body = body() {
          f = sketch(on = offsetPlane(a, offset = 1)) {
          \(square(2))
          }
          g = extrude(f, length = 2, direction = d)
          h = circularPattern(instances = 3, angle = 60deg, axis = d)
        }
        i = body(from = Body.g) {
          i = linearPattern(instances = 2, spacing = 5, axis = d)
        }
        """)
        let contents = try DocumentContents(script: text)
        let written = contents.script
        for line in [
            "a = datumPlane([block.end], offset = 2.5, flipped = true, size = 30)",
            "b = datumPlane([edge(block.v_min, block.end)], angle = 15deg, method = normal)",
            "d = datumAxis([X], hidden = true)",
            "e = datumPoint([ORIGIN])",
            "f = sketch(on = offsetPlane(a, offset = 1))",
            "direction = d",
            "h = circularPattern(instances = 3, angle = 60deg, axis = d)",
            "axis = d)",
        ] {
            #expect(written.contains(line), "\(line)")
        }
        #expect(try DocumentContents(script: written).script == written)
        // A datum that is not of the kind wanted is refused.
        #expect(throws: ScriptError.self) {
            try DocumentContents(script: """
            p = datumPoint([ORIGIN])
            Body = body() {
              block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
              m = mirror(plane = p)
            }
            """)
        }
    }
}

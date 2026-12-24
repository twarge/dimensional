// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

private func square(_ size: Double, at corner: SIMD2<Double> = .zero) -> Feature.Sketch {
    var sketch = Feature.Sketch()
    let corners = [corner, corner + SIMD2(size, 0), corner + SIMD2(size, size), corner + SIMD2(0, size)]
    for index in 0..<4 { sketch.add(.line(from: corners[index], to: corners[(index + 1) % 4])) }
    return sketch
}

/// A pad with a pocket in it.
private func pocketed() throws -> (contents: DocumentContents, pad: Feature, pocket: Feature) {
    var contents = DocumentContents()
    let base = contents.add(.sketch(square(40)), named: "Sketch")
    let padMade = contents.sweep(base.id, as: .pad)
    let pad = try #require(padMade)
    let cutout = contents.add(.sketch(square(10, at: SIMD2(15, 15))), named: "Sketch")
    let pocketMade = contents.sweep(cutout.id, as: .pocket, onto: pad.id)
    let pocket = try #require(pocketMade)
    return (contents, pad, pocket)
}

/// Names that later features refer to faces by must go on meaning what
/// they meant: see docs/design/model.md, "Names".
@Suite struct NameStabilityTests {
    @Test func aDeletedFeaturesNameIsNotGivenOutAgain() throws {
        var (contents, pad, pocket) = try pocketed()
        contents.remove([pocket.id])
        #expect(!contents.features.contains { $0.name == pocket.name })
        #expect(contents.retired.contains(pocket.name))
        #expect(contents.freeName(pocket.name) != pocket.name)

        // The pocket made in its place is another pocket, by name too, so
        // that `Pocket.e1` written before does not find a face on it.
        let cutout = contents.add(.sketch(square(5, at: SIMD2(2, 2))), named: "Sketch")
        let againMade = contents.sweep(cutout.id, as: .pocket, onto: pad.id)
        let again = try #require(againMade)
        #expect(again.name != pocket.name)
        #expect(Set(contents.features.map(\.name)).count == contents.features.count)
    }

    @Test func whatGoesWithADeletedFeatureIsRetiredToo() throws {
        var (contents, pad, pocket) = try pocketed()
        let all = Set(contents.features.map(\.name))
        // The first sketch starts the body: everything built from it goes.
        contents.remove([contents.features[0].id])
        let left = Set(contents.features.map(\.name))
        #expect(!left.contains(pad.name) && !left.contains(pocket.name))
        #expect(contents.retired == all.subtracting(left))
    }

    @Test func aNameStillReferredToIsNotFreeAfterTheDocumentIsOpenedAgain() throws {
        // A fillet on the pocket's rim, and then the pocket deleted: the
        // fillet is left naming `Pocket.e0`.
        var (contents, pad, pocket) = try pocketed()
        let rim = EdgeReference(a: "\(pocket.name).e0", b: "\(pad.name).end")
        let fillet = contents.add(.fillet(Feature.Blend(target: pocket.id, edges: [rim], size: 1)), named: "Fillet")
        contents.remove([pocket.id])
        #expect(contents.features.contains { $0.id == fillet.id })
        #expect(contents.referredNames.contains(pocket.name))

        // The file says nothing of what was deleted, and is as it would
        // have been written before.
        let text = contents.script
        #expect(!text.contains("retired"))
        #expect(text.contains("@cadmium(version = \(Cadmium.version))\n"))

        // Opened again, the name is kept out of use by the reference alone.
        var read = try DocumentContents(script: text)
        #expect(read.retired.isEmpty)
        #expect(read.freeName(pocket.name) != pocket.name)
        // Once nothing refers to it, it is free.
        read.remove([try #require(read.features.first { $0.name == fillet.name }).id])
        read.retired = []
        #expect(read.freeName(pocket.name) == pocket.name)
    }

    @Test func aDrawingsReferenceKeepsANameOutOfUse() throws {
        var contents = DocumentContents()
        var drawing = Drawing(name: "Drawing")
        let view = UUID()
        drawing.dimensions = [
            Drawing.Dimension(name: "d1", kind: .distance, view: view, anchors: [
                .edge(EdgeReference(a: "Gone.e1", b: "Gone.end")), .outline("Ball.side"),
            ]),
        ]
        contents.drawings = [drawing]
        #expect(contents.referredNames == ["Gone", "Ball"])
        #expect(contents.freeName("Gone") == "Gone 2")
        #expect(contents.freeName("Ball") == "Ball 2")
    }

    @Test func anEditThatDropsANameRetiresIt() throws {
        let (before, _, pocket) = try pocketed()
        var after = before
        after.features.removeAll { $0.id == pocket.id }
        after.retireNames(goneSince: before)
        #expect(after.retired == [pocket.name])
        // Nothing gone, nothing retired.
        var same = before
        same.retireNames(goneSince: before)
        #expect(same.retired.isEmpty)
    }

    @Test func mergingKeepsClearOfRetiredNames() throws {
        var (contents, _, pocket) = try pocketed()
        contents.remove([pocket.id])
        var other = DocumentContents()
        other.add(.box(Feature.Box()), named: pocket.name)
        contents.merge(other)
        #expect(contents.features.last?.name != pocket.name)
        #expect(contents.retired.contains(pocket.name))
    }

    /// What is said of a body whole is said of it whatever it ends with:
    /// a drawing of it, a dimension to an edge of it by number, a study
    /// and what the study is solved with, a decal, and an instance. It
    /// stays as the body's features come and go, is written with the
    /// body's name, and goes when the body does.
    @Test func whatIsSaidOfABodyStaysOnItAsItsFeaturesComeAndGo() async throws {
        var contents = try DocumentContents(script: """
        Fixture = part() {
          Lid = body(material = "steel") {
            Plate = box(length = 40, width = 30, height = 5)
            Sketch = sketch(on = XY) {
              e0 = circle(center = [0, 0], radius = 3)
            }
            Hole = hole(Sketch, diameter = 6, extent = throughAll)
            Rim = chamfer(length = 1, faces = [Plate.u_max])
          }
        }
        Other = instance(Fixture.Lid.Rim, position = [0, 0, 50])
        Study = stress(of = [Fixture.Lid], resolution = 16) {
          Held = fixture(Fixture.Lid, faces = [Plate.u_min])
          Touch = contact(Fixture.Lid, Other)
        }
        Warm = thermal(of = [Fixture.Lid], resolution = 16) {
          Chip = heat(Fixture.Lid, power = 2)
        }
        Sheet = drawing(of = [Fixture.Lid]) {
          front = view(front)
          Width = dimension(horizontal, on = front, between = [edge(Fixture.Lid, 1)])
        }
        """)
        func id(_ name: String) throws -> UUID { try #require(contents.features.first { $0.name == name }).id }
        /// All that is written after the part, but the instance, which
        /// names the body by one of its features.
        func said() throws -> String {
            let text = contents.script
            return String(text[try #require(text.range(of: "Study = ")).lowerBound...])
        }
        let before = try said()
        for line in [
            "Study = stress(of = [Fixture.Lid], ", "fixture(Fixture.Lid, faces = [Plate.u_min])", "contact(Fixture.Lid, Other)",
            "heat(Fixture.Lid, ", "drawing(of = [Fixture.Lid]) {", "edge(Fixture.Lid, 1)",
        ] {
            #expect(before.contains(line), "\(before)")
        }

        // Its last feature deleted, and then the sketch the one before
        // that is made from, which takes that with it.
        contents.remove([try id("Rim")])
        #expect(try said() == before)
        contents.remove([try id("Sketch")])
        #expect(!contents.features.contains { $0.name == "Hole" })
        #expect(try said() == before)
        #expect(contents.features.contains { $0.name == "Other" })

        // And one added, which is what is then drawn and measured.
        let plate = try id("Plate")
        let rim = contents.add(
            .chamfer(Feature.Blend(target: plate, faces: ["Plate.u_max"], size: 2)), named: "Bevel"
        )
        #expect(try said() == before)
        let drawing = try #require(contents.drawings.first)
        #expect(contents.bodies(drawnBy: drawing) == [rim.id])
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let geometry = DrawingGeometry.build(drawing, sources: await evaluator.drawingSources([rim.id], in: contents))
        let front = try #require(drawing.view(showing: .front))
        let shapes = geometry.shapes[front.id] ?? []
        let edge = try #require(shapes.first { $0.face == 0 }).edge
        #expect(geometry.held(.numbered(feature: plate, edge: edge), among: shapes, on: front) != nil)

        // The body itself deleted, they let go of it.
        contents.remove([plate])
        #expect(contents.drawings[0].sources.isEmpty)
        #expect(contents.features.map(\.name) == ["Fixture", "Study", "Warm"])
        #expect(contents.features.allSatisfy { ($0.studiedParts ?? []).isEmpty })
    }

    // MARK: Sketch tags

    /// A line from (0, 0) to (30, 0) with a line across it at each of `cuts`.
    private func crossed(at cuts: [Double]) -> Feature.Sketch {
        var sketch = Feature.Sketch()
        sketch.add(.line(from: SIMD2(-10, 20), to: SIMD2(-10, 30)))
        sketch.add(.line(from: SIMD2(0, 0), to: SIMD2(30, 0)))
        for x in cuts { sketch.add(.line(from: SIMD2(x, -5), to: SIMD2(x, 5))) }
        return sketch
    }

    @Test func aLineTrimmedAtOneEndKeepsItsTag() throws {
        var sketch = crossed(at: [10])
        let tag = sketch.geometry[1].tag
        let others = Set(sketch.geometry.map(\.tag)).subtracting([tag])
        // Past the cutter: what is left is the near end.
        try sketch.trim(at: SIMD2(20, 0), tolerance: 0.5)
        let kept = try #require(sketch.geometry.first { $0.tag == tag })
        #expect(simd_distance(kept.start, SIMD2(0, 0)) < 1e-6 && simd_distance(kept.end, SIMD2(10, 0)) < 1e-6)
        #expect(Set(sketch.geometry.map(\.tag)) == others.union([tag]))

        // Before the cutter: what is left is the far end, and it is the line still.
        var far = crossed(at: [10])
        try far.trim(at: SIMD2(5, 0), tolerance: 0.5)
        let rest = try #require(far.geometry.first { $0.tag == tag })
        #expect(simd_distance(rest.start, SIMD2(10, 0)) < 1e-6 && simd_distance(rest.end, SIMD2(30, 0)) < 1e-6)
    }

    @Test func aLineTrimmedInTheMiddleKeepsItsTagOnTheFirstPiece() throws {
        var sketch = crossed(at: [10, 20])
        let tag = sketch.geometry[1].tag
        let before = Set(sketch.geometry.map(\.tag))
        let next = sketch.nextTag
        try sketch.trim(at: SIMD2(15, 0), tolerance: 0.5)
        let tags = sketch.geometry.map(\.tag)
        #expect(Set(tags).count == tags.count)
        let first = try #require(sketch.geometry.first { $0.tag == tag })
        #expect(simd_distance(first.start, SIMD2(0, 0)) < 1e-6 && simd_distance(first.end, SIMD2(10, 0)) < 1e-6)
        // The other piece is new, with a tag nothing has had.
        let second = try #require(sketch.geometry.first { simd_distance($0.start, SIMD2(20, 0)) < 1e-6 && $0.kind == .line && $0.end.x > 25 })
        #expect(second.tag == next && !before.contains(second.tag))
        // What is left still ends on what cut it.
        #expect(sketch.constraints.filter { $0.kind == .pointOnObject }.count == 2)
    }

    @Test func aTrimmedWallIsTheSameFaceToWhatFollows() async throws {
        // A square whose top runs on past the corner, and the overhang
        // trimmed off: the pad's wall there is named as before.
        var sketch = Feature.Sketch()
        sketch.add(.line(from: SIMD2(0, 0), to: SIMD2(20, 0)))
        sketch.add(.line(from: SIMD2(20, 0), to: SIMD2(20, 20)))
        sketch.add(.line(from: SIMD2(30, 20), to: SIMD2(0, 20)))
        sketch.add(.line(from: SIMD2(0, 20), to: SIMD2(0, 0)))
        let tag = sketch.geometry[2].tag
        try sketch.trim(at: SIMD2(25, 20), tolerance: 0.5)
        #expect(sketch.geometry.count == 4)
        #expect(sketch.geometry.contains { $0.tag == tag })

        var contents = DocumentContents()
        let base = contents.add(.sketch(sketch), named: "Sketch")
        let padMade = contents.sweep(base.id, as: .pad)
        let pad = try #require(padMade)
        let built = await Evaluator().evaluate(contents)
        #expect(built.failures == 0)
        let faces = try #require(built.states[pad.id]?.topology?.faces)
        let names = Set(faces.flatMap(\.names))
        #expect(names.contains("\(pad.name).e\(tag)"))
    }

    /// A plate whose sketch's last piece, a circle, has been deleted, with
    /// what refers to it left behind: `left` below the sketch's other text.
    private func plate(leaving left: String) -> String {
        """
        Plate = body() {
          outline = sketch(on = XY) {
            e0 = line(start = [0, 0], end = [40, 0])
            e1 = line(start = [40, 0], end = [40, 20])
            e2 = line(start = [40, 20], end = [0, 20])
            e3 = line(start = [0, 20], end = [0, 0])
          }
        \(left)
        }
        """
    }

    @Test func aDeletedPiecesNumberStillReferredToIsNotGivenAgainOnceReadAgain() throws {
        // A chamfer on the rim of the hole the circle `e4` made, left once
        // the circle was deleted: read again, the sketch's next piece is
        // not `e4`, so the chamfer does not come back on it.
        let chamfered = try DocumentContents(script: plate(leaving: """
          plate = extrude(outline, length = 5)
          eased = chamfer(length = 1, edges = [edge(plate.end, plate.e4)])
        """))
        var sketch = try #require(chamfered.features.compactMap { if case let .sketch(s) = $0.kind { s } else { nil } }.first)
        let added = sketch.add(.circle(center: SIMD2(30, 10), radius: 6))
        #expect(sketch.geometry[added].tag == 5)

        // A region keeps it out of use the same way.
        let regioned = try DocumentContents(script: plate(leaving: """
          plate = extrude(outline, length = 5, regions = [[e0, e1, e2, e6]])
        """))
        let regionSketch = try #require(regioned.features.compactMap { if case let .sketch(s) = $0.kind { s } else { nil } }.first)
        #expect(regionSketch.nextTag == 7)

        // With nothing referring to it the number is free, as a deleted
        // feature's name is.
        let plain = try DocumentContents(script: plate(leaving: "  plate = extrude(outline, length = 5)"))
        let plainSketch = try #require(plain.features.compactMap { if case let .sketch(s) = $0.kind { s } else { nil } }.first)
        #expect(plainSketch.nextTag == 4)
    }

    /// A rectangle whose sides are called what they are, in the order given.
    private func named(_ order: [String], then features: String) -> String {
        let sides = [
            "bottom": "line(start = [0, 0], end = [40, 0])",
            "right": "line(start = [40, 0], end = [40, 20])",
            "top": "line(start = [40, 20], end = [0, 20])",
            "left": "line(start = [0, 20], end = [0, 0])",
            "slot": "circle(center = [10, 10], radius = 3)",
        ]
        return """
        Plate = body() {
          outline = sketch(on = XY) {
        \(order.map { "    \($0) = \(sides[$0]!)" }.joined(separator: "\n"))
          }
        \(features)
        }
        """
    }

    @Test func aPieceIsCalledWhatItIsWrittenAsWhereverItStands() async throws {
        // The fillet on the corner where `right` meets `top` stays there
        // however the pieces are ordered, and with another among them.
        let rounded = """
          plate = extrude(outline, length = 5)
          rounded = fillet(radius = 2, edges = [edge(plate.right, plate.top)])
        """
        for order in [["bottom", "right", "top", "left"], ["left", "top", "right", "bottom"], ["bottom", "slot", "right", "top", "left"]] {
            let contents = try DocumentContents(script: named(order, then: rounded))
            let sketch = try #require(contents.features.compactMap { if case let .sketch(s) = $0.kind { s } else { nil } }.first)
            #expect(sketch.geometry.map(\.name) == order)
            #expect(contents.script.contains("\(order[1]) = "), "written back under the names it was read by")
            let states = await Evaluator().evaluate(contents).states
            let fillet = try #require(contents.features.first { $0.name == "rounded" })
            let state = try #require(states[fillet.id])
            #expect(state.error == nil, "\(order): \(state.error ?? "")")
            let round = try #require(state.topology?.faces.first { $0.names.contains("rounded.round_plate_right_plate_top") })
            // By the corner at (40, 20), not by any other.
            let at = try #require(round.at)
            #expect(simd_distance(SIMD2(at.x, at.y), SIMD2(40, 20)) < 2, "\(order): \(at)")
        }
    }

    @Test func whatTheAppDrawsTakesANumberNoPieceHas() throws {
        let text = named(["bottom", "right", "top", "left"], then: "").replacingOccurrences(of: "    top = ", with: "    e7 = ")
        let contents = try DocumentContents(script: text)
        var sketch = try #require(contents.features.compactMap { if case let .sketch(s) = $0.kind { s } else { nil } }.first)
        #expect(sketch.geometry.map(\.name) == ["bottom", "right", "e7", "left"])
        sketch.add(.circle(center: SIMD2(10, 10), radius: 3))
        // `e` and a number above any the sketch was read with.
        let drawn = try #require(sketch.geometry.last?.name)
        #expect((ScriptReader.drawnNumber(drawn) ?? 0) > 7, "\(drawn)")
        #expect(Set(sketch.geometry.map(\.name)).count == sketch.geometry.count)
    }

    @Test func aPieceNeedsANameThatIsNoOneElses() throws {
        let good = named(["bottom", "right", "top", "left"], then: "")
        for (from, to) in [
            ("    right = line", "    line"),
            ("    right = line", "    top = line"),
            ("    right = line", "    start = line"),
            ("    right = line", "    bound = line"),
            ("    right = line", "    ORIGIN = line"),
        ] {
            let bad = good.replacingOccurrences(of: from, with: to)
            #expect(bad != good)
            #expect(throws: ScriptError.self) { try DocumentContents(script: bad) }
        }
    }

    @Test func aPolygonsSidesAreNamedForIt() throws {
        let text = """
        Plate = body() {
          outline = sketch(on = XY) {
            hex = polygon(sides = 6, center = [0, 0], radius = 10)
          }
          plate = extrude(outline, length = 5)
        }
        """
        let contents = try DocumentContents(script: text)
        let sketch = try #require(contents.features.compactMap { if case let .sketch(s) = $0.kind { s } else { nil } }.first)
        #expect(sketch.geometry.map(\.name) == (0..<6).map { "hex_side\($0)" } + ["hex"])
        // Written as its one statement while it is whole, read again it is
        // the same, its pieces called as they were.
        let saved = contents.script
        #expect(saved.contains("hex = polygon(sides = 6, center = [0, 0], radius = 10)"))
        let read = try DocumentContents(script: saved)
        #expect(read.script == saved)
        let again = try #require(read.features.compactMap { if case let .sketch(s) = $0.kind { s } else { nil } }.first)
        #expect(again.geometry.map(\.name) == sketch.geometry.map(\.name))
    }
}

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

/// What a tree looks like, one line a row, indented by depth.
private func outline(_ nodes: [FeatureNode], depth: Int = 0) -> [String] {
    nodes.flatMap { node -> [String] in
        let name: String
        switch node.content {
        case let .body(label, _, _): name = "[\(label)]"
        case let .feature(feature): name = feature.label
        case .constraints: name = "[Constraints]"
        }
        return [String(repeating: " ", count: depth) + name] + outline(node.children, depth: depth + 1)
    }
}

@Suite struct FeatureTreeTests {
    @Test func aViewRolledBackShowsASolidAsAFeatureLeftIt() async throws {
        var contents = DocumentContents()
        let base = contents.add(.sketch(square(40)), named: "Sketch")
        let padMade = contents.sweep(base.id, as: .pad)
        let pad = try #require(padMade)
        var hole = square(10, at: SIMD2(15, 15))
        hole.plane.position = SIMD3(0, 0, 10)
        let cutout = contents.add(.sketch(hole), named: "Sketch")
        let pocketMade = contents.sweep(cutout.id, as: .pocket, onto: pad.id)
        let pocket = try #require(pocketMade)
        let other = contents.add(.box(Feature.Box()), named: "Other")

        let evaluator = Evaluator()
        let whole = await evaluator.evaluate(contents)
        let solids = whole.model.parts.filter { !$0.isSketch }
        #expect(Set(solids.map(\.id)) == Set([pocket.id, other.id].compactMap { whole.partID(of: $0) }))

        // Back to the pad: the pad is drawn, the pocket is not, the sketch
        // the pocket used is there again, and the other solid is untouched.
        let same = await evaluator.evaluate(contents)
        #expect(same.rebuilt == 0)
        let back = await evaluator.evaluate(contents, upTo: [pad.id])
        let drawn = Set(back.model.parts.map(\.id))
        #expect(drawn.contains(try #require(back.partID(of: pad.id))))
        #expect(!drawn.contains(try #require(back.partID(of: pocket.id))))
        #expect(drawn.contains(try #require(back.partID(of: cutout.id))))
        #expect(drawn.contains(try #require(back.partID(of: other.id))))
        // Nothing was built again for it, and the history says what it did.
        #expect(back.rebuilt == 0)
        #expect(back.states[pad.id]?.isConsumed == true)
        #expect(back.failures == 0)
    }

    @Test func aPartHoldsBodiesAndPartsAndHidesThemWithItself() async throws {
        var contents = DocumentContents()
        let block = contents.add(.box(Feature.Box()), named: "Block")
        let post = contents.add(.cylinder(Feature.Cylinder()), named: "Post")
        let ball = contents.add(.sphere(Feature.Sphere()), named: "Ball")
        let inner = contents.group([post.id], named: "Inner")
        let outer = contents.group([block.id, inner.id], named: "Outer")
        #expect(outline(contents.tree) == ["Outer", " Block", " Inner", "  Post", "Ball"])
        #expect(contents.members(of: outer.id) == [block.id, inner.id, post.id])

        // Hiding the outer part hides what is in it and in the part in it.
        let shown = await Evaluator().evaluate(contents)
        #expect(shown.model.parts.count == 3 && shown.failures == 0)
        let at = try #require(contents.features.firstIndex { $0.id == outer.id })
        contents.features[at].isHidden = true
        let hidden = await Evaluator().evaluate(contents)
        #expect(hidden.model.parts.count == 1)

        // As a script and back.
        let again = try DocumentContents(script: contents.script)
        #expect(outline(again.tree) == outline(contents.tree))

        // Taken out, the post is in the outer part; the inner part gone,
        // so is whatever was in it.
        contents.ungroup([post.id])
        #expect(contents.partOf[post.id] == outer.id)
        contents.group([post.id], named: "Again")
        let regrouped = try #require(contents.features.first { $0.name == "Again" })
        contents.remove([regrouped.id])
        #expect(contents.partOf[post.id] == outer.id && contents.feature(post.id) != nil)
        contents.remove([outer.id])
        #expect(contents.feature(block.id) != nil && contents.partOf[block.id] == nil && ball.id == contents.features.last?.id)
    }

    @Test func aBodyListsItsFeaturesWithTheirSketchesUnderThem() async throws {
        var contents = DocumentContents()
        let base = contents.add(.sketch(square(40)), named: "Sketch")
        let padMade = contents.sweep(base.id, as: .pad)
        let pad = try #require(padMade)
        var hole = square(10, at: SIMD2(15, 15))
        hole.plane.position = SIMD3(0, 0, 10)
        // Each is numbered with what it is beside: a sketch in no body is
        // the first of those, and cut into the body it is that body's
        // second, as every change the app makes settles it.
        let cutout = contents.add(.sketch(hole), named: "Sketch")
        #expect(contents.feature(cutout.id)?.label == "Sketch")
        let before = contents
        let pocketMade = contents.sweep(cutout.id, as: .pocket, onto: pad.id)
        contents.settleNames(since: before)
        let pocket = try #require(pocketMade)
        let loose = contents.add(.sketch(square(5)), named: "Sketch")

        #expect(outline(contents.tree) == [
            "[Body]", " Pad", "  Sketch", " Pocket", "  Sketch 2", "Sketch",
        ])
        let body = try #require(contents.body(containing: pocket.id))
        #expect(body.base == pad.id && body.tip == pocket.id)
        #expect(loose.isSketch)

        // The pocket goes into the pad, not away from it.
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        let volume = try #require(evaluation.states[pocket.id]?.infoInBody?.volume)
        #expect(abs(volume - (40 * 40 * 10 - 10 * 10 * 10)) < 1e-6)
    }

    @Test func aBodySaysHowItLooksOnceOnItsOwnStatement() async throws {
        let said = """
        Body = body(color = "#ff8000", opacity = 0.5, material = "\(PartMaterial.steel.scriptName)", emissivity = 0.3) {
          Plate = box(length = 20, width = 20, height = 5, position = [10, 10, 2.5])
          Bore = cylinder(radius = 2, height = 5, position = [0, 0, 2.5], union = false)
          Cut = cut(Bore)
        }
        """
        // On a feature of the body it is refused, with where it is said.
        #expect(throws: ScriptError(line: 2, "'opacity' is the body's, and is said on its statement: Body = body(opacity = …) { … }.")) {
            try DocumentContents(script: "Body = body() {\n  Plate = box(length = 20, width = 20, height = 5, opacity = 0.5)\n}")
        }
        #expect(throws: ScriptError(line: 4, "'color' is the body's, and is said on its statement: Body = body(color = …) { … }.")) {
            try DocumentContents(script: said.replacingOccurrences(of: "Cut = cut(Bore)", with: "Cut = cut(Bore, color = \"#ff8000\")"))
        }
        var contents = try DocumentContents(script: said)
        let plate = try #require(contents.features.first { $0.name == "Plate" })
        let cut = try #require(contents.features.first { $0.name == "Cut" })
        let orange = SIMD3<Float>(1, 128.0 / 255, 0)
        // Kept where the body starts.
        #expect(plate.look == BodyLook(color: orange, opacity: 0.5, emissivity: 0.3))
        #expect(plate.material == .steel)
        #expect(cut.look.isEmpty && cut.material == nil)
        // And written on the body's statement, and read back the same.
        let text = contents.script
        #expect(text.contains("Body = body(color = \"#ff8000\", opacity = 0.5, material = \"\(PartMaterial.steel.scriptName)\", emissivity = 0.3) {"), "\(text)")
        #expect(!text.split(separator: "\n").contains { $0.contains("box(") && ($0.contains("opacity") || $0.contains("material")) })
        #expect(try DocumentContents(script: text).script == text)
        // The solid drawn, the body's last, is drawn as the body says.
        let evaluation = await Evaluator().evaluate(contents)
        let part = try #require(evaluation.partID(of: cut.id))
        let object = try #require(evaluation.model.parts.first { $0.id == part }?.object)
        #expect(object.color == orange && object.opacity == 0.5 && object.material == .steel)
        // Said anew for the body, from any feature of it: still once.
        var look = contents.look(of: try #require(contents.body(containing: cut.id)))
        look.color = nil
        look.film = 25
        contents.setLook(look, ofBodyContaining: cut.id)
        #expect(contents.feature(plate.id)?.look == BodyLook(opacity: 0.5, emissivity: 0.3, film: 25))
        #expect(contents.feature(cut.id)?.look.isEmpty == true)
    }

    @Test func aBodyIsMadeAllOfOneMaterialWhereItStarts() async throws {
        var contents = DocumentContents()
        let base = contents.add(.sketch(square(40)), named: "Sketch")
        let padMade = contents.sweep(base.id, as: .pad)
        let pad = try #require(padMade)
        var hole = square(10, at: SIMD2(15, 15))
        hole.plane.position = SIMD3(0, 0, 10)
        let cutout = contents.add(.sketch(hole), named: "Sketch")
        let pocketMade = contents.sweep(cutout.id, as: .pocket, onto: pad.id)
        let pocket = try #require(pocketMade)
        // Something later in the body said steel; the body made brass is
        // brass all through, said once.
        contents.features[contents.features.firstIndex { $0.id == pocket.id }!].material = .steel
        contents.setMaterial(.brass, ofBodyContaining: pocket.id)
        #expect(contents.feature(pad.id)?.material == .brass)
        #expect(contents.feature(pocket.id)?.material == nil)
        #expect(contents.feature(cutout.id)?.material == nil)
        let evaluation = await Evaluator().evaluate(contents)
        let part = try #require(evaluation.partID(of: pocket.id))
        #expect(evaluation.model.parts.first { $0.id == part }?.object.material == .brass)
        // And none again.
        contents.setMaterial(nil, ofBodyContaining: pad.id)
        #expect(contents.features.allSatisfy { $0.material == nil })
    }

    @Test func aPocketNeedsABodyAndAPadDoesNot() {
        var contents = DocumentContents()
        let sketch = contents.add(.sketch(square(10)), named: "Sketch")
        #expect(contents.sweep(sketch.id, as: .pocket) == nil)
        #expect(contents.sweep(sketch.id, as: .groove) == nil)
        #expect(contents.sweep(sketch.id, as: .pad)?.kindTitle == "Pad")
    }

    @Test func aBooleanCarriesItsToolsWithTheirHistory() throws {
        var contents = DocumentContents()
        let plate = contents.add(.box(Feature.Box()), named: "Plate")
        let sketch = contents.add(.sketch(square(4)), named: "Sketch")
        let pegMade = contents.sweep(sketch.id, as: .pad)
        let peg = try #require(pegMade)
        let cut = contents.add(
            .boolean(Feature.Boolean(operation: .cut, target: plate.id, tools: [peg.id])), named: "Cut"
        )
        let fillet = contents.add(.fillet(Feature.Blend(target: cut.id, edges: [], size: 1)), named: "Fillet")

        #expect(outline(contents.tree) == [
            "[Body]", " Plate", " Cut", "  Pad", "   Sketch", " Fillet",
        ])
        #expect(contents.bodies.map(\.tip) == [fillet.id, peg.id])
    }

    /// Mates are listed where they were made, the document or a part, in
    /// a Constraints row at the end of it: not among the bodies they hold.
    @Test func matesAreUnderConstraintsWhereTheyWereMade() throws {
        var contents = DocumentContents()
        let block = contents.add(.box(Feature.Box()), named: "Block")
        let lid = contents.add(.box(Feature.Box()), named: "Lid")
        let post = contents.add(.cylinder(Feature.Cylinder()), named: "Post")
        let fixture = contents.group([block.id, lid.id], named: "Fixture")
        func mate(_ held: String, _ target: String, named name: String, in part: UUID?) {
            _ = contents.add(.mate(Feature.Mate(
                kind: .touching, held: Feature.Mate.Reference(.face(FaceReference(held))),
                target: Feature.Mate.Reference(.face(FaceReference(target)))
            )), named: name)
            contents.features[contents.features.count - 1].container = part
        }
        mate("Lid.start", "Block.end", named: "Seat", in: fixture.id)
        mate("Post.start", "Block.end", named: "Stand", in: nil)
        mate("Lid.e1", "Block.e1", named: "Level", in: fixture.id)
        #expect(outline(contents.tree) == [
            "Fixture", " Block", " Lid", " [Constraints]", "  Seat", "  Level", "Post", "[Constraints]", " Stand",
        ])
        // Every feature is listed once, the mates with the rest.
        let listed = contents.tree.flatMap(\.features)
        #expect(listed.count == contents.features.count && Set(listed) == Set(contents.features.map(\.id)))
        #expect(contents.tree.last?.id == "constraints-document")
        #expect(contents.tree.first?.children.last?.id == "constraints-\(fixture.id.uuidString)")
        _ = post

        // With no part at all, the document's are at its end all the same.
        var plain = DocumentContents()
        _ = plain.add(.box(Feature.Box()), named: "Block")
        _ = plain.add(.mate(Feature.Mate(
            kind: .flush, held: Feature.Mate.Reference(.origin(.xy), of: block.id), target: Feature.Mate.Reference(.origin(.xy))
        )), named: "Flat")
        _ = plain.add(.box(Feature.Box()), named: "Lid")
        #expect(outline(plain.tree) == ["Block", "Lid", "[Constraints]", " Flat"])
    }

    @Test func aLonePrimitiveIsNotWrappedInABody() {
        var contents = DocumentContents()
        _ = contents.add(.box(Feature.Box()), named: "Box")
        _ = contents.add(.cylinder(Feature.Cylinder()), named: "Cylinder")
        #expect(outline(contents.tree) == ["Box", "Cylinder"])
    }

    @Test func aSketchDrawnInABodyIsListedInItWhereItComes() throws {
        var contents = DocumentContents()
        let base = contents.add(.sketch(square(40)), named: "Sketch")
        let padMade = contents.sweep(base.id, as: .pad)
        let pad = try #require(padMade)
        // Drawn while the body was active: one on its top, one on a plane.
        var marks = square(4, at: SIMD2(5, 5))
        marks.plane.position = SIMD3(0, 0, 10)
        // Each named once it is where it goes, as a change in the app is.
        var before = contents
        let onTop = contents.add(.sketch(marks), named: "Sketch")
        contents.putLastSketch(in: pad.id)
        contents.settleNames(since: before)
        before = contents
        let onPlane = contents.add(.sketch(square(5)), named: "Sketch")
        contents.putLastSketch(in: pad.id)
        contents.settleNames(since: before)
        // And one drawn with no body active.
        _ = contents.add(.sketch(square(6)), named: "Sketch")
        #expect(contents.bodyMembership[onTop.id] == pad.id && contents.bodyMembership[onPlane.id] == pad.id)
        #expect(outline(contents.tree) == ["[Body]", " Pad", "  Sketch", " Sketch 2", " Sketch 3", "Sketch"])
        // Written in the body's braces, and read back in the body.
        let again = try DocumentContents(script: contents.script)
        #expect(outline(again.tree) == outline(contents.tree))
        #expect(try DocumentContents(script: again.script).script == again.script)

        // Swept from, it is under what it made, in the body.
        let pocketMade = contents.sweep(onTop.id, as: .pocket, onto: pad.id)
        let pocket = try #require(pocketMade)
        #expect(contents.feature(onTop.id)?.inBody == pad.id)
        #expect(outline(contents.tree) == ["[Body]", " Pad", "  Sketch", " Sketch 3", " Pocket", "  Sketch 2", "Sketch"])
        // One that starts a body of its own goes with that body: the sweep
        // lets go of it (`releaseSketches`).
        let apartMade = contents.sweep(onPlane.id, as: .pad)
        let apart = try #require(apartMade)
        #expect(contents.feature(onPlane.id)?.inBody == nil)
        #expect(contents.bodyMembership[onPlane.id] == apart.id)
    }

    /// Though the body the hole goes on into comes first.
    @Test func aSketchIsWithTheHoleThatOthersGoOnFrom() throws {
        var contents = DocumentContents()
        let base = contents.add(.box(Feature.Box()), named: "Base")
        let plate = contents.add(.box(Feature.Box()), named: "Plate")
        let marks = contents.add(.sketch(square(4)), named: "Marks")
        let below = contents.addHoles(at: marks.id, into: base.id, recipe: HoleRecipe(), fromEntry: true)
        #expect(contents.bodyMembership[marks.id] == base.id)
        let top = contents.addHoles(at: marks.id, into: plate.id, recipe: HoleRecipe())
        #expect(contents.bodyMembership[marks.id] == plate.id)
        let rows = contents.tree.flatMap(\.children)
        #expect(rows.first { $0.featureID == below.id }?.children.isEmpty == true)
        #expect(rows.first { $0.featureID == top.id }?.children.map(\.featureID) == [marks.id])
    }

    @Test func aSketchDrawnInABodyThatStandsElsewhereStaysWhereItWasDrawn() throws {
        var contents = DocumentContents()
        let base = contents.add(.sketch(square(40)), named: "Sketch")
        let padMade = contents.sweep(base.id, as: .pad)
        let pad = try #require(padMade)
        let index = try #require(contents.features.firstIndex { $0.id == pad.id })
        contents.features[index].bodyPlacement = Placement(position: SIMD3(100, 0, 0))
        var drawn = square(5)
        drawn.plane.position = SIMD3(120, 0, 3)
        let sketch = contents.add(.sketch(drawn), named: "Sketch")
        let before = contents.frame(of: sketch.id).then(drawn.plane)
        contents.putLastSketch(in: pad.id)
        #expect(contents.feature(sketch.id)?.inBody == pad.id)
        guard case let .sketch(kept)? = contents.feature(sketch.id)?.kind else {
            Issue.record("the sketch is gone")
            return
        }
        let after = contents.frame(of: sketch.id).then(kept.plane)
        #expect(simd_distance(before.position, after.position) < 1e-9)
        #expect(simd_distance(before.zAxis, after.zAxis) < 1e-9)
        #expect(simd_distance(kept.plane.position, SIMD3(20, 0, 3)) < 1e-9)
    }

    @Test func everyFeatureIsInTheTreeExactlyOnce() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/TwoLengthsPadCyclicExpr.FCStd")
        let opened = try DocumentContents.open(Data(contentsOf: url), fileExtension: "FCStd", name: "Two")
        let listed = opened.contents.tree.flatMap(\.features)
        #expect(listed.count == opened.contents.features.count)
        #expect(Set(listed) == Set(opened.contents.features.map(\.id)))
        // FreeCAD's own name for the body came across.
        #expect(opened.contents.tree.contains { $0.isBody })
    }
}

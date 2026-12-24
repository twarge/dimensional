// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// The box a drawn part fills.
private func box(_ part: DimensionalPart?) -> (low: SIMD3<Double>, high: SIMD3<Double>) {
    let bounds = part.map { DimensionalBounds(of: $0.mesh) } ?? DimensionalBounds()
    return (SIMD3<Double>(bounds.min), SIMD3<Double>(bounds.max))
}

private func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>, within tolerance: Double = 1e-3) -> Bool {
    simd_length(a - b) < tolerance
}

private func drawn(_ evaluation: Evaluation, _ feature: UUID) -> DimensionalPart? {
    evaluation.model.parts.first { $0.id == evaluation.partID(of: feature) && !$0.isSectionCap }
}

extension DocumentContents {
    /// Puts the part `id` at `placement`.
    fileprivate mutating func place(_ id: UUID, at placement: Placement) {
        guard let index = features.firstIndex(where: { $0.id == id }) else { return }
        features[index].kind = .part(Feature.Part(placement: placement))
    }
}

@Suite struct PartTests {
    @Test func aPartPutsWhatIsInItSomewhereAndMovingItBuildsNothingAgain() async throws {
        var contents = DocumentContents()
        let block = contents.add(.box(.cornered), named: "Block")
        let loose = contents.add(.sphere(Feature.Sphere()), named: "Ball")
        let part = contents.group([block.id], named: "Holder")
        let evaluator = Evaluator()

        // Where it was made, nothing is different.
        let first = await evaluator.evaluate(contents)
        #expect(near(box(drawn(first, block.id)).low, .zero) && near(box(drawn(first, block.id)).high, SIMD3(10, 10, 10)))
        let revision = try #require(drawn(first, block.id)).revision

        // A quarter turn about Z, then along X: x runs back from 100.
        contents.place(part.id, at: Placement(position: SIMD3(100, 0, 0), angle: 90))
        let moved = await evaluator.evaluate(contents)
        #expect(moved.rebuilt == 0 && moved.failures == 0)
        let stood = box(drawn(moved, block.id))
        #expect(near(stood.low, SIMD3(90, 0, 0)) && near(stood.high, SIMD3(100, 10, 10)))
        // Drawn by its placement: the same mesh, standing elsewhere.
        #expect(try #require(drawn(moved, block.id)).revision == revision)
        #expect(drawn(moved, block.id)?.placement == Placement(position: SIMD3(100, 0, 0), angle: 90).matrix)
        // What is not in it is where it was, and drawn as it was.
        #expect(near(box(drawn(moved, loose.id)).low, SIMD3(-5, -5, -5), within: 0.1))
        #expect(drawn(moved, loose.id)?.revision == drawn(first, loose.id)?.revision)
        // It is measured where it stands, and exported there.
        let info = try #require(moved.states[block.id]?.info)
        #expect(near(info.min, SIMD3(90, 0, 0)) && near(info.max, SIMD3(100, 10, 10)) && near(info.center, SIMD3(95, 5, 5)))
        let exported = try Kernel.info(try #require(await evaluator.solid(of: block.id)))
        #expect(near(exported.min, SIMD3(90, 0, 0)) && abs(exported.volume - 1000) < 1e-6)
        // And so a drawing sees it.
        let source = try #require(await evaluator.drawingSources([block.id], in: contents).first)
        let sheet = DimensionalBounds(of: source.mesh)
        #expect(near(SIMD3<Double>(sheet.min), SIMD3(90, 0, 0)))

        // Moved again, and again nothing is built; left alone, nothing is
        // drawn again either.
        contents.place(part.id, at: Placement(position: SIMD3(0, 0, 40)))
        let again = await evaluator.evaluate(contents)
        #expect(again.rebuilt == 0 && near(box(drawn(again, block.id)).low, SIMD3(0, 0, 40)))
        let againSource = try #require(await evaluator.drawingSources([block.id], in: contents).first)
        #expect(againSource.revision != source.revision)
        let still = await evaluator.evaluate(contents)
        #expect(still.rebuilt == 0 && drawn(still, block.id)?.revision == drawn(again, block.id)?.revision)
        let stillSource = try #require(await evaluator.drawingSources([block.id], in: contents).first)
        #expect(stillSource.revision == againSource.revision)
    }

    @Test func aPartInAPartStandsWhereBothPutIt() async throws {
        var contents = DocumentContents()
        let block = contents.add(.box(.cornered), named: "Block")
        let inner = contents.group([block.id], named: "Inner")
        let outer = contents.group([inner.id], named: "Outer")
        contents.place(inner.id, at: Placement(position: SIMD3(0, 50, 0)))
        contents.place(outer.id, at: Placement(position: SIMD3(100, 0, 0), angle: 90))
        // The block's far corner, through the inner part and then the outer.
        let corner = Placement(position: SIMD3(100, 0, 0), angle: 90).place(SIMD3(10, 60, 10))
        #expect(near(corner, SIMD3(40, 10, 10)))
        #expect(near(contents.frame(of: block.id).place(SIMD3(10, 10, 10)), corner))

        let evaluation = await Evaluator().evaluate(contents)
        let stood = box(drawn(evaluation, block.id))
        #expect(near(stood.low, SIMD3(40, 0, 0)) && near(stood.high, SIMD3(50, 10, 10)))
    }

    @Test func aPlacementIsWrittenOnlyWhereThereIsOne() async throws {
        var contents = DocumentContents()
        let block = contents.add(.box(.cornered), named: "Block")
        let part = contents.group([block.id], named: "Holder")
        #expect(contents.script.contains("Holder = part() {\n"))

        contents.place(part.id, at: Placement(position: SIMD3(1, 2, 3), axis: SIMD3(0, 1, 0), angle: 30))
        let text = contents.script
        #expect(text.contains("Holder = part(position = [1, 2, 3], axis = [0, 1, 0], angle = 30deg)"))
        let again = try DocumentContents(script: text)
        guard case let .part(read) = try #require(again.features.first { $0.name == "Holder" }).kind else {
            Issue.record("Holder is not a part")
            return
        }
        #expect(near(read.placement.position, SIMD3(1, 2, 3)) && abs(read.placement.angle - 30) < 1e-9)
        #expect(again.script == text)

        // A part that says nothing of where it is, is where the document is.
        let old = try DocumentContents(script: """
        Holder = part() {
          Block = box(length = 10mm, width = 10mm, height = 10mm, position = [5, 5, 5])
        }
        """)
        #expect(old.partFrames.isEmpty && old.frames.isEmpty)
        let evaluation = await Evaluator().evaluate(old)
        #expect(evaluation.failures == 0 && near(box(evaluation.model.parts.first).high, SIMD3(10, 10, 10)))
    }

    @Test func aSolidCutByOneInAnotherPartIsCutWhereThatOneIsSeen() async throws {
        var contents = DocumentContents()
        let block = contents.add(.box(.cornered), named: "Block")
        let tool = contents.add(.box(.cornered), named: "Tool")
        let here = contents.group([block.id], named: "Here")
        let there = contents.group([tool.id], named: "There")
        contents.place(there.id, at: Placement(position: SIMD3(5, 0, 0)))
        let cut = contents.add(
            .boolean(Feature.Boolean(operation: .cut, target: block.id, tools: [tool.id])), named: "Cut"
        )
        #expect(contents.partOf[cut.id] == here.id)
        let evaluator = Evaluator()
        let first = await evaluator.evaluate(contents)
        #expect(first.failures == 0)
        // The half the tool does not reach.
        #expect(abs((first.states[cut.id]?.info?.volume ?? 0) - 500) < 1e-6)
        #expect(near(box(drawn(first, cut.id)).high, SIMD3(5, 10, 10)))

        // The block's part taken up out of the tool's way: nothing is cut,
        // and the cut is the one feature built again.
        contents.place(here.id, at: Placement(position: SIMD3(0, 0, 100)))
        let apart = await evaluator.evaluate(contents)
        #expect(apart.rebuilt == 1 && apart.failures == 0)
        #expect(abs((apart.states[cut.id]?.info?.volume ?? 0) - 1000) < 1e-6)
        #expect(near(box(drawn(apart, cut.id)).low, SIMD3(0, 0, 100)))

        // Both in one part that is moved: as one, with nothing built again.
        var together = DocumentContents()
        let a = together.add(.box(.cornered), named: "A")
        var offset = Feature.Box()
        offset.corner = Placement(position: SIMD3(5, 0, 0))
        let b = together.add(.box(offset), named: "B")
        let both = together.group([a.id, b.id], named: "Both")
        let joined = together.add(.boolean(Feature.Boolean(operation: .union, target: a.id, tools: [b.id])), named: "Join")
        let second = Evaluator()
        _ = await second.evaluate(together)
        together.place(both.id, at: Placement(position: SIMD3(0, 20, 0), angle: 180))
        let turned = await second.evaluate(together)
        #expect(turned.rebuilt == 0 && turned.failures == 0)
        let stood = box(drawn(turned, joined.id))
        #expect(near(stood.low, SIMD3(-15, 10, 0)) && near(stood.high, SIMD3(0, 20, 10)))
    }

    @Test func aSketchInAPartIsSweptAndCutWhereThePartStands() async throws {
        var contents = DocumentContents()
        var sketch = Feature.Sketch()
        let corners = [SIMD2(0.0, 0), SIMD2(20, 0), SIMD2(20, 20), SIMD2(0, 20)]
        for index in 0..<4 { sketch.add(.line(from: corners[index], to: corners[(index + 1) % 4])) }
        let outline = contents.add(.sketch(sketch), named: "Sketch")
        let padMade = contents.sweep(outline.id, as: .pad)
        let pad = try #require(padMade)
        let spare = contents.add(.sketch(sketch), named: "Spare")
        let part = contents.group([outline.id, pad.id, spare.id], named: "Holder")
        contents.place(part.id, at: Placement(position: SIMD3(0, 0, 30), axis: SIMD3(1, 0, 0), angle: 90))

        let evaluator = Evaluator()
        let whole = await evaluator.evaluate(contents)
        #expect(whole.failures == 0)
        // Up Z of the part is back along Y of the document.
        let stood = box(drawn(whole, pad.id))
        #expect(near(stood.low, SIMD3(0, -10, 30)) && near(stood.high, SIMD3(20, 0, 50)))
        // The sketch nothing swept is drawn in the part too.
        #expect(abs(box(drawn(whole, spare.id)).high.z - 50) < 0.1)

        // Cut where it stands: the plane at z = 40 goes through it.
        let cut = await evaluator.evaluate(contents, section: SectionPlane(axis: .z, position: 40))
        #expect(cut.rebuilt == 0)
        let cap = try #require(cut.model.parts.first { $0.isSectionCap })
        let face = DimensionalBounds(of: cap.mesh)
        #expect(abs(Double(face.min.z) - 40) < 0.01 && abs(Double(face.max.z) - 40) < 0.01)
        #expect(abs(box(drawn(cut, pad.id)).high.z - 40) < 0.01)
    }

    @Test func whatIsMadeInAPartIsInItsCoordinates() async throws {
        var contents = DocumentContents()
        let part = contents.add(.part(Feature.Part(placement: Placement(position: SIMD3(0, 0, 100)))), named: "Part")
        let before = contents

        // A sketch on the part's own XZ plane, made while the part is the
        // active one, and a pad that starts a body from it.
        var sketch = Feature.Sketch()
        sketch.plane = ScriptPlane.XZ.placement
        let corners = [SIMD2(0.0, 0), SIMD2(20, 0), SIMD2(20, 20), SIMD2(0, 20)]
        for index in 0..<4 { sketch.add(.line(from: corners[index], to: corners[(index + 1) % 4])) }
        let outline = contents.add(.sketch(sketch), named: "Sketch")
        let loose = contents.add(.box(.cornered), named: "Block")
        contents.adopt(into: part.id, since: before)
        #expect(contents.partOf[outline.id] == part.id && contents.partOf[loose.id] == part.id)
        let padMade = contents.sweep(outline.id, as: .pad)
        let pad = try #require(padMade)
        // The pad says where it is, as its sketch does; a fillet built
        // onto it says nothing and is there all the same.
        #expect(contents.feature(pad.id)?.container == part.id)
        let study = contents.add(.thermal(Feature.ThermalStudy()), named: "Study")
        let other = contents.add(.part(Feature.Part()), named: "Other")
        contents.adopt(into: part.id, since: before)
        #expect(contents.partOf[study.id] == nil && contents.partOf[other.id] == nil)

        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        // XZ of the part, a hundred up: the pad stands on z from 100.
        let stood = box(drawn(evaluation, pad.id))
        #expect(abs(stood.low.z - 100) < 1e-3 && abs(stood.high.z - 120) < 1e-3 && abs(stood.high.x - 20) < 1e-3)

        // The same plane by name in a script is the part's plane still.
        let again = try DocumentContents(script: contents.script)
        let read = try #require(again.features.first { $0.name == "Sketch" })
        #expect(again.script.contains("XZ") && again.partOf[read.id] != nil)
        let rebuilt = await Evaluator().evaluate(again)
        let name = try #require(again.features.first { $0.name == pad.name })
        #expect(abs(box(drawn(rebuilt, name.id)).low.z - 100) < 1e-3)
    }

    @Test func anInstanceShowsASolidAgainAndBuildsNothing() async throws {
        var contents = DocumentContents()
        let block = contents.add(.box(.cornered), named: "Block")
        let part = contents.group([block.id], named: "Holder")
        contents.place(part.id, at: Placement(position: SIMD3(0, 0, 50)))
        let evaluator = Evaluator()
        let alone = await evaluator.evaluate(contents)
        #expect(alone.model.parts.count == 1)

        // In the same part, thirty along: it stands on the part's 50 too,
        // since it is the block as it is in the part that is shown.
        let madeInstance = contents.instance(of: block.id, at: Placement(position: SIMD3(30, 0, 0)))
        let instance = try #require(madeInstance)
        #expect(contents.partOf[instance.id] == part.id)
        let shown = await evaluator.evaluate(contents)
        // The instance is a feature and so counts as one built; no solid is.
        #expect(shown.rebuilt == 1 && shown.failures == 0)
        #expect(shown.model.parts.count == 2)
        let again = try #require(shown.model.parts.first { shown.shownParts[instance.id]?.contains($0.id) == true })
        #expect(shown.featureIDs[again.id] == instance.id)
        #expect(near(box(again).low, SIMD3(30, 0, 50)) && near(box(again).high, SIMD3(40, 10, 60)))
        #expect(shown.partIDs(of: instance.id).count == 2)
        // The same solid, not a copy: one is exported from the other.
        let exported = try Kernel.info(try #require(await evaluator.solid(of: instance.id)))
        #expect(near(exported.min, SIMD3(30, 0, 50)) && abs(exported.volume - 1000) < 1e-6)

        // It follows its source: a hole through the block is through both,
        // and only the hole is built.
        var bore = Feature.Cylinder()
        bore.radius = 2
        bore.height = 12
        bore.base = Placement(position: SIMD3(5, 5, -1))
        let tool = contents.add(.cylinder(bore), named: "Bore")
        // In the part with the block, or it would be bored where the tool
        // stands in the document, which is fifty below it.
        contents.adopt(into: part.id, since: DocumentContents(features: contents.features.dropLast()))
        let cut = contents.add(.boolean(Feature.Boolean(operation: .cut, target: block.id, tools: [tool.id])), named: "Cut")
        let holed = await evaluator.evaluate(contents)
        #expect(holed.rebuilt == 2 && holed.failures == 0)
        #expect(abs((holed.states[instance.id]?.info?.volume ?? 0) - (holed.states[cut.id]?.info?.volume ?? -1)) < 1e-9)
        #expect((holed.states[instance.id]?.info?.volume ?? 1000) < 900)
        // The tool is in the block now, and is not shown beside it.
        #expect(holed.model.parts.count == 2)

        // Moved, hidden and shown: nothing is built.
        let at = try #require(contents.features.firstIndex { $0.id == instance.id })
        contents.features[at].kind = .instance(Feature.Instance(of: block.id, placement: Placement(position: SIMD3(0, 40, 0), angle: 90)))
        let moved = await evaluator.evaluate(contents)
        #expect(moved.rebuilt == 0)
        let turned = try #require(moved.model.parts.first { moved.featureIDs[$0.id] == instance.id })
        #expect(near(box(turned).low, SIMD3(-10, 40, 50), within: 0.01))
        contents.features[at].isHidden = true
        let hidden = await evaluator.evaluate(contents)
        #expect(hidden.rebuilt == 0 && hidden.model.parts.count == 1)
        // The source hidden and the instance not: the instance is still there.
        contents.features[at].isHidden = false
        let source = try #require(contents.features.firstIndex { $0.id == cut.id })
        contents.features[source].isHidden = true
        let only = await evaluator.evaluate(contents)
        #expect(only.model.parts.count == 1 && only.featureIDs[only.model.parts[0].id] == instance.id)

        // A drawing of the part draws both, each where it stands.
        contents.features[source].isHidden = false
        var drawing = Drawing(name: "Drawing")
        drawing.sources = [part.id]
        let sources = await evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents)
        #expect(sources.count == 2 && Set(sources.map(\.feature)).count == 2)
        let lows = sources.map { SIMD3<Double>(DimensionalBounds(of: $0.mesh).min) }
        #expect(lows.contains { near($0, SIMD3(0, 0, 50), within: 0.01) } && lows.contains { near($0, SIMD3(-10, 40, 50), within: 0.01) })

        // As a script and back, with what an instance may one day change.
        contents.features[at].kind = {
            var changed = Feature.Instance(of: block.id, placement: Placement(position: SIMD3(0, 40, 0), angle: 90))
            changed.overrides = ["width": "30"]
            return .instance(changed)
        }()
        let text = contents.script
        #expect(text.contains("Block = instance(Body.Block, position = [0, 40, 0], axis = [0, 0, 1], angle = 90deg, overrides = { width = \"30\" }"))
        let read = try DocumentContents(script: text)
        #expect(read.script == text)

        // Its source gone, so is it.
        contents.remove([block.id])
        #expect(contents.feature(instance.id) == nil)
    }

    @Test func anInstanceOfABodyIsCalledWhatTheBodyIs() throws {
        // A body with a name of its own and two things built in it: picked
        // by its row it is the last of them, and the instance is still the
        // body's, by name and by where the body starts.
        var contents = try DocumentContents(script: """
        Lid = body() {
          plate = box(length = 30, width = 20, height = 4, position = [15, 10, 2])
          pin = sketch(on = plate.end) {
            c = circle(center = [8, 8], radius = 3)
          }
          boss = extrude(pin, length = 5)
        }
        """)
        let plate = try #require(contents.features.first { $0.name == "plate" })
        let boss = try #require(contents.features.first { $0.name == "boss" })
        let madeFromTip = contents.instance(of: boss.id)
        let fromTip = try #require(madeFromTip)
        #expect(fromTip.label == "Lid 2", "not the last feature's name: \(fromTip.label)")
        guard case let .instance(shown) = fromTip.kind else {
            Issue.record("it is an instance")
            return
        }
        #expect(shown.of == plate.id)
        let madeFromBase = contents.instance(of: plate.id)
        let fromBase = try #require(madeFromBase)
        #expect(fromBase.label == "Lid 3")

        // A body with no name of its own goes by Body, and so does its instance.
        var plain = try DocumentContents(script: """
        block = box(length = 30, width = 20, height = 4, position = [15, 10, 2])
        pin = sketch(on = block.end) {
          c = circle(center = [8, 8], radius = 3)
        }
        boss = extrude(pin, length = 5)
        """)
        let tip = try #require(plain.features.first { $0.name == "boss" })
        let body = try #require(plain.body(containing: tip.id))
        let madeAgain = plain.instance(of: tip.id)
        let again = try #require(madeAgain)
        #expect(again.label == body.label && again.label != "boss", "the body's name: \(again.label)")
    }

    @Test func anInstanceOfTheActivePartIsBesideItAndNotInIt() async throws {
        // What is made while a part is active goes into it; an instance of
        // that part does not, or it would be showing what it is in.
        var contents = DocumentContents()
        let block = contents.add(.box(.cornered), named: "Block")
        let part = contents.group([block.id], named: "Holder")
        let before = contents
        let made = contents.instance(of: part.id, at: Placement(position: SIMD3(40, 0, 0)))
        let instance = try #require(made)
        contents.adopt(into: part.id, since: before)
        #expect(contents.partOf[instance.id] == nil, "beside the part, at the part's own level")
        let built = await Evaluator().evaluate(contents)
        #expect(built.failures == 0 && built.model.parts.count == 2, "it shows the part's solid again")

        // One of a body in the active part stays in that part, beside the body.
        let earlier = contents
        let madeInside = contents.instance(of: block.id, at: Placement(position: SIMD3(0, 40, 0)))
        let inside = try #require(madeInside)
        contents.adopt(into: part.id, since: earlier)
        #expect(contents.partOf[inside.id] == part.id)
    }

    @Test func aRelativeInstanceStartsFromWhereItsPartStandsAndFollowsIt() async throws {
        func low(_ contents: DocumentContents, _ instance: UUID) async throws -> SIMD3<Double> {
            let built = await Evaluator().evaluate(contents)
            #expect(built.failures == 0)
            let shown = try #require(built.model.parts.first { built.shownParts[instance]?.contains($0.id) == true })
            return box(shown).low
        }
        // A block in a part that stands 50 up; shown again 40 along.
        var contents = try DocumentContents(script: """
        Holder = part(position = [0, 0, 50]) {
          Block = box(length = 10, width = 10, height = 10, position = [5, 5, 5])
        }
        Fixed = instance(Holder, position = [40, 0, 0])
        Beside = instance(Holder, position = [40, 0, 0], relative = true)
        """)
        let holder = try #require(contents.features.first { $0.name == "Holder" })
        let fixed = try #require(contents.features.first { $0.name == "Fixed" })
        let beside = try #require(contents.features.first { $0.name == "Beside" })
        // As written before there was the word, it is where it says in
        // what holds it; relative, it is that far from the part.
        #expect(simd_distance(try await low(contents, fixed.id), SIMD3(40, 0, 0)) < 1e-6)
        #expect(simd_distance(try await low(contents, beside.id), SIMD3(40, 0, 50)) < 1e-6)
        // It is written back as it was read.
        #expect(contents.script.contains("Fixed = instance(Holder, position = [40, 0, 0])\n"))
        #expect(contents.script.contains("Beside = instance(Holder, position = [40, 0, 0], relative = true)"))

        // The part moved: the relative one goes with it, the other stays.
        contents.place(holder.id, at: Placement(position: SIMD3(0, 20, 70)))
        #expect(simd_distance(try await low(contents, fixed.id), SIMD3(40, 0, 0)) < 1e-6)
        #expect(simd_distance(try await low(contents, beside.id), SIMD3(40, 20, 70)) < 1e-6)

        // Where a thing stands is all told, and putting it somewhere keeps
        // the move from the part.
        let things = contents.things
        #expect(simd_distance(things.placement(of: .instance(beside.id)).position, SIMD3(40, 20, 70)) < 1e-9)
        contents.place(.instance(beside.id), at: Placement(position: SIMD3(0, 20, 100)))
        guard case let .instance(moved) = contents.feature(beside.id)?.kind else {
            Issue.record("it is an instance")
            return
        }
        #expect(moved.isRelative && simd_distance(moved.placement.position, SIMD3(0, 0, 30)) < 1e-9)
        #expect(simd_distance(try await low(contents, beside.id), SIMD3(0, 20, 100)) < 1e-6)

        // One made of a part is relative, and stands where it was asked to.
        let made = contents.instance(of: holder.id, at: Placement(position: SIMD3(60, 20, 70)))
        let new = try #require(made)
        guard case let .instance(shown) = new.kind else {
            Issue.record("it is an instance")
            return
        }
        #expect(shown.isRelative && simd_distance(shown.placement.position, SIMD3(60, 0, 0)) < 1e-9)
        #expect(simd_distance(try await low(contents, new.id), SIMD3(60, 20, 70)) < 1e-6)
        // One of a body is as it always was.
        let block = try #require(contents.features.first { $0.name == "Block" })
        let madeOfBody = contents.instance(of: block.id, at: Placement(position: SIMD3(0, 30, 0)))
        guard case let .instance(ofBody) = try #require(madeOfBody).kind else {
            Issue.record("it is an instance")
            return
        }
        #expect(!ofBody.isRelative)
    }

    @Test func anInstanceOfAPartShowsWhatIsInItAndRefusesToShowItself() async throws {
        var contents = DocumentContents()
        let block = contents.add(.box(.cornered), named: "Block")
        var ballShape = Feature.Sphere()
        ballShape.placement.position = SIMD3(5, 5, 15)
        let ball = contents.add(.sphere(ballShape), named: "Ball")
        let inner = contents.group([ball.id], named: "Inner")
        contents.place(inner.id, at: Placement(position: SIMD3(0, 0, 10)))
        let outer = contents.group([block.id, inner.id], named: "Outer")
        contents.place(outer.id, at: Placement(position: SIMD3(100, 0, 0)))

        // The whole of the outer part again, at the origin turned a
        // quarter: the ball stands on the inner part's ten still.
        let madeCopy = contents.instance(of: outer.id, at: Placement(angle: 90))
        let copy = try #require(madeCopy)
        #expect(contents.partOf[copy.id] == nil)
        let evaluator = Evaluator()
        let first = await evaluator.evaluate(contents)
        #expect(first.failures == 0 && first.model.parts.count == 4)
        let shown = first.model.parts.filter { first.featureIDs[$0.id] == copy.id }
        #expect(shown.count == 2)
        var whole = DimensionalBounds()
        for part in shown { for vertex in part.mesh.vertices { whole.expand(to: vertex.position) } }
        #expect(near(SIMD3<Double>(whole.min), SIMD3(-10, 0, 0), within: 0.05))
        #expect(abs(Double(whole.max.z) - 30) < 0.05)

        // An instance of the instance stands where it is itself put.
        let madeSecond = contents.instance(of: copy.id, at: Placement(position: SIMD3(0, -50, 0)))
        let second = try #require(madeSecond)
        // And an instance in a part comes with the part when that is shown.
        let madeNested = contents.instance(of: block.id, at: Placement(position: SIMD3(20, 0, 0)))
        let nested = try #require(madeNested)
        #expect(contents.partOf[nested.id] == outer.id)
        let more = await evaluator.evaluate(contents)
        // Two of the part's own and its instance of the block; three more
        // for each of the two instances of the part.
        #expect(more.failures == 0 && more.rebuilt == 2 && more.model.parts.count == 9)
        #expect(more.shownParts[second.id]?.count == 3 && more.shownParts[copy.id]?.count == 3)
        #expect(Set(more.model.parts.map(\.id)).count == 9)

        // Put into the part it shows, it would show itself: refused, with
        // the rest of the model as it was.
        let at = try #require(contents.features.firstIndex { $0.id == copy.id })
        contents.features[at].container = inner.id
        let ring = await evaluator.evaluate(contents)
        #expect(ring.states[copy.id]?.error != nil)
        #expect(ring.states[block.id]?.error == nil && ring.model.parts.contains { $0.id == ring.partID(of: block.id) })
        // Two that show each other are both refused.
        var pair = DocumentContents()
        let seed = pair.add(.box(.cornered), named: "Seed")
        let madeA = pair.instance(of: seed.id)
        let a = try #require(madeA)
        let madeB = pair.instance(of: a.id)
        let b = try #require(madeB)
        let index = try #require(pair.features.firstIndex { $0.id == a.id })
        pair.features[index].kind = .instance(Feature.Instance(of: b.id))
        let looped = await Evaluator().evaluate(pair)
        #expect(looped.states[a.id]?.error != nil && looped.states[b.id]?.error != nil)
        #expect(looped.model.parts.count == 1)
    }

    /// Where every solid left standing is, by its feature's name.
    private func standing(_ contents: DocumentContents) async -> [String: (low: SIMD3<Double>, high: SIMD3<Double>, volume: Double)] {
        let evaluation = await Evaluator().evaluate(contents)
        var found = [String: (low: SIMD3<Double>, high: SIMD3<Double>, volume: Double)]()
        for part in evaluation.model.parts where !part.isSketch {
            guard let id = evaluation.featureIDs[part.id], let feature = contents.feature(id) else { continue }
            // By what it started as: a move put in on the way is the same solid.
            let name = contents.body(containing: id).flatMap { contents.feature($0.base)?.name } ?? feature.name
            let bounds = box(part)
            found[name] = (bounds.low, bounds.high, evaluation.states[id]?.info?.volume ?? 0)
        }
        #expect(evaluation.failures == 0)
        return found
    }

    private func same(
        _ a: [String: (low: SIMD3<Double>, high: SIMD3<Double>, volume: Double)],
        _ b: [String: (low: SIMD3<Double>, high: SIMD3<Double>, volume: Double)]
    ) -> Bool {
        a.count == b.count && a.allSatisfy { name, was in
            guard let now = b[name] else { return false }
            return near(was.low, now.low, within: 0.02) && near(was.high, now.high, within: 0.02)
                && abs(was.volume - now.volume) < 1e-6
        }
    }

    @Test func whatChangesPartStaysWhereItStands() async throws {
        var contents = DocumentContents()
        // A plate with a pocket in it and a pattern of the pocket, a ball,
        // and a solid read from STEP with a move after it.
        var outline = Feature.Sketch()
        let corners = [SIMD2(0.0, 0), SIMD2(40, 0), SIMD2(40, 20), SIMD2(0, 20)]
        for index in 0..<4 { outline.add(.line(from: corners[index], to: corners[(index + 1) % 4])) }
        let sketch = contents.add(.sketch(outline), named: "Sketch")
        let padMade = contents.sweep(sketch.id, as: .pad)
        let pad = try #require(padMade)
        var hole = Feature.Sketch()
        hole.plane.position = SIMD3(0, 0, 10)
        hole.add(.circle(center: SIMD2(8, 10), radius: 3))
        let holeSketch = contents.add(.sketch(hole), named: "Hole")
        let pocketMade = contents.sweep(holeSketch.id, as: .pocket, onto: pad.id)
        let pocket = try #require(pocketMade)
        var pattern = Feature.LinearPattern(target: pocket.id, sources: [pocket.id])
        pattern.first = Feature.LinearPattern.Run(direction: SIMD3(1, 0, 0), spacing: 12, count: 3)
        contents.add(.linearPattern(pattern), named: "Pattern")
        var round = Feature.Sphere()
        round.placement.position = SIMD3(0, 50, 0)
        let ball = contents.add(.sphere(round), named: "Ball")
        let block = try Kernel.run(["op": "block", "frame": Placement.identity.frame, "size": [5.0, 6.0, 7.0], "name": "b"])
        let stored = contents.add(.step(Feature.StepImport(text: try Kernel.step(block, name: "Stored"))), named: "Stored")
        contents.add(.move(Feature.Move(target: stored.id, placement: Placement(position: SIMD3(0, -30, 0), angle: 45))), named: "Shift")
        let bare = contents.add(.step(Feature.StepImport(text: try Kernel.step(block, name: "Bare"))), named: "Bare")

        let before = await standing(contents)
        #expect(before.count == 4)

        // Into a part that stands somewhere, turned.
        let there = contents.add(.part(Feature.Part(placement: Placement(
            position: SIMD3(30, -20, 15), axis: SIMD3(1, 1, 0), angle: 40
        ))), named: "There")
        contents.move([pad.id, ball.id, stored.id, bare.id], into: there.id)
        #expect([sketch.id, pad.id, holeSketch.id, ball.id, stored.id, bare.id].allSatisfy { contents.partOf[$0] == there.id })
        let now1 = await standing(contents)

        #expect(same(before, now1))
        // A part comes before what is in it, and the script reads back.
        let text = contents.script
        let read = try DocumentContents(script: text)
        let now2 = await standing(read)

        #expect(same(before, now2))
        // The move after the import took it in; the bare import was given one.
        #expect(contents.features.filter { if case .move = $0.kind { true } else { false } }.count == 2)

        // Into a part in that part, then the inner one dissolved, then the
        // outer one deleted: nothing has moved.
        let inner = contents.add(.part(Feature.Part(placement: Placement(position: SIMD3(-5, 0, 0), angle: 90))), named: "Inner")
        contents.move([inner.id], into: there.id)
        contents.move([ball.id, pad.id], into: inner.id)
        #expect(contents.partOf[ball.id] == inner.id && contents.partOf[inner.id] == there.id)
        let now3 = await standing(contents)

        #expect(same(before, now3))
        // A part does not go into itself, or into what is in it.
        #expect(!contents.canMove([there.id], into: inner.id) && !contents.canMove([there.id], into: there.id))
        contents.move([there.id], into: inner.id)
        #expect(contents.partOf[there.id] == nil)
        // The inner part moved out keeps what is in it where it is.
        contents.move([inner.id], into: nil)
        let now4 = await standing(contents)

        #expect(same(before, now4))
        contents.dissolve(inner.id)
        #expect(contents.feature(inner.id) == nil && contents.partOf[ball.id] == nil)
        let now5 = await standing(contents)

        #expect(same(before, now5))
        contents.remove([there.id])
        let now6 = await standing(contents)

        #expect(contents.partOf.isEmpty && same(before, now6))
    }

    @Test func aPartMadeOfWhatIsPickedLeavesItWhereItStands() async throws {
        var contents = DocumentContents()
        let a = contents.add(.box(.cornered), named: "A")
        let b = contents.add(.cylinder(Feature.Cylinder()), named: "B")
        let here = contents.group([a.id], named: "Here")
        let there = contents.group([b.id], named: "There")
        contents.place(here.id, at: Placement(position: SIMD3(100, 0, 0), angle: 30))
        contents.place(there.id, at: Placement(position: SIMD3(0, 80, 0), axis: SIMD3(1, 0, 0), angle: 90))
        let madeTwin = contents.instance(of: a.id, at: Placement(position: SIMD3(0, 0, 25)))
        let twin = try #require(madeTwin)
        let before = await standing(contents)
        #expect(before.count == 3)

        // From two parts into one new one, which is in neither.
        let both = contents.group([a.id, b.id, twin.id], named: "Both")
        #expect(contents.partOf[both.id] == nil)
        #expect([a.id, b.id, twin.id].allSatisfy { contents.partOf[$0] == both.id })
        let now7 = await standing(contents)

        #expect(same(before, now7))
        // Taken out again, each is in no part and where it was.
        contents.ungroup([a.id, twin.id])
        #expect(contents.partOf[a.id] == nil && contents.partOf[twin.id] == nil)
        let now8 = await standing(contents)

        #expect(same(before, now8))
        // Written, the twin is given a number beside what it is a twin of.
        let again = try DocumentContents(script: contents.script)
        contents.nameApart()
        let (now9, named) = (await standing(again), await standing(contents))

        #expect(same(named, now9))
    }

    // MARK: A body's own placement

    /// A square padded 10 into a body, and the body put 30 up and turned a
    /// quarter about X: the body and its sketch are drawn there, built
    /// once, and moving the body builds nothing again.
    @Test func aBodyStandsWhereItsPlacementPutsIt() async throws {
        var contents = DocumentContents()
        var sketch = Feature.Sketch()
        let corners = [SIMD2(0.0, 0), SIMD2(20, 0), SIMD2(20, 20), SIMD2(0, 20)]
        for index in 0..<4 { sketch.add(.line(from: corners[index], to: corners[(index + 1) % 4])) }
        let outline = contents.add(.sketch(sketch), named: "Sketch")
        let padMade = contents.sweep(outline.id, as: .pad)
        let pad = try #require(padMade)
        let index = try #require(contents.features.firstIndex { $0.id == pad.id })
        contents.features[index].bodyName = "Block"
        contents.features[index].bodyPlacement = Placement(position: SIMD3(0, 0, 30), axis: SIMD3(1, 0, 0), angle: 90)
        #expect(contents.bodyMembership[outline.id] == pad.id)

        let evaluator = Evaluator()
        let whole = await evaluator.evaluate(contents)
        #expect(whole.failures == 0)
        let stood = box(drawn(whole, pad.id))
        #expect(near(stood.low, SIMD3(0, -10, 30)) && near(stood.high, SIMD3(20, 0, 50)))
        // Measured where it stands, and in its body as FreeCAD would.
        let info = try #require(whole.states[pad.id]?.info)
        let own = try #require(whole.states[pad.id]?.bodyInfo)
        #expect(near(info.min, SIMD3(0, -10, 30)) && near(own.min, SIMD3(0, 0, 0)) && near(own.max, SIMD3(20, 20, 10)))

        contents.features[index].bodyPlacement = Placement(position: SIMD3(100, 0, 0))
        let moved = await evaluator.evaluate(contents)
        #expect(moved.rebuilt == 0)
        let there = box(drawn(moved, pad.id))
        #expect(near(there.low, SIMD3(100, 0, 0)) && near(there.high, SIMD3(120, 20, 10)))

        // Said in the text as the body's, and back from it.
        #expect(contents.script.contains("bodyAt") == false)
        #expect(contents.script.contains("Block = body(position = [100, 0, 0]) {"))
        let reopened = try DocumentContents(script: contents.script)
        #expect(reopened.features.first { $0.name == pad.name }?.bodyPlacement == Placement(position: SIMD3(100, 0, 0)))
    }

    /// What is added to a body that stands somewhere is in its coordinates,
    /// and a sketch taken into the body by what is made from it stays
    /// where it was drawn.
    @Test func aSketchTakenIntoAPlacedBodyStaysWhereItIs() async throws {
        var contents = DocumentContents()
        var sketch = Feature.Sketch()
        let corners = [SIMD2(0.0, 0), SIMD2(20, 0), SIMD2(20, 20), SIMD2(0, 20)]
        for index in 0..<4 { sketch.add(.line(from: corners[index], to: corners[(index + 1) % 4])) }
        let outline = contents.add(.sketch(sketch), named: "Sketch")
        let padMade = contents.sweep(outline.id, as: .pad)
        let pad = try #require(padMade)
        let index = try #require(contents.features.firstIndex { $0.id == pad.id })
        contents.features[index].bodyPlacement = Placement(position: SIMD3(50, 0, 0))
        // A small square on the block's top at 60, 5, drawn where the block stands.
        var small = Feature.Sketch()
        let inner = [SIMD2(60.0, 5), SIMD2(65, 5), SIMD2(65, 10), SIMD2(60, 10)]
        for index in 0..<4 { small.add(.line(from: inner[index], to: inner[(index + 1) % 4])) }
        small.plane.position = SIMD3(0, 0, 10)
        let hole = contents.add(.sketch(small), named: "Hole")
        let before = contents
        let pocketMade = contents.sweep(hole.id, as: .pocket, onto: pad.id)
        let pocket = try #require(pocketMade)
        contents.keepSketchesInPlace(since: before)
        #expect(contents.bodyMembership[hole.id] == pad.id)
        #expect(contents.frame(of: hole.id).then(contents.feature(hole.id).map { feature -> Placement in
            guard case let .sketch(drawn) = feature.kind else { return .identity }
            return drawn.plane
        } ?? .identity).position == SIMD3(0, 0, 10))

        let built = await Evaluator().evaluate(contents)
        #expect(built.failures == 0)
        // The pocket went through the block where the square was drawn.
        let cut = try #require(built.states[pocket.id]?.info)
        #expect(abs(cut.volume - (4000 - 250)) < 1e-3)
    }

    /// The FreeCAD import places a body by a move at its end, with the
    /// body's name: folded, that is the body's own placement, nothing
    /// comes out anywhere else, and a sketch only a stored shape listed,
    /// which was given where the move put it, is in the body.
    @Test func aBodyMoveBecomesTheBodysPlacement() async throws {
        let old = """
        @settings(defaultLengthUnit = mm)

        Block = body() {
          Profile = sketch(on = XY) {
            e0 = line(start = [0, 0], end = [20, 0])
            e1 = line(start = [20, 0], end = [20, 20])
            e2 = line(start = [20, 20], end = [0, 20])
            e3 = line(start = [0, 20], end = [0, 0])
          }
          Pad = extrude(Profile, length = 10)
          Block = move(by = [0, 0, 30])
        }

        Listed = sketch(on = offsetPlane(XY, offset = 30)) {
          e0 = circle(center = [0, 0], radius = 1)
        }

        Mark = box(length = 1, width = 1, height = 1, position = [0.5, 0.5, 0.5])
        """
        var contents = try DocumentContents(script: old)
        contents.foldBodyMoves()
        #expect(contents.features.contains { $0.name == "Block" } == false)
        let pad = try #require(contents.features.first { $0.name == "Pad" })
        #expect(pad.bodyPlacement == Placement(position: SIMD3(0, 0, 30)))
        let built = await Evaluator().evaluate(contents)
        #expect(built.failures == 0)
        let stood = box(drawn(built, pad.id))
        #expect(near(stood.low, SIMD3(0, 0, 30)) && near(stood.high, SIMD3(20, 20, 40)))
        // Written with the body's placement.
        #expect(contents.script.contains("Block = body(position = [0, 0, 30]) {"))
        // A move that is not the body's place is left as it is.
        #expect(try DocumentContents(script: contents.script).features.count == contents.features.count)
    }

    /// A body in a part was placed by a move written in no part, as the
    /// FreeCAD import wrote it: the move is in the part its target is in,
    /// so it is still the body's placement, in the part's coordinates.
    @Test func aBodyMoveInAPartBecomesTheBodysPlacement() async throws {
        let old = """
        @settings(defaultLengthUnit = mm)

        Holder = part(position = [5, 0, 0]) {
          Block = body() {
            Profile = sketch(on = XY) {
              e0 = line(start = [0, 0], end = [20, 0])
              e1 = line(start = [20, 0], end = [20, 20])
              e2 = line(start = [20, 20], end = [0, 20])
              e3 = line(start = [0, 20], end = [0, 0])
            }
            Pad = extrude(Profile, length = 10)
            Block = move(by = [0, 0, 30])
          }
        }

        """
        var contents = try DocumentContents(script: old)
        contents.foldBodyMoves()
        #expect(contents.features.contains { $0.name == "Block" } == false)
        let pad = try #require(contents.features.first { $0.name == "Pad" })
        #expect(pad.bodyPlacement == Placement(position: SIMD3(0, 0, 30)))
        let built = await Evaluator().evaluate(contents)
        #expect(built.failures == 0)
        let stood = box(drawn(built, pad.id))
        #expect(near(stood.low, SIMD3(5, 0, 30)) && near(stood.high, SIMD3(25, 20, 40)))
    }
}

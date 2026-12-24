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

/// Two bodies made the same way, each with a `plate` and a `rounded`, and
/// a plane outside both off a face of the second.
private let twoPlates = """
@cadmium(version = 1)
@settings(defaultLengthUnit = mm)

Base = body() {
  plate = box(length = 40, width = 20, height = 5)
  rounded = fillet(radius = 1, edges = [edge(plate.end, plate.u_max)])
}

Lid = body(position = [0, 0, 20]) {
  plate = box(length = 40, width = 20, height = 5)
  rounded = fillet(radius = 1, edges = [edge(plate.end, plate.u_max)])
}

Deck = datumPlane([Lid.plate.end], offset = 5)

"""

/// A name is one among what is written beside it, and is said from
/// elsewhere through what holds it: see NameScopes.swift and
/// ScriptNames.swift.
@Suite struct NameScopeTests {
    @Test func aNameWithAMarkIsCalledWhatIsBeforeIt() {
        #expect(Feature.shortName("Extrude~2") == "Extrude")
        #expect(Feature.shortName("Extrude 2~13") == "Extrude 2")
        #expect(Feature.shortName("Extrude") == "Extrude")
        // Only a number from 2, written as a number is.
        #expect(Feature.shortName("Extrude~1") == "Extrude~1")
        #expect(Feature.shortName("Extrude~02") == "Extrude~02")
        #expect(Feature.shortName("Extrude~") == "Extrude~")
        #expect(Feature.shortName("~2") == "~2")
        #expect(Feature.shortFace("Extrude~2.end") == "Extrude.end")
        #expect(Feature.shortFace("Fillet~3.round_Extrude_e0_Extrude_end") == "Fillet.round_Extrude_e0_Extrude_end")
    }

    @Test func newFeaturesAreNumberedFromTwoWithASpace() {
        var contents = DocumentContents()
        let made = (0..<3).map { _ in contents.add(.sketch(square(10)), named: "Sketch") }
        #expect(made.map(\.name) == ["Sketch", "Sketch 2", "Sketch 3"])
        #expect(made.map(\.label) == ["Sketch", "Sketch 2", "Sketch 3"])
        #expect(DocumentContents.numbered("Extrude") { ["Extrude", "Extrude 2"].contains($0) } == "Extrude 3")
        #expect(DocumentContents.numberedBase("Extrude 2") == "Extrude" && DocumentContents.numberedBase("Extrude001") == "Extrude001")
        #expect(DocumentContents.numberedBase("M3") == "M3" && DocumentContents.numberedBase("Rev 1") == "Rev 1")
    }

    @Test func eachBodyNumbersItsOwnFeatures() async throws {
        var contents = DocumentContents()
        let first = contents.add(.sketch(square(40)), named: "Sketch")
        let padMade = contents.sweep(first.id, as: .pad)
        let pad = try #require(padMade)
        // As the application does it: each step named for where it ends up.
        var before = contents
        let second = contents.add(.sketch(square(40, at: SIMD2(100, 0))), named: "Sketch")
        contents.settleNames(since: before)
        before = contents
        let otherMade = contents.sweep(second.id, as: .pad)
        let other = try #require(otherMade)
        contents.settleNames(since: before)

        let sketch = try #require(contents.feature(second.id))
        let swept = try #require(contents.feature(other.id))
        #expect(sketch.label == "Sketch" && swept.label == pad.label)
        // The kernel has a name of its own for each all the same.
        #expect(Set(contents.features.map(\.name)).count == 4)
        #expect(sketch.name != first.name && sketch.shortName == first.name)

        // The second body has braces, its names being taken beside it.
        let text = contents.script
        #expect(text.components(separatedBy: "\nSketch = sketch(").count == 2)
        #expect(text.components(separatedBy: "\n  Sketch = sketch(").count == 2)
        #expect(text.contains("= body() {\n  Sketch = sketch("))
        let again = try DocumentContents(script: text)
        #expect(again.script == text)
        #expect(again.features.map(\.label) == contents.features.map(\.label))
        let built = await Evaluator().evaluate(again)
        #expect(built.failures == 0 && built.model.parts.count == 2)

        // A third thing made in the second body is the second of its kind there.
        before = contents
        let more = contents.add(.sketch(square(5, at: SIMD2(110, 10))), named: "Sketch")
        contents.putLastSketch(in: other.id)
        contents.settleNames(since: before)
        #expect(contents.feature(more.id)?.label == "Sketch 2")
    }

    @Test func aSketchThatJoinsABodyWithOneOfItsNameIsNumberedThere() throws {
        var contents = DocumentContents()
        let first = contents.add(.sketch(square(40)), named: "Sketch")
        let padMade = contents.sweep(first.id, as: .pad)
        let pad = try #require(padMade)
        var before = contents
        // Drawn in no body, it is the only sketch there.
        let loose = contents.add(.sketch(square(10, at: SIMD2(15, 15))), named: "Sketch")
        contents.settleNames(since: before)
        #expect(contents.feature(loose.id)?.label == "Sketch")
        before = contents
        // Cut into the body, it is the body's second.
        let pocketMade = contents.sweep(loose.id, as: .pocket, onto: pad.id)
        _ = try #require(pocketMade)
        contents.settleNames(since: before)
        #expect(contents.feature(loose.id)?.name == "Sketch 2")
        #expect(contents.feature(first.id)?.name == "Sketch")
        let text = contents.script
        #expect(!text.contains("~"))
        #expect(try DocumentContents(script: text).script == text)
    }

    @Test func aNameIsSaidThroughWhatHoldsItFromOutside() async throws {
        let contents = try DocumentContents(script: twoPlates)
        #expect(contents.features.map(\.label) == ["plate", "rounded", "plate", "rounded", "Deck"])
        #expect(Set(contents.features.map(\.name)).count == 5)
        // Each fillet rounds its own body's plate, and the plane is off the lid's.
        let plates = contents.features.filter { $0.label == "plate" }
        let fillets = contents.features.filter { $0.label == "rounded" }
        for (plate, fillet) in zip(plates, fillets) {
            guard case let .fillet(blend) = fillet.kind else {
                Issue.record("not a fillet")
                continue
            }
            #expect(blend.edges.first?.a.name == plate.name + ".end")
        }
        let deck = try #require(contents.features.last)
        #expect(deck.mentioned.names.contains(plates[1].name) && !deck.mentioned.names.contains(plates[0].name))

        let built = await Evaluator().evaluate(contents)
        #expect(built.failures == 0)

        // Written as it was read, and read again the same.
        #expect(contents.script == twoPlates)
        #expect(try DocumentContents(script: contents.script).script == twoPlates)
        // A fillet's face is named for what the plate is called, whichever
        // number the kernel has for it.
        #expect(fillets.compactMap { fillet -> [String]? in
            if case let .fillet(blend) = fillet.kind { return blend.faceKeys }
            return nil
        } == [["plate_end_plate_u_max"], ["plate_end_plate_u_max"]])
    }

    @Test func aNameIsNotFoundOutsideItsBraces() throws {
        // The plane names the body's plate by the plate's name alone,
        // which only the body's own braces do: though one thing in all
        // the document is called that, it is said through its body.
        let flat = """
        Base = body() {
          plate = box(length = 40, width = 20, height = 5)
          rounded = fillet(radius = 1, edges = [edge(plate.end, plate.u_max)])
        }
        Deck = datumPlane([plate.end], offset = 5)
        """
        #expect {
            _ = try DocumentContents(script: flat)
        } throws: { error in
            error as? ScriptError == ScriptError(
                line: 5, "There is no 'plate' here. A name is said through what holds it from outside that: Base.plate."
            )
        }
        // A feature named as one is refused the same way.
        #expect {
            _ = try DocumentContents(script: flat.replacingOccurrences(of: "datumPlane([plate.end], offset = 5)", with: "mirror(plate, plane = XY)"))
        } throws: { error in
            (error as? ScriptError)?.message.contains("There is no 'plate' here.") == true
        }
        let whole = try DocumentContents(script: flat.replacingOccurrences(of: "[plate.end]", with: "[Base.plate.end]"))
        #expect(whole.features.map(\.name) == ["plate", "rounded", "Deck"])
        #expect(try DocumentContents(script: whole.script).script == whole.script)
    }

    @Test func aNameAFaceIsReferredToByIsFreeInAnotherBody() throws {
        // The first body's pad has a sketch on its end face, which keeps
        // no other body from having a pad called the same.
        var contents = DocumentContents()
        let first = contents.add(.sketch(square(40)), named: "Sketch")
        let padMade = contents.sweep(first.id, as: .pad)
        let pad = try #require(padMade)
        var before = contents
        var onTop = square(10, at: SIMD2(5, 5))
        onTop.attachment = Feature.Sketch.Attachment(face: FaceReference(pad.name + ".end"))
        let cut = contents.add(.sketch(onTop), named: "Sketch")
        let pocketMade = contents.sweep(cut.id, as: .pocket, onto: pad.id)
        _ = try #require(pocketMade)
        contents.settleNames(since: before)
        #expect(contents.referredNames.contains(pad.name))

        before = contents
        let second = contents.add(.sketch(square(40, at: SIMD2(100, 0))), named: "Sketch")
        contents.settleNames(since: before)
        before = contents
        let otherMade = contents.sweep(second.id, as: .pad)
        let other = try #require(otherMade)
        contents.settleNames(since: before)
        #expect(contents.feature(other.id)?.label == pad.label)
        #expect(contents.feature(second.id)?.label == "Sketch")
    }

    @Test func aNameSeveralThingsHaveIsRefusedWhereNoneIsNear() {
        let text = twoPlates.replacingOccurrences(of: "Lid.plate.end", with: "plate.end")
        #expect {
            _ = try DocumentContents(script: text)
        } throws: { error in
            (error as? ScriptError)?.message
                == "There is no 'plate' here. A name is said through what holds it from outside that: Base.plate, Lid.plate."
        }
        // Two in the same braces are one too many.
        let twice = twoPlates.replacingOccurrences(of: "  rounded = fillet(radius = 1", with: "  plate = fillet(radius = 1")
        #expect {
            _ = try DocumentContents(script: twice)
        } throws: { error in
            (error as? ScriptError)?.message.contains("already a feature named 'plate'") == true
        }
        // And a body has nothing of another's name in it.
        let wrong = twoPlates.replacingOccurrences(of: "Lid.plate.end", with: "Lid.deck.end")
        #expect {
            _ = try DocumentContents(script: wrong)
        } throws: { error in
            (error as? ScriptError)?.message == "There is no 'deck' in 'Lid'."
        }
    }

    @Test func twoCalledTheSameInOneBodyAreWrittenApart() throws {
        // What the application does not make, but text read before may hold:
        // the kernel's name is written for the second.
        var contents = DocumentContents()
        let first = contents.add(.sketch(square(40)), named: "Sketch")
        let padMade = contents.sweep(first.id, as: .pad)
        let pad = try #require(padMade)
        let loose = contents.add(.sketch(square(10, at: SIMD2(15, 15))), named: "Sketch")
        let pocketMade = contents.sweep(loose.id, as: .pocket, onto: pad.id)
        _ = try #require(pocketMade)
        // Nothing named them again: both sketches are called `Sketch`,
        // and the later is given a number when it is written.
        let second = try #require(contents.feature(loose.id))
        #expect(second.label == "Sketch" && second.name == "Sketch~2")
        let text = contents.script
        #expect(text.contains("  Sketch 2 = sketch("))
        let again = try DocumentContents(script: text)
        #expect(again.script == text)
        contents.nameApart()
        #expect(again.features.map(\.name) == contents.features.map(\.name))
    }

    @Test func aSolidWithNothingDoneToItIsNumberedWithWhatIsBesideIt() throws {
        // The sidebar lists it as the feature it is, not as a body.
        var contents = DocumentContents()
        var before = contents
        let one = contents.add(.box(Feature.Box()), named: "Box")
        contents.settleNames(since: before)
        before = contents
        let two = contents.add(.box(Feature.Box()), named: "Box")
        contents.settleNames(since: before)
        #expect(one.name == "Box" && contents.feature(two.id)?.name == "Box 2")
        let text = contents.script
        #expect(text.contains("\nBox = box(") && text.contains("\nBox 2 = box(") && !text.contains("body("))
        #expect(try DocumentContents(script: text).script == text)
    }

    @Test func aBillOfMaterialsAndADrawingNameThroughBodies() throws {
        let text = twoPlates + """
        Sheet = drawing(of = [Lid]) {
          front = view(front)
        }

        Parts = bom()
        item(Lid, partNumber = "TL-2")

        """
        let contents = try DocumentContents(script: text)
        let lid = try #require(contents.features.filter { $0.label == "plate" }.last)
        #expect(contents.boms.items[lid.name]?.partNumber == "TL-2")
        #expect(contents.drawings.first?.title == "Lid")
        let written = contents.script
        #expect(written.contains("item(Lid, partNumber = \"TL-2\")"))
        #expect(written.contains("Sheet = drawing(of = [Lid])"))
        #expect(try DocumentContents(script: written).script == written)
    }

    /// What only came along with what is copied is matched with what it is
    /// in the document it came from, by what the text calls it.
    @Test func whatCameAlongIsMatchedWithWhatItWas() throws {
        let contents = try DocumentContents(script: twoPlates)
        let lid = try #require(contents.features.last { $0.label == "plate" })
        #expect(lid.name == "plate~2")
        let deck = try #require(contents.features.first { $0.name == "Deck" })
        let clip = try #require(contents.clip(of: [deck.id]))
        #expect(clip.copied == ["Deck"])
        #expect(clip.context == ["Lid.plate": "plate~2", "Lid.rounded": "rounded~2"])
        #expect(clip.text.contains("  plate = box("))
        // Back where it came from, the copy is off the same face of the
        // same lid, and no lid is made again.
        var same = contents
        let added = try same.paste(clip.text, reusing: clip.context)
        #expect(added.count == 1)
        let copy = try #require(same.features.first { added.contains($0.id) })
        #expect(copy.label == "Deck 2")
        #expect(same.features.count { $0.label == "plate" } == 2)
        #expect(same.script.contains("Deck 2 = datumPlane([Lid.plate.end], offset = 5)"), "\(same.script)")
        // In another document the lid comes with it, called what it was.
        var other = try DocumentContents(script: "plate = sphere(radius = 4)")
        try other.paste(clip.text)
        #expect(other.features.map(\.label) == ["plate", "plate", "rounded", "Deck"])
        #expect(try DocumentContents(script: other.script).script == other.script)
    }

    /// A fixture's faces are its body's own, said as in the body's braces.
    @Test func theFacesOfWhatAStudyIsOnAreSaidAsInItsBraces() throws {
        let text = twoPlates + """
        Stress = stress(resolution = 40) {
          Held = fixture(Base, faces = [plate.start])
          Push = load(Lid, faces = [plate.end, rounded.round_plate_end_plate_u_max], force = [0, 0, -10])
        }

        """
        let contents = try DocumentContents(script: text)
        let plates = contents.features.filter { $0.label == "plate" }
        let held = try #require(contents.features.first { $0.name == "Held" })
        guard case let .structural(.fixture(fixture)) = held.kind else { return }
        #expect(fixture.on.first?.faces.map(\.name) == [plates[0].name + ".start"])
        let push = try #require(contents.features.first { $0.name == "Push" })
        guard case let .structural(.load(load)) = push.kind else { return }
        #expect(load.on.first?.faces.first?.name == "plate~2.end")
        let written = contents.script
        #expect(written.contains("  Held = fixture(Base, faces = [plate.start])\n"), "\(written)")
        #expect(written.contains("  Push = load(Lid, faces = [plate.end, rounded.round_plate_end_plate_u_max], force = [0, 0, -10])\n"))
        #expect(try DocumentContents(script: written).script == written)
        // Said through the body, as from anywhere else, they read the same.
        let through = text.replacingOccurrences(of: "[plate.start]", with: "[Base.plate.start]")
        #expect(try DocumentContents(script: through).script == written)
        // And so do they where the body is named by a statement in it,
        // which is the body as it ends up.
        let byFeature = text.replacingOccurrences(of: "fixture(Base, ", with: "fixture(Base.rounded, ")
        #expect(try DocumentContents(script: byFeature).script == written)
    }

    /// A study's braces are a place for names as a body's are: each study
    /// has its own `Fixture`.
    @Test func eachStudyNamesWhatItIsSolvedWith() throws {
        let text = twoPlates + """
        Stress = stress(resolution = 40) {
          Fixture = fixture(Base, faces = [plate.start])
          Load = load(Lid, faces = [plate.end], force = [0, 0, -10])
        }

        Ring = modes(resolution = 40, hidden = true) {
          Fixture = fixture(Lid, faces = [plate.start])
        }

        """
        var contents = try DocumentContents(script: text)
        let fixtures = contents.features.filter { $0.label == "Fixture" }
        #expect(fixtures.count == 2 && Set(fixtures.map(\.name)).count == 2)
        #expect(fixtures.map { contents.study(of: $0)?.name } == ["Stress", "Ring"])
        // From outside its study a fixture is named through it.
        let names = contents.textNames
        #expect(fixtures.map { names.name(of: $0.id) } == ["Stress.Fixture", "Ring.Fixture"])
        let written = contents.script
        #expect(written.components(separatedBy: "\n  Fixture = fixture(").count == 3, "\(written)")
        #expect(try DocumentContents(script: written).script == written)

        // One added to a study is numbered among that study's own.
        let before = contents
        let ring = try #require(contents.features.first { $0.name == "Ring" })
        let made = contents.add(fixtures[1].kind, named: "Fixture")
        let index = try #require(contents.features.firstIndex { $0.id == made.id })
        contents.features[index].inStudy = ring.id
        contents.keepConditionsInStudies()
        contents.settleNames(since: before)
        #expect(contents.feature(made.id)?.label == "Fixture 2")
        #expect(contents.script.contains("\n  Fixture 2 = fixture(Lid, faces = [plate.start])\n}"), "\(contents.script)")

        // Outside a study's braces it is refused, and so is a part said
        // any way but by braces.
        #expect(throws: ScriptError.self) { try DocumentContents(script: twoPlates + "Fixture = fixture(Base)\n") }
        #expect(throws: ScriptError.self) {
            try DocumentContents(script: twoPlates + "Stress = stress()\nFixture = fixture(Base, study = Stress)\n")
        }
    }

    /// A fixture is copied with the study it is in, whose braces it is
    /// written in, and pasted back is in that same study.
    @Test func aFixtureIsCopiedWithItsStudy() throws {
        let contents = try DocumentContents(script: twoPlates + """
        Stress = stress(resolution = 40) {
          Fixture = fixture(Base, faces = [plate.start])
        }

        """)
        let fixture = try #require(contents.features.first { $0.name == "Fixture" })
        let study = try #require(contents.features.first { $0.name == "Stress" })
        let clip = try #require(contents.clip(of: [fixture.id]))
        #expect(clip.copied == ["Fixture"] && clip.context["Stress"] == "Stress")
        #expect(clip.text.contains("Stress = stress(resolution = 40) {\n  Fixture = fixture("), "\(clip.text)")
        var same = contents
        let added = try same.paste(clip.text, reusing: clip.context)
        #expect(added.count == 1)
        let copy = try #require(same.features.first { added.contains($0.id) })
        #expect(copy.inStudy == study.id && copy.label == "Fixture 2")
        #expect(same.features.count { $0.isStudyHead } == 1)
        #expect(try DocumentContents(script: same.script).script == same.script)
        // A study is copied with what it is solved with.
        let whole = try #require(contents.clip(of: [study.id]))
        #expect(whole.copied == ["Stress"] && whole.text.contains("\n  Fixture = fixture("))
    }

    @Test func whatTheTextCallsAFeatureIsGivenToWhoeverAsks() throws {
        let contents = try DocumentContents(script: twoPlates)
        let names = contents.textNames
        let plates = contents.features.filter { $0.label == "plate" }
        #expect(plates.map { names.name(of: $0.id) } == ["Base.plate", "Lid.plate"])
        // In the lid's own braces its plate goes by its name alone.
        let lid = try #require(plates.last)
        #expect(names.said(beside: lid.id) { names.face(lid.name + ".end") } == "plate.end")
        #expect(names.said(beside: nil) { names.face(lid.name + ".end") } == "Lid.plate.end")
        #expect(names.said(beside: plates[0].id) { names.face(lid.name + ".end") } == "Lid.plate.end")
    }

    // MARK: One name for one thing

    /// Whatever would give two things in one place the same name gives the
    /// later the next number: a rename, and what is put beside another.
    @Test func aNameThatIsTakenIsNumbered() throws {
        var contents = try DocumentContents(script: twoPlates + "Rig = part() {\n  Post = sphere(radius = 2)\n}\n")
        func body(_ index: Int) -> UUID { contents.features.filter { $0.label == "plate" }[index].id }
        let (base, lid) = (body(0), body(1))
        contents.renameBody(lid, to: "Base")
        #expect(contents.feature(lid)?.bodyName == "Base 2")
        // What was said through it follows.
        #expect(contents.script.contains("Deck = datumPlane([Base 2.plate.end], offset = 5)"))
        let deck = try #require(contents.features.first { $0.name == "Deck" }).id
        contents.rename(deck, to: "  Base\n")
        #expect(contents.feature(deck)?.label == "Base 3")
        // A number is counted on from, not added to.
        contents.rename(deck, to: "Base 2")
        #expect(contents.feature(deck)?.label == "Base 3")
        // In other braces the name is free, and one of nothing changes nothing.
        let rounded = try #require(contents.features.first { $0.label == "rounded" }).id
        contents.rename(rounded, to: "Base")
        contents.renameBody(base, to: " ")
        #expect(contents.feature(rounded)?.label == "Base" && contents.feature(base)?.bodyName == "Base")
        // Taken out of its part beside another of its name.
        let post = try #require(contents.features.first { $0.name == "Post" }).id
        contents.rename(post, to: "Deck")
        contents.rename(deck, to: "Deck")
        #expect(contents.feature(post)?.label == "Deck" && contents.feature(deck)?.label == "Deck")
        let before = contents
        contents.features[contents.features.firstIndex { $0.id == post }!].container = nil
        contents.settleNames(since: before)
        #expect(contents.feature(post)?.label == "Deck 2" && contents.feature(deck)?.label == "Deck")
        let bom = contents.addBOM(named: "Rig")
        #expect(bom.name == "Rig 2")
        #expect(try DocumentContents(script: contents.script).script == contents.script)
        // Written by hand, a second of a name is refused, and so is what
        // the kernel keeps for itself.
        #expect(throws: ScriptError.self) { try DocumentContents(script: twoPlates + "Lid = sphere(radius = 1)\n") }
        #expect(throws: ScriptError.self) { try DocumentContents(script: "`Lid~2` = sphere(radius = 1)\n") }
    }

    /// Where something nearer has the name, a full stop before it says it
    /// from the document.
    @Test func aPathIsSaidFromTheDocumentWithAStopBeforeIt() async throws {
        let text = """
        @cadmium(version = 1)
        @settings(defaultLengthUnit = mm)

        Arm = body() {
          pad = box(length = 10, width = 10, height = 5, position = [0, 0, 2.5])
        }

        Rig = part() {
          Arm = body() {
            pad = box(length = 10, width = 10, height = 20, position = [30, 0, 10])
          }

          near = datumPlane([Arm.pad.end])
          far = datumPlane([.Arm.pad.end])
        }

        """
        let contents = try DocumentContents(script: text)
        #expect(contents.script == text, "\(contents.script)")
        let built = await Evaluator().evaluate(contents)
        func height(_ name: String) throws -> Double {
            let plane = try #require(contents.features.first { $0.name == name })
            return try #require(built.states[plane.id]?.datum).frame.position.z
        }
        let (near, far) = (try height("near"), try height("far"))
        #expect(abs(near - 20) < 1e-9 && abs(far - 5) < 1e-9)
        // Said so where there is no need, it is read, and written short.
        let needless = text.replacingOccurrences(of: "[Arm.pad.end]", with: "[.Rig.Arm.pad.end]")
        #expect(try DocumentContents(script: needless).script == text)
        // It is not looked for any nearer.
        #expect(throws: ScriptError.self) {
            try DocumentContents(script: text.replacingOccurrences(of: "[.Arm.pad.end]", with: "[.near]"))
        }
    }

    /// Inside a part, what something nearer hides is said from further
    /// out, a `^` for each pair of braces passed over, and never by the
    /// part's own name: a copy of the part's text means the copy.
    @Test func aPathIsSaidFromFurtherOutWithAMarkForEachLevel() async throws {
        let rig = """
        Rig = part() {
          Base = body() {
            Pad = box(length = 10, width = 10, height = 20, position = [0, 0, 10])
          }

          Lid = body() {
            Base = box(length = 5, width = 5, height = 2, position = [30, 0, 1])
            near = datumPlane([^Base.Pad.end])
          }

          Sub = part() {
            Base = body() {
              Pad = box(length = 10, width = 10, height = 7, position = [60, 0, 3.5])
            }

            Cap = body() {
              Base = box(length = 5, width = 5, height = 2, position = [90, 0, 1])
              one = datumPlane([^Base.Pad.end])
              two = datumPlane([^^Base.Pad.end])
              out = datumPlane([.Base.Pad.end])
            }
          }
        }

        """
        let text = """
        @cadmium(version = 1)
        @settings(defaultLengthUnit = mm)

        Base = body() {
          Pad = box(length = 10, width = 10, height = 5, position = [0, 50, 2.5])
        }


        """ + rig
        #expect(try DocumentContents(script: text).script == text)
        // Copied by hand under another name, and its base made taller.
        let copy = rig.replacingOccurrences(of: "Rig = ", with: "Rig 2 = ")
            .replacingOccurrences(of: "height = 20, position = [0, 0, 10]", with: "height = 30, position = [0, 0, 15]")
        let contents = try DocumentContents(script: text + "\n" + copy)
        #expect(contents.script == text + "\n" + copy, "\(contents.script)")
        let built = await Evaluator().evaluate(contents)
        func heights(_ name: String) -> [Double] {
            contents.features.filter { $0.shortName == name }.compactMap { built.states[$0.id]?.datum?.frame.position.z.rounded() }
        }
        #expect(heights("near") == [20, 30] && heights("one") == [7, 7])
        #expect(heights("two") == [20, 30] && heights("out") == [5, 5])
        // Said so where there is no need, it is read, and written short.
        let needless = text.replacingOccurrences(of: "[^^Base.Pad.end]", with: "[.Rig.Base.Pad.end]")
        #expect(try DocumentContents(script: needless).script == text)
        // What is further in is not found from out there, nor anything
        // from outside the document, and a plane of the origin's is no name.
        for wrong in ["^near", "^^^Base.Pad.end", "^XY", "^"] {
            #expect(throws: ScriptError.self) {
                try DocumentContents(script: text.replacingOccurrences(of: "[^Base.Pad.end])\n  }", with: "[\(wrong)])\n  }"))
            }
        }
    }

    // MARK: Notes

    /// Notes and caveats are things in the tree like any other: in the
    /// document, a part or a body, and they go where that goes.
    @Test func notesAreKeptWhereTheyAre() async throws {
        let text = """
        @cadmium(version = 1)
        @settings(defaultLengthUnit = mm)

        Read me = note("Two lines,\\nand a \\"quote\\".")

        Base = body() {
          plate = box(length = 40, width = 20, height = 5)
          Note = note("From 6 mm stock.")
          rounded = fillet(radius = 1, edges = [edge(plate.end, plate.u_max)])
        }

        Rig = part() {
          Post = cylinder(radius = 2, height = 30)
          Caveat = caveat("It was a cone in the file it came from.")
        }

        About = note("What holds the post.")

        """
        var contents = try DocumentContents(script: text)
        #expect(contents.script == text, "\(contents.script)")
        #expect(contents.features.compactMap(\.note).map(\.isCaveat) == [false, false, true, false])
        let plate = try #require(contents.features.first { $0.name == "plate" })
        let post = try #require(contents.features.first { $0.name == "Post" })
        // Nothing is built of one, and nothing is wrong with one.
        let built = await Evaluator().evaluate(contents)
        #expect(built.failures == 0 && built.model.parts.count == 2)
        #expect(!contents.bodies.contains { contents.feature($0.base)?.isNote != false } && contents.bomItems.count == 2)
        // One added goes after what it is added at, numbered, and in a part.
        let made = contents.addNote("Deburr.", at: plate.id)
        #expect(made.label == "Note 2")
        #expect(contents.script.contains("  plate = box(length = 40, width = 20, height = 5)\n  Note 2 = note(\"Deburr.\")\n"), "\(contents.script)")
        let rig = try #require(contents.features.first { $0.isPart })
        #expect(contents.addNote("Stand it up.", at: rig.id).container == rig.id)
        // Those in a body go with it, to the pasteboard and away; one
        // beside a feature stays where that was.
        let clip = try #require(contents.clip(of: [plate.id]))
        #expect(clip.text.contains("Note = note(\"From 6 mm stock.\")"), "\(clip.text)")
        contents.remove([post.id])
        #expect(contents.features.contains { $0.name == "Caveat" })
        contents.remove([plate.id])
        #expect(contents.features.compactMap(\.note?.text).allSatisfy { !["From 6 mm stock.", "Deburr."].contains($0) })
        #expect(throws: ScriptError.self) { try DocumentContents(script: "Ball = sphere(radius = 1)\nNote = note(\"Round.\", on = Ball)") }
        #expect(throws: ScriptError.self) { try DocumentContents(script: "Note = note()") }
        #expect(throws: ScriptError.self) { try DocumentContents(script: "Ball = sphere(radius = 1, note = \"Round.\")") }
    }
}

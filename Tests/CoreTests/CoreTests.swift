// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

private func fixture(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures").appendingPathComponent(name)
    return try Data(contentsOf: url)
}

/// A plate with a bore through it, as the features a user would add.
private func plateWithBore() -> (contents: DocumentContents, plate: Feature, bore: Feature, cut: Feature) {
    var contents = DocumentContents()
    var box = Feature.Box()
    box.length = 60
    box.width = 40
    box.height = 8
    // From the origin, and the bore up through the middle of it.
    box.corner = .identity
    let plate = contents.add(.box(box), named: "Plate")
    var cylinder = Feature.Cylinder()
    cylinder.radius = 6
    cylinder.height = 10
    cylinder.base = Placement(position: SIMD3(30, 20, -1))
    let bore = contents.add(.cylinder(cylinder), named: "Bore")
    let cut = contents.add(.boolean(Feature.Boolean(operation: .cut, target: plate.id, tools: [bore.id])), named: "Cut")
    return (contents, plate, bore, cut)
}

@Suite struct EvaluatorTests {
    @Test func aCutConsumesWhatItIsMadeFrom() async throws {
        let (contents, plate, bore, cut) = plateWithBore()
        let evaluation = await Evaluator().evaluate(contents)

        #expect(evaluation.failures == 0)
        #expect(evaluation.states[plate.id]?.isConsumed == true)
        #expect(evaluation.states[bore.id]?.isConsumed == true)
        #expect(evaluation.model.parts.map(\.id) == [evaluation.partID(of: cut.id)])
        let volume = try #require(evaluation.states[cut.id]?.infoInBody?.volume)
        #expect(abs(volume - (60 * 40 * 8 - Double.pi * 36 * 8)) < 1e-3)
    }

    @Test func anEditRebuildsOnlyWhatIsDownstream() async throws {
        var (contents, _, bore, cut) = plateWithBore()
        let other = contents.add(.sphere(Feature.Sphere()), named: "Ball")
        let evaluator = Evaluator()
        let first = await evaluator.evaluate(contents)
        #expect(first.rebuilt == 4)

        let index = try #require(contents.features.firstIndex { $0.id == bore.id })
        guard case var .cylinder(cylinder) = contents.features[index].kind else { return }
        cylinder.radius = 8
        contents.features[index].kind = .cylinder(cylinder)
        let second = await evaluator.evaluate(contents)

        // The bore and the cut; not the plate, and not the ball beside them.
        #expect(second.rebuilt == 2)
        let revision = { (evaluation: Evaluation, id: UUID) in
            evaluation.model.parts.first { $0.id == evaluation.partID(of: id) }?.revision
        }
        #expect(revision(first, other.id) == revision(second, other.id))
        #expect(revision(first, cut.id) != revision(second, cut.id))
    }

    @Test func aPickedEdgeFilletsByItsFacesNames() async throws {
        var (contents, _, _, cut) = plateWithBore()
        let evaluator = Evaluator()
        let built = await evaluator.evaluate(contents)
        let topology = try #require(built.states[cut.id]?.topology)

        // The rim of the bore on the plate's top: the one edge between them.
        let rim = try #require(topology.edges.indices.map { topology.edgeReference($0 + 1) }.first {
            guard let pair = $0 else { return false }
            return Set([pair.a, pair.b]) == ["Plate.end", "Bore.side"]
        } ?? nil)
        let fillet = contents.add(.fillet(Feature.Blend(target: cut.id, edges: [rim], size: 1.5)), named: "Fillet")
        let rounded = await evaluator.evaluate(contents)

        #expect(rounded.states[fillet.id]?.error == nil)
        let before = try #require(built.states[cut.id]?.infoInBody?.volume)
        let after = try #require(rounded.states[fillet.id]?.infoInBody?.volume)
        #expect(after < before)
        #expect(rounded.states[fillet.id]?.topology?.faces.contains { $0.names.contains("Fillet.round_Bore_side_Plate_end") } == true)
    }

    @Test func aFailedFeatureLeavesTheSolidBeforeItDrawn() async throws {
        var (contents, _, _, cut) = plateWithBore()
        let bad = contents.add(
            .fillet(Feature.Blend(target: cut.id, edges: [EdgeReference(a: "Plate.end", b: "Bore.side")], size: 500)),
            named: "Fillet"
        )
        let evaluation = await Evaluator().evaluate(contents)

        #expect(evaluation.states[bad.id]?.error != nil)
        #expect(evaluation.states[cut.id]?.isConsumed == false)
        #expect(evaluation.model.parts.count == 1)
    }

    @Test func removingAFeatureFromTheChainRewiresWhatFollows() async throws {
        var (contents, plate, _, cut) = plateWithBore()
        var move = Feature.Move(target: cut.id, placement: .identity)
        move.placement.position = SIMD3(0, 0, 5)
        let moved = contents.add(.move(move), named: "Move")

        // The cut comes out; the move now moves the plate.
        contents.remove([cut.id])
        let feature = try #require(contents.feature(moved.id))
        #expect(feature.target == plate.id)

        // A primitive takes what was built from it with it.
        contents.remove([plate.id])
        #expect(contents.feature(moved.id) == nil)
    }

    @Test func aDocumentSurvivesSavingAndStep() async throws {
        let (contents, _, _, cut) = plateWithBore()
        let reopened = try DocumentContents(data: contents.encoded())
        #expect(reopened.script == contents.script)
        let reopenedCut = try #require(reopened.features.first { $0.name == cut.name })

        let evaluator = Evaluator()
        let evaluation = await evaluator.evaluate(reopened)
        let solid = try #require(await evaluator.solid(of: reopenedCut.id))
        let step = try Kernel.step(solid, name: "part")
        let back = try DocumentContents.open(Data(step.utf8), fileExtension: "step", name: "part")
        let again = await Evaluator().evaluate(back.contents)
        let original = try #require(evaluation.states[reopenedCut.id]?.infoInBody?.volume)
        let imported = try #require(again.states[back.contents.features[0].id]?.info?.volume)
        #expect(abs(original - imported) < 1e-3)
    }

    /// The last solid of `text`, built.
    private func last(of text: String) async throws -> SolidInfo {
        let contents = try DocumentContents(script: text)
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        let tip = try #require(contents.features.last { !$0.isSketch })
        return try #require(evaluation.states[tip.id]?.infoInBody)
    }

    /// A pattern's copies go to the kernel together, and what comes of
    /// them is what comes of each cut on its own.
    @Test func aGridOfHolesIsEachOfThemCut() async throws {
        let grid = try await last(of: """
        Body = body() {
          plate = box(length = 70, width = 50, height = 10, position = [35, 25, 5])
          hole = sketch(on = XY) {
            c = circle(center = [10, 10], radius = 3)
          }
          bore = extrudeCut(hole, length = 10, reversed = false)
          grid = linearPattern([bore], instances = 6, spacing = 10, axis = [1, 0, 0], instances2 = 4, spacing2 = 10, axis2 = [0, 1, 0])
        }
        """)
        #expect(abs(grid.volume - (70 * 50 * 10 - 24 * Double.pi * 9 * 10)) < 1e-3)
        #expect(grid.faces == 6 + 24)
    }

    /// Holes wide enough to run into their neighbors are not apart, and
    /// are still the same holes.
    @Test func aRowOfHolesThatOverlapIsEachOfThemCut() async throws {
        let row = try await last(of: """
        Body = body() {
          plate = box(length = 60, width = 20, height = 10, position = [30, 10, 5])
          hole = sketch(on = XY) {
            c = circle(center = [10, 10], radius = 6)
          }
          bore = extrudeCut(hole, length = 10, reversed = false)
          row = linearPattern([bore], instances = 5, spacing = 10, axis = [1, 0, 0])
        }
        """)
        var each = "Body = body() {\n  plate = box(length = 60, width = 20, height = 10, position = [30, 10, 5])\n"
        for hole in 0..<5 {
            each += "  drill\(hole) = cylinder(radius = 6, height = 10, position = [\(10 + hole * 10), 10, 5], union = false)\n"
            each += "  cut\(hole) = cut(drill\(hole))\n"
        }
        let cut = try await last(of: each + "}")
        #expect(abs(row.volume - cut.volume) < 1e-3 && abs(row.area - cut.area) < 1e-3)
        #expect(row.volume < 60 * 20 * 10 - 5 * Double.pi * 36 * 10 + 400, "the holes are cut")
    }

    /// A pattern of a pocket and a boss does each copy's pocket and then
    /// its boss, as it ever did: here each pocket after the first goes
    /// through the boss before it, and leaves a ring of it.
    @Test func aPatternOfAPocketAndABossKeepsItsOrder() async throws {
        let row = try await last(of: """
        Body = body() {
          plate = box(length = 60, width = 20, height = 10, position = [30, 10, 5])
          hole = sketch(on = XY) {
            c = circle(center = [10, 10], radius = 3)
          }
          bore = extrudeCut(hole, length = 20, reversed = false)
          post = sketch(on = offsetPlane(XY, offset = 10)) {
            c = circle(center = [20, 10], radius = 4)
          }
          boss = extrude(post, length = 5)
          row = linearPattern([bore, boss], instances = 3, spacing = 10, axis = [1, 0, 0])
        }
        """)
        let holes = 3 * Double.pi * 9 * 10, rings = 2 * Double.pi * (16 - 9) * 5, whole = Double.pi * 16 * 5
        #expect(abs(row.volume - (60 * 20 * 10 - holes + rings + whole)) < 1e-3)
    }

    /// What takes long to measure is measured of the solid a build leaves
    /// to be shown, and of one that was built on when it is asked for.
    @Test func aSolidBuiltOnIsMeasuredWhenAsked() async throws {
        let (contents, plate, _, cut) = plateWithBore()
        let evaluation = await Evaluator().evaluate(contents)
        let built = try #require(evaluation.states[plate.id]?.info)
        let shown = try #require(evaluation.states[cut.id]?.info)
        #expect(Kernel.isMeasured(shown.solid) && !Kernel.isMeasured(built.solid))
        // Its box and its faces are known all the same.
        #expect(built.faces == 6 && abs(built.diagonal - (60.0 * 60 + 40 * 40 + 8 * 8).squareRoot()) < 1e-9)
        #expect(!Kernel.isMeasured(built.solid))
        #expect(abs(built.volume - 60 * 40 * 8) < 1e-6 && abs(built.area - 2 * (60 * 40 + 60 * 8 + 40 * 8)) < 1e-6)
        #expect(Kernel.isMeasured(built.solid))
    }

    /// A solid's center is told where its part stands, measured after the
    /// part put it there as before.
    @Test func aSolidsCenterIsWhereItsPartStands() async throws {
        let contents = try DocumentContents(script: """
        Moved = part(position = [5, 0, 100]) {
          puck = cylinder(radius = 8, height = 4, position = [0, 0, 2])
        }
        """)
        let evaluation = await Evaluator().evaluate(contents)
        let puck = try #require(contents.features.first { $0.name == "puck" })
        let info = try #require(evaluation.states[puck.id]?.info)
        #expect(simd_length(info.center - SIMD3(5, 0, 102)) < 1e-6)
        #expect(abs(info.volume - Double.pi * 64 * 4) < 1e-3)
        // And of two builds of the same thing, the measures are the same.
        let again = await Evaluator().evaluate(contents)
        #expect(again.states[puck.id]?.info == info)
    }
}

@Suite struct FCStdImportTests {
    /// The pad FreeCAD stored in this file measures 29452.431 mm³ by
    /// OpenCascade, from z = −5 to 10: a circle of radius 25, padded 10 one
    /// way and 5 the other.
    @Test func aTwoLengthPadRebuildsToFreeCADsVolume() async throws {
        let imported = try FCStdImport(data: try fixture("TwoLengthsPadCyclicExpr.FCStd"))
        #expect(imported.skipped.isEmpty)
        #expect(imported.contents.features.map(\.kindTitle) == ["Sketch", "Pad", "Caveat"])

        let evaluation = await Evaluator().evaluate(imported.contents)
        let pad = imported.contents.features[1]
        let info = try #require(evaluation.states[pad.id]?.infoInBody)
        #expect(abs(info.volume - 29452.431) < 1e-3)
        #expect(abs(info.min.z + 5) < 1e-9 && abs(info.max.z - 10) < 1e-9)
        #expect(evaluation.model.parts.count == 1)
    }

    @Test func objectsWithNoShapeArePassedOver() async throws {
        let imported = try FCStdImport(data: try fixture("FEMBox.FCStd"))
        #expect(imported.contents.features.map(\.kindTitle) == ["Box"])
        #expect(imported.skipped.isEmpty)
        let evaluation = await Evaluator().evaluate(imported.contents)
        let volume = try #require(evaluation.states.values.first?.info?.volume)
        #expect(abs(volume - 1000) < 1e-6)
    }

    @Test func mergingTheSameImportTwiceKeepsNamesAndIdsApart() throws {
        let imported = try FCStdImport(data: try fixture("TwoLengthsPadCyclicExpr.FCStd"))
        var contents = imported.contents
        contents.merge(imported.contents)
        #expect(Set(contents.features.map(\.name)).count == 6)
        #expect(Set(contents.features.map(\.id)).count == 6)
        // The second pad sweeps the second sketch, not the first.
        #expect(contents.features[4].inputs == [contents.features[3].id] && contents.features[5].isNote)
    }

    /// A body of many features, each built on the one before, imported on a
    /// thread with as small a stack as the one a window reads its document
    /// on. The translation follows the body's tip back to its first feature,
    /// each feature asking for the one it builds on, one call inside the
    /// next; FreeCAD's own PartDesign example, a body of 17, ran out of that
    /// stack when it was done there. It is done on a stack of its own now,
    /// so the whole chain comes across. (Were it not, this would not fail:
    /// it would bring the tests down.)
    @Test func aLongBodyImportsOnAThreadWithASmallStack() throws {
        let count = 400
        let xml = Self.body(ofPads: count)
        let (stack, imported) = try Self.onSmallStack {
            (pthread_get_stacksize_np(pthread_self()), try FCStdImport(documentXML: xml))
        }
        // As asked, give or take a guard page or two.
        #expect(stack < 1 << 20)
        #expect(imported.skipped.isEmpty)
        let features = imported.contents.features
        #expect(features.count == 2 * count)
        let ids = Dictionary(uniqueKeysWithValues: features.map { ($0.name, $0.id) })
        // Each pad its own sketch, on the pad before, the first on nothing.
        for index in 0..<count {
            let pad = try #require(features.first { $0.name == "Pad\(index)" })
            guard case let .extrude(extrude) = pad.kind else {
                Issue.record("\(pad.name) is not an extrusion")
                return
            }
            #expect(extrude.sketch == ids["Sketch\(index)"], "\(pad.name)")
            #expect(extrude.target == (index == 0 ? nil : ids["Pad\(index - 1)"]), "\(pad.name)")
            #expect(extrude.operation == (index == 0 ? .new : .add), "\(pad.name)")
        }
        #expect(features.first { $0.name == "Pad0" }?.bodyName == "Body")
    }

    /// A FreeCAD document of one body that is `count` pads, each of a circle
    /// sketched on the top of the one before and built on it. The body
    /// comes first, as FreeCAD writes it, and its tip is the last pad.
    private static func body(ofPads count: Int) -> Data {
        func property(_ name: String, _ value: String) -> String { "<Property name=\"\(name)\">\(value)</Property>" }
        func link(_ name: String) -> String { "<Link value=\"\(name)\"/>" }
        let circle = "<GeometryList count=\"1\"><Geometry type=\"Part::GeomCircle\"><Circle CenterX=\"0\" CenterY=\"0\" CenterZ=\"0\" NormalX=\"0\" NormalY=\"0\" NormalZ=\"1\" Radius=\"5\"/></Geometry></GeometryList>"
        var types = [("PartDesign::Body", "Body")]
        var data = [String]()
        for index in 0..<count {
            let sketch = "Sketch\(index)", pad = "Pad\(index)"
            types += [("Sketcher::SketchObject", sketch), ("PartDesign::Pad", pad)]
            data.append("<Object name=\"\(sketch)\"><Properties>" + property("Geometry", circle)
                + property("Placement", "<PropertyPlacement Px=\"0\" Py=\"0\" Pz=\"\(index)\" Q0=\"0\" Q1=\"0\" Q2=\"0\" Q3=\"1\"/>")
                + "</Properties></Object>")
            data.append("<Object name=\"\(pad)\"><Properties>" + property("Profile", "<LinkSub value=\"\(sketch)\" count=\"0\"/>")
                + (index == 0 ? "" : property("BaseFeature", link("Pad\(index - 1)")))
                + property("Length", "<Float value=\"1\"/>") + "</Properties></Object>")
        }
        let members = types.dropFirst().map { link($0.1) }.joined()
        data.insert("<Object name=\"Body\"><Properties>"
            + property("Group", "<LinkList count=\"\(types.count - 1)\">\(members)</LinkList>")
            + property("Tip", link("Pad\(count - 1)")) + "</Properties></Object>", at: 0)
        let xml = "<Document SchemaVersion=\"4\" ProgramVersion=\"1.0.0\"><Objects Count=\"\(types.count)\">"
            + types.map { "<Object type=\"\($0.0)\" name=\"\($0.1)\"/>" }.joined()
            + "</Objects><ObjectData Count=\"\(types.count)\">" + data.joined() + "</ObjectData></Document>"
        return Data(xml.utf8)
    }

    /// Does `work` on a thread whose stack is 512 KB, about what a document
    /// is read on in a window, and waits for it.
    private static func onSmallStack<T>(_ work: @escaping () throws -> T) throws -> T {
        let handoff = SmallStackHandoff<T>()
        handoff.work = work
        let thread = Thread {
            handoff.result = Result { try handoff.work!() }
            handoff.work = nil
            handoff.done.signal()
        }
        thread.stackSize = 512 << 10
        thread.start()
        handoff.done.wait()
        return try #require(handoff.result).get()
    }
}

/// What `onSmallStack` hands its thread, and what comes back: the thread
/// is waited for, so nothing in it is touched from two at once.
private final class SmallStackHandoff<T>: @unchecked Sendable {
    var work: (() throws -> T)?
    var result: Result<T, Error>?
    let done = DispatchSemaphore(value: 0)
}

/// A FreeCAD link is the thing it links to shown again, where the link
/// puts it. `Links.FCStd` has a box in a part that stands turned, and three
/// links to the box; the boxes here are the ones FreeCAD measures.
@Suite struct FCStdLinkTests {
    private func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool { simd_length(a - b) < 1e-3 }

    @Test func linksInTheDocumentAreReadAndStandWhereFreeCADHasThem() async throws {
        let imported = try FCStdImport(data: try fixture("Links.FCStd"))
        #expect(imported.skipped.isEmpty)
        var contents = imported.contents
        func feature(_ label: String) throws -> Feature {
            try #require(contents.features.first { $0.label == label })
        }
        // The one FreeCAD hides comes in hidden; shown here to be measured.
        let away = try feature("Away")
        #expect(away.isHidden)
        #expect(try !feature("Kept").isHidden && !feature("Bare").isHidden)
        let index = try #require(contents.features.firstIndex { $0.id == away.id })
        contents.features[index].isHidden = false

        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        let expected: [(String, SIMD3<Double>, SIMD3<Double>)] = [
            ("Box", SIMD3(8, 5, 0), SIMD3(10, 6, 3)),
            // Its own placement kept under the link's, in the part.
            ("Kept", SIMD3(-6, -2, 0), SIMD3(-5, 0, 3)),
            // The link's placement alone, in the part.
            ("Bare", SIMD3(8, 0, 20), SIMD3(10, 1, 23)),
            // Outside the part the box is in: the part does not move it.
            ("Away", SIMD3(-30, 0, 0), SIMD3(-29, 2, 3)),
        ]
        for (label, low, high) in expected {
            let found = try #require(evaluation.states[try feature(label).id]?.infoInBody, "\(label) is not built")
            #expect(abs(found.volume - 6) < 1e-6 && found.faces == 6)
            #expect(near(found.min, low) && near(found.max, high), "\(label) is at \(found.min) … \(found.max)")
        }
    }

    /// `SubLinks.FCStd` has a box and a post in a part in a part, and links
    /// that name the box, and the inner part, by paths from the outer one,
    /// as a link dragged from inside an assembly does. Each shows what is
    /// at the end of its path, not the whole outer part.
    @Test func aLinkByAPathShowsWhatIsAtItsEnd() async throws {
        let imported = try FCStdImport(data: try fixture("SubLinks.FCStd"))
        #expect(imported.skipped.isEmpty)
        let contents = imported.contents
        func feature(_ label: String) throws -> Feature {
            try #require(contents.features.first { $0.label == label })
        }
        let outer = try feature("Outer"), inner = try feature("Inner"), box = try feature("Box")
        for label in ["Kept", "Bare", "Face"] {
            guard case let .instance(instance) = try feature(label).kind else {
                Issue.record("\(label) is not an instance")
                continue
            }
            #expect(instance.of == box.id, "\(label) does not show the box")
        }
        guard case let .instance(turned) = try feature("Turned").kind else {
            Issue.record("Turned is not an instance")
            return
        }
        #expect(turned.of == inner.id && turned.of != outer.id)

        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        let lookup = { (id: UUID) in contents.features.first { $0.id == id } }
        // The boxes FreeCAD measures.
        let expected: [(String, SIMD3<Double>, SIMD3<Double>)] = [
            // The path's placements and the outer part's, moved along.
            ("Kept", SIMD3(-16, 14, 5), SIMD3(-14, 15, 8)),
            // The path's placements, not the outer part's.
            ("Bare", SIMD3(3, 14, 20), SIMD3(4, 16, 23)),
            // The box the face is on, all of it.
            ("Face", SIMD3(-16, 3, -35), SIMD3(-14, 4, -32)),
        ]
        for (label, low, high) in expected {
            let found = try #require(evaluation.states[try feature(label).id]?.infoInBody, "\(label) is not built")
            #expect(abs(found.volume - 6) < 1e-6 && found.faces == 6)
            #expect(near(found.min, low) && near(found.max, high), "\(label) is at \(found.min) … \(found.max)")
        }
        // The inner part turned over, standing where the path puts it.
        let standing = turned.standing(lookup)
        #expect(near(standing.position, SIMD3(0, 3, -5)))
        #expect(near(standing.rotation.act(SIMD3(1, 0, 0)), SIMD3(0, 1, 0)))
        #expect(near(standing.rotation.act(SIMD3(0, 0, 1)), SIMD3(0, 0, -1)))
    }

    @Test func aLinkIntoAnotherDocumentIsSkippedAndSaysSo() throws {
        let xml = """
        <Document SchemaVersion="4"><Objects Count="1">
        <Object type="App::Link" name="Link" id="1"/></Objects>
        <ObjectData Count="1"><Object name="Link"><Properties Count="1">
        <Property name="LinkedObject" type="App::PropertyXLink">
        <XLink file="Other.FCStd" stamp="" name="Body"/></Property>
        </Properties></Object></ObjectData></Document>
        """
        let imported = try FCStdImport(documentXML: Data(xml.utf8))
        #expect(imported.skipped.count == 1)
        guard case let .skipped(why)? = imported.skipped.first?.outcome else { return }
        #expect(why.contains("Other.FCStd"))
    }
}

/// A shape FreeCAD stored, standing in for a feature that is not rebuilt,
/// is in place of the solid that feature changed. `StandIns.FCStd` has a
/// filleted pad in a body, and a strip bent and laid flat by objects
/// written as the SheetMetal add-on writes its own; the figures here are
/// the ones FreeCAD measures.
@Suite struct FCStdStandInTests {
    private func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool { simd_length(a - b) < 1e-3 }

    @Test func aStandInUsesUpWhatItsFeatureChanged() async throws {
        let imported = try FCStdImport(data: try fixture("StandIns.FCStd"))
        #expect(imported.skipped.isEmpty)
        let contents = imported.contents
        func feature(_ name: String) throws -> Feature {
            try #require(contents.features.first { $0.name == name })
        }
        // The fillet is the pad rounded, and the bent strip's shape is in
        // place of the strip where its placement put it; laid flat is
        // another solid.
        #expect(try feature("Fillet").target == feature("Pad").id)
        #expect(try feature("Bent").target == feature("Strip 2").id)
        #expect(try feature("Unfolded").target == nil)
        // One body each, named as FreeCAD names it or for what it came to.
        let bodies = contents.bodies.filter(\.isShown).map { [$0.label] + $0.features.compactMap { contents.feature($0)?.name } }
        #expect(bodies == [["Plate", "Pad", "Fillet"], ["Bent", "Strip", "Strip 2", "Bent"]])
        #expect(try !feature("Bent").isHidden && feature("Unfolded").isHidden)

        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        #expect(evaluation.model.parts.count == 2)
        for name in ["Pad", "Strip", "Strip 2"] {
            #expect(evaluation.states[try feature(name).id]?.isConsumed == true, "\(name)")
        }
        let expected: [(String, Double, Int, SIMD3<Double>, SIMD3<Double>)] = [
            ("Fillet", 78.2832, 10, SIMD3(-4, -2.5, 0), SIMD3(4, 2.5, 2)),
            ("Bent", 26, 8, SIMD3(-4, 20, 0), SIMD3(0, 30, 3.5)),
            ("Unfolded", 26, 6, SIMD3(0, 30, 0), SIMD3(13, 34, 0.5)),
        ]
        for (name, volume, faces, low, high) in expected {
            let found = try #require(evaluation.states[try feature(name).id]?.infoInBody, "\(name) is not built")
            #expect(abs(found.volume - volume) < 1e-3 && found.faces == faces, "\(name): \(found.volume), \(found.faces)")
            #expect(near(found.min, low) && near(found.max, high), "\(name) is at \(found.min) … \(found.max)")
        }

        // The history says so in words, and reads back the same.
        #expect(contents.script.contains("Bent = importStep(text = "))
        #expect(contents.script.contains(", replacing = true"))
        let package = DocumentPackage(contents)
        let model = String(decoding: try #require(package.files["model.cadmium"]), as: UTF8.self)
        #expect(model.contains("Bent = importStep(\"Imports/Bent.step\", replacing = true"))
        #expect(try package.contents().script == contents.script)
    }

    @Test func aStandInStandsWhateverBecameOfWhatItReplaces() async throws {
        var contents = try FCStdImport(data: try fixture("StandIns.FCStd")).contents
        // A strip whose file is not a shape does not build.
        let strip = try #require(contents.features.firstIndex { $0.name == "Strip" })
        contents.features[strip].kind = .step(Feature.StepImport(text: "not a shape"))
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.states[contents.features[strip].id]?.error != nil)
        let bent = try #require(contents.features.first { $0.name == "Bent" })
        let found = try #require(evaluation.states[bent.id]?.infoInBody)
        #expect(abs(found.volume - 26) < 1e-3)
    }
}

/// `Blends.FCStd` (see `Tests/Fixtures/blends.py`, which prints what
/// FreeCAD measures): a block whose upright edges are rounded, with a boss
/// built on that and chamfered; a round post rounded at the top; a wedge
/// with a chamfer of two distances, which comes in as one; a beam padded
/// from a sketch on XZ, rounded along its depth; and a plate with a pocket
/// whose rim is rounded, and then the corner the rim's rounds leave.
@Suite struct FCStdBlendTests {
    private static let imported = Result { try FCStdImport(data: try fixture("Blends.FCStd")) }
    /// It built, once for every test that changes nothing in it.
    private static let built = Task { await Evaluator().evaluate(try imported.get().contents) }

    private func feature(_ name: String, in contents: DocumentContents) throws -> Feature {
        try #require(contents.features.first { $0.name == name })
    }

    @Test func filletsAndChamfersOfABodyAreLiveAndMeasureAsFreeCADs() async throws {
        let imported = try Self.imported.get()
        let contents = imported.contents
        #expect(imported.skipped.isEmpty)
        // Nothing stands as a stored shape.
        #expect(imported.approximated.isEmpty, "\(imported.approximated)")

        let pad = try feature("Pad", in: contents)
        guard case let .fillet(fillet) = try feature("Fillet", in: contents).kind else {
            Issue.record("Fillet is not a fillet")
            return
        }
        #expect(fillet.target == pad.id && fillet.size == 1 && fillet.edges.count == 4)
        // Each edge by the two sides of the pad it lies between.
        #expect(fillet.edges.allSatisfy { $0.a.source == "Pad" && $0.b.source == "Pad" })
        guard case let .chamfer(chamfer) = try feature("Chamfer", in: contents).kind else {
            Issue.record("Chamfer is not a chamfer")
            return
        }
        #expect(chamfer.target == (try feature("Boss", in: contents)).id && chamfer.size == 0.25 && chamfer.edges.count == 4)
        guard case let .fillet(round) = try feature("PostFillet", in: contents).kind else {
            Issue.record("PostFillet is not a fillet")
            return
        }
        #expect(round.size == 0.5 && round.edges.count == 1)

        // What FreeCAD measures each at: its volume and how many faces it has.
        let evaluation = try await Self.built.value
        for (name, volume, faces) in [
            ("Fillet", 78.2832, 10), ("Boss", 82.2832, 15), ("Chamfer", 82.0540, 19), ("PostFillet", 112.1237, 4),
        ] {
            let info = try #require(evaluation.states[try feature(name, in: contents).id]?.infoInBody)
            #expect(abs(info.volume - volume) < 1e-3, "\(name) measures \(info.volume)")
            #expect(info.faces == faces, "\(name) has \(info.faces) faces")
        }
        let whole = try #require(evaluation.states[try feature("Chamfer", in: contents).id]?.infoInBody)
        #expect(simd_distance(whole.min, .zero) < 1e-6 && simd_distance(whole.max, SIMD3(8, 5, 3)) < 1e-6)

        // And it is said in the text, and comes back from it.
        #expect(contents.script.contains("Fillet = fillet(radius = 1"))
        let reopened = try DocumentContents(data: contents.encoded())
        #expect(reopened.script == contents.script)
    }

    /// The fillet is of the pad's edges, not of where they were: a taller
    /// pad is rounded all the way up.
    @Test func anImportedFilletFollowsThePadUnderIt() async throws {
        var contents = try Self.imported.get().contents
        let index = try #require(contents.features.firstIndex { $0.name == "Pad" })
        guard case var .extrude(extrude) = contents.features[index].kind else {
            Issue.record("Pad is not a pad")
            return
        }
        extrude.extent = .length(3)
        contents.features[index].kind = .extrude(extrude)
        let evaluation = await Evaluator().evaluate(contents)
        let state = try #require(evaluation.states[try feature("Fillet", in: contents).id])
        #expect(state.error == nil)
        // 8 × 5 × 3, less four corners of radius 1.
        #expect(abs(try #require(state.info).volume - (120 - 3 * (4 - Double.pi))) < 1e-3)
    }

    /// The beam's sketch is on XZ, so FreeCAD gives the pad that sketch's
    /// placement and the fillet the pad's, and stores their shapes placed
    /// by it: the edges are found where the placement puts them in the
    /// body, which is where the pad is built here.
    @Test func aFilletInABodyTurnedByItsFirstSketchFindsItsEdges() async throws {
        let imported = try Self.imported.get()
        let contents = imported.contents
        guard case let .fillet(eased) = try feature("Eased", in: contents).kind else {
            Issue.record("Eased is \(String(describing: imported.report.first { $0.object == "Eased" }?.outcome))")
            return
        }
        #expect(eased.target == (try feature("Beam", in: contents)).id && eased.size == 0.75 && eased.edges.count == 4)
        let evaluation = try await Self.built.value
        let info = try #require(evaluation.states[try feature("Eased", in: contents).id]?.infoInBody)
        #expect(abs(info.volume - 70.5514) < 1e-3 && info.faces == 10, "\(info.volume), \(info.faces)")
        #expect(simd_distance(info.min, SIMD3(0, -3, 0)) < 1e-6 && simd_distance(info.max, SIMD3(6, 0, 4)) < 1e-6)
    }

    /// 1 on the edge's lower-numbered face and 0.5 on the other, as
    /// FreeCAD measures a chamfer of two distances.
    @Test func aChamferOfTwoDistancesComesInLive() async throws {
        let imported = try Self.imported.get()
        guard case let .chamfer(chamfer) = try feature("Uneven", in: imported.contents).kind else {
            Issue.record("Uneven is \(String(describing: imported.report.first { $0.object == "Uneven" }?.outcome))")
            return
        }
        #expect(chamfer.size == 1 && chamfer.secondSize == 0.5 && chamfer.edges.count == 1)
        let evaluation = try await Self.built.value
        let info = try #require(evaluation.states[try feature("Uneven", in: imported.contents).id]?.infoInBody)
        #expect(abs(info.volume - 71.25) < 1e-3)
    }

    /// A pocket whose two walls meeting at one corner bulge out as cubic
    /// B-splines, its rim along them rounded with the corner left sharp,
    /// and then the corner rounded up the crease between the walls and on
    /// between the rim's rounds. FreeCAD names the corner's two edges with
    /// their sides in different orders (the second wall first on the rim,
    /// last on the crease), which springrep's blend by name refuses, so the
    /// bridge rounds the edges the names meet at instead.
    @Test func aCornerRoundBetweenTheRoundsOfARimComesInLive() async throws {
        let imported = try Self.imported.get()
        let contents = imported.contents
        guard case let .fillet(rim) = try feature("Rim", in: contents).kind,
              case let .fillet(corner) = try feature("Corner", in: contents).kind else {
            let said = imported.report.filter { ["Rim", "Corner"].contains($0.object) }.map { "\($0.object): \($0.outcome)" }
            Issue.record("Rim and Corner are not both fillets: \(said)")
            return
        }
        #expect(rim.target == (try feature("Sink", in: contents)).id && rim.size == 0.2 && rim.edges.count == 2)
        #expect(corner.target == (try feature("Rim", in: contents)).id && corner.size == 0.5 && corner.edges.count == 2)
        #expect(contents.script.contains("edge(Rim.round_Plate_end_Sink_e2, Rim.round_Plate_end_Sink_e1)"))

        // What FreeCAD measures each at.
        let evaluation = try await Self.built.value
        for (name, volume, faces) in [("Sink", 1485.0, 10), ("Rim", 1484.8274, 12), ("Corner", 1485.0032, 14)] {
            let state = try #require(evaluation.states[try feature(name, in: contents).id])
            #expect(state.error == nil, "\(name): \(state.error ?? "")")
            let info = try #require(state.info)
            #expect(abs(info.volume - volume) < 1e-3, "\(name) measures \(info.volume)")
            #expect(info.faces == faces, "\(name) has \(info.faces) faces")
        }
    }

    /// With another shape stored for the pad, FreeCAD's numbers are of edges
    /// that are not on the pad built here: nothing is guessed, and the
    /// fillet stands as FreeCAD stored it.
    @Test func aFilletWhoseEdgesAreNotFoundStandsAsItsStoredShape() async throws {
        let archive = try ZipArchive(data: try fixture("Blends.FCStd"))
        let xml = try #require(try archive.contents(ofEntryNamed: "Document.xml"))
        let imported = try FCStdImport(documentXML: xml) { file in
            (try? archive.contents(ofEntryNamed: file == "Pad.Shape.brp" ? "Slab.Shape.brp" : file)) ?? nil
        }
        let fillet = try feature("Fillet", in: imported.contents)
        #expect(fillet.kindTitle == "STEP Import")
        let entry = try #require(imported.report.first { $0.object == "Fillet" })
        guard case let .approximated(why) = entry.outcome else {
            Issue.record("Fillet is \(entry.outcome)")
            return
        }
        #expect(why.contains("Edge1, Edge2, Edge5, Edge8") && why.contains("not where FreeCAD had them"))
        // The post's fillet is not touched by it.
        #expect(try feature("PostFillet", in: imported.contents).kindTitle == "Fillet")
        let evaluation = await Evaluator().evaluate(imported.contents)
        let info = try #require(evaluation.states[fillet.id]?.infoInBody)
        #expect(abs(info.volume - 78.2832) < 1e-3)
    }
}

/// `Pipes.FCStd` (see `Tests/Fixtures/pipes.py`, which prints what FreeCAD
/// measures): bodies whose features are PartDesign's pipes. A ring along a
/// bent path, a handle swept onto a plate and a channel swept out of it, a
/// mitered corner and a corner between a line and an arc come across as
/// sweeps; a pipe that keeps its profile in one orientation, one along part
/// of a sketch, one whose path starts off its profile's plane and one that
/// rounds a corner between two lines stand as the shapes FreeCAD stored.
@Suite struct FCStdPipeTests {
    private func feature(_ name: String, in contents: DocumentContents) throws -> Feature {
        try #require(contents.features.first { $0.name == name })
    }

    /// What a body is drawn as, by FreeCAD's name for it: the body's last
    /// feature, its placement being its own (`Feature.bodyPlacement`), or
    /// the move that still places it where it is tied to another body.
    private func drawn(_ name: String, in contents: DocumentContents) throws -> UUID {
        if let move = contents.features.first(where: { $0.name == name }) { return move.id }
        return try #require(contents.bodies.first { $0.label == name }, "no body \(name)").tip
    }

    private func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool { simd_length(a - b) < 1e-3 }

    @Test func pipesComeInAsSweepsThatMeasureAsFreeCADs() async throws {
        let imported = try FCStdImport(data: try fixture("Pipes.FCStd"))
        let contents = imported.contents
        #expect(imported.skipped.isEmpty)
        #expect(imported.approximated.map(\.object) == ["Kept", "Part", "Apart", "Round"])

        func sweep(_ name: String) throws -> Feature.Sweep {
            guard case let .sweep(sweep) = try feature(name, in: contents).kind else {
                throw KernelError("\(name) is not a sweep")
            }
            return sweep
        }
        let bend = try sweep("Bend")
        #expect(bend.profile == (try feature("Ring", in: contents)).id)
        #expect(bend.path == (try feature("Route", in: contents)).id)
        #expect(bend.operation == .new && bend.target == nil)
        let handle = try sweep("Handle")
        let plate = try feature("Plate", in: contents)
        #expect(handle.operation == .add && handle.target == plate.id)
        let channel = try sweep("Channel")
        let handled = try feature("Handle", in: contents)
        #expect(channel.operation == .cut && channel.target == handled.id)
        #expect(try sweep("Mitred").operation == .new)
        #expect(try sweep("Hooked").operation == .new)

        // What FreeCAD measures each at, in its body: volume, faces, extent.
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        let expected: [(String, Double, Int, SIMD3<Double>, SIMD3<Double>)] = [
            // The ring stands on XZ, so FreeCAD gave the pipe its placement.
            ("Bend", 161.7712, 8, SIMD3(-2, 0, -2), SIMD3(16, 18, 2)),
            ("Handle", 3255.9292, 14, SIMD3(0, 0, 0), SIMD3(30, 20, 19)),
            ("Channel", 3173.1392, 18, SIMD3(0, 0, 0), SIMD3(30, 20, 19)),
            ("Mitred", 80, 8, SIMD3(-1, -1, 0), SIMD3(10, 1, 11)),
            ("Hooked", 84.3889, 9, SIMD3(-3.0711, -1, 0), SIMD3(1, 1, 20.7071)),
        ]
        for (name, volume, faces, low, high) in expected {
            let info = try #require(evaluation.states[try feature(name, in: contents).id]?.infoInBody, "\(name) is not built")
            #expect(abs(info.volume - volume) < 1e-3 && info.faces == faces, "\(name): \(info.volume), \(info.faces)")
            #expect(near(info.min, low) && near(info.max, high), "\(name) is at \(info.min) … \(info.max)")
        }
        // The bracket is drawn where its body stands.
        let bracket = try #require(evaluation.states[try drawn("Bracket", in: contents)]?.info)
        #expect(near(bracket.min, SIMD3(40, 0, 0)) && near(bracket.max, SIMD3(70, 20, 19)))

        // It is said in the text, and comes back from it.
        #expect(contents.script.contains("Handle = sweep(Grip, path = Loop)"))
        #expect(contents.script.contains("Channel = sweepCut(Bore, path = Groove)"))
        let reopened = try DocumentContents(data: contents.encoded())
        #expect(reopened.script == contents.script)
    }

    @Test func pipesThatSayWhatASweepDoesNotStandAsTheirStoredShapes() async throws {
        let imported = try FCStdImport(data: try fixture("Pipes.FCStd"))
        let contents = imported.contents
        let evaluation = await Evaluator().evaluate(contents)
        let expected: [(String, [String], Double, SIMD3<Double>, SIMD3<Double>)] = [
            ("Kept", ["Fixed"], 16, SIMD3(-1, -0.5, 0), SIMD3(9, 0.5, 8)),
            ("Part", ["Edge1 of Fork", "whole sketch"], 31.4159, SIMD3(-1, -1, 0), SIMD3(1, 1, 10)),
            // Swept from 2 below where its path starts, and stood where
            // FreeCAD put it: the pipe has its profile's placement.
            ("Apart", ["profile's plane"], 25.1327, SIMD3(-1, -1, -2), SIMD3(1, 1, 6)),
            ("Round", ["Round corner", "two lines"], 79.5708, SIMD3(-1, -1, 0), SIMD3(10, 1, 11)),
        ]
        for (name, words, volume, low, high) in expected {
            let stood = try feature(name, in: contents)
            #expect(stood.kindTitle == "STEP Import", "\(name) is a \(stood.kindTitle)")
            let entry = try #require(imported.report.first { $0.object == name })
            guard case let .approximated(why) = entry.outcome else {
                Issue.record("\(name) is \(entry.outcome)")
                continue
            }
            #expect(words.allSatisfy(why.contains) && why.contains("stands in"), "\(name): \(why)")
            #expect(contents.features.compactMap(\.note).filter { $0.text.hasPrefix("\(name): ") } == [Feature.Note("\(name): \(why)", isCaveat: true)])
            let info = try #require(evaluation.states[stood.id]?.infoInBody, "\(name) is not built")
            #expect(abs(info.volume - volume) < 1e-3, "\(name) measures \(info.volume)")
            #expect(near(info.min, low) && near(info.max, high), "\(name) is at \(info.min) … \(info.max)")
        }
    }

    /// With another pipe's shape stored for it, the bend is swept here as it
    /// should be but does not measure as what FreeCAD stored: nothing is
    /// guessed, and it stands as FreeCAD stored it.
    @Test func aPipeThatDoesNotMeasureAsFreeCADsStandsAsItsStoredShape() throws {
        let archive = try ZipArchive(data: try fixture("Pipes.FCStd"))
        let xml = try #require(try archive.contents(ofEntryNamed: "Document.xml"))
        let imported = try FCStdImport(documentXML: xml) { file in
            (try? archive.contents(ofEntryNamed: file.replacingOccurrences(of: "Bend.", with: "Mitred."))) ?? nil
        }
        #expect(try feature("Bend", in: imported.contents).kindTitle == "STEP Import")
        let entry = try #require(imported.report.first { $0.object == "Bend" })
        guard case let .approximated(why) = entry.outcome else {
            Issue.record("Bend is \(entry.outcome)")
            return
        }
        #expect(why.contains("161.7712 mm³ where FreeCAD's sweeps 80.0000 mm³"), "\(why)")
        #expect(try feature("Handle", in: imported.contents).kindTitle == "Sweep")
    }
}

/// `PartDesign.FCStd` (see `Tests/Fixtures/partdesign.py`, which prints what
/// FreeCAD measures): bodies made with PartDesign features that have a
/// counterpart here. Pads and pockets up to a face, thicknesses, drafts,
/// lofts, primitives, booleans of bodies, MultiTransforms and a body's base
/// feature come across as features; a pad up to a datum plane, a wall
/// thickened outward and joined Arc, a closed loft, a half cylinder and a
/// MultiTransform that scales stand as the shapes FreeCAD stored.
@Suite struct FCStdPartDesignTests {
    private func feature(_ name: String, in contents: DocumentContents) throws -> Feature {
        try #require(contents.features.first { $0.name == name })
    }

    /// What a body is drawn as, by FreeCAD's name for it: the body's last
    /// feature, its placement being its own (`Feature.bodyPlacement`), or
    /// the move that still places it where it is tied to another body.
    private func drawn(_ name: String, in contents: DocumentContents) throws -> UUID {
        if let move = contents.features.first(where: { $0.name == name }) { return move.id }
        return try #require(contents.bodies.first { $0.label == name }, "no body \(name)").tip
    }

    private func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool { simd_length(a - b) < 1e-3 }

    @Test func featuresWithACounterpartComeInLiveAndMeasureAsFreeCADs() async throws {
        let imported = try FCStdImport(data: try fixture("PartDesign.FCStd"))
        let contents = imported.contents
        #expect(imported.skipped.isEmpty, "\(imported.skipped)")
        #expect(imported.approximated.map(\.object) == ["Peel", "Ring", "Halved"], "\(imported.approximated)")

        // What FreeCAD measures each at, in its body: volume, and where
        // FreeCAD's measure of it is exact, its extent.
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        let expected: [(String, String, Double, (SIMD3<Double>, SIMD3<Double>)?)] = [
            ("Reach", "Pad", 1496, (SIMD3(0, 0, 0), SIMD3(20, 10, 10))),
            ("Sink", "Pocket", 1352, (SIMD3(0, 0, 0), SIMD3(20, 10, 10))),
            ("Hollow", "Shell", 144, (SIMD3(0, 0, 0), SIMD3(10, 6, 4))),
            ("Sleeve", "Shell", 240, (SIMD3(-1, -1, -1), SIMD3(11, 7, 4))),
            ("Drafted", "Draft", 218.2561, (SIMD3(0, 0, 0), SIMD3(10, 6, 4))),
            ("Flared", "Draft", 258.3185, (SIMD3(-0.2797, -0.2797, 0), SIMD3(10.2797, 6.2797, 4))),
            // A pad up to a datum plane, which is no face: a slab 10 square
            // and 2 high and a peg of radius 2 from it up to the plane at 7.
            ("Rise2", "Pad", 262.8319, (SIMD3(0, 0, 0), SIMD3(10, 10, 7))),
            ("Rise", "Loft", 416, (SIMD3(-5, -5, 0), SIMD3(5, 5, 8))),
            ("Scoop", "Loft", 3466.6667, (SIMD3(-10, -10, 0), SIMD3(10, 10, 10))),
            ("Brick", "Box", 480, (SIMD3(0, 0, 0), SIMD3(12, 10, 4))),
            ("Post 2", "Union", 517.6991, nil),
            ("Dimple 2", "Cut", 510.6305, nil),
            ("Spire 2", "Union", 517.4373, nil),
            ("Groove 2", "Cut", 510.0351, nil),
            ("Hex", "Pad", 521.7265, nil),
            ("Rebate 2", "Cut", 506.7265, nil),
            ("Bore 2", "Cut", 498.684, (SIMD3(0, 0, 0), SIMD3(12, 10, 7))),
            ("Joined", "Union", 456.9794, (SIMD3(0, -1.5359, -3), SIMD3(10, 10, 7))),
            ("Bored", "Cut", 440.9794, (SIMD3(0, -1.5359, -3), SIMD3(10, 10, 7))),
            ("Studs", "Linear Pattern", 1224, (SIMD3(0, 0, 0), SIMD3(30, 20, 3))),
            ("Pegs", "Circular Pattern", 634.6017, (SIMD3(-10, -10, 0), SIMD3(10, 10, 3))),
            ("Nub", "Pad", 49, (SIMD3(-0.6946, 120, -20), SIMD3(5.9088, 124.9811, -17))),
            // A MultiTransform whose Scaled makes the second boss larger.
            ("Grown", "Scaled Pattern", 415.25, nil),
        ]
        for (name, kind, volume, extent) in expected {
            let made = try feature(name, in: contents)
            #expect(made.kindTitle == kind, "\(name) is a \(made.kindTitle)")
            let info = try #require(evaluation.states[made.id]?.infoInBody, "\(name) is not built")
            #expect(abs(info.volume - volume) < 1e-3, "\(name) measures \(info.volume)")
            if let (low, high) = extent {
                #expect(near(info.min, low) && near(info.max, high), "\(name) is at \(info.min) … \(info.max)")
            }
        }

        // Each is said by what it works on.
        guard case let .extrude(reach) = try feature("Reach", in: contents).kind,
              case let .toFace(top) = reach.extent
        else { throw KernelError("Reach is not a pad up to a face") }
        #expect(reach.target == (try feature("Riser", in: contents)).id && top.source == "Riser")
        guard case let .shell(hollow) = try feature("Hollow", in: contents).kind else { throw KernelError("Hollow is not a shell") }
        #expect(hollow.faces.count == 1 && hollow.thickness == 1 && !hollow.isOutward)
        guard case let .shell(sleeve) = try feature("Sleeve", in: contents).kind else { throw KernelError("Sleeve is not a shell") }
        #expect(sleeve.isOutward)
        guard case let .draft(drafted) = try feature("Drafted", in: contents).kind else { throw KernelError("Drafted is not a draft") }
        #expect(drafted.faces.count == 4 && drafted.angle == 5 && near(drafted.pull, SIMD3(0, 0, 1)))
        guard case let .loft(scoop) = try feature("Scoop", in: contents).kind else { throw KernelError("Scoop is not a loft") }
        #expect(scoop.sections.count == 3 && scoop.isRuled && scoop.operation == .cut)
        guard case let .boolean(post) = try feature("Post 2", in: contents).kind else { throw KernelError("Post is not joined") }
        let postID = try feature("Post", in: contents).id, brickID = try feature("Brick", in: contents).id
        #expect(post.tools == [postID] && post.target == brickID)
        // The second transformation repeats what the first made.
        guard case let .linearPattern(studs) = try feature("Studs", in: contents).kind else { throw KernelError("Studs is not a pattern") }
        let across = try feature("Across", in: contents)
        #expect(across.kindTitle == "Mirrored" && studs.target == across.id && studs.sources == [across.id])

        // The bodies are drawn where they stand.
        let kit = try #require(evaluation.states[try drawn("Kit", in: contents)]?.info)
        #expect(near(kit.min, SIMD3(-10, 60, 0)) && near(kit.max, SIMD3(0, 72, 7)), "Kit is at \(kit.min) … \(kit.max)")
        let based = try #require(evaluation.states[try drawn("Based", in: contents)]?.info)
        #expect(near(based.min, SIMD3(-0.6946, 120, 0)) && near(based.max, SIMD3(5.9088, 124.9811, 3)))

        // It is said in the text, and comes back from it.
        #expect(contents.script.contains("Studs = linearPattern([Across], instances = "))
        let reopened = try DocumentContents(data: contents.encoded())
        #expect(reopened.script == contents.script)
    }

    /// Each follows what it was made from, not the shape FreeCAD made of it.
    @Test func importedFeaturesFollowWhatTheyAreMadeFrom() async throws {
        var contents = try FCStdImport(data: try fixture("PartDesign.FCStd")).contents
        func change(_ name: String, _ edit: (inout Feature.Kind) -> Void) throws {
            let index = try #require(contents.features.firstIndex { $0.name == name })
            edit(&contents.features[index].kind)
        }
        // A taller riser: the pad goes up to its top all the same.
        try change("Riser") { if case var .extrude(riser) = $0 { riser.extent = .length(8); $0 = .extrude(riser) } }
        // A wider post.
        try change("Post") { if case var .cylinder(post) = $0 { post.radius = 2.5; $0 = .cylinder(post) } }
        // A taller stud, and each of its six copies with it.
        try change("Stud") { if case var .extrude(stud) = $0 { stud.extent = .length(2); $0 = .extrude(stud) } }
        let evaluation = await Evaluator().evaluate(contents)
        func volume(_ name: String) throws -> Double {
            try #require(evaluation.states[try feature(name, in: contents).id]?.infoInBody?.volume, "\(name) is not built")
        }
        // 20 × 10 × 4, the riser 8 × 10 × 8 and the pad 6 × 6 × 8.
        #expect(abs(try volume("Reach") - (800 + 640 + 288)) < 1e-3)
        #expect(abs(try volume("Post 2") - (480 + Double.pi * 2.5 * 2.5 * 3)) < 1e-3)
        #expect(abs(try volume("Studs") - (1200 + 6 * 8)) < 1e-3)
    }

    @Test func whatHasNoCounterpartStandsAsItsStoredShape() async throws {
        let imported = try FCStdImport(data: try fixture("PartDesign.FCStd"))
        let contents = imported.contents
        let evaluation = await Evaluator().evaluate(contents)
        let expected: [(String, [String], Double)] = [
            ("Peel", ["outside", "Arc"], 227.7935),
            ("Ring", ["closes back"], 427.8249),
            ("Halved", ["Angle is 180°"], 28.2743),
        ]
        for (name, words, volume) in expected {
            let stood = try feature(name, in: contents)
            #expect(stood.kindTitle == "STEP Import", "\(name) is a \(stood.kindTitle)")
            let entry = try #require(imported.report.first { $0.object == name })
            guard case let .approximated(why) = entry.outcome else {
                Issue.record("\(name) is \(entry.outcome)")
                continue
            }
            #expect(words.allSatisfy(why.contains) && why.contains("stands in"), "\(name): \(why)")
            let info = try #require(evaluation.states[stood.id]?.infoInBody, "\(name) is not built")
            #expect(abs(info.volume - volume) < 1e-3, "\(name) measures \(info.volume)")
        }
        // A MultiTransform's transformations are said by it, not on their own.
        #expect(!imported.report.contains { ["Across", "Along", "Out", "Round", "Step", "Scale"].contains($0.object) })
    }

    /// With another feature's shape stored for the riser, the face Reach
    /// goes up to is elsewhere: one not on the solid built here is not
    /// guessed at, and one that is makes a pad that does not measure as
    /// FreeCAD's. Either way it stands as FreeCAD stored it.
    @Test(arguments: [
        ("Sleeve.Shape.brp", "of Riser is not where FreeCAD had it"),
        ("Block.Shape.brp", "144.0000 mm³ where FreeCAD's has 216.0000 mm³"),
    ])
    func aPadUpToAFaceNotFoundStandsAsItsStoredShape(stored: String, said: String) throws {
        let archive = try ZipArchive(data: try fixture("PartDesign.FCStd"))
        let xml = try #require(try archive.contents(ofEntryNamed: "Document.xml"))
        let imported = try FCStdImport(documentXML: xml) { file in
            (try? archive.contents(ofEntryNamed: file == "Riser.Shape.brp" ? stored : file)) ?? nil
        }
        #expect(try feature("Reach", in: imported.contents).kindTitle == "STEP Import")
        let entry = try #require(imported.report.first { $0.object == "Reach" })
        guard case let .approximated(why) = entry.outcome else {
            Issue.record("Reach is \(entry.outcome)")
            return
        }
        #expect(why.contains(said), "\(why)")
    }
}

@Suite struct SketchFillTests {
    /// The area of a mesh's triangles.
    private func area(_ mesh: DimensionalMesh) -> Double {
        var total = 0.0
        for triangle in stride(from: 0, to: mesh.indices.count, by: 3) {
            let a = SIMD3<Double>(mesh.vertices[Int(mesh.indices[triangle])].position)
            let b = SIMD3<Double>(mesh.vertices[Int(mesh.indices[triangle + 1])].position)
            let c = SIMD3<Double>(mesh.vertices[Int(mesh.indices[triangle + 2])].position)
            total += simd_length(simd_cross(b - a, c - a)) / 2
        }
        return total
    }

    @Test func whatASketchClosesIsFilled() throws {
        let contents = try DocumentContents(script: """
        s = sketch(on = offsetPlane(XY, offset = 8)) {
          a = line(start = [10, 10], end = [40, 10])
          b = line(start = [40, 10], end = [40, 30])
          c = line(start = [40, 30], end = [10, 30])
          d = line(start = [10, 30], end = [10, 10])
          h = circle(center = [25, 20], radius = 5)
          loose = line(start = [45, 5], end = [55, 35])
          tail = line(start = [40, 30], end = [50, 40])
        }
        """)
        guard case let .sketch(sketch) = contents.features[0].kind else {
            Issue.record("not a sketch")
            return
        }
        let mesh = Evaluator.wire(sketch)
        // The rectangle less the hole; the loose line and the tail bound
        // nothing. The circle is drawn as a polygon, so a little under.
        let expected = 30.0 * 20 - Double.pi * 25
        #expect(abs(area(mesh) - expected) < 1.5)
        #expect(area(mesh) > expected)
        // Every line is still drawn.
        #expect(Set(mesh.edgeIDs).count == 7)
        // The fill lies just off the plane, on the side the sketch faces.
        let lifted = mesh.indices.map { mesh.vertices[Int($0)].position.z }
        #expect(lifted.allSatisfy { $0 > 8 && $0 < 8.1 })
    }

    @Test func anOpenSketchHasNoFill() throws {
        let contents = try DocumentContents(script: """
        s = sketch(on = XY) {
          a = line(start = [0, 0], end = [10, 0])
          b = line(start = [10, 0], end = [10, 10])
          c = line(start = [10, 10], end = [0, 10])
        }
        """)
        guard case let .sketch(sketch) = contents.features[0].kind else {
            Issue.record("not a sketch")
            return
        }
        let mesh = Evaluator.wire(sketch)
        #expect(mesh.indices.isEmpty)
        #expect(mesh.edgeCount == 3)
    }

    @Test func aSketchIsDrawnAsOne() async throws {
        let contents = try DocumentContents(script: """
        s = sketch(on = XY) {
          c = circle(center = [0, 0], radius = 5)
        }
        """)
        let evaluation = await Evaluator().evaluate(contents)
        let part = try #require(evaluation.model.parts.first)
        #expect(part.isSketch)
        // Something to click: a ray down through the middle strikes it.
        let hit = evaluation.model.firstPart(hitBy: DimensionalRay(origin: SIMD3(1, 1, 50), direction: SIMD3(0, 0, -1)))
        #expect(hit?.id == part.id)
    }
}

@Suite struct SectionTests {
    private func box() -> DocumentContents {
        var contents = DocumentContents()
        contents.add(.box(.cornered), named: "Box")
        return contents
    }

    /// Twice the area of a mesh's triangles, summed.
    private func area(_ mesh: DimensionalMesh) -> Float {
        var total: Float = 0
        for i in stride(from: 0, to: mesh.indices.count - 2, by: 3) {
            let a = mesh.vertices[Int(mesh.indices[i])].position
            let b = mesh.vertices[Int(mesh.indices[i + 1])].position
            let c = mesh.vertices[Int(mesh.indices[i + 2])].position
            total += simd_length(simd_cross(b - a, c - a)) / 2
        }
        return total
    }

    @Test func aSectionDrawsOneSideAndTheCut() async throws {
        let contents = box()
        let evaluator = Evaluator()
        let whole = await evaluator.evaluate(contents)
        let cut = await evaluator.evaluate(contents, section: SectionPlane(axis: .x, position: 4))
        #expect(cut.model.warnings.isEmpty)
        #expect(cut.rebuilt == 0)
        #expect(cut.model.parts.count == 2)

        let id = contents.features[0].id
        let solid = try #require(cut.model.parts.first { $0.id == cut.partID(of: id) })
        let cap = try #require(cut.model.parts.first { $0.id != solid.id })
        #expect(cut.featureIDs[cap.id] == id)
        #expect(cap.isSectionCap)
        #expect(cap.object.color != solid.object.color)
        #expect(cap.mesh.vertices.allSatisfy { abs($0.position.x - 4) < 1e-3 })
        #expect(solid.mesh.vertices.allSatisfy { $0.position.x < 4 + 1e-3 })
        // The cut is the box's whole cross-section, and what is left of its
        // faces is the two ends, one of them now the cut, and four shortened sides.
        #expect(abs(area(cap.mesh) - 100) < 1e-2)
        #expect(abs(area(solid.mesh) - (100 + 4 * 40)) < 0.1)
        // Its outline is drawn, but is not an edge that can be picked.
        #expect(!cap.mesh.edgeIndices.isEmpty)
        #expect(cap.mesh.edgeIDs.isEmpty)
        #expect(cap.mesh.vertices.allSatisfy { $0.faceID == 0 })
        #expect(solid.revision != whole.model.parts[0].revision)

        // The solid itself is whole: its volume, its faces' numbers and
        // names, and the box the camera frames.
        #expect(cut.states[id]?.infoInBody?.volume == whole.states[id]?.infoInBody?.volume)
        #expect(cut.states[id]?.topology == whole.states[id]?.topology)
        #expect(Set(solid.mesh.vertices.map(\.faceID)).isSubset(of: Set(whole.model.parts[0].mesh.vertices.map(\.faceID))))
        #expect(abs(cut.model.bounds.max.x - 10) < 1e-4)

        let flipped = await evaluator.evaluate(contents, section: SectionPlane(axis: .x, position: 4, isFlipped: true))
        let other = try #require(flipped.model.parts.first { $0.id == flipped.partID(of: id) })
        #expect(other.mesh.vertices.allSatisfy { $0.position.x > 4 - 1e-3 })
        #expect(abs(area(other.mesh) - (100 + 4 * 60)) < 0.1)
    }

    @Test func aCutThroughAHoleLeavesTheHoleOpen() async throws {
        let (contents, _, _, cut) = plateWithBore()
        let evaluator = Evaluator()
        // Through the middle of the bore, lengthwise and across.
        for section in [SectionPlane(axis: .y, position: 20), SectionPlane(axis: .x, position: 30)] {
            let evaluation = await evaluator.evaluate(contents, section: section)
            let cap = try #require(evaluation.model.parts.first { $0.isSectionCap })
            let across: Float = section.axis == .y ? 60 : 40
            #expect(abs(area(cap.mesh) - (across - 12) * 8) < 0.5, "\(section.axis)")
        }
        // Level with the plate, the cut is the plate's outline less the bore's circle.
        let level = await evaluator.evaluate(contents, section: SectionPlane(axis: .z, position: 3))
        let cap = try #require(level.model.parts.first { $0.isSectionCap })
        #expect(abs(area(cap.mesh) - (2400 - .pi * 36)) < 1)
        #expect(level.featureIDs[cap.id] == cut.id)
    }

    @Test func aPlaneOnAFaceLeavesTheFaceAlone() async throws {
        // At a round number, where faces are: the bored plate's top.
        let (contents, _, _, _) = plateWithBore()
        let evaluation = await Evaluator().evaluate(contents, section: SectionPlane(axis: .z, position: 8))
        #expect(evaluation.model.parts.count == 1)
        #expect(!evaluation.model.parts[0].isSectionCap)
    }

    @Test func anOutlineIsFilledBetweenItsLoops() {
        func loop(_ points: [SIMD2<Double>]) -> [(SIMD2<Double>, SIMD2<Double>)] {
            points.indices.map { (points[$0], points[($0 + 1) % points.count]) }
        }
        func area(_ quads: [[SIMD2<Double>]]) -> Double {
            var total = 0.0
            for quad in quads {
                var twice = 0.0
                for i in 0..<4 {
                    let p = quad[i], q = quad[(i + 1) % 4]
                    twice += p.x * q.y - q.x * p.y
                }
                total += abs(twice) / 2
            }
            return total
        }
        let square = loop([SIMD2(0, 0), SIMD2(10, 0), SIMD2(10, 10), SIMD2(0, 10)])
        let hole = loop([SIMD2(3, 3), SIMD2(5, 7), SIMD2(7, 3)])
        let island = loop([SIMD2(20, 2), SIMD2(24, 2), SIMD2(22, 6)])
        #expect(abs(area(MeshSection.fill(square)) - 100) < 1e-9)
        // In any order, with a hole, and with a second piece beside it.
        #expect(abs(area(MeshSection.fill((square + hole + island).shuffled())) - (100 - 8 + 8)) < 1e-9)
        #expect(abs(area(MeshSection.fill(square + hole)) - 92) < 1e-9)
        #expect(MeshSection.fill([]).isEmpty)
    }

    @Test func facesAndEdgesAreFoundAgainByName() async throws {
        // The plate before and after it is bored: the same faces, numbered
        // as each solid numbers them.
        let (contents, plate, _, cut) = plateWithBore()
        var unbored = contents
        unbored.features.removeAll { $0.id == cut.id }
        let before = try #require(await Evaluator().evaluate(unbored).states[plate.id]?.topology)
        let after = try #require(await Evaluator().evaluate(contents).states[cut.id]?.topology)
        func face(_ name: String, in topology: SolidTopology) throws -> Int {
            try #require(topology.faces.firstIndex { $0.names.contains(name) }) + 1
        }

        let side = try face("Plate.u_min", in: before)
        #expect(before.translate(.face(side), to: after) == [.face(try face("Plate.u_min", in: after))])
        #expect(SolidTopology().translate(.face(1), to: after).isEmpty)

        let edge = try #require(before.edges.firstIndex { edge in
            Set(edge.faces.flatMap { before.names(ofFace: $0) }) == ["Plate.u_min", "Plate.v_min"]
        }) + 1
        let found = before.translate(.edge(edge), to: after)
        #expect(found.count == 1)
        if case let .edge(number)? = found.first {
            #expect(after.edgeReference(number) == before.edgeReference(edge))
        }
        #expect(after.translate(found[0], to: before) == [.edge(edge)])
    }

    @Test func aPickWithNoNameIsSaidToBeUnusable() async throws {
        let contents = box()
        let plate = try #require(contents.features.last)
        let topology = try #require(await Evaluator().evaluate(contents).states[plate.id]?.topology)
        // Every face and edge of a box has names to go by.
        for number in 1...topology.faces.count { #expect(topology.unusable(.face(number)) == nil) }
        for number in 1...topology.edges.count { #expect(topology.unusable(.edge(number)) == nil) }

        // As an import with no names is: nothing can be referred to.
        var bare = topology
        bare.faces = bare.faces.map { _ in SolidTopology.Face(names: []) }
        #expect(bare.unusable(.face(1))?.contains("Face 1 has no name") == true)
        #expect(bare.unusable(.edge(1))?.contains("between faces with no names") == true)
        // One face with no name: it, and the edges round it, and no others.
        var one = topology
        one.faces[0].names = []
        #expect(one.unusable(.face(1)) != nil && one.unusable(.face(2)) == nil)
        for (index, edge) in one.edges.enumerated() {
            #expect((one.unusable(.edge(index + 1)) != nil) == edge.faces.contains(1))
        }
        // A seam joins a face to itself.
        var seamed = topology
        seamed.edges[0].faces = [1, 1]
        #expect(seamed.unusable(.edge(1))?.contains("seam") == true)
        // What is said is said of just what `edgeReference` gives nothing for.
        for candidate in [topology, bare, one, seamed] {
            for number in 0...candidate.edges.count + 1 {
                #expect((candidate.unusable(.edge(number)) == nil) == (candidate.edgeReference(number) != nil))
            }
        }
    }

    @Test func aPlaneThatMissesLeavesAllOrNothing() async throws {
        let contents = box()
        let evaluator = Evaluator()
        let whole = await evaluator.evaluate(contents)
        let beyond = await evaluator.evaluate(contents, section: SectionPlane(axis: .z, position: 25))
        #expect(beyond.model.parts.count == 1)
        #expect(beyond.model.parts[0].revision == whole.model.parts[0].revision)
        let before = await evaluator.evaluate(contents, section: SectionPlane(axis: .z, position: -5))
        #expect(before.model.parts.isEmpty)
        #expect(!before.model.bounds.isEmpty)
        let back = await evaluator.evaluate(contents)
        #expect(back.model.parts.count == 1)
    }
}

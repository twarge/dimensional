// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import Testing
@testable import DimensionalCore

/// Named values: Calcium text that says `peg diameter = 5 mm`, and the
/// numbers of features and sketches that are worked out from it.
@Suite struct ValuesTests {
    static let values = """
    # Fit

    The peg slides in the plate.

        peg diameter  = 5 mm
        clearance     = 0.1 mm
        hole diameter = peg diameter + 2 clearance =>
        peg length    = 3 peg diameter
    """

    /// A peg, and a plate with a hole for it: the peg's radius and height
    /// and the hole's diameter each kept as a calculation.
    static let model = """
    @cadmium(version = 1)
    @settings(defaultLengthUnit = mm)

    Peg = cylinder(radius = var 1 <= peg diameter / 2, height = var 1 <= peg length, position = [0, 0, 0.5])

    Hole = sketch(on = XY) {
      rim = circle(center = [20, 0], radius = 1)
      edge = circle(center = [20, 0], radius = 8)
      diameter(rim, var 2 <= hole diameter)
      diameter(edge, 16)
    }
    Plate = extrude(Hole, length = 4)
    """

    private func fit(values: String = ValuesTests.values) throws -> DocumentContents {
        try DocumentPackage(files: [
            DocumentPackage.modelFile: Data(Self.model.utf8),
            DocumentPackage.valuesFile: Data(values.utf8),
        ]).contents()
    }

    private func cylinder(_ contents: DocumentContents) throws -> Feature.Cylinder {
        guard case let .cylinder(cylinder) = try #require(contents.features.first { $0.name == "Peg" }).kind else {
            throw KernelError("Peg is not a cylinder")
        }
        return cylinder
    }

    private func sketch(_ contents: DocumentContents) throws -> Feature.Sketch {
        guard case let .sketch(sketch) = try #require(contents.features.first { $0.name == "Hole" }).kind else {
            throw KernelError("Hole is not a sketch")
        }
        return sketch
    }

    // MARK: Following

    /// The values file is read with the model, and the numbers the model
    /// kept give way to what its calculations come to.
    @Test func numbersFollowTheValuesOnOpening() throws {
        let contents = try fit()
        let peg = try cylinder(contents)
        #expect(abs(peg.radius - 2.5) < 1e-9)
        #expect(abs(peg.height - 15) < 1e-9)
        let hole = try sketch(contents)
        #expect(abs(hole.constraints[0].value - 5.2) < 1e-9)
        // The sketch was solved for it, and the other circle left alone.
        #expect(abs(hole.geometry[0].radius - 2.6) < 1e-6)
        #expect(abs(hole.geometry[1].radius - 8) < 1e-6)
        #expect(!contents.valueReport().hasProblems)
    }

    @Test func changingAValueChangesWhatIsWorkedOutFromIt() throws {
        var contents = try fit()
        contents.values = contents.values.replacingOccurrences(of: "clearance     = 0.1 mm", with: "clearance     = 0.25 mm")
        let report = contents.resolveValues()
        #expect(!report.hasProblems)
        // The hole follows the clearance; the peg does not depend on it.
        #expect(abs(try sketch(contents).geometry[0].radius - 2.75) < 1e-6)
        #expect(abs(try cylinder(contents).radius - 2.5) < 1e-9)

        contents.values = contents.values.replacingOccurrences(of: "= 5 mm", with: "= 0.25 in")
        contents.resolveValues()
        #expect(abs(try cylinder(contents).radius - 3.175) < 1e-9)
        #expect(abs(try cylinder(contents).height - 19.05) < 1e-9)
        #expect(abs(try sketch(contents).geometry[0].radius - 3.425) < 1e-6)
    }

    /// Only what a value reaches is built again, and a drawing of it is
    /// drawn again to the new size.
    @Test func onlyWhatAValueReachesIsRebuiltAndItsDrawingFollows() async throws {
        var contents = try fit()
        let evaluator = Evaluator()
        let first = await evaluator.evaluate(contents)
        #expect(first.states.values.allSatisfy { $0.error == nil })
        let peg = try #require(contents.features.first { $0.name == "Peg" })
        let plate = try #require(contents.features.first { $0.name == "Plate" })
        let drawing = contents.addDrawing(of: [peg.id], projections: [.front, .top], extents: SIMD3(5, 5, 15))
        let front = try #require(drawing.view(showing: .front))
        let before = DrawingGeometry.build(
            drawing, sources: await evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents)
        )
        #expect(abs((before.views[front.id]?.high.x ?? 0) - 2.5) < 1e-6)
        let pegBefore = await evaluator.drawingSources([peg.id], in: contents)[0].revision
        let plateBefore = await evaluator.drawingSources([plate.id], in: contents)[0].revision

        // The clearance reaches the plate and not the peg.
        contents.values = contents.values.replacingOccurrences(of: "= 0.1 mm", with: "= 0.3 mm")
        contents.resolveValues()
        let second = await evaluator.evaluate(contents)
        #expect(second.rebuilt == 2)
        #expect(await evaluator.drawingSources([peg.id], in: contents)[0].revision == pegBefore)
        #expect(await evaluator.drawingSources([plate.id], in: contents)[0].revision != plateBefore)

        // The diameter reaches both, and the peg's drawing.
        contents.values = contents.values.replacingOccurrences(of: "= 5 mm", with: "= 8 mm")
        contents.resolveValues()
        _ = await evaluator.evaluate(contents)
        #expect(await evaluator.drawingSources([peg.id], in: contents)[0].revision != pegBefore)
        let after = DrawingGeometry.build(
            drawing, sources: await evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents),
            reusing: before
        )
        #expect(abs((after.views[front.id]?.high.x ?? 0) - 4) < 1e-6)
        // Its height on the sheet is the peg's new length.
        let tall = (after.views[front.id]?.high.y ?? 0) - (after.views[front.id]?.low.y ?? 0)
        #expect(abs(tall - 24) < 1e-6)
    }

    // MARK: What cannot be

    @Test func aNumberThatCannotBeWorkedOutStaysAndSaysWhy() throws {
        var contents = try fit()
        let peg = try #require(contents.features.first { $0.name == "Peg" })
        // The name is gone.
        contents.values = contents.values.replacingOccurrences(of: "peg length ", with: "pin length ")
        var report = contents.resolveValues()
        #expect(abs(try cylinder(contents).height - 15) < 1e-9)
        #expect(report.problem(.number(feature: peg.id, key: "height")) == "There is no value named peg length.")
        #expect(report.problem(.number(feature: peg.id, key: "radius")) == nil)
        #expect(report.problem(of: peg.id) != nil)

        // A length given an angle.
        contents.values = Self.values.replacingOccurrences(of: "= 3 peg diameter", with: "= 30 deg")
        report = contents.resolveValues()
        #expect(abs(try cylinder(contents).height - 15) < 1e-9)
        #expect(report.problem(.number(feature: peg.id, key: "height"))?.hasPrefix("Cannot convert") == true)

        // A value worked out from itself.
        contents.values = Self.values.replacingOccurrences(of: "= 3 peg diameter", with: "= peg length + 1 mm")
        report = contents.resolveValues()
        #expect(report.problem(.number(feature: peg.id, key: "height")) == "Peg length is worked out from itself.")
        let scope = try #require(report.scopes[.document])
        #expect(scope.names.first { $0.name == "peg length" }?.error == "peg length is worked out from itself.")
        #expect(scope.hasProblems)

        // Put right, it follows again.
        contents.values = Self.values.replacingOccurrences(of: "= 3 peg diameter", with: "= 4 peg diameter")
        report = contents.resolveValues()
        #expect(abs(try cylinder(contents).height - 20) < 1e-9)
        #expect(!report.hasProblems)
    }

    @Test func aSketchThatCannotReachADimensionKeepsItsOwn() throws {
        var contents = try fit()
        let hole = try #require(contents.features.first { $0.name == "Hole" })
        // A diameter of less than nothing.
        contents.values = contents.values.replacingOccurrences(of: "= 5 mm", with: "= -9 mm")
        let report = contents.resolveValues()
        #expect(abs(try sketch(contents).constraints[0].value - 5.2) < 1e-9)
        #expect(abs(try sketch(contents).geometry[0].radius - 2.6) < 1e-6)
        let problem = try #require(report.problem(.dimension(sketch: hole.id, constraint: 0)))
        #expect(problem.contains("cannot be solved"))
    }

    @Test func namesThatMisleadAreSaid() throws {
        var contents = try fit()
        contents.values += "\n    m = 3\n    plug in depth = 4 mm\n    wide = peg diamter * 2\n"
        let scope = try #require(contents.resolveValues().scopes[.document])
        #expect(scope.names.first { $0.name == "m" }?.shadows == "unit")
        #expect(scope.names.first { $0.name == "wide" }?.error == "There is no value named peg diamter.")
        #expect(scope.problems.contains { $0.message.contains("the word in") })
        #expect(scope.notes.filter(\.isProblem).count == 3)
        // What it answers after its `=>`, and what a calculation comes to.
        #expect(scope.answers.first?.text == "5.2 mm")
        #expect(scope.notes.contains { $0.text == "15 mm" && !$0.isProblem })
    }

    @Test func whatIsWorkedOutFromAValueIsKnown() throws {
        let contents = try fit()
        let report = contents.valueReport()
        let peg = try #require(contents.features.first { $0.name == "Peg" })
        let hole = try #require(contents.features.first { $0.name == "Hole" })
        #expect(Set(report.users(of: "clearance", in: .document)) == [.dimension(sketch: hole.id, constraint: 0)])
        #expect(Set(report.users(of: "peg diameter", in: .document)) == [
            .dimension(sketch: hole.id, constraint: 0),
            .number(feature: peg.id, key: "height"), .number(feature: peg.id, key: "radius"),
        ])
    }

    // MARK: Edits

    /// A number set some other way than through its calculation — dragged,
    /// say — keeps the number and lets the calculation go.
    @Test func aNumberSetDirectlyLeavesItsCalculationBehind() throws {
        let before = try fit()
        var contents = before
        let index = try #require(contents.features.firstIndex { $0.name == "Peg" })
        contents.features[index].setNumber("height", to: 22)
        contents.resolveValues(since: before)
        #expect(abs(try cylinder(contents).height - 22) < 1e-9)
        #expect(contents.features[index].formulas == ["radius": "peg diameter / 2"])

        // A calculation given with its number is kept.
        var typed = before
        typed.features[index].setNumber("height", to: 10)
        typed.features[index].formulas["height"] = "2 peg diameter"
        typed.resolveValues(since: before)
        #expect(typed.features[index].formulas["height"] == "2 peg diameter")
        #expect(abs(try cylinder(typed).height - 10) < 1e-9)
    }

    @Test func aFeaturesNumbersAreSetByName() throws {
        var box = Feature(name: "B", kind: .box(Feature.Box()))
        #expect(box.numbers.map(\.key).prefix(3) == ["length", "width", "height"])
        let set = [
            box.setNumber("placementPositionY", to: 7), box.setNumber("placementAngle", to: 30),
            box.setNumber("width", to: 3), box.setNumber("radius", to: 3),
        ]
        #expect(set == [true, true, true, false])
        guard case let .box(made) = box.kind else { return }
        #expect(made.width == 3 && made.placement.position == SIMD3(0, 7, 0) && made.placement.angle == 30)
        #expect(box.number("placementAngle")?.unit == "°")
    }

    // MARK: The file

    @Test func theValuesAreAFileOfThePackageKeptAsWritten() throws {
        let contents = try fit()
        let package = DocumentPackage(contents)
        #expect(package.files[DocumentPackage.valuesFile] == Data(Self.values.utf8))
        let model = String(decoding: try #require(package.files[DocumentPackage.modelFile]), as: UTF8.self)
        #expect(model.contains("@cadmium(version = \(Cadmium.version))"))
        // Each number with what it follows written after it.
        #expect(model.contains("radius = var 2.5 <= peg diameter / 2, height = var 15 <= peg length"))
        #expect(!model.contains("values"))
        let again = try package.contents()
        #expect(again.script == contents.script)
        #expect(again.values == contents.values)
        // Without values there is no file.
        #expect(DocumentPackage(DocumentContents()).files[DocumentPackage.valuesFile] == nil)
    }

    @Test func aDocumentInOneFileCarriesItsValues() throws {
        let contents = try fit()
        let text = contents.script
        #expect(text.contains("@settings(defaultLengthUnit = mm)\n\nvalues {\n  # Fit\n"))
        let again = try DocumentContents(script: text)
        #expect(again.values == Self.values)
        #expect(again.script == contents.script)
        #expect(again.values == contents.values)
        #expect(again.script == text)
    }

    /// The values edited outside, in Calcium or any editor: the model opens
    /// to them.
    @Test func valuesEditedOutsideAreFollowedOnOpening() throws {
        var package = DocumentPackage(try fit())
        package.files[DocumentPackage.valuesFile] = Data(Self.values.replacingOccurrences(of: "= 5 mm", with: "= 6 mm").utf8)
        let contents = try package.contents()
        #expect(abs(try cylinder(contents).radius - 3) < 1e-9)
        #expect(abs(try sketch(contents).geometry[0].radius - 3.1) < 1e-6)
    }

    // MARK: Parts

    /// The fit again, with a second peg and plate in a part of their own.
    static let assembly = model + """

    Fixture = part(position = [60, 0, 0], values = "Values/Fixture.calcium") {
      BigPeg = cylinder(radius = var 1 <= peg diameter / 2, height = var 1 <= peg length, position = [0, 0, 0.5])
      BigHole = sketch(on = XY) {
        rim = circle(center = [20, 0], radius = 1)
        edge = circle(center = [20, 0], radius = 12)
        diameter(rim, var 2 <= hole diameter)
        diameter(edge, 24)
      }
      Inner = part(values = "Values/Inner.calcium") {
        Pin = cylinder(radius = var 1 <= hole diameter / 2, height = var 1 <= pin length, position = [0, 0, 0.5])
      }
    }
    BigPlate = extrude(Fixture.BigHole, length = 4)
    """

    private func assembly(fixture: String = "peg diameter = 8 mm\n", inner: String = "clearance = 0.5 mm\npin length = 2 peg diameter\n")
        throws -> DocumentContents {
        try DocumentPackage(files: [
            DocumentPackage.modelFile: Data(Self.assembly.utf8),
            DocumentPackage.valuesFile: Data(Self.values.utf8),
            "Values/Fixture.calcium": Data(fixture.utf8),
            "Values/Inner.calcium": Data(inner.utf8),
        ]).contents()
    }

    private func radius(_ name: String, in contents: DocumentContents) throws -> Double {
        switch try #require(contents.features.first { $0.name == name }).kind {
        case let .cylinder(cylinder): return cylinder.radius
        case let .sketch(sketch): return sketch.geometry[0].radius
        default: throw KernelError("\(name) has no radius")
        }
    }

    private func id(_ name: String, in contents: DocumentContents) throws -> UUID {
        try #require(contents.features.first { $0.name == name }).id
    }

    /// A part's values are seen first by what is in it; what the document
    /// works out from a name the part defines again follows the part's
    /// there, and the document's own are as they were.
    @Test func aPartsValuesOverrideTheDocumentsForWhatIsInIt() throws {
        let contents = try assembly()
        #expect(abs(try radius("Peg", in: contents) - 2.5) < 1e-9)
        #expect(abs(try radius("Hole", in: contents) - 2.6) < 1e-6)
        // In the part the peg is 8, and so the hole the document works
        // out from it is 8.2 and the length three times 8.
        #expect(abs(try radius("BigPeg", in: contents) - 4) < 1e-9)
        #expect(abs(try radius("BigHole", in: contents) - 4.1) < 1e-6)
        guard case let .cylinder(big) = try #require(contents.features.first { $0.name == "BigPeg" }).kind else { return }
        #expect(abs(big.height - 24) < 1e-9)
        // A part in the part: its clearance, the outer part's peg.
        #expect(abs(try radius("Pin", in: contents) - 4.5) < 1e-9)
        guard case let .cylinder(pin) = try #require(contents.features.first { $0.name == "Pin" }).kind else { return }
        #expect(abs(pin.height - 16) < 1e-9)

        let report = contents.valueReport()
        #expect(!report.hasProblems)
        let fixture = ValueScope.part(try id("Fixture", in: contents)), inner = ValueScope.part(try id("Inner", in: contents))
        #expect(report.parents == [fixture: .document, inner: fixture])
        #expect(report.scopes[fixture]?.names.first?.shadows == "outer")
        #expect(report.scopes[inner]?.inherited.first { $0.name == "hole diameter" }?.value == "9 mm")
        #expect(contents.valueScope(of: try id("Pin", in: contents)) == inner)
        // The part's own numbers, where it stands, are in the scope around it.
        #expect(contents.valueScope(of: try id("Inner", in: contents)) == fixture)
        #expect(contents.valuesInScope(of: try id("Pin", in: contents), in: report).map(\.name)
            == ["clearance", "pin length", "peg diameter", "hole diameter", "peg length"])
    }

    /// A body in a part, each with values of its own, a body with none, and
    /// a solid in the part in no body: in one file, the body's values are a
    /// block first in its braces.
    static let bodies = """
    @cadmium(version = 1)
    @settings(defaultLengthUnit = mm)

    values {
      wall = 2 mm
      rim = 3 wall
    }

    Fixture = part() {
      values {
        wall = 4 mm
      }

      Lid = body() {
        values {
          wall = 6 mm
        }

        lid = box(length = 40, width = 40, height = var 1 <= wall, position = [20, 20, 0.5])
        mark = sketch(on = XY) {
          ring = circle(center = [20, 20], radius = 1)
          diameter(ring, var 2 <= rim)
        }
        boss = extrude(mark, length = var 1 <= wall)
      }

      Base = body() {
        base = box(length = 40, width = 40, height = var 1 <= wall, position = [20, 20, 0.5])
      }

      stud = box(length = 4, width = 4, height = var 9 <= wall, position = [2, 2, 4.5])
    }

    loose = box(length = 5, width = 5, height = var 1 <= wall, position = [2.5, 2.5, 0.5])
    """

    private func number(_ name: String, _ key: String, in contents: DocumentContents) throws -> Double {
        let feature = try #require(contents.features.first { $0.name == name })
        return try #require(feature.numbers.first { $0.key == key }).value
    }

    /// A body's values are seen first by what is built in it, its sketches
    /// too, then its part's and the document's; what the document works
    /// out from a name the body defines again follows the body's there.
    @Test func aBodysValuesAreSeenFirstByWhatIsBuiltInIt() throws {
        var contents = try DocumentContents(script: Self.bodies)
        #expect(!contents.resolveValues().hasProblems)
        let lid = try id("lid", in: contents), fixture = try id("Fixture", in: contents)
        let mark = try id("mark", in: contents), stud = try id("stud", in: contents), base = try id("base", in: contents)
        let body = ValueScope.body(lid), part = ValueScope.part(fixture)
        #expect(contents.features.first { $0.id == lid }?.bodyValues != nil)
        #expect(abs(try number("lid", "height", in: contents) - 6) < 1e-9)
        #expect(abs(try number("boss", "length", in: contents) - 6) < 1e-9)
        // The document's rim, three walls, of the body's wall.
        #expect(abs(try radius("mark", in: contents) - 9) < 1e-6)
        #expect(abs(try number("base", "height", in: contents) - 4) < 1e-9)
        #expect(abs(try number("loose", "height", in: contents) - 2) < 1e-9)

        let report = contents.valueReport()
        #expect(report.parents == [body: part, part: .document])
        #expect(contents.valueScope(of: lid) == body && contents.valueScope(of: mark) == body)
        #expect(contents.valueScope(of: stud) == part)
        #expect(contents.valueScopeTitles.contains { $0.scope == body && $0.title == "Lid" })
        #expect(contents.valueScopeTitles.contains { $0.scope == .body(base) && $0.title == "Base" })

        // Written back as it was read, the values first in the body's braces.
        let text = contents.script
        #expect(text.contains("  Lid = body() {\n    values {\n      wall = 6 mm\n"), "\(text)")
        let again = try DocumentContents(script: text)
        #expect(again.script == text)
        #expect(again.values(in: .body(try id("lid", in: again))) == contents.values(in: body))
        let package = DocumentPackage(contents)
        #expect(try package.contents().script == contents.inPartOrder().script)

        // Given values, a body with none has them; and one whose values are
        // taken away sees its part's again.
        contents.setValues("wall = 1 mm\n", in: .body(base))
        contents.setValues("", in: body)
        #expect(contents.features.first { $0.id == lid }?.bodyValues == nil)
        #expect(!contents.resolveValues().hasProblems)
        #expect(abs(try number("lid", "height", in: contents) - 4) < 1e-9)
        #expect(abs(try number("base", "height", in: contents) - 1) < 1e-9)
        #expect(abs(try number("stud", "height", in: contents) - 4) < 1e-9)
        #expect(try DocumentContents(script: contents.script).script == contents.script)
    }

    @Test func aBodysValuesAreWrittenOnceInItsBracesAndSayNoOf() throws {
        let twice = Self.bodies.replacingOccurrences(
            of: "      wall = 6 mm\n    }\n", with: "      wall = 6 mm\n    }\n    values {\n      rim = 1 mm\n    }\n"
        )
        #expect(twice != Self.bodies)
        #expect(throws: ScriptError.self) { try DocumentContents(script: twice) }
        let saysOf = Self.bodies.replacingOccurrences(of: "    values {\n      wall = 6 mm", with: "    values(of = Fixture) {\n      wall = 6 mm")
        #expect(saysOf != Self.bodies)
        #expect(throws: ScriptError.self) { try DocumentContents(script: saysOf) }
    }

    /// Renaming a value the body defines again renames it in the body's
    /// text and in what is built in it, as in the scopes around.
    @Test func renamingAValueReachesIntoABodysValues() throws {
        var contents = try DocumentContents(script: Self.bodies)
        contents.resolveValues()
        let body = ValueScope.body(try id("lid", in: contents))
        try contents.renameValue("wall", to: "thickness", in: body)
        #expect(contents.values(in: body).contains("thickness = 6 mm"))
        #expect(contents.features.first { $0.name == "lid" }?.formulas["height"] == "thickness")
        #expect(contents.values.contains("rim = 3 thickness"))
        #expect(!contents.resolveValues().hasProblems)
        #expect(abs(try number("lid", "height", in: contents) - 6) < 1e-9)
    }

    /// What is being typed into the panel, worked out as it is typed: the
    /// answers of its `=>` lines and where they are written, with the
    /// scopes around it as they are, and how each line is colored.
    @Test func valuesAsTypedAnswerWhereTheArrowIs() throws {
        let contents = try assembly()
        let typed = Self.values + "\n    peg diameter * 3 =>\n    clearance * 2 => 99 mm"
        let scope = try #require(contents.values(asTyped: typed, in: .document))
        let lines = typed.components(separatedBy: "\n")
        let tripled = try #require(scope.answers.first { $0.line == lines.count - 2 })
        #expect(tripled.text == "15 mm")
        #expect(tripled.start == 23 && tripled.end == 23)
        // The answer Calcium wrote is what an editor writes over.
        let stale = try #require(scope.answers.first { $0.line == lines.count - 1 })
        #expect(stale.text == "0.2 mm" && stale.written == " 0.2 mm")
        #expect(stale.start == 20 && stale.end == 26)
        #expect(scope.tokens?.count == lines.count)
        #expect(scope.lines?.first?.kind == "heading")
        // Nothing was changed.
        #expect(contents.values == Self.values)

        // In a part, with the part's peg and the document's clearance.
        let fixture = ValueScope.part(try id("Fixture", in: contents))
        let inPart = try #require(contents.values(asTyped: "peg diameter = 8 mm\nhole diameter =>", in: fixture))
        #expect(inPart.answers.first?.text == "8.2 mm")
        // A part with no values yet, being given some.
        let inner = ValueScope.part(try id("Inner", in: contents))
        var bare = contents
        bare.setValues("", in: inner)
        #expect(bare.values(asTyped: "peg diameter * 2 =>", in: inner)?.answers.first?.text == "16 mm")
    }

    @Test func whatUsesAValueIsFoundAcrossParts() throws {
        let contents = try assembly()
        let report = contents.valueReport()
        let fixture = ValueScope.part(try id("Fixture", in: contents)), inner = ValueScope.part(try id("Inner", in: contents))
        let peg = try id("Peg", in: contents), hole = try id("Hole", in: contents)
        let bigPeg = try id("BigPeg", in: contents), bigHole = try id("BigHole", in: contents), pin = try id("Pin", in: contents)
        // The document's peg reaches only what is not in the part that has its own.
        #expect(Set(report.users(of: "peg diameter", in: .document)) == [
            .number(feature: peg, key: "radius"), .number(feature: peg, key: "height"), .dimension(sketch: hole, constraint: 0),
        ])
        #expect(Set(report.users(of: "peg diameter", in: fixture)) == [
            .number(feature: bigPeg, key: "radius"), .number(feature: bigPeg, key: "height"),
            .dimension(sketch: bigHole, constraint: 0), .number(feature: pin, key: "radius"), .number(feature: pin, key: "height"),
        ])
        // The document's clearance reaches the fixture's hole, and not the pin, which has its own.
        #expect(Set(report.users(of: "clearance", in: .document)) == [
            .dimension(sketch: hole, constraint: 0), .dimension(sketch: bigHole, constraint: 0),
        ])
        #expect(Set(report.users(of: "clearance", in: inner)) == [.number(feature: pin, key: "radius")])
    }

    @Test func changingAPartsValueRebuildsOnlyWhatIsInIt() async throws {
        var contents = try assembly()
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let fixture = try id("Fixture", in: contents)
        contents.setValues("peg diameter = 10 mm\n", in: .part(fixture))
        #expect(!contents.resolveValues().hasProblems)
        #expect(abs(try radius("BigPeg", in: contents) - 5) < 1e-9)
        #expect(abs(try radius("Pin", in: contents) - 5.5) < 1e-9)
        #expect(abs(try radius("Peg", in: contents) - 2.5) < 1e-9)
        // The big peg, its sketch and plate, and the pin: not the document's own.
        #expect(await evaluator.evaluate(contents).rebuilt == 4)

        // A value of the document's reaches into the parts that have not their own.
        contents.values = contents.values.replacingOccurrences(of: "= 0.1 mm", with: "= 0.2 mm")
        contents.resolveValues()
        #expect(abs(try radius("BigHole", in: contents) - 5.2) < 1e-6)
        #expect(abs(try radius("Pin", in: contents) - 5.5) < 1e-9)
    }

    @Test func aPartsValuesAreAFileNamedAfterIt() throws {
        var contents = try assembly()
        var package = DocumentPackage(contents)
        #expect(package.files["Values/Fixture.calcium"] == Data("peg diameter = 8 mm\n".utf8))
        #expect(package.files["Values/Inner.calcium"] != nil)
        let model = String(decoding: try #require(package.files["Parts/Fixture.cadmium"]), as: UTF8.self)
        #expect(model.contains("Fixture = part(position = [60, 0, 0], values = \"Values/Fixture.calcium\")"))
        // The parts' files are read first, and what is in no part after them.
        #expect(try package.contents().script == contents.inPartOrder().script)

        // In one file, a block in the part's braces: its lines as they are, the
        // empty one the newline the text ends with.
        let text = contents.script
        #expect(text.contains("Fixture = part(position = [60, 0, 0]) {\n  values {\n    peg diameter = 8 mm\n\n  }\n\n"))
        let again = try DocumentContents(script: text)
        #expect(again.script == text)
        #expect(again.values(in: .part(try id("Fixture", in: again))) == "peg diameter = 8 mm\n")

        // A part with no values has no file; one deleted leaves none.
        contents.setValues("", in: .part(try id("Inner", in: contents)))
        contents.resolveValues()
        #expect(DocumentPackage(contents).files["Values/Inner.calcium"] == nil)
        #expect(contents.valueReport().problem(.number(feature: try id("Pin", in: contents), key: "height")) == "There is no value named pin length.")
        contents.remove([try id("Fixture", in: contents)])
        package = DocumentPackage(contents)
        #expect(package.files.keys.filter { $0.hasPrefix("Values/") }.isEmpty)
        #expect(package.files[DocumentPackage.valuesFile] != nil)
    }

    /// A part taken away from round what is in it: values that override
    /// nothing go to the scope around, and everything follows as before;
    /// values that override cannot, so what used them keeps its numbers
    /// and lets its calculations go.
    @Test func dissolvingAPartHandsItsValuesOnWhereItCan() throws {
        var contents = try assembly()
        let before = contents
        contents.dissolve(try id("Inner", in: contents))
        contents.resolveValues(since: before)
        // Inner overrode the clearance: the pin keeps 4.5 and 16, on its own.
        #expect(abs(try radius("Pin", in: contents) - 4.5) < 1e-9)
        #expect(try #require(contents.features.first { $0.name == "Pin" }).formulas.isEmpty)
        #expect(!contents.valueReport().hasProblems)

        // Inner with only a name of its own: it goes to the fixture's.
        var plain = try assembly(inner: "pin length = 2 peg diameter\n")
        let fixture = try id("Fixture", in: plain)
        let was = plain
        plain.dissolve(try id("Inner", in: plain))
        plain.resolveValues(since: was)
        #expect(plain.values(in: .part(fixture)) == "peg diameter = 8 mm\n\n\npin length = 2 peg diameter\n")
        #expect(try #require(plain.features.first { $0.name == "Pin" }).formulas.count == 2)
        guard case let .cylinder(pin) = try #require(plain.features.first { $0.name == "Pin" }).kind else { return }
        #expect(abs(pin.height - 16) < 1e-9)
        #expect(!plain.valueReport().hasProblems)
    }

    /// What is moved into a part that has values follows them from then
    /// on, and what is taken out, the values outside.
    @Test func movingIntoAPartFollowsItsValues() throws {
        var contents = try assembly()
        let before = contents
        contents.move([try id("Peg", in: contents)], into: try id("Fixture", in: contents))
        contents.resolveValues(since: before)
        #expect(abs(try radius("Peg", in: contents) - 4) < 1e-9)
        let moved = contents
        contents.move([try id("Peg", in: contents)], into: nil)
        contents.resolveValues(since: moved)
        #expect(abs(try radius("Peg", in: contents) - 2.5) < 1e-9)
    }

    // MARK: Working with names

    /// A number dragged that is one plain value, whole: the value takes
    /// the number, in the unit it is written in, and what else is worked
    /// out from it follows.
    @Test func aNumberSetDirectlyIsWrittenBackToItsOneValue() throws {
        var contents = try DocumentContents(script: """
        @cadmium(version = 1)
        @settings(defaultLengthUnit = mm)

        values {
          wall = 0.2 in  # stock
          tilt = 30 deg
          tall = 3 wall
        }

        Box = box(length = var 5.08 <= wall, width = var 5.08 <= wall, height = var 15.24 <= tall, position = [0.929705, 3.469705, 7.62], angle = var 30 <= tilt)
        """)
        #expect(!contents.resolveValues().hasProblems)
        let before = contents
        contents.features[0].setNumber("length", to: 7.62)
        contents.features[0].setNumber("placementAngle", to: 45)
        let report = contents.resolveValues(since: before)
        #expect(!report.hasProblems)
        #expect(contents.values == "wall = 0.3 in  # stock\ntilt = 45 deg\ntall = 3 wall")
        #expect(contents.features[0].formulas.count == 4)
        // The width and the height follow the wall the length was dragged to.
        #expect(abs(try #require(contents.features[0].number("width")).value - 7.62) < 1e-9)
        #expect(abs(try #require(contents.features[0].number("height")).value - 22.86) < 1e-9)

        // One worked out from another has nowhere to be written: it is let go.
        let dragged = contents
        contents.features[0].setNumber("height", to: 30)
        contents.resolveValues(since: dragged)
        #expect(contents.features[0].formulas["height"] == nil)
        #expect(contents.values == dragged.values)
    }

    /// In a part, a drag writes to the scope that defines the name as the
    /// part sees it.
    @Test func aDragInAPartWritesToTheValueThePartSees() throws {
        var contents = try assembly(inner: "pin length = 20 mm\n")
        let fixture = try id("Fixture", in: contents), inner = try id("Inner", in: contents)
        let pin = try #require(contents.features.firstIndex { $0.name == "Pin" })
        let before = contents
        contents.features[pin].setNumber("height", to: 25)
        contents.resolveValues(since: before)
        #expect(contents.values(in: .part(inner)) == "pin length = 25 mm\n")
        #expect(contents.values(in: .part(fixture)) == before.values(in: .part(fixture)))
        #expect(contents.values == before.values)
    }

    @Test func aValueIsRenamedEverywhereItIsUsed() throws {
        var contents = try fit()
        try contents.renameValue("peg diameter", to: "pin  size", in: .document)
        #expect(contents.values.contains("    pin size      = 5 mm\n"))
        #expect(contents.values.contains("hole diameter = pin size + 2 clearance =>"))
        #expect(contents.values.contains("peg length    = 3 pin size"))
        #expect(contents.features[0].formulas == ["height": "peg length", "radius": "pin size / 2"])
        let before = contents
        #expect(!contents.resolveValues().hasProblems)
        #expect(contents.features == before.features)

        // A sketch's dimension too, and what a drawing says between braces.
        var sheet = Drawing(name: "Sheet", title: "Plate, hole {hole diameter}")
        sheet.sources = [contents.features[0].id]
        sheet.notes = [Drawing.Note(text: "{2 hole diameter} over {{all}}, {clearance}", position: .zero)]
        contents.drawings = [sheet]
        try contents.renameValue("hole diameter", to: "bore", in: .document)
        #expect(contents.drawings[0].title == "Plate, hole {bore}")
        #expect(contents.drawings[0].notes[0].text == "{2 bore} over {{all}}, {clearance}")
        guard case let .sketch(sketch) = contents.features[1].kind else { return }
        #expect(sketch.constraints[0].formula == "bore")
        #expect(!contents.resolveValues().hasProblems)

        // Not to a name that is taken, a unit, or no name; nothing changes.
        let kept = contents
        func refusal(_ new: String) -> String? {
            do { try contents.renameValue("bore", to: new, in: .document) } catch { return error.localizedDescription }
            return nil
        }
        #expect(refusal("clearance") == "The document already has a value named clearance.")
        #expect(refusal("mm") == "mm is a unit or a constant of Calcium's.")
        #expect(refusal("plug in depth") == "plug in depth cannot be the name of a value.")
        #expect(contents == kept)
    }

    /// A part's override is the same value as the one it overrides: both
    /// are renamed, and the fields inside and out.
    @Test func aValueAndWhatOverridesItAreRenamedTogether() throws {
        var contents = try assembly()
        let fixture = try id("Fixture", in: contents), inner = try id("Inner", in: contents)
        let before = contents
        try contents.renameValue("peg diameter", to: "shaft", in: .part(fixture))
        #expect(contents.values(in: .part(fixture)) == "shaft = 8 mm\n")
        #expect(contents.values.contains("    shaft         = 5 mm\n"))
        #expect(contents.values(in: .part(inner)) == "clearance = 0.5 mm\npin length = 2 shaft\n")
        #expect(try #require(contents.features.first { $0.name == "BigPeg" }).formulas["radius"] == "shaft / 2")
        #expect(try #require(contents.features.first { $0.name == "Peg" }).formulas["radius"] == "shaft / 2")
        #expect(!contents.resolveValues().hasProblems)
        #expect(abs(try radius("BigPeg", in: contents) - 4) < 1e-9)
        #expect(abs(try radius("Pin", in: contents) - 4.5) < 1e-9)

        // A part's own name, which the document has not, stays in the part;
        // and not to a name a part inside already has.
        var own = before
        try own.renameValue("pin length", to: "reach", in: .part(inner))
        #expect(own.values == before.values)
        #expect(try #require(own.features.first { $0.name == "Pin" }).formulas["height"] == "reach")
        var taken = before
        #expect(throws: KernelError("Inner already has a value named pin length.")) {
            try taken.renameValue("peg length", to: "pin length", in: .document)
        }
    }

    /// What an instance says of a value is renamed with the value: the
    /// name it changes and the calculation it gives.
    @Test func whatAnInstanceSaysOfAValueIsRenamedWithIt() throws {
        let script = ValuesTests.assembly + """

        Wide = instance(Fixture, position = [0, 200, 0], overrides = { peg diameter = "20 mm" })
        Lone = instance(Peg, position = [0, 300, 0], overrides = { peg diameter = "2 clearance + 1 mm" })
        Again = instance(Wide, position = [0, 400, 0], overrides = { clearance = "peg diameter / 10" })
        """
        var contents = try DocumentPackage(files: [
            DocumentPackage.modelFile: Data(script.utf8),
            DocumentPackage.valuesFile: Data(Self.values.utf8),
            "Values/Fixture.calcium": Data("peg diameter = 8 mm\n".utf8),
            "Values/Inner.calcium": Data("clearance = 0.5 mm\npin length = 2 peg diameter\n".utf8),
        ]).contents()
        func overrides(_ name: String) throws -> [String: String] {
            guard case let .instance(instance) = try #require(contents.features.first { $0.name == name }).kind else { return [:] }
            return instance.overrides
        }
        try contents.renameValue("peg diameter", to: "shaft", in: .document)
        try contents.renameValue("clearance", to: "slack", in: .document)
        #expect(try overrides("Wide") == ["shaft": "20 mm"])
        #expect(try overrides("Lone") == ["shaft": "2 slack + 1 mm"])
        #expect(try overrides("Again") == ["slack": "shaft / 10"])
        #expect(contents.variants().problems.isEmpty)
    }

    /// Each scope's answers are written in after its arrows as that scope
    /// has them, as Calcium writes a document's into its file; nothing
    /// before an arrow changes.
    @Test func answersAreWrittenInAsEachScopeHasThem() throws {
        let contents = try assembly(fixture: "peg diameter = 8 mm\nhole diameter => 99 mm\npeg diameter * 2 =>\n")
        let answered = contents.withAnswers(measuring: nil)
        let fixture = try id("Fixture", in: contents)
        #expect(answered.values.contains("    hole diameter = peg diameter + 2 clearance => 5.2 mm\n"))
        #expect(answered.values(in: .part(fixture)) == "peg diameter = 8 mm\nhole diameter => 8.2 mm\npeg diameter * 2 => 16 mm\n")
        #expect(answered.withAnswers(measuring: nil) == answered)
        // What the values come to is as it was: the answers are read by nothing.
        #expect(answered.valueReport().formulas == contents.valueReport().formulas)
        #expect(answered.valueReport().scopes.mapValues(\.names) == contents.valueReport().scopes.mapValues(\.names))
        // Nothing to answer, nothing changed.
        let plain = try fit(values: "    peg diameter = 5 mm\n    clearance = 0.1 mm\n")
        #expect(plain.withAnswers(measuring: nil) == plain)
        // The name under the pointer, for renaming from the text.
        #expect(DocumentContents.valueName(at: 6, in: "    hole diameter = 2 peg diameter") == "hole diameter")
        #expect(DocumentContents.valueName(at: 18, in: "    hole diameter = 2 peg diameter") == nil)
    }

    @Test func namesAreOfferedAsTheyAreTyped() throws {
        let contents = try assembly()
        let report = contents.valueReport()
        func offered(_ text: String, to feature: String? = nil) throws -> [String] {
            contents.valueSuggestions(for: text, feature: try feature.map { try id($0, in: contents) }, in: report)
                .map { "\($0.completed) | \($0.value)" }
        }
        #expect(try offered("peg") == ["peg diameter | 5 mm", "peg length | 15 mm"])
        #expect(try offered("=2 peg d") == ["=2 peg diameter | 5 mm"])
        #expect(try offered("(clearance + dia") == ["(clearance + peg diameter | 5 mm", "(clearance + hole diameter | 5.2 mm"])
        #expect(try offered("peg diameter / 2 + Cl") == ["peg diameter / 2 + clearance | 0.1 mm"])
        #expect(try offered("peg ") == ["peg diameter | 5 mm", "peg length | 15 mm"])
        // Not for a number, a name already whole, or nothing.
        #expect(try offered("25.4") == [])
        #expect(try offered("12 m") == [])
        #expect(try offered("clearance") == [])
        #expect(try offered("") == [])
        #expect(try offered("peg diameter + ") == [])
        // In a part: its own first, and the others as they come out there.
        #expect(try offered("p", to: "Pin") == ["pin length | 16 mm", "peg diameter | 8 mm", "peg length | 24 mm"])
        #expect(try offered("hole", to: "Pin") == ["hole diameter | 9 mm"])
    }

    // MARK: A drawing's words

    @Test func bracesInASheetsWordsAreRead() {
        #expect(Drawing.words(of: "Peg {peg diameter} long") == [.plain("Peg "), .calculation("peg diameter"), .plain(" long")])
        #expect(Drawing.words(of: "{ a }{b}") == [.calculation("a"), .calculation("b")])
        #expect(Drawing.words(of: "set {{x}} and {{") == [.plain("set {x} and {")])
        #expect(Drawing.words(of: "open { brace") == [.plain("open { brace")])
        #expect(Drawing.words(of: "a } b") == [.plain("a } b")])
        #expect(Drawing.filled("⌀{d} ±{t}, {gone}, {{d}}", with: ["d": "5 mm", "t": "0.1 mm"]) == "⌀5 mm ±0.1 mm, {gone?}, {d}")
    }

    @Test func aSheetsWordsSayWhatTheValuesComeTo() throws {
        var contents = try fit()
        var drawing = Drawing(name: "Sheet", title: "Peg ⌀{peg diameter}")
        drawing.sources = [contents.features[0].id]
        drawing.fields = ["number": "P-{peg length}", "author": "{nobody}"]
        drawing.notes = [
            Drawing.Note(text: "Hole {hole diameter} ({hole diameter in inch})\nfits {{peg diameter}} of {peg diameter}", position: SIMD2(20, 100)),
            Drawing.Note(text: "No braces", position: SIMD2(20, 80)),
        ]
        #expect(drawing.calculations == ["peg diameter", "nobody", "peg length", "hole diameter", "hole diameter in inch"])
        var values = contents.sheetValues(for: drawing)
        #expect(values == [
            "peg diameter": "5 mm", "peg length": "15 mm", "hole diameter": "5.2 mm", "hole diameter in inch": "0.2047 inch",
        ])
        var geometry = DrawingGeometry()
        geometry.values = values
        var texts = drawing.rendered(geometry).labels.map(\.text)
        #expect(texts.contains("Peg ⌀5 mm"))
        #expect(texts.contains("P-15 mm"))
        #expect(texts.contains("{nobody?}"))
        #expect(texts.contains("Hole 5.2 mm (0.2047 inch)"))
        #expect(texts.contains("fits {peg diameter} of 5 mm"))
        #expect(texts.contains("No braces"))
        // As SVG and as PDF it is the same sheet.
        #expect(drawing.rendered(geometry).svg().contains("Hole 5.2 mm (0.2047 inch)"))
        #expect(drawing.rendered(geometry).pdf() != nil)

        // A value changed: the words follow, with nothing built.
        contents.values = contents.values.replacingOccurrences(of: "= 5 mm", with: "= 9 mm")
        contents.resolveValues()
        values = contents.sheetValues(for: drawing)
        geometry.values = values
        texts = drawing.rendered(geometry).labels.map(\.text)
        #expect(texts.contains("Peg ⌀9 mm"))
        #expect(texts.contains("Hole 9.2 mm (0.3622 inch)"))

        // A drawing that dimensions itself says them too.
        drawing.isAutomatic = true
        #expect(drawing.rendered(geometry).labels.map(\.text).contains("Peg ⌀9 mm"))
    }

    /// A sheet of what is in one part says the part's values; one of
    /// bodies in different parts, those of the nearest scope round them all.
    @Test func aSheetSaysTheValuesItsBodiesSee() throws {
        let contents = try assembly()
        let fixture = ValueScope.part(try id("Fixture", in: contents)), inner = ValueScope.part(try id("Inner", in: contents))
        func sheet(_ names: String...) throws -> Drawing {
            var drawing = Drawing(name: "Sheet", title: "{peg diameter} / {hole diameter}")
            drawing.sources = try names.map { try id($0, in: contents) }
            return drawing
        }
        #expect(contents.sheetScope(of: try sheet("Peg")) == .document)
        #expect(contents.sheetScope(of: try sheet("BigPeg")) == fixture)
        #expect(contents.sheetScope(of: try sheet("Pin")) == inner)
        #expect(contents.sheetScope(of: try sheet("Pin", "BigPeg")) == fixture)
        #expect(contents.sheetScope(of: try sheet("Pin", "Peg")) == .document)
        #expect(contents.sheetScope(of: try sheet("Fixture")) == fixture)
        #expect(contents.sheetValues(for: try sheet("Peg")) == ["peg diameter": "5 mm", "hole diameter": "5.2 mm"])
        #expect(contents.sheetValues(for: try sheet("BigPeg")) == ["peg diameter": "8 mm", "hole diameter": "8.2 mm"])
        #expect(contents.sheetValues(for: try sheet("Pin")) == ["peg diameter": "8 mm", "hole diameter": "9 mm"])
    }

    // MARK: What the model measures

    @Test func aLabelBecomesAName() {
        #expect(DocumentContents.measuredNames("Peg", "Peg") == ["Peg"])
        #expect(DocumentContents.measuredNames("Body 2", "Pad001") == ["Body2", "Pad001"])
        // Not `M38`: a figure joins the word before only where a space was.
        #expect(DocumentContents.measuredNames("Screw (M3×8)", "Screw") == ["Screw M3_8", "Screw"])
        #expect(DocumentContents.measuredNames("Ø6 Pin (rev. B)", "Pin") == ["Ø6 Pin rev B", "Pin"])
        #expect(DocumentContents.measuredNames("3-way valve", "Valve") == ["3 way valve", "Valve"])
        #expect(DocumentContents.measuredNames("Bracket-2", "Bracket") != DocumentContents.measuredNames("Bracket 2", "Bracket"))
        #expect(DocumentContents.measuredNames("Pin", "Pin", in: "Kit 2") == ["Pin", "Kit2 Pin"])
        #expect(DocumentContents.measuredNames("—", "") == [])
        #expect(DocumentContents.measured(1963.4954) == "1963.5")
        #expect(DocumentContents.measured(0.000123456789) == "0.000123457")
        #expect(DocumentContents.measured(12_345_678.9) == "12345679")
        #expect(DocumentContents.measured(25) == "25")
    }

    /// A sentence among the values is prose with a hyphen in it too, which
    /// Calcium by itself takes for a minus, and the comma after for a
    /// mistake.
    @Test func aSentenceWithAHyphenIsProse() throws {
        let sentence = "A broad-area diode at the origin shines along Z, its fast axis along Y"
        let values = "# Fit\n\n\(sentence)\n    peg diameter = 6 mm\n    clearance = 0.1 mm\n"
            + "    hole diameter = peg diameter + 2 clearance\n    peg length = 3 peg diameter\n"
        var contents = try fit(values: values)
        let report = contents.resolveValues()
        let told = try #require(report.scopes[.document])
        #expect(told.problems.isEmpty)
        #expect(told.names.map(\.name) == ["peg diameter", "clearance", "hole diameter", "peg length"])
        #expect(!report.hasProblems)
        #expect(try cylinder(contents).radius == 3)
        #expect(contents.values(in: .document) == values)
    }

    /// The names of what would be measured of a document not built yet, the
    /// first each may go by: a report leaves them out where there are no
    /// values to read them.
    private func measuredBeforeBuilding(_ contents: DocumentContents) -> [String] {
        contents.measurements(from: nil).compactMap { ($0["names"] as? [String])?.first }
    }

    /// What makes no solid has nothing to measure: no light source, no
    /// detector, no study and no empty body is among what is measured, before
    /// it is built or after, and a part they are in is measured without them.
    @Test func whatMakesNoSolidIsNotMeasured() async throws {
        let contents = try DocumentContents(script: """
        @cadmium(version = 1)
        @settings(defaultLengthUnit = mm)

        Bench = part() {
          Block = box(length = 1, width = 2, height = 3, material = "aluminum")
          Stripe Middle = lightSource(shape = point, halfAngle = 5deg, rays = 7, wavelength = 587.6, position = [-50, 0, 0], axis = [0, 1, 0], angle = 90deg)
          Screen = detector(width = 16, height = 16, position = [100, 0, 0], axis = [0, 1, 0], angle = 90deg)
        }
        Later = body() {
        }
        """)
        #expect(contents.features.contains { $0.isEmptyBody })
        let expected = ["volume", "area", "mass", "length", "width", "height"].map { "\($0) of Block" }
            + ["volume of Bench", "mass of Bench"]
        #expect(measuredBeforeBuilding(contents) == expected)
        let measured = contents.valueReport(measuring: await Evaluator().evaluate(contents)).measured
        #expect(measured.map(\.name) == expected)
        #expect(measured.allSatisfy { $0.error == nil })
        #expect(measured.first { $0.name == "volume of Bench" }?.value == "6 mm^3")
    }

    /// Nor is a study, or what it is solved with.
    @Test(arguments: ["Optics", "Thermal", "Bracket-Stress"])
    func onlySolidsOfAFixtureAreMeasured(_ name: String) throws {
        let fixtures = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Fixtures")
        let contents = try DocumentPackage(directory: fixtures.appending(path: "\(name).dimensional")).contents()
        let measured = Set(measuredBeforeBuilding(contents))
        #expect(!measured.isEmpty)
        for feature in contents.features where feature.isOptical || feature.isStudy {
            for called in DocumentContents.measuredNames(feature.label, feature.shortName) {
                #expect(!measured.contains("volume of \(called)"))
            }
        }
    }

    /// What is built is read by name in the values and on a drawing, and a
    /// number of the model that would follow it is refused.
    @Test func whatTheModelMeasuresIsReadAndSetsNothing() async throws {
        var contents = try DocumentContents(script: """
        @cadmium(version = 1)
        @settings(defaultLengthUnit = mm)

        values {
          wall = 2 mm
          weight = mass of Block =>
          room = volume of Block in cm^3
          twice = 2 height of Block
        }

        Block = box(length = 10, width = 20, height = 30, position = [5, 10, 15], material = "aluminum")
        Rod 2 = cylinder(radius = 5, height = 10, position = [0, 0, 5])
        Kit = part() {
          Nut = box(length = 2, width = 2, height = 2, position = [1, 1, 1], material = "aluminum")
          Bolt = box(length = 1, width = 1, height = 4, position = [0.5, 0.5, 2], material = "aluminum")
        }
        """)
        // Before anything is built the names are known, and not what they are.
        var report = contents.resolveValues()
        #expect(report.measured.first { $0.name == "volume of Block" }?.error == "Block has not been built.")
        #expect(report.scopes[.document]?.names.first { $0.name == "room" }?.error == "Block has not been built.")

        let evaluation = await Evaluator().evaluate(contents)
        report = contents.valueReport(measuring: evaluation)
        func measured(_ name: String) -> String? { report.measured.first { $0.name == name }.map { $0.value ?? $0.error ?? "" } }
        #expect(measured("volume of Block") == "6,000 mm^3")
        #expect(measured("area of Block") == "2,200 mm^2")
        #expect(measured("mass of Block") == "16.2 g")
        #expect(measured("length of Block") == "10 mm")
        #expect(measured("width of Block") == "20 mm")
        #expect(measured("height of Block") == "30 mm")
        #expect(measured("mass of Rod2") == "Rod 2 has no material.")
        #expect(measured("volume of Kit") == "12 mm^3")
        #expect(measured("mass of Kit") == "0.0324 g")
        let names = try #require(report.scopes[.document]?.names)
        #expect(names.first { $0.name == "room" }?.value == "6 cm^3")
        #expect(names.first { $0.name == "twice" }?.value == "60 mm")
        #expect(report.scopes[.document]?.answers.first?.text == "16.2 g")
        #expect(!report.hasProblems)

        // On a drawing, between braces.
        var drawing = Drawing(name: "Sheet", title: "Block, {mass of Block}")
        drawing.sources = [contents.features[0].id]
        #expect(contents.sheetValues(for: drawing, measuring: evaluation) == ["mass of Block": "16.2 g"])
        #expect(contents.sheetValues(for: drawing) == [:])

        // A number of the model may not follow one, itself or through a value.
        let block = contents.features[0].id
        #expect(throws: Calculator.Failure(message: "Height of Block is measured from the model, and the model cannot be set by it.")) {
            try contents.entry("height of Block / 2", unit: "mm", for: block)
        }
        #expect(throws: Calculator.Failure(message: "Height of Block is measured from the model, and the model cannot be set by it.")) {
            try contents.entry("twice", unit: "mm", for: block)
        }
        #expect(try contents.entry("wall", unit: "mm", for: block).value == 2)
        // One written into the file all the same keeps its number and says why.
        contents.features[0].formulas["length"] = "twice"
        report = contents.resolveValues()
        #expect(contents.features[0].number("length")?.value == 10)
        #expect(report.problem(.number(feature: block, key: "length")) == "Height of Block is measured from the model, and the model cannot be set by it.")
        // And they are not offered where a number is typed.
        #expect(contents.valueSuggestions(for: "hei", feature: block, in: contents.valueReport(measuring: evaluation)).isEmpty)
    }

    /// Two sets of screws, one metric and one inch, in holes in a block,
    /// with values that read what is measured of them.
    private static func fastened(metricLength: String = "12") -> String {
        """
        @cadmium(version = 1)
        @settings(defaultLengthUnit = mm)

        values {
          metric screws = volume of Screws in mm^3
          inch screws = 2 mass of Screws2
        }

        Block = body() {
          block = box(length = 40, width = 40, height = 10, position = [20, 20, 5])
          marks = sketch(on = block.end) {
            a = circle(center = [8, 8], radius = 1)
            b = circle(center = [32, 8], radius = 1)
            c = circle(center = [32, 32], radius = 1)
            d = circle(center = [8, 32], radius = 1)
          }
          pair = sketch(on = block.end) {
            e = circle(center = [8, 20], radius = 1)
            f = circle(center = [32, 20], radius = 1)
          }
          drill = hole(marks, extent = throughAll, clearance = { size = "M4x0.7" })
          bore = hole(pair, extent = throughAll, clearance = { size = "#8-32 UNC" })
        }
        Screws = fasten(Block.drill, length = \(metricLength), material = "brass")
        Screws 2 = fasten(Block.bore, head = button, length = 0.5in, material = "brass")
        """
    }

    /// A fastener's measurements go by what the text calls its `fasten`,
    /// not by what it is: that would read `M412 ISO47624` and change with
    /// its length. They are of all the screws it places.
    @Test func fastenersAreMeasuredByTheirNames() async throws {
        var contents = try DocumentContents(script: Self.fastened())
        let screws = try #require(contents.features.first { $0.name == "Screws" })
        let inch = try #require(contents.features.first { $0.name == "Screws 2" })
        #expect(screws.label == "M4×12 ISO 4762 ×4")
        #expect(inch.label.hasPrefix("#8-32×1/2 button head"))
        var report = contents.valueReport(measuring: await Evaluator().evaluate(contents))
        let names = report.measured.map(\.name)
        for what in ["volume", "area", "mass", "length", "width", "height"] {
            #expect(names.contains("\(what) of Screws") && names.contains("\(what) of Screws2"), "\(names)")
        }
        #expect(!names.contains { $0.contains("ISO") || $0.contains("ASME") || $0.contains("button") }, "\(names)")
        // Each reads in a formula as what it names.
        func measured(_ name: String) -> String? { report.measured.first { $0.name == name }?.value }
        func value(_ name: String) -> ValueReport.Name? {
            report.scopes[.document]?.names.first { $0.name == name }
        }
        let volume = try #require(measured("volume of Screws"))
        #expect(value("metric screws")?.error == nil)
        #expect(value("metric screws")?.value == volume)
        let mass = try #require(measured("mass of Screws2"))
        #expect(value("inch screws")?.error == nil && value("inch screws")?.value.hasSuffix(" g") == true, "\(String(describing: value("inch screws")))")
        #expect(mass.hasSuffix(" g"))
        #expect(!report.hasProblems, "\(String(describing: report.scopes[.document]))")
        // And on a drawing.
        var drawing = Drawing(name: "Sheet", title: "{volume of Screws} {mass of Screws2}")
        drawing.sources = [contents.features[0].id]
        let evaluation = await Evaluator().evaluate(contents)
        #expect(contents.sheetValues(for: drawing, measuring: evaluation)["volume of Screws"] == volume)

        // Longer screws: other numbers, the same names, and the values
        // that read them still read them.
        contents = try DocumentContents(script: Self.fastened(metricLength: "16"))
        #expect(contents.features.first { $0.name == "Screws" }?.label == "M4×16 ISO 4762 ×4")
        report = contents.valueReport(measuring: await Evaluator().evaluate(contents))
        #expect(report.measured.map(\.name) == names)
        let longer = try #require(measured("volume of Screws"))
        #expect(longer != volume)
        #expect(value("metric screws")?.value == longer)
        #expect(!report.hasProblems, "\(String(describing: report.scopes[.document]))")
    }

    /// Labels that are one name once made Calcium's, and bodies called the
    /// same in two parts, each have measurements of their own, and each
    /// reads in a formula.
    @Test func solidsCalledAlikeAreToldApart() async throws {
        let contents = try DocumentContents(script: """
        @cadmium(version = 1)
        @settings(defaultLengthUnit = mm)

        values {
          hash bracket = volume of Bracket2 in mm^3
          plain bracket = volume of Bracket2_2 in mm^3
          hyphen bracket = volume of Bracket_2 in mm^3
          first pin = volume of Pin in mm^3
          second pin = volume of Other Pin in mm^3
        }

        `Bracket #2` = box(length = 4, width = 1, height = 1)
        Bracket 2 = box(length = 2, width = 1, height = 1, position = [10, 0, 0])
        `Bracket-2` = box(length = 3, width = 1, height = 1, position = [20, 0, 0])
        Kit = part() {
          Pin = cylinder(radius = 1, height = 1, position = [0, 10, 0])
        }
        Other = part() {
          Pin = cylinder(radius = 1, height = 2, position = [0, 20, 0])
        }
        """)
        let report = contents.valueReport(measuring: await Evaluator().evaluate(contents))
        func value(_ name: String) -> String? { report.scopes[.document]?.names.first { $0.name == name }?.value }
        #expect(value("hash bracket") == "4 mm^3")
        #expect(value("plain bracket") == "2 mm^3")
        #expect(value("hyphen bracket") == "3 mm^3")
        #expect(value("first pin")?.hasPrefix("3.14") == true, "\(String(describing: value("first pin")))")
        #expect(value("second pin")?.hasPrefix("6.28") == true, "\(String(describing: value("second pin")))")
        #expect(!report.hasProblems, "\(String(describing: report.scopes[.document]))")
    }

    // MARK: Values an instance changes

    /// An instance that says a value over again shows what it shows built
    /// with that value, and the thing itself and its other instances are
    /// as they were.
    @Test func anInstanceShowsItsPartWithItsOwnValues() async throws {
        let script = ValuesTests.assembly + """

        Plain = instance(Fixture, position = [0, 100, 0])
        Wide = instance(Fixture, position = [0, 200, 0], overrides = { peg diameter = "20 mm" })
        Lone = instance(Peg, position = [0, 300, 0], overrides = { peg diameter = "2 clearance + 1 mm" })
        """
        let contents = try DocumentPackage(files: [
            DocumentPackage.modelFile: Data(script.utf8),
            DocumentPackage.valuesFile: Data(Self.values.utf8),
            "Values/Fixture.calcium": Data("peg diameter = 8 mm\n".utf8),
            "Values/Inner.calcium": Data("clearance = 0.5 mm\npin length = 2 peg diameter\n".utf8),
        ]).contents()
        #expect(contents.hasVariants)
        let variants = contents.variants()
        #expect(variants.problems.isEmpty)
        let wide = try id("Wide", in: contents), lone = try id("Lone", in: contents)
        let written = variants.contents
        // The document itself is as it was, and the copies are beside it.
        #expect(Array(written.features.prefix(contents.features.count)).map(\.id) == contents.features.map(\.id))
        #expect(abs(try radius("BigPeg", in: written) - 4) < 1e-9)
        func copy(_ name: String, of instance: UUID) throws -> Feature {
            let wanted = DocumentContents.variantID(instance, try id(name, in: contents))
            return try #require(written.features.first { $0.id == wanted })
        }
        func size(_ feature: Feature) -> Double? { feature.number("radius")?.value }
        // The fixture with a 20 mm peg: its hole, by the document's own
        // working out, 20.2, and the pin in the part inside it 21 across.
        #expect(size(try copy("BigPeg", of: wide)) == 10)
        guard case let .sketch(hole) = try copy("BigHole", of: wide).kind else { return }
        #expect(abs(hole.geometry[0].radius - 10.1) < 1e-6)
        #expect(size(try copy("Pin", of: wide)) == 10.5)
        #expect(try copy("Fixture", of: wide).isHidden)
        // A body alone, with what it was made from.
        #expect(abs(try #require(size(try copy("Peg", of: lone))) - 0.6) < 1e-9)

        // Built: each stands where its instance puts it, with its size.
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.states[wide]?.error == nil)
        #expect(evaluation.states[lone]?.error == nil)
        let plain = try #require(evaluation.states[try id("Plain", in: contents)])
        #expect(plain.error == nil)
        let alone = try #require(evaluation.states[lone]?.infoInBody)
        #expect(abs(alone.extents.x - 1.2) < 1e-6)
        #expect(abs(alone.min.y - (300 - 0.6)) < 1e-6)
        #expect(abs(try #require(evaluation.states[try id("Peg", in: contents)]?.infoInBody).extents.x - 5) < 1e-6)
        #expect(evaluation.failures == 0)
        // Nothing of the copies is shown but through its instance.
        let shown = Set(evaluation.model.parts.compactMap { evaluation.featureIDs[$0.id] })
        #expect(shown.isSubset(of: Set(contents.features.map(\.id))))

        // Built again with nothing changed, nothing is built.
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        #expect(await evaluator.evaluate(contents).rebuilt == 0)
    }

    @Test func anInstanceChangesOnlyWhatIsThere() async throws {
        var contents = try DocumentPackage(files: [
            DocumentPackage.modelFile: Data((Self.model + """

            Typo = instance(Peg, position = [0, 50, 0], overrides = { peg diamter = "9 mm" })
            Wrong = instance(Peg, position = [0, 80, 0], overrides = { peg diameter = "30 deg" })
            Twice = instance(Wrong, position = [0, 110, 0], overrides = { peg diameter = "7 mm" })
            """).utf8),
            DocumentPackage.valuesFile: Data(Self.values.utf8),
        ]).contents()
        let variants = contents.variants()
        #expect(variants.problems[try id("Typo", in: contents)] == "Peg has no value named peg diamter.")
        #expect(variants.problems[try id("Wrong", in: contents)] != nil)
        // An instance of an instance says its value over the inner one's.
        #expect(variants.problems[try id("Twice", in: contents)] == nil)
        // It shows the inner one's copy, copied again.
        let inner = DocumentContents.variantID(try id("Wrong", in: contents), try id("Peg", in: contents))
        let twice = DocumentContents.variantID(try id("Twice", in: contents), inner)
        #expect(variants.contents.features.first { $0.id == twice }?.number("radius")?.value == 3.5)
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.states[try id("Typo", in: contents)]?.error == "Peg has no value named peg diamter.")

        // With nothing said over again the document is built as it is.
        for index in contents.features.indices {
            if case var .instance(instance) = contents.features[index].kind {
                instance.overrides = [:]
                contents.features[index].kind = .instance(instance)
            }
        }
        #expect(!contents.hasVariants)
        #expect(contents.withVariants() == contents)
    }
}

/// A FreeCAD spreadsheet's named cells as the document's values, and what
/// followed them there following them here.
@Suite struct FCStdValuesTests {
    private static func object(_ name: String, _ properties: String) -> String {
        "<Object name=\"\(name)\"><Properties>\(properties)</Properties></Object>"
    }

    private static func property(_ name: String, _ value: String) -> String {
        "<Property name=\"\(name)\">\(value)</Property>"
    }

    private static func float(_ name: String, _ value: Double) -> String {
        property(name, "<Float value=\"\(value)\"/>")
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func expressions(_ items: [(String, String)]) -> String {
        property("ExpressionEngine", "<ExpressionEngine count=\"\(items.count)\">" + items.map {
            "<Expression path=\"\($0.0)\" expression=\"\(escaped($0.1))\"/>"
        }.joined() + "</ExpressionEngine>")
    }

    private static func cells(_ items: [(String, String, String?)]) -> String {
        property("cells", "<Cells Count=\"\(items.count)\">" + items.map {
            "<Cell address=\"\($0.0)\" content=\"\(escaped($0.1))\"" + ($0.2.map { " alias=\"\($0)\"" } ?? "") + "/>"
        }.joined() + "</Cells>")
    }

    /// A sheet labeled Params, two boxes and a cylinder that follow it,
    /// and a sketch whose circle's radius does.
    private static func document() -> Data {
        let types = [
            ("Spreadsheet::Sheet", "Spreadsheet"), ("Part::Box", "Box"), ("Part::Cylinder", "Cylinder"),
            ("Part::Box", "Box001"), ("Sketcher::SketchObject", "Sketch"),
        ]
        let circle = "<GeometryList count=\"1\"><Geometry type=\"Part::GeomCircle\"><Circle CenterX=\"0\" CenterY=\"0\" CenterZ=\"0\" NormalX=\"0\" NormalY=\"0\" NormalZ=\"1\" Radius=\"5\"/></Geometry></GeometryList>"
        let radius = "<ConstraintList count=\"1\"><Constrain Name=\"r\" Type=\"11\" Value=\"5\" First=\"0\" FirstPos=\"0\" Second=\"-2000\" SecondPos=\"0\" Third=\"-2000\" ThirdPos=\"0\" IsDriving=\"1\"/></ConstraintList>"
        let data = [
            object("Spreadsheet", property("Label", "<String value=\"Params\"/>") + cells([
                ("A1", "'Width", nil),
                ("B1", "20", "width"),
                ("B2", "=width * 2", "depth"),
                ("B3", "=5 mm", "h"),
                ("B4", "30 deg", "tilt"),
                ("B5", "=sin(tilt) * 10 mm", "rise"),
                ("B6", "=sin(30) * 4", "low"),
                ("B7", "=width > 10 ? 1 : 2", "pick"),
                ("B8", "=pick + 1", "next"),
                ("B9", "'a remark", "remark"),
                ("B10", "=pow(2, 3) * 1 mm", "cube"),
                ("B11", "=B1 / 4", "quarter"),
                ("B12", "=C1 + 1", "other"),
                ("B13", "=cbrt(8)", "root"),
            ])),
            object("Box", float("Length", 20) + float("Width", 40) + float("Height", 5) + expressions([
                ("Length", "Spreadsheet.width"), ("Width", "<<Params>>.depth"), ("Height", "Spreadsheet.h"),
            ])),
            object("Cylinder", float("Radius", 2.5) + float("Height", 8) + expressions([
                ("Radius", "Spreadsheet.rise / 2"), ("Height", "Spreadsheet.cube"),
                ("Placement.Base.x", "Spreadsheet.width"),
            ])),
            object("Box001", float("Length", 7) + float("Width", 10) + float("Height", 3) + expressions([
                ("Length", "Spreadsheet.width"), ("Width", "Spreadsheet.pick * 10 mm"), ("Height", "Box.Height - 2 mm"),
            ])),
            object("Sketch", property("Geometry", circle) + property("Constraints", radius)
                + expressions([("Constraints.r", "Spreadsheet.quarter")])),
        ]
        let xml = "<Document SchemaVersion=\"4\" ProgramVersion=\"1.0.0\"><Objects Count=\"\(types.count)\">"
            + types.map { "<Object type=\"\($0.0)\" name=\"\($0.1)\"/>" }.joined()
            + "</Objects><ObjectData Count=\"\(types.count)\">" + data.joined() + "</ObjectData></Document>"
        return Data(xml.utf8)
    }

    @Test func aSpreadsheetsNamedCellsAreTheValues() throws {
        let imported = try FCStdImport(documentXML: Self.document())
        let contents = imported.contents
        #expect(contents.values == """
        # Params

            width    = 20
            depth    = width * 2
            Params h = 5 mm
            tilt     = 30 deg
            rise     = sin(tilt) * 10 mm
            low      = sin(30 deg) * 4
            cube     = ((2)^(3)) * 1 mm
            quarter  = width / 4

        """)
        let report = contents.valueReport()
        #expect(!report.hasProblems)
        let names = report.scopes[.document]?.names ?? []
        #expect(names.first { $0.name == "low" }?.value == "2")
        #expect(names.first { $0.name == "rise" }?.value == "5 mm")

        // The sheet's line says which cells are not there, and why.
        let sheet = try #require(imported.report.first { $0.object == "Spreadsheet" })
        guard case let .approximated(said) = sheet.outcome else {
            Issue.record("The sheet lost cells and does not say so.")
            return
        }
        #expect(said.hasPrefix("5 of its 13 named cells are not among the values"))
        #expect(said.contains("pick (B7): it has a condition in it"))
        #expect(said.contains("next (B8): it follows pick"))
        #expect(said.contains("remark (B9): it is text"))
        #expect(said.contains("other (B12): C1 is a cell with no name"))
        #expect(said.contains("root (B13): FreeCAD's cbrt has no counterpart here"))
    }

    @Test func whatFollowedACellFollowsTheValue() throws {
        let imported = try FCStdImport(documentXML: Self.document())
        var contents = imported.contents
        func feature(_ name: String) throws -> Feature { try #require(contents.features.first { $0.name == name }) }
        // FreeCAD grows a box from its corner and a cylinder from its base:
        // the middle each is placed by here follows half of what it is
        // sized by.
        try #expect(feature("Box").formulas == [
            "length": "width", "width": "depth", "height": "Params h",
            "placementPositionX": "width / 2", "placementPositionY": "depth / 2", "placementPositionZ": "Params h / 2",
        ])
        try #expect(feature("Cylinder").formulas == ["radius": "rise / 2", "height": "cube", "placementPositionZ": "cube / 2"])
        guard case let .sketch(sketch) = try feature("Sketch").kind else { return }
        #expect(sketch.constraints.first?.formula == "quarter")
        #expect(imported.report.first { $0.object == "Box" }?.outcome == .translated)

        // What could not be kept is the number FreeCAD had, and says so.
        let second = try feature("Box001")
        #expect(second.formulas.isEmpty)
        #expect(second.number("length")?.value == 7)
        let note = try #require(contents.features.compactMap(\.note?.text).first { $0.hasPrefix("\(second.shortName): ") })
        #expect(note.contains("Length followed Spreadsheet.width in FreeCAD, which is not kept: it comes to 20 mm here, and FreeCAD had 7 mm."))
        #expect(note.contains("Width followed Spreadsheet.pick * 10 mm in FreeCAD, which is not kept: it follows pick, which is not among the values"))
        #expect(note.contains("Height followed Box.Height - 2 mm in FreeCAD, which is not kept: Box.Height is not a spreadsheet's value."))
        #expect(imported.report.first { $0.object == "Box001" }?.outcome == .approximated(String(note.dropFirst("\(second.shortName): ".count))))
        let cylinder = try #require(contents.features.compactMap(\.note?.text).first { $0.hasPrefix("Cylinder: ") })
        #expect(cylinder.contains("Placement.Base.x followed Spreadsheet.width in FreeCAD, which is not kept: nothing here follows a calculation in its place."))

        // Nothing moves as it comes in, and everything follows from then on.
        let before = contents
        contents.resolveValues()
        #expect(contents == before)
        contents.values = contents.values.replacingOccurrences(of: "width    = 20", with: "width    = 30")
        contents.resolveValues()
        try #expect(feature("Box").number("length")?.value == 30)
        try #expect(feature("Box").number("width")?.value == 60)
        try #expect(feature("Box001").number("length")?.value == 7)
        guard case let .sketch(wider) = try feature("Sketch").kind else { return }
        #expect(abs(wider.constraints[0].value - 7.5) < 1e-9)
    }

    /// The fixture's pad has its second length follow its first, which is
    /// no value of a spreadsheet: it is the number, and says so.
    @Test func anExpressionOnAnObjectsOwnNumberIsLeftAsTheNumber() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures").appendingPathComponent("TwoLengthsPadCyclicExpr.FCStd")
        let imported = try FCStdImport(data: try Data(contentsOf: url))
        #expect(imported.contents.values.isEmpty)
        let pad = try #require(imported.contents.features.last { !$0.isNote })
        #expect(pad.formulas.isEmpty)
        #expect(imported.contents.features.compactMap(\.note?.text).contains {
            $0.hasPrefix("\(pad.shortName): ") && $0.contains("Length2 followed Length / 2 in FreeCAD, which is not kept: Length is not a spreadsheet's value.")
        })
    }

    @Test func mergedValuesComeAlongUnlessANameIsTaken() throws {
        let imported = try FCStdImport(documentXML: Self.document()).contents
        var free = DocumentContents(features: [])
        free.values = "wall = 2 mm\n"
        free.merge(imported)
        #expect(free.values.hasPrefix("wall = 2 mm\n\n# Params"))
        #expect(!free.valueReport().hasProblems)
        #expect(free.features.first { $0.name == "Box" }?.formulas.count == 6)

        var taken = DocumentContents(features: [])
        taken.values = "width = 2 mm\n"
        taken.merge(imported)
        #expect(taken.values == "width = 2 mm\n")
        #expect(taken.features.allSatisfy { $0.formulas.isEmpty })
        #expect(taken.features.first { $0.name == "Box" }?.number("length")?.value == 20)
    }
}

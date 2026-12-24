// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

@testable import DimensionalCore
import Foundation
import Testing

/// A document's unit (`DocumentContents.lengthUnit`): what its bare numbers
/// are written and shown in, in every file of it, while the model stays in
/// millimeters and every calculation and value stays as it is written.
@Suite struct LengthUnitTests {
    private static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static let block = """
    @settings(defaultLengthUnit = mm)

    Block = body() {
      plate = box(length = 50.8, width = 25.4, height = 6.35, position = [12.7, 0, 0])
      outline = sketch(on = offsetPlane(XY, offset = 6.35)) {
        c = circle(center = [12.7, 12.7], radius = 3.175)
        diameter(c, 6.35)
      }
      bore = extrudeCut(outline, length = 3.175)
    }
    """

    @Test func anInchDocumentIsWrittenInInchesAndReadsBackAsItWas() throws {
        var contents = try DocumentContents(script: Self.block)
        contents.setLengthUnit(.inch)
        let text = contents.script
        #expect(text.hasPrefix("@cadmium(version = 1)\n@settings(defaultLengthUnit = in)\n"))
        #expect(text.contains("plate = box(length = 2, width = 1, height = 0.25, position = [0.5, 0, 0])"), "\(text)")
        #expect(text.contains("offsetPlane(XY, offset = 0.25)"))
        #expect(text.contains("radius = var 0.125"))
        #expect(text.contains("diameter(c, 0.25)"))
        // Read back, it is the same document, and writes the same text.
        let read = try DocumentContents(script: text)
        #expect(read.lengthUnit == .inch)
        #expect(read.script == text)
        let plate = try #require(read.features.first { $0.name == "plate" })
        guard case let .box(box) = plate.kind else { Issue.record("not a box"); return }
        #expect(abs(box.length - 50.8) < 1e-9 && abs(box.height - 6.35) < 1e-9)
    }

    @Test func aNumberWithAUnitOfItsOwnIsThatUnitWhateverTheDocumentsIs() throws {
        let contents = try DocumentContents(script: "@settings(defaultLengthUnit = in)\na = box(length = 10mm, width = 2, height = 1cm)")
        guard case let .box(box) = contents.features[0].kind else { Issue.record("not a box"); return }
        #expect(abs(box.length - 10) < 1e-9 && abs(box.width - 50.8) < 1e-9 && abs(box.height - 10) < 1e-9)
        #expect(contents.script.contains("box(length = 0.3937008, width = 2, height = 0.3937008)"), "\(contents.script)")
        // Written in the fewest figures that come back as the millimeters
        // would: what is round in inches is written round.
        let written = { (millimeters: Double) in ScriptNumber.$unit.withValue(.inch) { ScriptNumber.length(millimeters) } }
        #expect(written(6.35) == "0.25" && written(28.575000000001) == "1.125" && written(-12.7) == "-0.5")
        #expect(written(100) == "3.93700787" && written(0) == "0")
    }

    @Test func theUnitIsSaidOnceForTheWholeDocument() throws {
        let package = DocumentPackage(files: [
            "model.cadmium": Data("@settings(defaultLengthUnit = in)\nBlock = box(length = 1, width = 1, height = 1)\n".utf8),
            "Drawings/Sheet.cadmium": Data("@settings(defaultLengthUnit = mm)\nSheet = drawing(of = [Block]) {\n}\n".utf8),
        ])
        #expect(throws: ScriptError.self) { try package.contents() }
        #expect(throws: ScriptError.self) { try DocumentContents(script: "@settings(defaultLengthUnit = furlong)") }
    }

    /// Changing the unit changes how the document is written and shown,
    /// and nothing it makes: a calculation, with a unit or without one, and
    /// every line of values stay as they are written and mean what they did.
    @Test func changingTheUnitMovesNothingAndLeavesEveryCalculationAndValueAsWritten() throws {
        let text = """
        @settings(defaultLengthUnit = mm)

        values {
          wood = 10 cm
          mate = 19
        }

        Block = body() {
          plate = box(length = var 100 <= wood, width = var 19 <= mate, height = var 51.8 <= 2 in + 1 mm, position = [var 6 <= 2 * 3, 0, 0])
        }
        """
        let before = try DocumentContents(script: text)
        var after = before
        after.setLengthUnit(.inch)
        #expect(after.values == before.values)
        #expect(after.features.map(\.formulas) == before.features.map(\.formulas))
        let written = after.script
        #expect(written.contains("length = var 3.93700787 <= wood"), "\(written)")
        #expect(written.contains("width = var 0.7480315 <= mate"))
        #expect(written.contains("height = var 2.03937008 <= 2 in + 1 mm"))
        #expect(written.contains("position = [var 0.23622047 <= 2 * 3, 0, 0]"))
        #expect(written.contains("  wood = 10 cm\n  mate = 19\n"))
        // Read back and its calculations worked out again, every number is
        // where it was.
        let read = try DocumentContents(script: written)
        for (a, b) in zip(before.features, read.features) {
            for (x, y) in zip(a.numbers, b.numbers) { #expect(abs(x.value - y.value) < 1e-6, "\(x.key)") }
        }
        // And back in millimeters, the text it was.
        var again = read
        again.setLengthUnit(.millimeter)
        #expect(again.script == before.script)
    }

    /// A calculation is worked out in millimeters wherever it is kept, so a
    /// field in another unit keeps one typed with no unit with its unit.
    @Test func aFieldInInchesKeepsACalculationWithItsUnit() throws {
        let plain = try Calculator.entry("3/4", length: .inch)
        #expect(abs(plain.value - 19.05) < 1e-9 && plain.formula == nil)
        let kept = try Calculator.entry("=3/4", length: .inch)
        #expect(abs(kept.value - 19.05) < 1e-9 && kept.formula == "(3/4) in")
        let said = try Calculator.entry("=2 in + 1 mm", length: .inch)
        #expect(abs(said.value - 51.8) < 1e-9 && said.formula == "2 in + 1 mm")
        let tolerated = try Calculator.entry("1 ± 0.004", length: .inch)
        #expect(abs(tolerated.value - 25.4) < 1e-9 && abs((tolerated.tolerance?.upper ?? 0) - 0.1016) < 1e-9)
        // The size takes the unit its tolerance is written in, as Calcium has it.
        let metric = try Calculator.entry("1 ± 0.1 mm", length: .inch)
        #expect(abs(metric.value - 1) < 1e-9 && abs((metric.tolerance?.upper ?? 0) - 0.1) < 1e-9)
        // In millimeters, as it always was.
        #expect(try Calculator.entry("=3/4", length: .millimeter).formula == "3/4")
        // With the document's values: a plain one is in the field's unit.
        let contents = try DocumentContents(script: "values {\n  mate = 19\n}\na = box()")
        let named = try contents.entry("= mate", length: .inch)
        #expect(abs(named.value - 19 * 25.4) < 1e-9 && named.formula == "(mate) in")
    }

    @Test func aDrawingFollowsTheDocumentUnlessItSaysAnother() throws {
        var contents = try DocumentContents(script: Self.block)
        let block = try #require(contents.features.first { $0.name == "plate" })
        var follows = Drawing(name: "Follows")
        follows.sources = [block.id]
        var own = Drawing(name: "Own")
        own.sources = [block.id]
        own.units = .centimeter
        contents.drawings = [follows, own]
        #expect(!contents.script.contains("Follows = drawing(of = [Block], units"))
        #expect(contents.script.contains("units = cm"))
        contents.setLengthUnit(.inch)
        #expect(contents.drawings.map(\.units) == [.inch, .centimeter])
        let text = contents.script
        #expect(!text.contains("units = in"), "\(text)")
        #expect(text.contains("units = cm"))
        // One in millimeters in an inch document says so.
        contents.drawings[0].units = .millimeter
        #expect(contents.script.contains("units = mm"))
        let read = try DocumentContents(script: contents.script)
        #expect(read.drawings.map(\.units) == [.millimeter, .centimeter])
        // And it says its sizes as a drawing in that unit does.
        #expect(Drawing.Figures(units: .centimeter).length(12.5) == "1.25")
        #expect(Drawing.Figures(units: .inch).length(6.35) == ".250")
    }

    /// The documents in Examples/ save back as they are, byte for byte.
    /// A camera's target and fit and a study's section are lengths of the
    /// model like any other: said in the document's unit, and said again
    /// in another when it changes.
    @Test func aCamerasTargetAndASectionAreInTheDocumentsUnit() throws {
        let text = """
        @settings(defaultLengthUnit = in)

        Beam = box(length = 4, width = 0.5, height = 0.5, position = [2, 0.25, 0.25], material = "steel")
        Study = stress(resolution = 64, azimuth = 30deg, elevation = 20deg, target = [2, 0.25, 0.25], fitRadius = 2.5, section = { normal = [0, 1, 0], offset = 0.25 })
        Hero = render(azimuth = 30deg, elevation = 20deg, target = [1, 0.5, 0.125], fitRadius = 3)
        Sheet = drawing(of = [Beam]) {
          front = view(front, at = [70, 150])
          long = dimension(horizontal, on = front, between = [left, right])
        }
        """
        let contents = try DocumentContents(script: text)
        let view = try #require(contents.features.lazy.compactMap { feature -> StudyView? in
            if case let .structural(.study(study)) = feature.kind { return study.view }
            return nil
        }.first)
        #expect(view.target == [50.8, 6.35, 6.35] && view.fitRadius == 63.5)
        #expect(abs((view.section?.position ?? 0) - 6.35) < 1e-12)
        let render = try #require(contents.exports.renders.first)
        #expect(render.target == [25.4, 12.7, 3.175] && render.fitRadius == 76.2)

        // Saved, each is written as it was; and read again, the same text.
        let saved = contents.script
        for said in [
            "target = [2, 0.25, 0.25], fitRadius = 2.5", "section = { normal = [0, 1, 0], offset = 0.25 }",
            "target = [1, 0.5, 0.125], fitRadius = 3",
        ] { #expect(saved.contains(said), "\(said) in \(saved)") }
        #expect(try DocumentContents(script: saved).script == saved)

        // In millimeters, each is said in millimeters; and back in inches,
        // the text it was.
        var metric = contents
        metric.setLengthUnit(.millimeter)
        let inMillimeters = metric.script
        for said in [
            "target = [50.8, 6.35, 6.35], fitRadius = 63.5", "section = { normal = [0, 1, 0], offset = 6.35 }",
            "target = [25.4, 12.7, 3.175], fitRadius = 76.2",
        ] { #expect(inMillimeters.contains(said), "\(said) in \(inMillimeters)") }
        var back = try DocumentContents(script: inMillimeters)
        back.setLengthUnit(.inch)
        #expect(back.script == saved)

        // A camera's single-precision numbers come back exactly in any unit.
        let fine: Float = 12.345678
        for unit in LengthUnit.allCases {
            let written = ScriptNumber.$unit.withValue(unit) { ScriptNumber.exactLength(fine) }
            let read = try #require(Double(written))
            #expect(Float(read * unit.millimeters) == fine, "\(unit): \(written)")
        }
    }

    @Test func theExamplesSaveBackByteForByte() throws {
        let folder = Self.repository.appendingPathComponent("Examples")
        for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        where url.pathExtension == "dimensional" {
            let package = try DocumentPackage(directory: url)
            let written = DocumentPackage(try package.contents())
            #expect(Set(written.files.keys) == Set(package.files.keys), "\(url.lastPathComponent)")
            for (path, data) in package.files {
                #expect(written.files[path] == data, "\(url.lastPathComponent): \(path)")
            }
        }
    }

    /// Every document the repository has, written in each unit and read
    /// back, is the document it was, and written in its own unit again is
    /// the very text it was: every length the text has is written in the
    /// unit, and nothing that is not a length is.
    @Test(arguments: LengthUnit.allCases)
    func everyDocumentWrittenInAnyUnitReadsBackTheSame(_ unit: LengthUnit) throws {
        var documents = [(String, DocumentPackage)]()
        for name in ["Examples", "Tests/Fixtures"] {
            let folder = Self.repository.appendingPathComponent(name)
            for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            where url.pathExtension == "dimensional" {
                documents.append((url.lastPathComponent, try DocumentPackage(directory: url)))
            }
        }
        #expect(documents.count >= 3)
        // Written and read back once, as a save and an open do.
        func again(_ contents: DocumentContents) throws -> DocumentContents {
            let files = DocumentPackage(contents).files
            let model = try #require(files[DocumentPackage.modelFile].flatMap { String(data: $0, encoding: .utf8) })
            return try DocumentContents(script: model, files: files, settling: false)
        }
        for (name, package) in documents {
            let contents = try package.contents()
            var changed = contents
            changed.setLengthUnit(unit)
            var read = try again(changed)
            #expect(read.lengthUnit == unit)
            read.setLengthUnit(contents.lengthUnit)
            let (was, now) = (DocumentPackage(try again(contents)).files, DocumentPackage(read).files)
            #expect(Set(was.keys) == Set(now.keys), "\(name)")
            for (path, data) in was where Cadmium.isFile(path) {
                #expect(now[path] == data, "\(name) in \(unit.symbol): \(path)")
            }
        }
    }
}

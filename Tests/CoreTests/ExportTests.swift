// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

private let model = """
@settings(defaultLengthUnit = mm)

Bracket = body() {
  outline = sketch(on = XY) {
    bottom = line(start = [0, 0], end = [40, 0])
    right = line(start = [40, 0], end = [40, 20])
    top = line(start = [40, 20], end = [0, 20])
    left = line(start = [0, 20], end = [0, 0])
    coincident([bottom.end, right.start])
    coincident([right.end, top.start])
    coincident([top.end, left.start])
    coincident([left.end, bottom.start])
  }
  plate = extrude(outline, length = 5)
}
"""

private func sheet(_ name: String, title: String) -> String {
    """
    @cadmium(version = 1)

    \(name) = drawing(of = [Bracket.plate], size = A4, scale = "1:1", title = "\(title)") {
      front = view(front, at = [100, 150])
    }
    """
}

/// A document with two drawings, `Sheet` and `Iso`, exporting what `exports` says.
private func document(exports: ExportSettings? = nil) throws -> DocumentContents {
    let files: [String: Data] = [
        DocumentPackage.modelFile: Data(model.utf8),
        "Drawings/Sheet.cadmium": Data(sheet("Sheet", title: "Plate").utf8),
        "Drawings/Iso.cadmium": Data(sheet("Iso", title: "Plate iso").utf8),
    ]
    var contents = try DocumentPackage(files: files).contents()
    if let exports { contents.exports = exports }
    return contents
}

/// What a document's package says of its exports, in the file they are kept in.
private func exportsText(_ contents: DocumentContents) -> String? {
    DocumentPackage(contents).files[DocumentPackage.exportsFile].map { String(decoding: $0, as: UTF8.self) }
}

/// A document saved as a package and read back.
private func saved(_ contents: DocumentContents) throws -> DocumentContents {
    try DocumentPackage(files: DocumentPackage(contents).files).contents()
}

/// Whether two documents export the same. A render is its camera and its
/// picture: the text keeps no id for it, and reading gives it a new one.
private func same(_ a: ExportSettings, _ b: ExportSettings) -> Bool {
    guard a.renders.count == b.renders.count else { return false }
    var b = b
    for index in a.renders.indices { b.renders[index].id = a.renders[index].id }
    return a == b
}

private let documentURL = URL(fileURLWithPath: "/Projects/Bracket.dimensional")

@Suite struct ExportPlacementTests {
    @Test func oneExportGoesBesideTheDocumentNamedAfterIt() throws {
        var settings = ExportSettings()
        settings.step = true
        let plan = ExportPlan(settings, contents: try document(), name: "Bracket")
        let placed = plan.destinations(besides: documentURL)
        #expect(placed.map(\.url.path) == ["/Projects/Bracket.step"])
    }

    @Test func aDrawingAloneIsNamedAfterTheDocumentToo() throws {
        var settings = ExportSettings()
        settings.drawings = ["Iso"]
        let plan = ExportPlan(settings, contents: try document(), name: "Bracket")
        #expect(plan.destinations(besides: documentURL).map(\.url.path) == ["/Projects/Bracket.pdf"])
    }

    @Test func aDrawingIsWrittenAsWhatItsFormatSays() throws {
        var settings = ExportSettings()
        settings.drawings = ["Sheet", "Iso"]
        settings.drawingFormats = ["Iso": .jpeg]
        let contents = try document()
        let plan = ExportPlan(settings, contents: contents, name: "Bracket")
        #expect(plan.jobs.map(\.fileName).sorted() == ["Plate iso.jpg", "Plate.pdf"])
        #expect(plan.jobs.first { $0.kind == .drawing("Iso") }?.format == .jpeg)
        // Another format is another file, and the PDF is the one it was.
        var other = settings
        other.drawingFormats = ["Iso": .png]
        let again = ExportPlan(other, contents: contents, name: "Bracket")
        func key(_ plan: ExportPlan, _ name: String) -> String? {
            plan.jobs.first { $0.kind == .drawing(name) }.map { ExportFingerprint.of($0, design: "d", settings: plan.settings) }
        }
        #expect(key(plan, "Iso") != key(again, "Iso") && key(plan, "Sheet") == key(again, "Sheet"))
        #expect(key(plan, "Sheet") == "d drawing Sheet")
    }

    @Test func severalExportsGoInAFolderBesideTheDocument() throws {
        var settings = ExportSettings()
        settings.step = true
        settings.fcstd = true
        settings.drawings = ["Sheet", "Iso"]
        settings.renders = [ExportRender(name: "Hero", azimuth: 0.6, elevation: 0.4)]
        let contents = try document()
        let plan = ExportPlan(settings, contents: contents, name: "Bracket")
        let paths = plan.destinations(besides: documentURL).map(\.url.path)
        let drawings = contents.drawings.map { "/Projects/Bracket Exports/\($0.title).pdf" }
        #expect(paths == [
            "/Projects/Bracket Exports/Bracket.step",
            "/Projects/Bracket Exports/Bracket.FCStd",
        ] + drawings + ["/Projects/Bracket Exports/Hero.jpg"])
        #expect(plan.folder(besides: documentURL).path == "/Projects/Bracket Exports")
    }

    @Test func namesThatWouldClashAreToldApart() throws {
        var settings = ExportSettings()
        settings.renders = [
            ExportRender(name: "View", azimuth: 0, elevation: 0),
            ExportRender(name: "view", azimuth: 1, elevation: 0),
            ExportRender(name: "a/b", azimuth: 2, elevation: 0),
        ]
        let plan = ExportPlan(settings, contents: try document(), name: "Bracket")
        #expect(plan.jobs.map(\.fileName) == ["View.jpg", "view 2.jpg", "a-b.jpg"])
    }

    /// Copied or shared by itself, a thing goes by its own name, on or
    /// off, where a plan of it alone names it after the document.
    @Test func aThingHandedOverByItselfGoesByItsOwnName() throws {
        var settings = ExportSettings()
        settings.drawings = ["Iso"]
        settings.drawingFormats = ["Iso": .svg]
        var off = ExportRender(name: "a/b", azimuth: 0, elevation: 0)
        off.isEnabled = false
        settings.renders = [off]
        let contents = try document()
        func name(_ kind: ExportJob.Kind) -> String? {
            ExportPlan.job(kind, settings: settings, contents: contents, name: "Bracket")?.fileName
        }
        #expect(name(.drawing("Iso")) == "Plate iso.svg")
        #expect(name(.drawing("Sheet")) == "Plate.pdf")
        #expect(name(.render(off.id)) == "a-b.jpg")
        #expect(name(.step) == "Bracket.step")
        #expect(name(.drawing("Deleted")) == nil)
    }

    @Test func whatIsOffOrGoneIsNotExported() throws {
        var settings = ExportSettings()
        settings.drawings = ["Deleted"]
        var off = ExportRender(name: "Off", azimuth: 0, elevation: 0)
        off.isEnabled = false
        settings.renders = [off]
        settings.keepsUpdated = true
        let contents = try document()
        #expect(ExportPlan(settings, contents: contents, name: "Bracket").jobs.isEmpty)
        #expect(!settings.hasExports(in: contents))
    }
}

@Suite struct ExportSettingsTests {
    @Test func theSettingsAreSaidInTheDocumentsText() throws {
        var settings = ExportSettings()
        settings.step = true
        settings.drawings = ["Sheet"]
        settings.updatesOnClose = true
        settings.keepsUpdated = true
        var render = ExportRender(name: "Hero", azimuth: ScriptNumber.radians(45), elevation: 0.4)
        render.target = [1, 2, 3]
        render.width = 800
        render.height = 450
        // One not ticked is kept, and nothing says it is exported.
        var spare = ExportRender(name: "Spare", azimuth: 0.1, elevation: 0.2)
        spare.isEnabled = false
        settings.renders = [render, spare]
        let contents = try document(exports: settings)
        let text = try #require(exportsText(contents))
        #expect(text.hasPrefix("@cadmium(version = 1)\n\nHero = render(azimuth = 45deg, elevation = "))
        #expect(text.contains(", target = [1, 2, 3], size = [800, 450])\nSpare = render("))
        // A line to a thing exported, and when.
        #expect(text.hasSuffix(
            "\nexport(step)\nexport(Sheet)\nexport(Hero)\nupdateExports(onClose = true, onChange = true)\n"
        ))
        #expect(!text.contains("export(Spare)") && !text.contains("export(Iso)"))
        // And read back as it was.
        let read = try saved(contents)
        #expect(same(read.exports, settings))
        #expect(DocumentPackage(read).files == DocumentPackage(contents).files)
        // It is no part of the history's file.
        let history = String(decoding: try #require(DocumentPackage(contents).files[DocumentPackage.modelFile]), as: UTF8.self)
        #expect(!history.contains("export") && !history.contains("render"))
    }

    /// A camera's numbers are single precision, and a render's picture is
    /// told from another's by them: they come back exactly, whatever they
    /// are, and an angle is written in degrees with no more figures than
    /// that takes.
    @Test func aCamerasNumbersComeBackExactly() throws {
        var turned = ExportRender(name: "Turned", azimuth: -0.5175713, elevation: 0.270301)
        turned.roll = 0.005834446
        turned.zoom = 1.2320027
        turned.target = [7.119288, -7.3255353, 32.841682]
        turned.fitRadius = 84.33482
        turned.projection = "orthographic"
        turned.isLight = false
        var settings = ExportSettings()
        settings.renders = [turned, ExportRender(name: "Square", azimuth: ScriptNumber.radians(90), elevation: ScriptNumber.radians(-30))]
        let contents = try document(exports: settings)
        let read = try saved(contents).exports
        #expect(same(read, settings))
        #expect(read.renders.map(\.key) == settings.renders.map(\.key))
        let text = try #require(exportsText(contents))
        #expect(text.contains("Square = render(azimuth = 90deg, elevation = -30deg)"))
        #expect(text.contains("orthographic = true, dark = true)"))
        #expect(ScriptNumber.exactDegrees(0) == "0deg" && ScriptNumber.exact(Float(1)) == "1" && ScriptNumber.exact(Float(-0.0)) == "0")
    }

    @Test func aRayTracedRenderIsKeptAndOneThatIsNotIsWrittenAsItWas() throws {
        var traced = ExportRender(name: "Hero", azimuth: 0.6, elevation: 0.4)
        traced.isRayTraced = true
        traced.style = "visualized"
        let drawn = ExportRender(name: "Plain", azimuth: 0.1, elevation: 0.2)
        var settings = ExportSettings()
        settings.renders = [traced, drawn]
        let contents = try document(exports: settings)
        let read = try saved(contents).exports
        #expect(same(read, settings))
        #expect(read.renders.map(\.isRayTraced) == [true, false])
        // A different picture, so an export of it is made again.
        var same = traced
        same.isRayTraced = false
        #expect(same.key != traced.key)
        // It is said only where it is on.
        let text = try #require(exportsText(contents))
        #expect(text.components(separatedBy: "rayTraced").count == 2)
        #expect(text.contains("style = visualized, rayTraced = true)"))
    }

    @Test func aRendersLensLockAndFreeShapeAreKeptAndLeftOutOfOneWithout() throws {
        var framed = ExportRender(name: "Framed", azimuth: 0.6, elevation: 0.4)
        framed.fieldOfView = 31.5
        framed.isLocked = true
        framed.isFreeform = true
        let plain = ExportRender(name: "Plain", azimuth: 0.1, elevation: 0.2)
        var settings = ExportSettings()
        settings.renders = [framed, plain]
        let contents = try document(exports: settings)
        let read = try saved(contents).exports
        #expect(same(read, settings))
        #expect(read.renders.map(\.fieldOfView) == [31.5, ExportRender.standardFieldOfView])
        #expect(read.renders.map(\.isLocked) == [true, false])
        #expect(read.renders.map(\.isFreeform) == [true, false])
        // A different lens is a different picture; a lock or a free shape is not.
        var wider = framed
        wider.fieldOfView = 40
        #expect(wider.key != framed.key)
        var open = framed
        open.isLocked = false
        open.isFreeform = false
        #expect(open.key == framed.key)
        // Written only for the render that has them.
        let text = try #require(exportsText(contents))
        #expect(text.contains("fieldOfView = 31.5deg, locked = true, freeform = true)"))
        for word in ["fieldOfView", "locked", "freeform"] {
            #expect(text.components(separatedBy: word).count == 2)
        }
    }

    @Test func aDocumentThatExportsNothingKeepsNoFile() throws {
        let contents = try document()
        #expect(contents.exports.isDefault)
        #expect(DocumentPackage(contents).files[DocumentPackage.exportsFile] == nil)
    }

    /// Written by hand, as a build machine's script might: in the history's
    /// own file or in any other, with as little said as will do.
    @Test func whatIsWrittenByHandReads() throws {
        func read(_ exports: String, model more: String = "") throws -> DocumentContents {
            try DocumentPackage(files: [
                DocumentPackage.modelFile: Data((model + more).utf8),
                "Drawings/Sheet.cadmium": Data(sheet("Sheet", title: "Plate").utf8),
                "ci/exports.cadmium": Data(exports.utf8),
            ]).contents()
        }
        let settings = try read("""
        Hero = render(size = [8192, 100], fieldOfView = 150deg)
        Close-up = render(azimuth = 10deg, elevation = 0.5rad)
        export(step)
        export(Close-up)
        """, model: "\nexport(Sheet)\n").exports
        #expect(settings.step && !settings.fcstd && settings.drawings == ["Sheet"])
        #expect(settings.renders.map(\.name) == ["Hero", "Close-up"])
        #expect(settings.renders.map(\.isEnabled) == [false, true])
        #expect(settings.renders[0].width == 8192 && settings.renders[0].height == 100)
        #expect(settings.renders[0].fieldOfView == 150)
        #expect(settings.renders[0].azimuth == 0.785398 && settings.renders[1].elevation == 0.5)

        func failure(_ exports: String) -> String? {
            do { _ = try read(exports) } catch { return (error as? ScriptError)?.message }
            return nil
        }
        #expect(failure("export(Gone)")
            == "In ci/exports.cadmium: There is no drawing, bill of materials or render named 'Gone' to export.")
        // What no camera or picture can be is refused, not brought within
        // what one can.
        #expect(failure("Hero = render(size = [99999, 100])")
            == "In ci/exports.cadmium: A picture's size is [across, down], in pixels: whole numbers from 16 to 8192.")
        #expect(failure("Hero = render(fieldOfView = 900deg)") == "In ci/exports.cadmium: A field of view is from 0.5° to 150°.")
        #expect(failure("Hero = render(sparkle = true)") == "In ci/exports.cadmium: 'render' does not take an argument 'sparkle'.")
        // Said where the second of them is read: the drawing's file comes after.
        #expect(failure("Sheet = render()") == "In Drawings/Sheet.cadmium: There is already something named 'Sheet'.")
        // A feature may be in any file of Cadmium: it is read with the history.
        #expect(failure("pad = box()") == nil)
        #expect(failure("pad = box(sparkle = true)") == "In ci/exports.cadmium: 'box' does not take an argument 'sparkle'.")
        #expect(failure("step = render()") == "In ci/exports.cadmium: There is already something named 'step'.")
    }

    /// Exported as one file, a document says all of it in the one text.
    @Test func aDocumentInOneFileSaysWhatItExports() throws {
        var contents = try document()
        contents.exports.fcstd = true
        contents.exports.drawings = ["Iso"]
        contents.exports.renders = [ExportRender(name: "Hero", azimuth: 0.6, elevation: 0.4)]
        contents.exports.keepsUpdated = true
        let bom = contents.addBOM(named: "Parts")
        contents.exports.boms = [bom.name]
        contents.values = "wall = 3 mm"
        let text = contents.script
        #expect(text.hasSuffix(
            "\nexport(fcstd)\nexport(Iso)\nexport(Parts)\nexport(Hero)\nupdateExports(onChange = true)\n"
        ))
        let read = try DocumentContents(script: text)
        #expect(same(read.exports, contents.exports))
        #expect(read.boms.lists.map(\.name) == ["Parts"] && read.drawings.map(\.name) == ["Iso", "Sheet"])
        #expect(read.values == "wall = 3 mm")
        #expect(read.script == text)
        // And laid out as a package again, each thing is where its kind is put.
        #expect(DocumentPackage(read).files.keys.sorted() == [
            "Drawings/Iso.cadmium", "Drawings/Sheet.cadmium", "bom.cadmium", "exports.cadmium", "model.cadmium",
            "values.calcium",
        ])
    }

    /// `step` and `fcstd` are the model's in an `export`. A drawing may be
    /// called either all the same, and says what it is where it is exported.
    @Test func aDrawingCalledStepIsExportedApartFromTheModel() throws {
        var contents = try document()
        contents.drawings[0].name = "step"
        contents.exports.drawings = ["step"]
        let only = try #require(exportsText(contents))
        #expect(only == "@cadmium(version = 1)\n\nexport(drawing = step)\n")
        let read = try saved(contents)
        #expect(read.exports.drawings == ["step"] && !read.exports.step)
        contents.exports.step = true
        #expect(exportsText(contents) == "@cadmium(version = 1)\n\nexport(step)\nexport(drawing = step)\n")
        let both = try saved(contents)
        #expect(both.exports.drawings == ["step"] && both.exports.step)
    }

    /// A drawing is exported as a PDF unless its line says another format.
    @Test func aDrawingsFormatIsSaidWhereItIsExported() throws {
        var contents = try document()
        contents.exports.drawings = ["Sheet", "Iso"]
        contents.exports.drawingFormats = ["Iso": .svg, "Sheet": .dxf]
        let text = try #require(exportsText(contents))
        #expect(text == "@cadmium(version = 1)\n\nexport(Iso, format = svg)\nexport(Sheet, format = dxf)\n")
        let read = try saved(contents)
        #expect(read.exports == contents.exports)
        #expect(read.exports.format(ofDrawing: "Iso") == .svg && read.exports.format(ofDrawing: "Sheet") == .dxf)
        contents.exports.drawingFormats["Sheet"] = nil
        // Said of a PDF, it is read and not written again.
        let said = try DocumentContents(script: contents.script.replacingOccurrences(of: "export(Sheet)", with: "export(Sheet, format = pdf)"))
        #expect(said.exports == contents.exports && said.script == contents.script)
        // Only a drawing has one, and only one of these.
        func failure(_ line: String) -> String? {
            do {
                _ = try DocumentContents(script: contents.script + line + "\n")
                return nil
            } catch {
                return (error as? ScriptError)?.message
            }
        }
        #expect(failure("export(step, format = svg)") == "'format = svg' is for a drawing, and 'step' is not one.")
        #expect(failure("export(Sheet, format = tiff)") == "'format' is one of pdf, svg, dxf, png, jpeg, written without quotes.")
    }

    /// The sheet as each kind of file: a page, texts, and a picture of it.
    @Test func aSheetIsMadeIntoEachFormat() throws {
        let contents = try document()
        let drawing = try #require(contents.drawings.first)
        let sheet = drawing.rendered(DrawingGeometry.build(drawing, sources: [], values: [:]))
        #expect(try #require(sheet.data(as: .pdf)).prefix(4) == Data("%PDF".utf8))
        #expect(String(decoding: try #require(sheet.data(as: .svg)), as: UTF8.self).contains("<svg "))
        #expect(String(decoding: try #require(sheet.data(as: .dxf)), as: UTF8.self).hasPrefix("0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1009\n"))
        #expect(try #require(sheet.data(as: .png)).prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))
        #expect(try #require(sheet.data(as: .jpeg)).prefix(2) == Data([0xFF, 0xD8]))
        // A4 at 300 dots to the inch, and no bigger than the limit asked.
        let image = try #require(sheet.image())
        #expect(image.width == Int((sheet.size.x * 300 / 25.4).rounded()) && image.height == Int((sheet.size.y * 300 / 25.4).rounded()))
        let small = try #require(sheet.image(limit: 1000))
        #expect(max(small.width, small.height) == 1000)
    }

    @Test func theSettingsAreNotPartOfTheDesign() throws {
        var settings = ExportSettings()
        settings.step = true
        settings.renders = [ExportRender(name: "Hero", azimuth: 0.6, elevation: 0.4)]
        let plain = try document()
        let exporting = try document(exports: settings)
        #expect(ExportFingerprint.design(plain) == ExportFingerprint.design(exporting))
        // Nor is which file of the package a thing is kept in.
        var moved = plain
        moved.layout.homes[.drawing(moved.drawings[0].id)] = DocumentPackage.modelFile
        #expect(DocumentPackage(moved).files.keys.sorted() != DocumentPackage(plain).files.keys.sorted())
        #expect(ExportFingerprint.design(moved) == ExportFingerprint.design(plain))
        // A change to a drawing is one to the design.
        var changed = plain
        changed.drawings[0].title = "Another"
        #expect(ExportFingerprint.design(changed) != ExportFingerprint.design(plain))
    }
}

@Suite struct ExportFreshnessTests {
    @Test func filesAreStaleUntilWrittenAndAgainAfterAChange() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Bracket.dimensional")
        var settings = ExportSettings()
        settings.step = true
        settings.drawings = ["Sheet"]
        let contents = try document(exports: settings)
        let plan = ExportPlan(settings, contents: contents, name: "Bracket")
        #expect(ExportFingerprint.stale(plan, contents: contents, besides: url).count == 2)

        try FileManager.default.createDirectory(at: plan.folder(besides: url), withIntermediateDirectories: true)
        let design = ExportFingerprint.design(contents)
        for (job, file) in plan.destinations(besides: url) {
            try Data("x".utf8).write(to: file)
            ExportFingerprint.write(ExportFingerprint.of(job, design: design, settings: settings), to: file)
        }
        #expect(ExportFingerprint.stale(plan, contents: contents, besides: url).isEmpty)

        // When it exports is no change to what it exports.
        var keeping = contents
        keeping.exports.keepsUpdated = true
        let keepingPlan = ExportPlan(keeping.exports, contents: keeping, name: "Bracket")
        #expect(ExportFingerprint.stale(keepingPlan, contents: keeping, besides: url).isEmpty)

        // A change to the design makes them all stale.
        var changed = contents
        changed.values = "wall = 3 mm"
        #expect(ExportFingerprint.stale(plan, contents: changed, besides: url).count == 2)
    }
}

@Suite struct StepMergeTests {
    private func file(_ name: String, _ count: Int) -> String {
        var text = "ISO-10303-21;\nHEADER;\nFILE_NAME('\(name)');\nENDSEC;\nDATA;\n"
        for n in 1...count {
            text += "#\(n)=THING('it''s #\(n) of \(name)',\(n > 1 ? "#\(n - 1)" : "$"));\n"
        }
        return text + "ENDSEC;\nEND-ISO-10303-21;\n"
    }

    @Test func theSecondFilesEntitiesAreNumberedOnFromTheFirsts() {
        let merged = StepMerge.merge([file("a", 3), file("b", 2)])
        #expect(merged.hasPrefix("ISO-10303-21;\nHEADER;\nFILE_NAME('a');"))
        #expect(merged.contains("#3=THING('it''s #3 of a',#2);"))
        #expect(merged.contains("#4=THING('it''s #1 of b',$);"))
        #expect(merged.contains("#5=THING('it''s #2 of b',#4);"))
        #expect(merged.components(separatedBy: "DATA;").count == 2)
        #expect(merged.hasSuffix("ENDSEC;\nEND-ISO-10303-21;\n"))
    }

    @Test func oneFileIsItself() {
        #expect(StepMerge.merge([file("a", 2)]) == file("a", 2))
    }
}

@Suite struct FCStdExportTests {
    /// A cube's tessellation, two triangles a face, each face numbered.
    private func cube(at origin: SIMD3<Double> = .zero, size: Double = 10) -> (positions: [SIMD3<Double>], triangles: [UInt32], faces: [UInt32]) {
        let corners = (0..<8).map { i in
            origin + SIMD3(Double(i & 1), Double((i >> 1) & 1), Double((i >> 2) & 1)) * size
        }
        // Each face's corners, counterclockwise from outside.
        let quads: [[Int]] = [[0, 2, 3, 1], [4, 5, 7, 6], [0, 1, 5, 4], [2, 6, 7, 3], [0, 4, 6, 2], [1, 3, 7, 5]]
        var positions = [SIMD3<Double>](), triangles = [UInt32](), faces = [UInt32]()
        for (f, quad) in quads.enumerated() {
            // Corners repeated for each face, as the kernel's mesh has them.
            let base = UInt32(positions.count)
            positions += quad.map { corners[$0] }
            triangles += [base, base + 1, base + 2, base, base + 2, base + 3]
            faces += [UInt32(f + 1), UInt32(f + 1)]
        }
        return (positions, triangles, faces)
    }

    @Test func aCubeIsOneSolidOfSixFlatFaces() throws {
        let mesh = cube()
        let solid = FCStdExport.Solid(name: "Box", label: "Box", positions: mesh.positions, triangles: mesh.triangles, faces: mesh.faces)
        let shape = FCStdExport.brep(solid)
        #expect(shape.hasPrefix("CASCADE Topology V1"))
        #expect(shape.contains("\nSurfaces 6\n"))
        #expect(shape.contains("\nCurves 12\n"))
        #expect(shape.contains("\nSo\n"))
        #expect(!shape.contains("\nCo\n"))
        // 8 corners, 12 edges, 6 wires, 6 faces, a shell and a solid.
        #expect(shape.contains("\nTShapes 34\n"))
    }

    @Test func twoPiecesAreACompoundOfTwoSolids() {
        let a = cube(), b = cube(at: SIMD3(50, 0, 0))
        let solid = FCStdExport.Solid(
            name: "Pair", label: "Pair", positions: a.positions + b.positions,
            triangles: a.triangles + b.triangles.map { $0 + UInt32(a.positions.count) }, faces: a.faces + b.faces
        )
        let shape = FCStdExport.brep(solid)
        #expect(shape.components(separatedBy: "\nSo\n").count == 3)
        #expect(shape.contains("\nCo\n"))
    }

    @Test func anOpenShellIsNoSolid() {
        var mesh = cube()
        mesh.triangles.removeLast(6)
        mesh.faces.removeLast(2)
        let shape = FCStdExport.brep(FCStdExport.Solid(name: "Tray", label: "Tray", positions: mesh.positions, triangles: mesh.triangles, faces: mesh.faces))
        #expect(shape.contains("\nSh\n"))
        #expect(!shape.contains("\nSo\n"))
    }
}

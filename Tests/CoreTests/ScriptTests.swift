// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

private let bracket = """
// Written by hand: positions are rough, the constraints say what is meant.
@settings(defaultLengthUnit = mm)

Bracket = body() {
  outline = sketch(on = XY) {
    bottom = line(start = [0, 0], end = [38, 1])
    right = line(start = [38, 1], end = [41, 19])
    top = line(start = [41, 19], end = [1, 22])
    left = line(start = [1, 22], end = [0, 0])
    coincident([bottom.end, right.start])
    coincident([right.end, top.start])
    coincident([top.end, left.start])
    coincident([left.end, bottom.start])
    coincident([bottom.start, ORIGIN])
    horizontal(bottom)
    horizontal(top)
    vertical(left)
    vertical(right)
    horizontalDistance([bottom.start, bottom.end], 4cm)
    verticalDistance([bottom.start, top.end], 20)
  }
  plate = extrude(outline, length = 5)
  hole = sketch(on = offsetPlane(XY, offset = 5)) {
    c = circle(center = [10, 10], radius = 3)
    diameter(c, 8)
    horizontalDistance([ORIGIN, c.center], 12)
    verticalDistance([ORIGIN, c.center], 10)
  }
  bore = extrudeCut(hole)
  rounded = fillet(radius = 2, edges = [edge(plate.bottom, plate.right)])
}
"""

@Suite struct ScriptTests {
    private func volume(_ contents: DocumentContents, of name: String) async throws -> Double {
        let feature = try #require(contents.features.first { $0.name == name })
        let evaluation = await Evaluator().evaluate(contents)
        let state = try #require(evaluation.states[feature.id])
        #expect(state.error == nil)
        return try #require(state.info?.volume)
    }

    @Test func textWrittenByHandBuilds() async throws {
        let contents = try DocumentContents(script: bracket)
        #expect(contents.features.map(\.name) == ["outline", "plate", "hole", "bore", "rounded"])
        #expect(contents.bodies.first?.label == "Bracket")

        // The rough rectangle came out the size its dimensions say.
        guard case let .sketch(outline) = contents.features[0].kind else {
            Issue.record("not a sketch")
            return
        }
        #expect(isClose(outline.geometry[0].end, SIMD2(40, 0)))
        #expect(isClose(outline.geometry[2].start, SIMD2(40, 20)))

        let plate = try await volume(contents, of: "plate")
        #expect(abs(plate - 4000) < 1e-6)
        let bore = try await volume(contents, of: "bore")
        #expect(abs(bore - (4000 - .pi * 16 * 5)) < 1e-3)
        let rounded = try await volume(contents, of: "rounded")
        #expect(rounded < bore)
    }

    @Test func savingOverAPackageTouchesOnlyWhatChanged() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).dimensional")
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = DocumentPackage(files: [
            "model.cadmium": Data("a".utf8), "Imports/Screw.step": Data("screw".utf8),
            "Drawings/Sheet.cadmium": Data("sheet".utf8), "Values/Peg.calcium": Data("x = 1".utf8),
        ])
        let made = try first.update(folder)
        #expect(made.written == first.files.keys.sorted())
        #expect(made.removed.isEmpty)
        // Something not the package's, which a save leaves alone.
        let git = folder.appendingPathComponent(".git/HEAD")
        try FileManager.default.createDirectory(at: git.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("ref".utf8).write(to: git)
        // Nor what someone has put beside the model, in a folder of their
        // own or in none.
        let notes = folder.appendingPathComponent("README.md")
        let sheet = folder.appendingPathComponent("datasheets/Screw.pdf")
        try Data("notes".utf8).write(to: notes)
        try FileManager.default.createDirectory(at: sheet.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("pdf".utf8).write(to: sheet)

        func modified(_ path: String) throws -> Date? {
            try folder.appendingPathComponent(path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }
        let old = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes(
            [.modificationDate: old], ofItemAtPath: folder.appendingPathComponent("Imports/Screw.step").path
        )

        // The history changes, a drawing goes and with it its folder, and
        // a file comes to be where a folder was.
        let second = DocumentPackage(files: [
            "model.cadmium": Data("b".utf8), "Imports/Screw.step": Data("screw".utf8), "values": Data("y".utf8),
        ])
        let changed = try second.update(folder)
        #expect(changed.written == ["model.cadmium", "values"])
        #expect(changed.removed == ["Drawings/Sheet.cadmium", "Values/Peg.calcium"])
        #expect(try modified("Imports/Screw.step") == old)
        var there = second.files
        there["README.md"] = Data("notes".utf8)
        there["datasheets/Screw.pdf"] = Data("pdf".utf8)
        #expect(try DocumentPackage(directory: folder).files == there)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("drawings").path))
        #expect(try Data(contentsOf: git) == Data("ref".utf8))

        // Nothing changed, nothing written.
        let same = try second.update(folder)
        #expect(same.written.isEmpty && same.removed.isEmpty)
    }

    /// A package the system will not let the process list is a failure,
    /// where it was read as one with nothing in it: as iCloud Drive is to a
    /// process the privacy settings keep from it.
    @Test func aFolderThatCannotBeListedIsNotAnEmptyPackage() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).dimensional")
        defer { try? FileManager.default.removeItem(at: folder) }
        try DocumentPackage(files: [
            "model.cadmium": Data("a".utf8), "Drawings/Sheet.cadmium": Data("b".utf8),
        ]).write(to: folder)
        let drawings = folder.appendingPathComponent("Drawings")

        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
        #expect(throws: (any Error).self) { try DocumentPackage(directory: folder) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)

        // A folder in it, likewise, rather than the package without it.
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: drawings.path)
        #expect(throws: (any Error).self) { try DocumentPackage(directory: folder) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: drawings.path)

        #expect(try DocumentPackage(directory: folder).files.keys.sorted() == ["Drawings/Sheet.cadmium", "model.cadmium"])
    }

    @Test func namesThatDifferOnlyByCaseAreFilesOfTheirOwn() throws {
        // The Mac's volume takes Leg.calcium and leg.calcium for one file.
        var contents = try DocumentContents(script: """
        Leg = part() {
          values {
            wall = 2 mm
          }
          A = box(length = 1, width = 1, height = 1, position = [0.5, 0.5, 0.5])
        }
        leg = part() {
          values {
            wall = 7 mm
          }
          B = box(length = 1, width = 1, height = 1, position = [0.5, 0.5, 0.5])
        }
        Sheet = drawing(of = [Leg.A]) {
        }
        sheet = drawing(of = [leg.B]) {
        }
        """)
        contents.add(.step(Feature.StepImport(text: "ISO-10303-21;\n/* big */\nEND-ISO-10303-21;\n")), named: "Screw")
        contents.add(.step(Feature.StepImport(text: "ISO-10303-21;\n/* small */\nEND-ISO-10303-21;\n")), named: "screw")

        let package = DocumentPackage(contents)
        #expect(package.files.keys.sorted() == [
            "Drawings/Sheet.cadmium", "Drawings/sheet-2.cadmium", "Imports/Screw.step", "Imports/screw-2.step",
            "Parts/Leg.cadmium", "Parts/leg-2.cadmium", "Values/Leg.calcium", "Values/leg-2.calcium", "model.cadmium",
        ])
        #expect(package.files["Values/leg-2.calcium"] == Data("wall = 7 mm".utf8))
        let model = String(decoding: try #require(package.files[DocumentPackage.modelFile]), as: UTF8.self)
        // A part in no other is a file named after it.
        let second = String(decoding: try #require(package.files["Parts/leg-2.cadmium"]), as: UTF8.self)
        #expect(second.contains("leg = part(values = \"Values/leg-2.calcium\") {\n  B = box("))
        #expect(!model.contains("part("))
        #expect(model.contains("screw = importStep(\"Imports/screw-2.step\")"))

        // As a folder on disk and back, every file still there.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).dimensional")
        defer { try? FileManager.default.removeItem(at: folder) }
        try package.write(to: folder)
        let read = try DocumentPackage(directory: folder)
        #expect(read.files == package.files)
        let opened = try read.contents()
        #expect(opened.script == contents.script)
        let leg = try #require(opened.features.first { $0.name == "leg" })
        #expect(opened.values(in: .part(leg.id)) == "wall = 7 mm")
        #expect(opened.drawings.map(\.name).sorted() == ["Sheet", "sheet"])
        #expect(DocumentPackage(opened).files == package.files)

        // Saved over in place, the same, and nothing written the next time.
        let made = try package.update(folder)
        #expect(made.written.isEmpty && made.removed.isEmpty)
    }

    @Test func aFileRenamedOnlyInCaseIsRenamedOnDisk() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).dimensional")
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = DocumentPackage(files: ["model.cadmium": Data("a".utf8), "Values/Leg.calcium": Data("x = 1".utf8)])
        try first.update(folder)

        // The part Leg renamed leg: its file takes the new name, and the
        // name on disk is the one the history reads.
        let second = DocumentPackage(files: ["model.cadmium": Data("a".utf8), "Values/leg.calcium": Data("x = 1".utf8)])
        let renamed = try second.update(folder)
        #expect(renamed.written == ["Values/leg.calcium"])
        #expect(renamed.removed == ["Values/Leg.calcium"])
        #expect(try DocumentPackage(directory: folder).files == second.files)

        // And it is not renamed again, nor written, the next time.
        let same = try second.update(folder)
        #expect(same.written.isEmpty && same.removed.isEmpty)
    }

    /// The document's values in the text itself: Calcium in a block, kept
    /// as it is written, whatever it holds.
    @Test func aBlockOfValuesIsKeptAsWritten() throws {
        let box = "pad = box(length = 1, width = 1, height = 1, position = [0.5, 0.5, 0.5])"
        let written = [
            "wall = 2 mm",
            "wall = 2 mm\n",
            "# Fit\n\nThe peg slides.\n\n    peg = 5 mm\n    hole = peg + 0.1 mm =>\n",
            "}\n  }\n{\n",
            "say = \"a \\\\ b\" // not a comment\n\n\n",
            "\twide = 1 m\n   \nnarrow = 1 mm  ",
        ]
        for text in written {
            var contents = try DocumentContents(script: box, settling: false)
            contents.values = text
            let script = contents.script
            let read = try DocumentContents(script: script, settling: false)
            #expect(read.values == text)
            #expect(read.script == script)
        }
        // Written by hand, set in as far as the statement it is in.
        let byHand = try DocumentContents(script: "values {\n  wall = 2 mm\n\tbore = 6 mm\n}\n" + box, settling: false)
        #expect(byHand.values == "wall = 2 mm\nbore = 6 mm")
        #expect(throws: ScriptError.self) { try DocumentContents(script: "values { wall = 2 mm }\n" + box) }
        #expect(throws: ScriptError.self) { try DocumentContents(script: "values {\n  wall = 2 mm\n" + box) }
        #expect(throws: ScriptError.self) { try DocumentContents(script: "values {\n}\nvalues {\n}\n" + box) }
        // A part's are in its braces, and are said no other way.
        #expect(throws: ScriptError(line: 2, "A part's values are written in the part's braces: Fixture = part() { values { … } }.")) {
            try DocumentContents(script: "Leg = part()\nvalues(of = Leg) {\n  wall = 2 mm\n}\n")
        }

        // In a package they are a file of their own.
        var contents = try DocumentContents(script: box)
        contents.values = "wall = 2 mm\n"
        #expect(DocumentPackage(contents).files.keys.sorted() == [DocumentPackage.modelFile, DocumentPackage.valuesFile])
        // Unless they were written in the history's file, and then they
        // stay in it.
        var package = DocumentPackage(files: [DocumentPackage.modelFile: Data(contents.script.utf8)])
        let read = try package.contents()
        #expect(read.values == "wall = 2 mm\n")
        #expect(DocumentPackage(read).files == package.files)
        // Said in both, which a save could keep only one of, is a mistake.
        package.files[DocumentPackage.valuesFile] = Data("wall = 3 mm".utf8)
        #expect(throws: ScriptError.self) { try package.contents() }
    }

    /// Each thing is written back to the file it was read from, where that
    /// is not the one its kind is put in.
    /// A part in no other is a file of its own, named after it, and the
    /// parts' files are one history: one may use what is in another, and
    /// the order of the parts is kept.
    @Test func eachPartInNoOtherIsAFileNamedAfterIt() throws {
        let contents = try DocumentContents(script: """
        Test Rig = part() {
          stand = box(length = 10, width = 10, height = 10, position = [5, 5, 5])
          Frame = part() {
            rail = box(length = 40, width = 4, height = 4, position = [20, 2, 2])
          }
        }
        Lid = part() {
          Cap = body() {
            cap = box(length = 10, width = 10, height = 2, position = [5, 5, 1])
            mark = sketch(on = Test Rig.stand.end) {
              ring = circle(center = [5, 5], radius = 2)
            }
            boss = extrude(mark, length = 3)
          }
        }
        loose = sphere(radius = 3)
        """)
        let files = DocumentPackage(contents).files
        func text(_ path: String) -> String { files[path].map { String(decoding: $0, as: UTF8.self) } ?? "" }
        #expect(files.keys.sorted() == ["Parts/Lid.cadmium", "Parts/Test Rig.cadmium", "model.cadmium"])
        // Written under what it is called, as a body is.
        #expect(text("Parts/Test Rig.cadmium").hasPrefix("@cadmium(version = 1)\n\nTest Rig = part() {\n  stand = box("))
        #expect(text("Parts/Test Rig.cadmium").contains("\n  Frame = part() {\n    rail = box("))
        #expect(text("Parts/Lid.cadmium").contains("mark = sketch(on = Test Rig.stand.end) {"))
        // The model keeps what is in no part, and the parts' order where
        // it is not their files'.
        #expect(text("model.cadmium").contains("\nloose = sphere(radius = 3)\n\nparts([Test Rig, Lid])\n"))
        #expect(!text("model.cadmium").contains("part("))
        let read = try DocumentPackage(files: files).contents()
        #expect(read.features.map(\.name) == contents.features.map { $0.name == "Rig" ? "Test Rig" : $0.name })
        #expect(read.script == contents.script)
        #expect(DocumentPackage(read).files == files)

        // In the order of their files, nothing says the order.
        var swapped = contents
        let lid = swapped.features.filter { ["Lid", "cap", "mark", "boss"].contains($0.name) }
        swapped.features = lid + swapped.features.filter { !["Lid", "cap", "mark", "boss"].contains($0.name) }
        #expect(!String(decoding: DocumentPackage(swapped).files["model.cadmium"] ?? Data(), as: UTF8.self).contains("parts("))

        // A mistake in a part's file is said as that file's.
        var broken = files
        broken["Parts/Lid.cadmium"] = Data("Lid = part() {\n  cap = box(sparkle = true)\n}\n".utf8)
        #expect(throws: ScriptError(line: 2, "In Parts/Lid.cadmium: 'box' does not take an argument 'sparkle'.")) {
            try DocumentPackage(files: broken).contents()
        }
    }

    @Test func whatWasReadFromAFileIsWrittenBackToIt() throws {
        let files: [String: Data] = [
            DocumentPackage.modelFile: Data("""
            Leg = part(values = "shared/leg.calcium") {
              A = box(length = 1, width = 1, height = 1, position = [0.5, 0.5, 0.5])
            }
            Screw = importStep("vendor/screw.step")
            Inline = drawing(of = [Leg.A]) {
            }
            export(step)
            """.utf8),
            "shared/leg.calcium": Data("wall = 2 mm\n".utf8),
            "vendor/screw.step": Data("ISO-10303-21;\n/* a screw */\nEND-ISO-10303-21;\n".utf8),
            // Before the file that has what it exports: it is found all the same.
            "ci/exports.cadmium": Data("export(Sheet)\nexport(Hero)\nupdateExports(onClose = true)\n".utf8),
            "docs/sheets.cadmium": Data("""
            Sheet = drawing(of = [Leg.A]) {
            }
            Parts = bom()
            item(Leg.A, cost = 2)
            Hero = render(azimuth = 45deg, elevation = 30deg)
            """.utf8),
            "Drawings/Usual.cadmium": Data("Usual = drawing(of = [Leg.A]) {\n}\n".utf8),
            "README.md": Data("notes".utf8),
        ]
        var contents = try DocumentPackage(files: files).contents()
        #expect(contents.drawings.map(\.name) == ["Inline", "Sheet", "Usual"])
        #expect(contents.exports.step && contents.exports.drawings == ["Sheet"] && contents.exports.updatesOnClose)
        #expect(contents.exports.renders.map(\.isEnabled) == [true])

        let saved = DocumentPackage(contents).files
        #expect(saved.keys.sorted() == [
            "Drawings/Usual.cadmium", "Parts/Leg.cadmium", "ci/exports.cadmium", "docs/sheets.cadmium",
            "model.cadmium", "shared/leg.calcium", "vendor/screw.step",
        ])
        func text(_ path: String) -> String { saved[path].map { String(decoding: $0, as: UTF8.self) } ?? "" }
        #expect(text("Parts/Leg.cadmium").contains("Leg = part(values = \"shared/leg.calcium\") {\n  A = box("))
        #expect(text("model.cadmium").contains("Screw = importStep(\"vendor/screw.step\""))
        #expect(text("model.cadmium").contains("\nInline = drawing(of = [Leg.A]) {"))
        #expect(text("model.cadmium").hasSuffix("\nexport(step)\n"))
        #expect(text("ci/exports.cadmium") == "@cadmium(version = 1)\n\nexport(Sheet)\nexport(Hero)\nupdateExports(onClose = true)\n")
        #expect(text("docs/sheets.cadmium").contains("\nSheet = drawing(of = [Leg.A]) {"))
        #expect(text("docs/sheets.cadmium").hasSuffix(
            "\nParts = bom()\n\nitem(Leg.A, cost = 2)\n\nHero = render(azimuth = 45deg, elevation = 30deg)\n"
        ))
        #expect(saved["shared/leg.calcium"] == files["shared/leg.calcium"] && saved["vendor/screw.step"] == files["vendor/screw.step"])
        // And again the same, from what was written.
        #expect(DocumentPackage(try DocumentPackage(files: saved).contents()).files == saved)

        // What is new goes where its kind is put, and a thing renamed stays
        // in the file it is in.
        let a = try #require(contents.features.first { $0.name == "A" })
        var added = contents.drawings[0]
        added.id = UUID()
        added.name = "Added"
        contents.drawings.append(added)
        contents.drawings[1].name = "Renamed"
        contents.exports.drawings = ["Renamed"]
        contents.exports.fcstd = true
        _ = contents.addBOM(named: "Spares")
        let later = DocumentPackage(contents).files
        func after(_ path: String) -> String { later[path].map { String(decoding: $0, as: UTF8.self) } ?? "" }
        #expect(after("Drawings/Added.cadmium").contains("Added = drawing(of = [Leg.\(a.name)]) {"))
        #expect(after("docs/sheets.cadmium").contains("\nRenamed = drawing("))
        #expect(after("ci/exports.cadmium").contains("export(Renamed)\n"))
        #expect(after(DocumentPackage.exportsFile) == "@cadmium(version = 1)\n\nexport(fcstd)\n")
        #expect(after(DocumentPackage.bomFile) == "@cadmium(version = 1)\n\nSpares = bom()\n")
    }

    @Test func whatOfAPackageIsTheDocument() throws {
        for path in ["model.cadmium", "notes/more.cadmium", "values.calcium", "Imports/a.step", "Decals/x.png", "Values/Leg.calcium"] {
            #expect(DocumentPackage.isOwn(path), "\(path)")
        }
        for path in [
            "README.md", "vendor/screw.step", "notes.calcium", "imports", ".git/x.cadmium", ".cache/meshes",
            "sub/Other.dimensional/model.cadmium",
        ] {
            #expect(!DocumentPackage.isOwn(path), "\(path)")
        }
        let files: [String: Data] = [
            DocumentPackage.modelFile: Data("Screw = importStep(\"vendor/screw.step\")\n".utf8),
            "vendor/screw.step": Data("ISO-10303-21;\nEND-ISO-10303-21;\n".utf8),
            "vendor/unused.step": Data("y".utf8), "README.md": Data("z".utf8), ".cache/meshes": Data(),
            // Another document kept in this one's package is not this one.
            "Old.dimensional/model.cadmium": Data("pad = box(length = 1, width = 1, height = 1, position = [0.5, 0.5, 0.5])\n".utf8),
        ]
        #expect(DocumentPackage.document(files).keys.sorted() == ["model.cadmium", "vendor/screw.step"])
        #expect(try DocumentPackage(files: files).contents().features.map(\.name) == ["Screw"])
        // A change to what is not the document is none to it.
        var changed = files
        changed["README.md"] = Data("other".utf8)
        changed["Old.dimensional/model.cadmium"] = nil
        #expect(MeshCache.key(of: changed) == MeshCache.key(of: files))
        changed["vendor/screw.step"] = Data("other".utf8)
        #expect(MeshCache.key(of: changed) != MeshCache.key(of: files))
    }

    /// A save is written into a copy that is put in the package's place a
    /// while later. Looked at in between, or afterwards, the package is
    /// as the document left it, and only something else is a change.
    @Test func aSaveOnItsWayIntoThePackageIsNoChangeFromOutside() {
        func files(_ height: Int) -> [String: Data] {
            [DocumentPackage.modelFile: Data("pad = box(length = 1, width = 1, height = \(height))\n".utf8)]
        }
        var known = KnownPackage()
        // Asked outside `#expect`, which takes what it is given as it is.
        func knows(_ found: [String: Data]) -> Bool { known.knows(found) }
        #expect(known.latest == nil)
        #expect(!knows(files(1)))
        known = KnownPackage(files: files(1))
        // Written, and the package still holds what it did.
        known.wrote(files(2))
        #expect(known.latest == files(2))
        #expect(knows(files(1)))
        #expect(known.files == files(1))
        // Put in its place: that is what it holds now, and what it held
        // before, back again, is someone else's doing.
        #expect(knows(files(2)))
        #expect(known.files == files(2))
        #expect(!knows(files(1)))
        // What is not the document does not come into it.
        var beside = files(2)
        beside["README.md"] = Data("notes".utf8)
        #expect(knows(beside))
        #expect(!knows(files(3)))
        // Saved again and again with nobody looking in between.
        known.wrote(files(3))
        known.wrote(files(4))
        known.wrote(files(5))
        #expect(knows(files(4)))
        #expect(!knows(files(3)))
        #expect(knows(files(5)))
        #expect(!knows(files(4)))
        // A document saved for the first time has read nothing.
        known = KnownPackage()
        known.wrote(files(1))
        #expect(known.latest == files(1))
        #expect(!knows(files(2)))
        #expect(knows(files(1)))
        #expect(known.files == files(1))
    }

    @Test func savingTwiceGivesTheSameText() throws {
        let once = try DocumentContents(script: bracket).script
        let twice = try DocumentContents(script: once).script
        #expect(once == twice)
        #expect(once.hasPrefix("@cadmium(version = \(Cadmium.version))\n@settings(defaultLengthUnit = mm)\n"))
        #expect(once.contains("horizontalDistance([bottom.start, bottom.end], 40)\n"))
    }

    @Test func aDimensionChangedInTheTextMovesTheSketch() async throws {
        let saved = try DocumentContents(script: bracket).script
        let edited = saved.replacingOccurrences(
            of: "horizontalDistance([bottom.start, bottom.end], 40)", with: "horizontalDistance([bottom.start, bottom.end], 50)"
        )
        #expect(edited != saved)
        let contents = try DocumentContents(script: edited)
        let plate = try await volume(contents, of: "plate")
        #expect(abs(plate - 5000) < 1e-6)
    }

    @Test func aDimensionsValueIsItsArgument() throws {
        let saved = try DocumentContents(script: bracket).script
        #expect(saved.contains("diameter(c, 8)\n"), "\(saved)")
        // Its value is given once, as an argument, and a dimension has one.
        for wrong in ["diameter(c) == 8", "diameter(c, 8, 8)", "diameter(c)", "horizontal(c, 8)"] {
            #expect(throws: (any Error).self) {
                try DocumentContents(script: bracket.replacingOccurrences(of: "diameter(c, 8)", with: wrong))
            }
        }
    }

    @Test func aHoleIsSizedByItsThreadOrByTheScrewItLetsThrough() throws {
        func drilled(_ holes: [String]) -> String {
            bracket.replacingOccurrences(of: "  bore = extrudeCut(hole)\n", with: holes.map { "  \($0)\n" }.joined())
        }
        let contents = try DocumentContents(script: drilled([
            #"tapped = hole(hole, extent = throughAll, thread = { size = "M12x1.75", class = "6H" })"#,
            #"free = hole(hole, extent = throughAll, clearance = { size = "M12x1.75" })"#,
            #"fine = hole(hole, depth = 3, clearance = { size = "M12x1.75", fit = fine })"#,
            #"own = hole(hole, extent = throughAll, thread = { size = "M12x1.75", class = "6H" }, diameter = 10.5)"#,
            // A `var` diameter is only what its thread worked out to once.
            #"stale = hole(hole, extent = throughAll, thread = { size = "M10x1.5", class = "6H" }, diameter = var 10.2)"#,
        ]))
        func hole(_ name: String) throws -> Feature.Hole {
            guard case let .hole(hole) = try #require(contents.features.first { $0.name == name }).kind else {
                throw ScriptError(line: 0, "\(name) is not a hole")
            }
            return hole
        }
        #expect(try hole("tapped").diameter == 10.2)
        #expect(try hole("free").diameter == 13.5)
        #expect(try hole("free").thread == nil)
        #expect(try hole("free").clearance == Feature.Hole.Clearance(size: "M12x1.75"))
        #expect(try hole("fine").diameter == 13)
        #expect(try hole("own").diameter == 10.5)
        #expect(try hole("stale").diameter == 8.5)
        let recipe = HoleRecipe(hole: try hole("fine"))
        #expect(recipe.fit == .clearance && recipe.clearanceClass == .fine && recipe.diameter == 13)
        #expect(recipe.title == "Clearance M12 fine")

        let saved = contents.script
        for line in [
            #"tapped = hole(hole, extent = throughAll, thread = { size = "M12x1.75", class = "6H" }, diameter = var 10.2)"#,
            #"free = hole(hole, extent = throughAll, clearance = { size = "M12x1.75" }, diameter = var 13.5)"#,
            #"fine = hole(hole, depth = 3, clearance = { size = "M12x1.75", fit = fine }, diameter = var 13)"#,
            #"own = hole(hole, extent = throughAll, thread = { size = "M12x1.75", class = "6H" }, diameter = 10.5)"#,
            #"stale = hole(hole, extent = throughAll, thread = { size = "M10x1.5", class = "6H" }, diameter = var 8.5)"#,
        ] {
            #expect(saved.contains(line), "\(line)")
        }
        #expect(try DocumentContents(script: saved).script == saved)
        // A clearance hole is set in the recipe as one.
        var made = try hole("tapped")
        recipe.apply(to: &made)
        #expect(made.thread == nil && made.clearance == Feature.Hole.Clearance(size: "M12x1.75", fit: .fine) && made.diameter == 13)

        for wrong in [
            // A clearance hole is not threaded, and says its screw, which
            // is not said as a thread.
            #"wrong = hole(hole, extent = throughAll, thread = { size = "M6x1" }, clearance = { size = "M6x1" })"#,
            #"wrong = hole(hole, extent = throughAll, clearance = { fit = fine }, diameter = 6)"#,
            #"wrong = hole(hole, extent = throughAll, thread = { size = "M6x1" }, clearance = true)"#,
            // A fit is a clearance hole's, and one of the three.
            #"wrong = hole(hole, extent = throughAll, thread = { size = "M6x1", fit = fine })"#,
            #"wrong = hole(hole, extent = throughAll, clearance = { size = "M6x1", fit = snug })"#,
            // With nothing to size it, a hole says its diameter.
            #"wrong = hole(hole, extent = throughAll)"#,
            // ASME B18.2.8's table here has no 9/16 row.
            #"wrong = hole(hole, extent = throughAll, clearance = { size = "9/16-12 UNC", fit = close })"#,
        ] {
            #expect(throws: (any Error).self, "\(wrong)") { try DocumentContents(script: drilled([wrong])) }
        }
    }

    /// A name runs on through spaces and hyphens, and is in backquotes only
    /// where it would not read as it is.
    @Test func aNameIsInBackquotesOnlyWhereItHasToBe() throws {
        let names = ["Slow-Axis Lens 2", "true north", "`1/4-20 hole`", "`Pad (copy)`", "`Two  spaces`", "`var 2`", "`A - B`"]
        let text = names.map { "\($0) = box(length = 4, width = 4, height = 4)\n" }.joined()
            + "marks = sketch(on = Slow-Axis Lens 2.end) {\n  e0 = circle(center = [var 0, var 0], radius = var 1)\n}\n"
        let contents = try DocumentContents(script: text)
        #expect(contents.features.dropLast().map(\.name) == names.map { $0.replacingOccurrences(of: "`", with: "") })
        for name in names + ["marks = sketch(on = Slow-Axis Lens 2.end)"] {
            #expect(contents.script.contains("\n\(name)"), "\(name)")
        }
        // A piece of a sketch is one word: faces are named after it.
        #expect(throws: ScriptError.self) { try DocumentContents(script: text.replacingOccurrences(of: "e0 =", with: "big hole =")) }
    }

    /// In backquotes a word of the notation's is a name: a part called
    /// `true` once saved and would not open again.
    @Test func aNameInBackquotesIsNeverAWordOfTheNotation() throws {
        let contents = try DocumentContents(script: """
        `true` = part() {
          `false` = body() {
            block = box(length = 4, width = 4, height = 4)
          }
          rounded = body() {
            post = box(length = 2, width = 2, height = 9)
            cut(`false`.block)
          }
        }
        Copy = instance(`true`, position = [0, 60, 0])
        `var` = drawing(of = [`true`]) {
          front = view(front)
        }
        """)
        #expect(contents.features.first { $0.isPart }?.label == "true")
        #expect(try DocumentContents(script: contents.script).script == contents.script)
        #expect(contents.script.contains("instance(`true`"))
    }

    /// What a thing is called is one line, however it is set: a break in a
    /// drawing's title was one in its file's name.
    @Test func whatAThingIsCalledIsOneLine() throws {
        var contents = try DocumentContents(script: """
        Lid = body() {
          block = box(length = 4, width = 4, height = 4)
        }
        Sheet = drawing(of = [Lid]) {
          front = view(front)
        }
        """)
        let said = "Top\r\n\tlid\u{1}\u{2028}2\n"
        contents.features[0].bodyName = said
        contents.drawings[0].title = said
        #expect(contents.features[0].bodyName == "Top lid 2")
        #expect(contents.drawings[0].title == "Top lid 2")
        contents.rename(contents.features[0].id, to: said)
        #expect(contents.features[0].label == "Top lid 2")
        #expect(ExportPlan.plain(said) == "Top lid 2")
        #expect(try DocumentContents(script: contents.script).script == contents.script)
        for wrong in ["`a\nb` = box(length = 4, width = 4, height = 4)", "Sheet = drawing(title = \"a\\nb\")"] {
            #expect(throws: ScriptError.self, "\(wrong)") { try DocumentContents(script: wrong) }
        }
        // And text that may have breaks is still XML with a character in it
        // that XML has no way to say.
        #expect("a\u{1} <b>\n\"&\"".xmlEscaped == "a &lt;b&gt;\n&quot;&amp;&quot;")
    }

    @Test func everyKindOfFeatureSurvivesTheText() throws {
        var contents = DocumentContents()
        var box = Feature.Box()
        box.length = 30
        box.placement = Placement(position: SIMD3(1, 2, 3), axis: SIMD3(0, 1, 0), angle: 30)
        let plate = contents.add(.box(box), named: "Plate")
        var cylinder = Feature.Cylinder()
        cylinder.radius = 2.5
        let bore = contents.add(.cylinder(cylinder), named: "Bore")
        contents.add(.sphere(Feature.Sphere()), named: "Ball")
        contents.add(.cone(Feature.Cone()), named: "Cone")
        contents.add(.torus(Feature.Torus()), named: "Ring")
        let cut = contents.add(
            .boolean(Feature.Boolean(operation: .cut, target: plate.id, tools: [bore.id])), named: "Cut"
        )
        let edges = [
            EdgeReference(a: "Plate.top", b: "Bore.side"), EdgeReference(a: "Plate.top", b: "Plate.x0", exact: false),
        ]
        let fillet = contents.add(.fillet(Feature.Blend(target: cut.id, edges: edges, size: 0.5)), named: "Fillet")
        let chamfer = contents.add(
            .chamfer(Feature.Blend(target: fillet.id, edges: [edges[1]], size: 0.25)), named: "Chamfer"
        )
        let moved = contents.add(
            .move(Feature.Move(target: chamfer.id, placement: Placement(position: SIMD3(0, 0, 7)))), named: "Moved"
        )
        var mirror = Feature.Mirror(target: moved.id)
        mirror.normal = SIMD3(0, 1, 0)
        contents.add(.mirror(mirror), named: "Mirror")
        var sketch = Feature.Sketch()
        sketch.plane = Placement(position: SIMD3(0, -4, 0), axis: SIMD3(1, 0, 0), angle: 90)
        _ = sketch.add(SketchGeometry(kind: .circle, center: SIMD2(3, 4), radius: 2))
        let profile = contents.add(.sketch(sketch), named: "Profile")
        var revolve = Feature.Revolve(sketch: profile.id)
        revolve.axis = .line(origin: SIMD3(0, 0, 4), direction: SIMD3(0, 0, 1))
        revolve.angle = 180
        contents.add(.revolve(revolve), named: "Turned")
        contents.add(.step(Feature.StepImport(text: "ISO-10303-21;\n'a \"quoted\" \\ name'\n")), named: "var")
        contents.features[1].isHidden = true
        contents.features[2].isSuppressed = true
        contents.features[3].color = SIMD3(1, 0.5, 0.25)
        contents.features[4].color = SIMD3(1, 128.0 / 255, 0)

        let text = contents.script
        let back = try DocumentContents(script: text)
        #expect(back.script == text)
        // The same features, but for the ids, which a document does not
        // keep, and for their order: a body's are together, in its
        // braces. The body is called what it went by, and the tool made
        // for it is said to be in it.
        var expected = contents
        expected.features[0].bodyName = "Body"
        expected.features[1].inBody = plate.id
        #expect(text.contains("\nBody = body() {\n  Plate = box("))
        #expect(text.contains("\n  Bore = cylinder(radius = 2.5, height = 10, union = false") && text.contains("\n  Cut = cut(Bore"), "\(text)")
        var ids = [UUID: UUID]()
        for old in back.features { ids[old.id] = try #require(expected.features.first { $0.name == old.name }, "\(old.name) in \(text)").id }
        var restored = back
        for index in restored.features.indices {
            restored.features[index].id = ids[restored.features[index].id]!
            restored.features[index].replaceInputs { ids[$0]! }
        }
        #expect(restored.features.count == contents.features.count)
        #expect(restored.features.map(\.name) == [
            "Plate", "Bore", "Cut", "Fillet", "Chamfer", "Moved", "Mirror", "Ball", "Cone", "Ring", "Profile", "Turned", "var",
        ])
        for a in restored.features where a.name != "Profile" {
            #expect(a == expected.features.first { $0.name == a.name }, "\(a.name)")
        }
        #expect(text.contains("Plate = box(length = 30, width = 10, height = 10, position = [1, 2, 3], "
                + "axis = [0, 1, 0], angle = 30deg)"))
        #expect(text.contains("Profile = sketch(on = offsetPlane(XZ, offset = 4)) {"))
        #expect(text.contains("`var` = importStep("))
    }

    @Test func aPackageKeepsStepFilesBesideTheHistory() throws {
        let step = "ISO-10303-21;\n/* a \"quoted\" name */\nEND-ISO-10303-21;\n"
        var contents = DocumentContents()
        contents.add(.step(Feature.StepImport(text: step)), named: "Screw")
        contents.add(.step(Feature.StepImport(text: step + "/* another */")), named: "Nut")
        contents.add(.box(Feature.Box()), named: "Box")

        let package = DocumentPackage(contents)
        #expect(package.files.keys.sorted() == ["Imports/Nut.step", "Imports/Screw.step", "model.cadmium"])
        // The STEP is the file's bytes, untouched, and the history only names it.
        #expect(package.files["Imports/Screw.step"] == Data(step.utf8))
        let model = String(decoding: try #require(package.files["model.cadmium"]), as: UTF8.self)
        #expect(model.contains("Screw = importStep(\"Imports/Screw.step\")\n"))
        #expect(model.contains("Nut = importStep(\"Imports/Nut.step\")\n"))
        #expect(!model.contains("ISO-10303"))

        let back = try package.contents()
        #expect(back.script == contents.script)

        // As a folder on disk and back.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).dimensional")
        defer { try? FileManager.default.removeItem(at: folder) }
        try package.write(to: folder)
        #expect(try DocumentPackage(directory: folder).files == package.files)
        #expect(try DocumentContents.open(folder).contents.script == contents.script)

        // As one file, the STEP goes inside it.
        let flat = try DocumentContents(data: contents.encoded())
        #expect(flat.script == contents.script)
        #expect(contents.script.contains("importStep(text = \"ISO-10303-21;"))

        var broken = package
        broken.files["Imports/Screw.step"] = nil
        #expect(throws: ScriptError(line: 4, "There is no file 'Imports/Screw.step' in the document.")) {
            try broken.contents()
        }
        #expect(throws: KernelError("The document has no model.cadmium.")) {
            try DocumentPackage(files: [:]).contents()
        }
    }

    @Test func aFeatureIsRepeatedAcrossAPlane() async throws {
        // A plate with a hole to one side, the hole repeated on the other,
        // then a boss the same way.
        let text = """
        Body = body() {
          outline = sketch(on = XY) {
            a = line(start = [-30, -10], end = [30, -10])
            b = line(start = [30, -10], end = [30, 10])
            c = line(start = [30, 10], end = [-30, 10])
            d = line(start = [-30, 10], end = [-30, -10])
          }
          plate = extrude(outline, length = 5)
          hole = sketch(on = XY) {
            c = circle(center = [20, 0], radius = 4)
          }
          bore = extrudeCut(hole, length = 5, reversed = false)
          bores = mirrorFeatures([bore], origin = [0, 0, 0], normal = [1, 0, 0])
          post = sketch(on = offsetPlane(XY, offset = 5)) {
            c = circle(center = [10, 0], radius = 2)
          }
          boss = extrude(post, length = 3)
          both = mirrorFeatures([bore, boss], origin = [0, 0, 0], normal = [1, 0, 0])
        }
        """
        let contents = try DocumentContents(script: text)
        let plate = 60.0 * 20 * 5, bore = Double.pi * 16 * 5, boss = Double.pi * 4 * 3
        #expect(abs(try await volume(contents, of: "bore") - (plate - bore)) < 0.05)
        #expect(abs(try await volume(contents, of: "bores") - (plate - 2 * bore)) < 0.05)
        #expect(abs(try await volume(contents, of: "boss") - (plate - 2 * bore + boss)) < 0.05)
        // Both again: the bore's copy falls where the second bore already
        // is and removes nothing more, the boss's copy lands opposite it.
        #expect(abs(try await volume(contents, of: "both") - (plate - 2 * bore + 2 * boss)) < 0.05)

        // It stays in its body, and the features it repeats stay where they are.
        let body = try #require(contents.bodies.first)
        #expect(contents.bodies.count == 1)
        #expect(body.features.compactMap { contents.feature($0)?.name } == ["plate", "bore", "bores", "boss", "both"])

        let saved = contents.script
        #expect(saved.contains("  bores = mirrorFeatures([bore], origin = [0, 0, 0], normal = [1, 0, 0])\n"))
        #expect(try DocumentContents(script: saved).script == saved)

        // Something with nothing swept cannot be repeated.
        var wrong = contents
        let box = wrong.add(.box(Feature.Box()), named: "Box")
        wrong.add(.mirrored(Feature.Mirrored(target: box.id, sources: [box.id])), named: "Wrong")
        let evaluation = await Evaluator().evaluate(wrong)
        #expect(evaluation.states[wrong.features.last!.id]?.error?.contains("nothing of it to repeat") == true)
    }

    @Test func featuresAreRepeatedInRowsAndRings() async throws {
        let text = """
        Body = body() {
          outline = sketch(on = XY) {
            a = line(start = [-40, -40], end = [40, -40])
            b = line(start = [40, -40], end = [40, 40])
            c = line(start = [40, 40], end = [-40, 40])
            d = line(start = [-40, 40], end = [-40, -40])
          }
          plate = extrude(outline, length = 5)
          hole = sketch(on = XY) {
            c = circle(center = [-30, -30], radius = 2)
          }
          bore = extrudeCut(hole, length = 5, reversed = false)
          row = linearPattern([bore], instances = 4, spacing = 2cm, axis = [2, 0, 0])
          grid = linearPattern([bore], instances = 4, spacing = 20, axis = [1, 0, 0], instances2 = 3, spacing2 = 30, axis2 = [0, 1, 0])
          post = sketch(on = offsetPlane(XY, offset = 5)) {
            c = circle(center = [15, 0], radius = 3)
          }
          boss = extrude(post, length = 4)
          ring = circularPattern([boss], instances = 6, axis = [0, 0, 1], center = [0, 0, 0])
          arc = circularPattern([boss], instances = 3, angle = 180deg, axis = [0, 0, 1])
        }
        """
        let contents = try DocumentContents(script: text)
        let plate = 80.0 * 80 * 5, bore = Double.pi * 4 * 5, boss = Double.pi * 9 * 4
        #expect(abs(try await volume(contents, of: "row") - (plate - 4 * bore)) < 0.1)
        #expect(abs(try await volume(contents, of: "grid") - (plate - 12 * bore)) < 0.2)
        #expect(abs(try await volume(contents, of: "ring") - (plate - 12 * bore + 6 * boss)) < 0.3)
        // Half a turn has a copy at each end, where a whole one would share
        // it out: copies at 90° and 180°, and the ring already has the second.
        #expect(abs(try await volume(contents, of: "arc") - (plate - 12 * bore + 7 * boss)) < 0.3)
        if case let .polarPattern(pattern) = contents.features.first(where: { $0.name == "arc" })?.kind {
            #expect(pattern.angle == 180 && pattern.step == 90)
        } else {
            Issue.record("arc is not a polar pattern")
        }

        #expect(contents.bodies.count == 1)
        let saved = contents.script
        #expect(saved.contains("  row = linearPattern([bore], instances = 4, spacing = 20, axis = [2, 0, 0])\n"))
        #expect(saved.contains("  ring = circularPattern([boss], instances = 6, axis = [0, 0, 1], center = [0, 0, 0])\n"))
        #expect(try DocumentContents(script: saved).script == saved)
    }

    @Test func aPolygonIsOneStatementAndItsSidesAndCornersHaveNames() async throws {
        let text = """
        Nut = body() {
          outline = sketch(on = XY) {
            hex = polygon(sides = 6, center = [1, 2], radius = 9, angle = 20deg)
            coincident([hex.center, ORIGIN])
            horizontal(hex.side1)
            distance([hex.center, hex.side1], 22, centerline = true)
          }
          nut = extrude(outline, length = 5)
          mark = sketch(on = nut.end) {
            tri = polygon(sides = 3, center = [0, 1], radius = 4, angle = 80deg)
            coincident([tri.center, ORIGIN])
            coincident([tri.corner0, Y])
            radius(tri, 6)
            verticalDistance([tri.side1.start, tri.side2.end], 9, reference = true)
          }
          hole = extrudeCut(mark)
        }
        """
        let contents = try DocumentContents(script: text)
        func sketch(_ name: String) throws -> Feature.Sketch {
            guard case let .sketch(sketch) = try #require(contents.features.first { $0.name == name }).kind else {
                throw KernelError("\(name) is not a sketch")
            }
            return sketch
        }
        // Six sides and the circle through their corners, held as the tool
        // holds them, and by what is written after: nothing is left free.
        var outline = try sketch("outline")
        #expect(outline.geometry.map(\.kind) == Array(repeating: .line, count: 6) + [.circle])
        #expect(outline.geometry.map(\.isConstruction) == Array(repeating: false, count: 6) + [true])
        #expect(try outline.solve().status == .fullyConstrained)
        // 22 across its flats, about the origin, a flat above and below.
        let reach = 22 / 3.0.squareRoot()
        #expect(outline.geometry.prefix(6).allSatisfy { abs(simd_length($0.start) - reach) < 1e-6 })
        #expect(abs(outline.geometry[1].start.y - 11) < 1e-6 && abs(outline.geometry[1].end.y - 11) < 1e-6)
        #expect(abs(outline.geometry[6].radius - reach) < 1e-6)
        // A triangle of radius 6, a corner on the Y axis above the origin:
        // from its base to that corner is 9.
        var mark = try sketch("mark")
        #expect(try mark.solve().status == .fullyConstrained)
        #expect(isClose(mark.geometry[0].start, SIMD2(0, 6)) && isClose(mark.geometry[2].end, SIMD2(0, 6)))
        #expect(abs(mark.geometry[1].start.y + 3) < 1e-6)

        let built = await Evaluator().evaluate(contents)
        #expect(built.failures == 0)
        let hole = try #require(contents.features.first { $0.name == "hole" })
        let volume = try #require(built.states[hole.id]?.infoInBody?.volume)
        let (hexagon, triangle) = (3.0.squareRoot() / 2 * 22 * 22, 3 * 3.0.squareRoot() / 4 * 36)
        #expect(abs(volume - 5 * (hexagon - triangle)) < 1e-6)

        // Written as the one statement, with what was written after it,
        // and read back the same.
        let saved = contents.script
        #expect(saved.contains("    hex = polygon(sides = 6, center = [0, 0], radius = ") && saved.contains("    tri = polygon(sides = 3, "))
        // What names its pieces names them as they are called: a sharp
        // corner is where a side starts.
        #expect(saved.contains("coincident([tri_side0.start, Y])") && saved.contains("verticalDistance([tri_side1.start, tri_side2.end], 9"))
        #expect(!saved.contains("hex_side0 = line(") && !saved.contains("equalLength("))
        #expect(try DocumentContents(script: saved).script == saved)
    }

    @Test func aPolygonIsRepeatedAndFilledByItsNameAndMistakesInOneAreSaid() throws {
        // A pattern repeats a polygon's sides, not the circle that guides
        // them, and fills one as it fills any outline.
        let text = """
        cells = sketch(on = XY) {
          cell = polygon(sides = 5, center = [0, 0], radius = 2)
          rim = polygon(sides = 6, center = [0, 0], radius = 20, construction = true)
          row = linearPattern([cell], instances = 3, spacing = 10)
          fill = linearPattern([cell.side0, cell.side1, cell.side2, cell.side3, cell.side4], within = [rim], spacing = 8)
        }
        """
        let contents = try DocumentContents(script: text)
        guard case let .sketch(sketch) = contents.features[0].kind else { throw KernelError("no sketch") }
        let row = sketch.geometry.filter { $0.copy?.pattern == 0 }
        #expect(row.count == 10 && row.allSatisfy { $0.kind == .line })
        // On a square grid 8 apart, a pentagon of radius 2 is whole inside
        // a hexagon of radius 20 at these steps and no others.
        var inside = Set<SketchPattern.Instance>()
        for i in -3...3 { for j in -3...3 where (i, j) != (0, 0) {
            let corners = (0..<5).map { SIMD2(Double(i) * 8, Double(j) * 8) + 2 * SIMD2(cos(Double($0) * 0.4 * .pi), sin(Double($0) * 0.4 * .pi)) }
            // Within a hexagon with corners along the X: under each of its three pairs of flats.
            let apothem = 20 * 3.0.squareRoot() / 2
            let normals = [SIMD2(0.0, 1.0), SIMD2(3.0.squareRoot() / 2, 0.5), SIMD2(3.0.squareRoot() / 2, -0.5)]
            if corners.allSatisfy({ corner in normals.allSatisfy { abs(simd_dot(corner, $0)) < apothem } }) {
                inside.insert(SketchPattern.Instance(i, j))
            }
        } }
        let filled = Set(sketch.geometry.filter { $0.copy?.pattern == 1 }.compactMap(\.copy?.instance))
        #expect(filled == inside && inside.count > 8)

        func refusal(_ statement: String) -> String? {
            do {
                _ = try DocumentContents(script: "s = sketch(on = XY) {\n  \(statement)\n}")
                return nil
            } catch { return (error as? ScriptError)?.message }
        }
        #expect(refusal("a = polygon(sides = 2, center = [0, 0], radius = 5)")?.contains("from 3 to") == true)
        #expect(refusal("a = polygon(center = [0, 0], radius = 5)")?.contains("its sides") == true)
        #expect(refusal("a = polygon(sides = 6, center = [0, 0], radius = var 5 <= size)") != nil)
        #expect(refusal("a = polygon(sides = 6, center = [0, 0], radius = 5)\n  horizontal(a.side6)")?
            .contains("has 6 sides, counted from 0") == true)
        #expect(refusal("a = polygon(sides = 6, center = [0, 0], radius = 5)\n  horizontal(a.side0.middle)")?
            .contains("has no 'middle'") == true)
    }

    @Test func theExampleBuilds() async throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples/The Widget.dimensional")
        let contents = try DocumentContents.open(url).contents
        #expect(contents.drawings.count == 5)
        #expect(contents.features.filter(\.isStudyHead).count == 6)
        // Its six studies are not solved, which takes minutes.
        let evaluation = await Evaluator().evaluate(contents, solving: .apart)
        for feature in contents.features {
            let error = evaluation.states[feature.id]?.error
            #expect(error == nil, "\(feature.name): \(error ?? "")")
        }
        let names = contents.textNames
        let base = try #require(contents.features.first { names.name(of: $0.id) == "Widget Assembly.Wood Base.Extrude" })
        let volume = try #require(evaluation.states[base.id]?.info?.volume)
        #expect(abs(volume - 100 * 100 * 19.6) < 1e-3)
    }

    @Test func mistakesAreReportedByLine() {
        func failure(_ text: String) -> ScriptError? {
            do {
                _ = try DocumentContents(script: text)
                return nil
            } catch {
                return error as? ScriptError
            }
        }
        #expect(failure("a = box()\nb = thicken(c, thickness = 1, faces = [a.top])")
            == ScriptError(line: 2, "There is no feature named 'c'."))
        #expect(failure("a = box(lenght = 3)") == ScriptError(line: 1, "'box' does not take an argument 'lenght'."))
        #expect(failure("s = sketch(on = XY) {\n  l = line(start = [0, 0], end = [1, 0])\n  distance(m, 3)\n}")
            == ScriptError(line: 3, "There is nothing named 'm' in this sketch."))
        #expect(failure("s = sketch(on = XY) {\n  l = line(start = [0, 0], end = [1, 0])\n  distance(l)\n}")
            == ScriptError(line: 3, "'distance' needs a value after what it holds: distance(…, 10)."))
        #expect(failure("a = box(\n")?.line == 2)
        // An attribute it does not know is a mistake like any other: it
        // would not be written back.
        #expect(failure("@dimensional(format = 9)\na = box()")?.line == 1)
        // A newer version is refused before anything of it is read.
        #expect(throws: NewerCadmium(path: nil, version: 9)) { try DocumentContents(script: "@cadmium(version = 9)\na = sparkle()") }
    }
}

private func isClose(_ a: SIMD3<Double>, _ b: SIMD3<Double>, within slack: Double = 1e-6) -> Bool {
    simd_reduce_max(abs(a - b)) <= slack
}

private let bentSheet = """
Body = body() {
  Outline = sketch(on = XY) {
    e0 = line(start = [var 0, var 0], end = [var 40, var 0])
    e1 = line(start = [var 40, var 0], end = [var 40, var 20])
    e2 = line(start = [var 40, var 20], end = [var 0, var 20])
    e3 = line(start = [var 0, var 20], end = [var 0, var 0])
  }
  Base = sheet(Outline, thickness = 1)
  Flange = bend(edge = edge(Base.e1, Base.end), angle = 90deg, radius = 2, length = 10, gap = [3, 3])
  Lip = bend(edge = edge(Flange.end, Flange.back), angle = -90deg, radius = 1, length = 4)
}
Flat = unfold(face = Body.Base.end, kFactor = 0.4)
"""

/// A sheet, walls bent from its edges, and the whole laid flat again.
@Suite struct SheetMetalTests {
    private func built(_ text: String) async throws -> (contents: DocumentContents, evaluation: Evaluation) {
        let contents = try DocumentContents(script: text)
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        return (contents, evaluation)
    }

    private func info(_ built: (contents: DocumentContents, evaluation: Evaluation), _ name: String) throws -> SolidInfo {
        let feature = try #require(built.contents.features.first { $0.name == name })
        let state = try #require(built.evaluation.states[feature.id])
        #expect(state.error == nil, "\(name): \(state.error ?? "")")
        return try #require(state.info)
    }

    /// A bend `width` wide of sheet `thick` thick: a part of a ring, turned
    /// through `angle` about a line `radius` from its inner face.
    private func ring(_ width: Double, _ thick: Double, _ radius: Double, _ angle: Double) -> Double {
        width * angle / 2 * ((radius + thick) * (radius + thick) - radius * radius)
    }

    @Test func aSheetWrittenByHandIsBentAndLaidFlat() async throws {
        let made = try await built(bentSheet)
        #expect(made.contents.features.map(\.kindTitle) == ["Sketch", "Sheet", "Bend", "Bend", "Unfold"])

        // The flange is 14 wide, the sheet's 20 less 3 each side, and the
        // lip is as wide as the flange it is bent from.
        let base = 40.0 * 20
        let flange = ring(14, 1, 2, .pi / 2) + 14 * 10
        let lip = ring(14, 1, 1, .pi / 2) + 14 * 4
        #expect(abs(try info(made, "Base").volume - base) < 1e-6)
        #expect(abs(try info(made, "Flange").volume - (base + flange)) < 1e-6)
        let bent = try info(made, "Lip")
        #expect(abs(bent.volume - (base + flange + lip)) < 1e-6)
        // Out past the end by the radius and the thickness, up from the
        // sheet's upper face by the radius and the length, and the lip then
        // back over the sheet, its own radius and thickness higher.
        #expect(isClose(bent.min, SIMD3(0, 0, 0)) && isClose(bent.max, SIMD3(40 + 2 + 1, 20, 1 + 2 + 10 + 1 + 1)))

        // Flat, each bend is as long as its arc 0.4 of the way through.
        let flat = try info(made, "Flat")
        let length = 40 + 2.4 * .pi / 2 + 10 + 1.4 * .pi / 2 + 4
        #expect(abs(flat.volume - (base + 14 * (length - 40))) < 1e-6)
        #expect(isClose(flat.min, SIMD3(0, 0, 0)) && isClose(flat.max, SIMD3(length, 20, 1)))

        // The unfolding is a solid of its own beside the one it flattens.
        let lipID = try #require(made.contents.features.first { $0.name == "Lip" }?.id)
        #expect(made.evaluation.states[lipID]?.isConsumed == false)
        #expect(made.evaluation.model.parts.count == 2)
    }

    /// What the rail's Sheet, Bend and Unfold add: a sheet of the sketch,
    /// a right-angled wall along each picked edge with the sheet's
    /// thickness for its radius, and the sheet laid flat from a face.
    @Test func aSheetIsMadeBentAndLaidFlatAsTheRailMakesThem() async throws {
        // The sketch alone, out of its body's braces.
        let outline = String(bentSheet.components(separatedBy: "\n  Base =")[0].dropFirst("Body = body() {\n".count))
        var contents = try DocumentContents(script: outline)
        let sketch = try #require(contents.features.first)
        let sheet = contents.sheet(of: sketch.id)
        #expect(contents.sheetThickness(of: sheet.id) == 1)
        #expect(contents.sheetThickness(of: sketch.id) == nil)
        // A sheet alone is a body, as a pad alone is.
        #expect(contents.bodies.filter(\.isShown).map(\.features) == [[sheet.id]])

        // Walls along an end and a side that meet at a corner, the second
        // bent from the first.
        let ends = [EdgeReference(a: "Sheet.e1", b: "Sheet.end"), EdgeReference(a: "Sheet.e0", b: "Sheet.end")]
        let walls = contents.bend(ends, of: sheet.id)
        let last = try #require(walls)
        let bends = contents.features.filter { $0.kindTitle == "Bend" }
        #expect(bends.map(\.name) == ["Bend", "Bend 2"] && bends.last?.id == last.id, "\(bends.map(\.name))")
        #expect(bends.map(\.target) == [sheet.id, bends[0].id])
        guard case let .bend(first) = bends[0].kind else { return }
        #expect(first.angle == 90 && first.radius == 1 && first.length == 10)
        #expect(contents.sheetThickness(of: last.id) == 1)
        let flat = contents.unfold(from: "Sheet.end")

        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        let base = 40.0 * 20
        let wall = { (width: Double) in self.ring(width, 1, 1, .pi / 2) + width * 10 }
        let bent = try #require(evaluation.states[last.id]?.infoInBody)
        #expect(abs(bent.volume - (base + wall(20) + wall(40))) < 1e-6, "\(bent.volume)")
        // Flat, each bend is as long as its arc half way through.
        let laid = try #require(evaluation.states[flat.id]?.infoInBody)
        #expect(abs(laid.volume - (base + 60 * (1.5 * .pi / 2 + 10))) < 1e-6, "\(laid.volume)")
        #expect(contents.script.contains("Bend 2 = bend(edge = edge(Sheet.e0, Sheet.end), angle = 90deg, radius = 1, length = 10)"))
    }

    @Test func aBentSheetFollowsItsSketchAndItsNumbers() async throws {
        // A longer sketch, thicker sheet, a tighter flange and no gap.
        let edited = bentSheet
            .replacingOccurrences(of: "var 40", with: "var 50")
            .replacingOccurrences(of: "thickness = 1", with: "thickness = 2")
            .replacingOccurrences(of: "angle = 90deg, radius = 2, length = 10, gap = [3, 3]",
                                  with: "angle = 60deg, radius = 3, length = 12, extend = [1, 0]")
            .replacingOccurrences(of: "kFactor = 0.4", with: "kFactor = 0.5")
        let made = try await built(edited)
        let base = 50.0 * 20 * 2
        let flange = ring(20, 2, 3, .pi / 3) + 21 * 12 * 2
        // The lip is on the end of the flange, which is now 21 wide.
        let lip = ring(21, 2, 1, .pi / 2) + 21 * 4 * 2
        #expect(abs(try info(made, "Base").volume - base) < 1e-6)
        #expect(abs(try info(made, "Flange").volume - (base + flange)) < 1e-6)
        #expect(abs(try info(made, "Lip").volume - (base + flange + lip)) < 1e-6)
        let flat = try info(made, "Flat")
        let unbent = 20 * 4 * Double.pi / 3 * 2 + 21 * 12 * 2 + 21 * 2 * Double.pi / 2 * 2 + 21 * 4 * 2
        #expect(abs(flat.volume - (base + unbent)) < 1e-6)
        #expect(abs(flat.max.z - flat.min.z - 2) < 1e-9)
    }

    /// The add-on's ways of setting a wall against its edge and measuring
    /// its length, and a bend with no radius, written in the script.
    @Test func aWallIsSetOffItsEdgeMeasuredToItsBendOrSharp() async throws {
        // The flange set in by the thickness and its radius over its 14 of
        // width, and its 10 measured to the outer sharp, a leg of 7; the lip
        // set out by 1 on a strip as wide and bent sharp.
        let edited = bentSheet
            .replacingOccurrences(of: "radius = 2, length = 10, gap = [3, 3]",
                                  with: "radius = 2, length = 10, lengthTo = outerSharp, position = inside, gap = [3, 3]")
            .replacingOccurrences(of: "radius = 1, length = 4", with: "radius = 0, length = 4, offset = 1")
        let made = try await built(edited)
        guard case let .bend(flange) = made.contents.features[2].kind, case let .bend(lip) = made.contents.features[3].kind
        else {
            Issue.record("not bends")
            return
        }
        #expect(flange.position == .inside && flange.lengthTo == .outerSharp)
        #expect(lip.radius == 0 && lip.position == .offset && lip.offset == 1)

        let base = 40.0 * 20
        let cut = 14.0 * 3
        let wall = ring(14, 1, 2, .pi / 2) + 14 * 7
        let wedge: Double = 14 * Double.pi / 4
        let sharp = 14.0 * 1 + wedge + 14 * 4
        #expect(abs(try info(made, "Flange").volume - (base - cut + wall)) < 1e-6)
        let bent = try info(made, "Lip")
        #expect(abs(bent.volume - (base - cut + wall + sharp)) < 1e-6, "\(bent.volume)")
        // The flange's outer face is where the sheet's end was; the lip runs
        // back over the sheet past its strip and its bend, a thickness up.
        #expect(abs(bent.max.x - 40) < 1e-9 && abs(bent.max.z - (1 + 2 + 7 + 1 + 1)) < 1e-9, "\(bent.max)")

        // Laid flat: the sheet that is left, the flange's bend at the
        // K-factor's depth, its leg, the strip, and the sharp bend as long
        // as the K-factor of the thickness, turned.
        let flat = try info(made, "Flat")
        let bends: Double = (2.4 + 0.4) * Double.pi / 2
        let out = bends + 7 + 1 + 4
        #expect(abs(flat.volume - (base - cut + 14 * out)) < 1e-6, "\(flat.volume)")
        #expect(abs(flat.max.x - flat.min.x - (37 + out)) < 1e-9)

        // In the text as it was read.
        let written = made.contents.script
        #expect(written.contains("length = 10, lengthTo = outerSharp, position = inside, gap = [3, 3])"))
        #expect(written.contains("radius = 0, length = 4, offset = 1)"))
        #expect(try DocumentContents(script: written).script == written)
        let thickness = try DocumentContents(script: edited.replacingOccurrences(of: "position = inside", with: "position = thicknessOutside"))
        #expect(thickness.script.contains("position = thicknessOutside"))
    }

    @Test func sheetMetalIsWrittenAsItWasRead() throws {
        let contents = try DocumentContents(script: bentSheet)
        let once = contents.script
        for line in bentSheet.split(separator: "\n").suffix(5) {
            #expect(once.contains(line), "\(line)")
        }
        #expect(try DocumentContents(script: once).script == once)

        // The ways a sheet is thickened, and the two ends of a bend.
        let more = bentSheet
            .replacingOccurrences(of: "thickness = 1", with: "thickness = 1.5, symmetric = true")
            .replacingOccurrences(of: "gap = [3, 3]", with: "gap = [3, 0], extend = [0, 2]")
        let written = try DocumentContents(script: more).script
        #expect(written.contains("Base = sheet(Outline, thickness = 1.5, symmetric = true)"))
        #expect(written.contains("length = 10, gap = [3, 0], extend = [0, 2])"))
        #expect(try DocumentContents(script: written).script == written)
        let reversed = try DocumentContents(script: bentSheet.replacingOccurrences(of: "thickness = 1", with: "thickness = 1, reversed = true"))
        #expect(reversed.script.contains("Base = sheet(Outline, thickness = 1, reversed = true)"))
    }

    @Test func whatCannotBeBentSaysWhy() async throws {
        func error(_ text: String, of name: String) async throws -> String {
            let contents = try DocumentContents(script: text)
            let evaluation = await Evaluator().evaluate(contents)
            let feature = try #require(contents.features.first { $0.name == name })
            return try #require(evaluation.states[feature.id]?.error)
        }
        // An edge down the corner of the sheet is not one a wall is bent along.
        let corner = bentSheet.replacingOccurrences(of: "edge(Base.e1, Base.end)", with: "edge(Base.e1, Base.e2)")
        #expect(try await error(corner, of: "Flange").isEmpty == false)
        // A face that is not flat is not one to lay the sheet flat from.
        let round = bentSheet.replacingOccurrences(of: "face = Body.Base.end", with: "face = Body.Flange.bendFace")
        #expect(try await error(round, of: "Flat").isEmpty == false)
        #expect(throws: ScriptError.self) {
            try DocumentContents(script: bentSheet.replacingOccurrences(of: "kFactor = 0.4", with: "kFactor = 2"))
        }
        // A wall is at a position or an offset, its length to one of four
        // places, and its radius not less than nothing.
        for wrong in ["position = middle", "position = offset", "position = inside, offset = 2",
                      "lengthTo = sharp", "lengthTo = \"tangent\""] {
            #expect(throws: ScriptError.self, "\(wrong)") {
                try DocumentContents(script: bentSheet.replacingOccurrences(of: "gap = [3, 3]", with: "gap = [3, 3], \(wrong)"))
            }
        }
        let inverted = bentSheet.replacingOccurrences(of: "radius = 2,", with: "radius = -2,")
        #expect(try await error(inverted, of: "Flange").contains("radius"))
        // Measured to a sharp, a wall can come to less than its bend takes up.
        let short = bentSheet.replacingOccurrences(of: "length = 10, gap", with: "length = 2, lengthTo = tangent, gap")
        #expect(try await error(short, of: "Flange").contains("shorter"))
    }

    private func imported() throws -> FCStdImport {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/SheetMetal.FCStd")
        return try FCStdImport(data: Data(contentsOf: url))
    }

    /// What FreeCAD measures of each object of the fixture, as
    /// `Tests/Fixtures/sheetmetal.py` prints it.
    private static let truth: [(name: String, volume: Double, min: SIMD3<Double>, max: SIMD3<Double>)] = [
        ("Base", 200, SIMD3(0, 0, 5), SIMD3(20, 10, 6)),
        ("Wall", 269.4889, SIMD3(0, 0, 5), SIMD3(23, 10, 14)),
        ("Wall001", 328.3385, SIMD3(-2.5, 0, -0.5), SIMD3(23, 10, 14)),
        ("Unfold", 326.2965, SIMD3(-6.9845, 0, 5), SIMD3(29.7699, 10, 6)),
        ("Plate", 60, SIMD3(0, 30, 0), SIMD3(10, 36, 1)),
        ("Inset", 82.7124, SIMD3(0, 30, 0), SIMD3(10, 36, 5)),
        ("Mitred", 114.8496, SIMD3(-2, 30, 0), SIMD3(10, 36, 5)),
        ("Onward", 158.9867, SIMD3(-8, 30, 0), SIMD3(10, 36, 7)),
        ("Wrong", 215.1239, SIMD3(-10, 30, 0), SIMD3(10, 36, 15)),
        ("Beyond", 247.2611, SIMD3(-10, 30, 0), SIMD3(10, 36, 17)),
        ("Panel", 64, SIMD3(0, 60, 0), SIMD3(8, 68, 1)),
        ("Dimple", 73, SIMD3(0, 60, 0), SIMD3(8, 68, 2)),
        ("Wrapped", 69.8584, SIMD3(0, 60, 0), SIMD3(8, 68, 2)),
        ("Slot", 65.8584, SIMD3(0, 60, 0), SIMD3(8, 68, 2)),
        ("Tray", 240, SIMD3(0, 90, 0), SIMD3(20, 102, 1)),
        ("Inside", 288.2058, SIMD3(0, 90, 0), SIMD3(20, 102, 7)),
        ("Ahead", 355.0553, SIMD3(-4, 90, 0), SIMD3(20, 102, 7)),
        ("Sided", 447.3208, SIMD3(-4, 89, 0), SIMD3(20, 102, 8.0801)),
        ("Sharp", 500.3164, SIMD3(-4, 89, 0), SIMD3(20, 103, 8.0801)),
        ("Spread", 492.9336, SIMD3(-8.1991, 82.5206, 0), SIMD3(25.1991, 105.6283, 1)),
        ("Board", 600, SIMD3(0, 130, 0), SIMD3(30, 150, 1)),
        ("Notched", 734.8772, SIMD3(0, 130, 0), SIMD3(32, 150, 8)),
        ("Rounded", 808.5098, SIMD3(-2, 130, 0), SIMD3(32, 150, 8)),
        ("Factored", 979.5289, SIMD3(-2, 128, 0), SIMD3(32, 150, 8)),
        ("Backed", 1104.0359, SIMD3(-2, 128, 0), SIMD3(32, 150, 8)),
        ("Pressed", 1091.7837, SIMD3(-7.1991, 122.8009, 0), SIMD3(38.1991, 155.1991, 1)),
    ]

    @Test func theAddOnsStepsAreImportedAsFeatures() async throws {
        let imported = try imported()
        let contents = imported.contents
        // By its object's name: some are labeled otherwise there.
        let labels = ["Wall001": "Bracket", "Unfold": "Bracket Unfold", "Sharp": "Bent Tray", "Spread": "Bent Tray Unfold",
                      "Backed": "Relieved Tray", "Pressed": "Relieved Tray Unfold"]
        func feature(_ name: String) throws -> Feature { try #require(contents.features.first { $0.name == labels[name] ?? name }) }

        // The sheet, its two walls and the unfolding are what they were.
        #expect(try feature("Base").kindTitle == "Sheet")
        #expect(try feature("Wall").kindTitle == "Bend")
        #expect(try feature("Wall001").kindTitle == "Bend")
        #expect(try feature("Unfold").kindTitle == "Unfold")
        for name in ["Outline", "Base", "Wall", "Wall001", "Unfold"] {
            #expect(imported.report.first { $0.object == name }?.outcome == .translated, "\(name)")
        }
        guard case let .bend(first) = try feature("Wall").kind, case let .bend(second) = try feature("Wall001").kind,
              case let .unfold(unfold) = try feature("Unfold").kind
        else {
            Issue.record("not bends and an unfolding")
            return
        }
        // FreeCAD's numbers for the edges and the face became the names of
        // the faces there.
        #expect(first.edge.a.names[0].hasPrefix("Base.") && first.edge.b.names[0].hasPrefix("Base."))
        #expect(first.angle == 90 && first.radius == 2 && first.length == 6)
        #expect(Set([first.gapStart, first.gapEnd]) == [1, 2])
        #expect(second.angle == -90 && second.radius == 1.5 && second.length == 4)
        #expect(second.gapStart == 2 && second.extendEnd == 2)
        #expect(["Base.end", "Base.start"].contains(unfold.face.names[0]))
        #expect(unfold.kFactor == 0.4)

        // Walls set off their edges, measured to the bend, sharp, and one
        // picked by the face that is the sheet's thickness: the stored
        // shapes say on which of that face's long edges it is.
        func bend(_ name: String) throws -> Feature.Bend {
            guard case let .bend(bend) = try feature(name).kind else {
                Issue.record("\(name) is not a bend")
                return Feature.Bend(target: UUID(), edge: EdgeReference(a: "", b: ""))
            }
            return bend
        }
        for name in ["Inset", "Tray", "Inside", "Ahead", "Sided", "Sharp", "Spread"] {
            #expect(imported.report.first { $0.object == name }?.outcome == .translated, "\(name)")
        }
        #expect(try bend("Inset").radius == 0 && bend("Inset").position == .inside)
        let inside = try bend("Inside")
        #expect(inside.position == .inside && inside.lengthTo == .innerSharp && inside.length == 6)
        #expect(Set([inside.gapStart, inside.gapEnd]) == [1, 2])
        let ahead = try bend("Ahead")
        #expect(ahead.position == .offset && ahead.offset == 2 && ahead.lengthTo == .outerSharp)
        let sided = try bend("Sided")
        #expect(sided.position == .thicknessOutside && sided.lengthTo == .tangent && sided.angle == 120)
        #expect(sided.edge.a.names[0].hasPrefix("Ahead.") || sided.edge.a.names[0].hasPrefix("Tray."))
        let sharp = try bend("Sharp")
        #expect(sharp.radius == 0 && sharp.position == .outside && sharp.lengthTo == .outerSharp)
        #expect(try feature("Spread").kindTitle == "Unfold")

        // One body, named for what it came to, and the unfolding beside it,
        // hidden as FreeCAD had it.
        let body = try #require(contents.bodies.first { $0.features.contains(first.target) })
        #expect(body.label == "Bracket")
        #expect(body.features.count == 3 || body.features.count == 4)
        #expect(try feature("Unfold").isHidden)
        #expect(try feature("Unfold").label == "Bracket Unfold")

        // Every step measures as FreeCAD's does, built or standing in.
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        for truth in Self.truth {
            // An object's own Placement is a move after it.
            let last = try #require(contents.features.last { $0.name == labels[truth.name] ?? truth.name || $0.name == truth.name + " 2" }, "\(truth.name)")
            let info = try #require(evaluation.states[last.id]?.infoInBody, "\(truth.name)")
            #expect(abs(info.volume - truth.volume) < 1e-3, "\(truth.name)")
            #expect(isClose(info.min, truth.min, within: 1e-3) && isClose(info.max, truth.max, within: 1e-3), "\(truth.name)")
        }
    }

    @Test func aStepThatCannotBeRebuiltIsItsStoredShape() async throws {
        let imported = try imported()
        let contents = imported.contents
        func feature(_ name: String) throws -> Feature { try #require(contents.features.first { $0.name == name }) }
        func said(_ name: String) throws -> String {
            guard case let .approximated(why) = try #require(imported.report.first { $0.object == name }).outcome else {
                Issue.record("\(name) is not reported as standing in")
                return ""
            }
            return why
        }
        #expect(imported.skipped.isEmpty)

        // A wall whose numbers do not make the shape FreeCAD stored.
        let wrong = try feature("Wrong")
        #expect(wrong.kindTitle == "STEP Import")
        #expect(try said("Wrong").hasPrefix("Built here it does not measure as FreeCAD's does: 203.1239 mm³ where FreeCAD has 215.1239 mm³"))
        #expect(try said("Wrong").hasSuffix("Its shape as FreeCAD last computed it stands in, and does not follow what it was made from."))
        let caveats = contents.features.compactMap(\.note?.text).filter { $0.hasPrefix("Wrong: ") }
        #expect(try caveats == ["Wrong: " + said("Wrong")])
        #expect(!contents.features.contains { $0.name == "Wrong 2" })

        // A wall bent from that stored shape is a bend all the same.
        let beyond = try feature("Beyond")
        #expect(beyond.kindTitle == "Bend")
        #expect(beyond.target == wrong.id)
        #expect(imported.report.first { $0.object == "Beyond" }?.outcome == .translated)
    }

    @Test func theAddOnsOtherStepsStandInPlaceOfWhatTheyChange() async throws {
        let imported = try imported()
        let contents = imported.contents
        func feature(_ name: String) throws -> Feature { try #require(contents.features.first { $0.name == name }) }
        func said(_ name: String) throws -> String {
            guard case let .approximated(why) = try #require(imported.report.first { $0.object == name }).outcome else {
                Issue.record("\(name) is not reported as standing in")
                return ""
            }
            return why
        }
        // Each is told by the module it is in as well as its class: the
        // forming's class is named as a wall's is, and the two cutouts are
        // in modules not named for the add-on.
        #expect(try said("Dimple").hasPrefix("The SheetMetal add-on's forming in a wall is not translated yet. "))
        #expect(try said("Wrapped").hasPrefix("The SheetMetal add-on's wrapped cutout is not translated yet. "))
        #expect(try said("Slot").hasPrefix("The SheetMetal add-on's extruded cutout is not translated yet. "))

        // Each stands in place of the one before, so they are one body with
        // the sheet, and only the last of them is drawn.
        let panel = try #require(contents.features.last { $0.name == "Panel" || $0.name == "Panel 2" })
        #expect(try feature("Dimple").target == panel.id)
        #expect(try feature("Wrapped").target == (try feature("Dimple")).id)
        #expect(try feature("Slot").target == (try feature("Wrapped")).id)
        let body = try #require(contents.body(containing: try feature("Slot").id))
        #expect(body.features.contains(try feature("Panel").id))
        let evaluation = await Evaluator().evaluate(contents)
        for name in ["Panel", "Dimple", "Wrapped"] {
            #expect(evaluation.states[try feature(name).id]?.isConsumed == true, "\(name)")
        }
    }

    @Test func importedSheetMetalSurvivesTheText() async throws {
        let contents = try imported().contents
        let script = contents.script
        #expect(script.contains("Bracket = body("))
        #expect(script.contains("  Base = sheet(Outline, thickness = 1"))
        #expect(script.contains("  Wall = bend(edge = edge("))
        #expect(script.contains("Unfold = unfold(face = Bracket.Base."))
        let reopened = try DocumentContents(script: script)
        #expect(reopened.script == script)
        let before = await Evaluator().evaluate(contents)
        let after = await Evaluator().evaluate(reopened)
        #expect(after.failures == 0)
        for (old, new) in zip(contents.features, reopened.features) where !old.isSketch && !old.isNote {
            let was = try #require(before.states[old.id]?.infoInBody?.volume)
            let now = try #require(after.states[new.id]?.infoInBody?.volume)
            #expect(abs(was - now) < 1e-6, "\(old.name)")
        }
    }
}

/// A body in the text: its name, where it stands and its part said once,
/// and in its braces what is done to it, each statement working on the
/// body as the one before left it.
@Suite struct BodyScriptTests {
    private func failure(_ text: String) -> ScriptError? {
        do {
            _ = try DocumentContents(script: text)
            return nil
        } catch {
            return error as? ScriptError
        }
    }

    private func feature(_ name: String, in contents: DocumentContents) throws -> Feature {
        try #require(contents.features.first { $0.name == name }, "there is no \(name)")
    }

    private func volume(_ contents: DocumentContents, of name: String) async throws -> Double {
        let feature = try feature(name, in: contents)
        let evaluation = await Evaluator().evaluate(contents)
        let state = try #require(evaluation.states[feature.id])
        #expect(state.error == nil, "\(name): \(state.error ?? "")")
        return try #require(state.infoInBody?.volume)
    }

    private static let plate = """
      outline = sketch(on = XY) {
        a = line(start = [0, 0], end = [40, 0])
        b = line(start = [40, 0], end = [40, 20])
        c = line(start = [40, 20], end = [0, 20])
        d = line(start = [0, 20], end = [0, 0])
      }
      plate = extrude(outline, length = 5)
      mark = sketch(on = offsetPlane(XY, offset = 5)) {
        c = circle(center = [10, 10], radius = 3)
      }
    """

    @Test func aBodySaysItsNameItsPlaceAndItsPartAndItsBracesWhatIsDoneToIt() async throws {
        let text = """
        Fixture = part() {
          Bracket = body(position = [20, 0, 0], axis = [0, 0, 1], angle = 90deg) {
          \(Self.plate)
            bore = extrudeCut(mark)
            rounded = fillet(radius = 2, edges = [edge(plate.e0, plate.e1)])
          }
        }
        """
        let contents = try DocumentContents(script: text)
        #expect(contents.features.map(\.name) == ["Fixture", "outline", "plate", "mark", "bore", "rounded"])
        let part = try feature("Fixture", in: contents)
        let plate = try feature("plate", in: contents)
        let bore = try feature("bore", in: contents)

        // The body is its first solid and what is built onto that: its
        // name and where it stands are that solid's.
        #expect(plate.bodyName == "Bracket" && plate.container == part.id)
        let stands = try #require(plate.bodyPlacement)
        #expect(isClose(stands.position, SIMD3(20, 0, 0)) && isClose(stands.axis, SIMD3(0, 0, 1)) && abs(stands.angle - 90) < 1e-9)
        let body = try #require(contents.bodies.first { $0.base == plate.id })
        #expect(body.label == "Bracket")
        #expect(body.features.compactMap { contents.feature($0)?.name } == ["plate", "bore", "rounded"])
        // What else is in its braces is in it by being written there.
        let membership = contents.bodyMembership
        for name in ["outline", "mark", "bore", "rounded"] {
            #expect(try membership[try feature(name, in: contents).id] == plate.id, "\(name)")
        }
        #expect(try feature("mark", in: contents).inBody == plate.id && bore.inBody == nil)
        #expect(try feature("outline", in: contents).container == part.id)

        // Each works on the body as the one before left it. A cut goes
        // into the solid its sketch lies on, and through.
        guard case let .extrude(cut) = bore.kind else {
            Issue.record("bore is not an extrusion")
            return
        }
        #expect(cut.operation == .cut && cut.target == plate.id && cut.extent == .throughAll && cut.isReversed)
        #expect(try feature("rounded", in: contents).target == bore.id)
        #expect(abs(try await volume(contents, of: "bore") - (4000 - .pi * 9 * 5)) < 1e-3)

        // And it is written as it is read.
        let saved = contents.script
        #expect(saved.contains("Fixture = part() {\n  Bracket = body(position = [20, 0, 0], axis = [0, 0, 1], angle = 90deg) {\n    outline = sketch(on = XY) {\n"), "\(saved)")
        #expect(saved.contains("\n    plate = extrude(outline, length = 5)\n"), "\(saved)")
        #expect(saved.contains("\n    bore = extrudeCut(mark)\n    rounded = fillet(radius = 2, edges = [edge(plate.e0, plate.e1)])\n  }\n"), "\(saved)")
        #expect(try DocumentContents(script: saved).script == saved)
    }

    @Test func aCutGoesThroughAndIntoItsSolidUnlessItSaysOtherwise() throws {
        func cut(_ arguments: String) throws -> (Feature.Extrude, String) {
            let contents = try DocumentContents(script: "Plate = body() {\n\(Self.plate)\n  bore = extrudeCut(mark\(arguments))\n}")
            guard case let .extrude(extrude) = try feature("bore", in: contents).kind else { throw KernelError("not an extrusion") }
            #expect(extrude.operation == .cut)
            let saved = contents.script
            #expect(try DocumentContents(script: saved).script == saved)
            let line = try #require(saved.split(separator: "\n").first { $0.contains("bore = ") })
            return (extrude, line.trimmingCharacters(in: .whitespaces))
        }
        var (made, written) = try cut("")
        #expect(made.extent == .throughAll && made.isReversed && written == "bore = extrudeCut(mark)")
        (made, written) = try cut(", length = 2")
        #expect(made.extent == .length(2) && made.isReversed && written == "bore = extrudeCut(mark, length = 2)")
        (made, written) = try cut(", length = 2, reversed = false")
        #expect(made.extent == .length(2) && !made.isReversed && written == "bore = extrudeCut(mark, length = 2, reversed = false)")
        (made, written) = try cut(", reversed = false")
        #expect(made.extent == .throughAll && !made.isReversed && written == "bore = extrudeCut(mark, reversed = false)")
        // Said in full, it is written short.
        (made, written) = try cut(", extent = throughAll, reversed = true")
        #expect(made.extent == .throughAll && made.isReversed && written == "bore = extrudeCut(mark)")

        // The other sweeps that take away are called the same way.
        let turned = try DocumentContents(script: """
        Rod = body() {
          rod = cylinder(radius = 5, height = 30, position = [0, 0, 15])
          vee = sketch(on = XZ) {
            a = line(start = [4.5, 1], end = [3.4, 1.5])
            b = line(start = [3.4, 1.5], end = [4.5, 2])
            c = line(start = [4.5, 2], end = [4.5, 1])
          }
          groove = revolveCut(vee, axis = Y, angle = 360deg)
          thread = helixCut(vee, axis = Y, pitch = 3, turns = 3)
        }
        """)
        guard case let .revolve(groove) = try feature("groove", in: turned).kind,
              case let .helix(thread) = try feature("thread", in: turned).kind else {
            Issue.record("not a revolution and a helix")
            return
        }
        #expect(try groove.operation == .cut && groove.target == (try feature("rod", in: turned)).id)
        #expect(try thread.operation == .cut && thread.target == (try feature("groove", in: turned)).id)
        #expect(turned.script.contains("  groove = revolveCut(vee, axis = Y, angle = 360deg)\n  thread = helixCut(vee, axis = Y, pitch = 3, turns = 3)\n"))
    }

    @Test func aSolidMadeInABodyAndLeftApartIsWhatTheBodyIsCutJoinedOrIntersectedWith() async throws {
        let text = """
        Plate = body(position = [0, 0, 50]) {
          block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])
          drill = cylinder(radius = 3, height = 10, position = [20, 10, 5], union = false)
          bored = cut(drill)
          knob = cylinder(radius = 2, height = 4, position = [5, 5, 12], union = false)
          post = cylinder(radius = 2, height = 4, position = [35, 5, 12], union = false)
          both = union([knob, post])
          slab = box(length = 40, width = 20, height = 12, position = [20, 10, 6], union = false)
          kept = intersect(slab)
        }
        """
        let contents = try DocumentContents(script: text)
        let block = try feature("block", in: contents)
        func boolean(_ name: String) throws -> Feature.Boolean {
            guard case let .boolean(boolean) = try feature(name, in: contents).kind else { throw KernelError("\(name) is no boolean") }
            return boolean
        }
        let bored = try boolean("bored"), both = try boolean("both"), kept = try boolean("kept")
        #expect(try bored.operation == .cut && bored.target == block.id && bored.tools == [try feature("drill", in: contents).id])
        #expect(try both.operation == .union && both.target == (try feature("bored", in: contents)).id && both.tools.count == 2)
        #expect(try kept.operation == .intersect && kept.target == (try feature("both", in: contents)).id)
        // One body, and the tools are in it: they stand where it stands.
        #expect(contents.bodies.filter(\.isShown).map(\.label) == ["Plate"])
        let membership = contents.bodyMembership
        for name in ["drill", "knob", "post", "slab"] {
            let tool = try feature(name, in: contents)
            #expect(tool.inBody == block.id && membership[tool.id] == block.id, "\(name)")
        }
        let plate = 40.0 * 20 * 10, bore = Double.pi * 9 * 10, knob = Double.pi * 4 * 4
        #expect(abs(try await volume(contents, of: "bored") - (plate - bore)) < 1e-3)
        #expect(abs(try await volume(contents, of: "both") - (plate - bore + 2 * knob)) < 1e-3)
        #expect(abs(try await volume(contents, of: "kept") - (plate - bore + knob)) < 1e-3)
        let saved = contents.script
        #expect(saved.contains("  drill = cylinder(radius = 3, height = 10, position = [20, 10, 5], union = false)\n  bored = cut(drill)\n"), "\(saved)")
        #expect(saved.contains("  both = union([knob, post])\n"), "\(saved)")
        #expect(saved.contains("  kept = intersect(slab)\n}"), "\(saved)")
        #expect(try DocumentContents(script: saved).script == saved)

        // A primitive after the first says it is apart, and a sweep joins
        // the body unless it says so.
        #expect(failure("Plate = body() {\n  block = box()\n  drill = cylinder()\n  bored = cut(drill)\n}") == ScriptError(
            line: 3,
            "'cylinder' makes a solid of its own, and the body has one: say 'union = false', "
                + "then join it with union(drill) or take it away with cut(drill)."
        ))
        let swept = try DocumentContents(script: """
        Plate = body() {
        \(Self.plate)
          boss = extrude(mark, length = 4)
          tool = extrude(mark, length = 3, reversed = true, union = false)
          holed = cut(tool)
        }
        """)
        guard case let .extrude(boss) = try feature("boss", in: swept).kind, case let .extrude(tool) = try feature("tool", in: swept).kind
        else {
            Issue.record("not extrusions")
            return
        }
        #expect(try boss.operation == .add && boss.target == (try feature("plate", in: swept)).id)
        #expect(tool.operation == .new && tool.target == nil)
        #expect(try feature("tool", in: swept).inBody == (try feature("plate", in: swept)).id)
        #expect(swept.script.contains("  boss = extrude(mark, length = 4)\n  tool = extrude(mark, length = 3, reversed = true, union = false)\n  holed = cut(tool)\n"))
        #expect(try DocumentContents(script: swept.script).script == swept.script)
    }

    @Test func aBodyStartsFromAnothersSolidOrIsInAnother() async throws {
        let text = """
        Plate = body(position = [0, 0, 50]) {
          block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])

          Drill = body() {
            rod = cylinder(radius = 3, height = 10, position = [0, 0, 5])
            moved = move(by = [20, 10, 0])
          }

          bored = cut(Drill.moved)
        }

        Shell = body(from = Plate.block) {
          hollow = shell(thickness = 1, faces = [Plate.block.end])
        }
        """
        let contents = try DocumentContents(script: text)
        let block = try feature("block", in: contents), rod = try feature("rod", in: contents)
        // Started from the block as the box left it, and a body of its own.
        let hollow = try feature("hollow", in: contents)
        #expect(hollow.target == block.id && hollow.bodyName == "Shell")
        #expect(contents.body(containing: hollow.id)?.features == [hollow.id])
        #expect(try contents.body(containing: block.id)?.features == [block.id, try feature("bored", in: contents).id])
        // Declared in the plate's braces: in the plate's body, and so
        // where the plate stands.
        #expect(rod.bodyName == "Drill" && rod.inBody == block.id)
        let membership = contents.bodyMembership
        #expect(try membership[rod.id] == block.id && membership[try feature("moved", in: contents).id] == block.id)
        #expect(abs(try await volume(contents, of: "bored") - (8000 - .pi * 9 * 10)) < 1e-3)
        let saved = contents.script
        #expect(saved.hasSuffix(text + "\n"), "\(saved)")
        #expect(try DocumentContents(script: saved).script == saved)

        #expect(failure("A = body() {\n  a = box()\n  B = body(position = [1, 0, 0]) {\n    b = box()\n  }\n}")
            == ScriptError(line: 3, "A body in another stands where that one does, and has no position of its own."))
        #expect(failure("P = part()\nA = body() {\n  a = box()\n  B = body(in = P) {\n    b = box()\n  }\n}")
            == ScriptError(line: 4, "A body in another is in that one's part, and says none of its own."))
        #expect(failure("A = body() {\n  a = box()\n  B = body() {\n    b = box()\n    C = body() {\n      c = box()\n    }\n  }\n}")
            == ScriptError(line: 5, "A body in another has none in it: it is written in the outer one's braces."))
        // Not by naming the body it is in from outside it: what holds a
        // thing is said by braces alone.
        #expect(failure("A = body() {\n  a = box()\n}\nB = body(in = A) {\n  b = box()\n}")
            == ScriptError(line: 4, "What is in a part is written in the part's braces: Fixture = part() { … }."))
        #expect(failure("P = part()\nblock = box(in = P)")
            == ScriptError(line: 2, "What is in a part is written in the part's braces: Fixture = part() { … }."))
        // Nor a fixture, a load or heat outside the study it is solved in.
        #expect(failure("block = box()\nStudy = stress()\nHeld = fixture(block)")
            == ScriptError(line: 3, "'fixture' is written in the braces of the study it is solved in: Study = stress() { … }."))
        #expect(failure("block = box()\nHot = heat(block, power = 1)")
            == ScriptError(line: 2, "'heat' is written in the braces of the study it is solved in: Study = thermal() { … }."))
    }

    @Test func aToolMadeOnABodyThatUsesItUpIsABodyInItsBraces() async throws {
        let text = """
        Plate = body(position = [0, 0, 50]) {
          block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])

          Drill = body() {
            ring = sketch(on = block.end) {
              e0 = circle(center = [var 20, var 10], radius = var 3)
            }

            rod = extrude(ring, length = 10)
            sunk = move(by = [0, 0, -10])
          }

          bored = cut(Drill.sunk)
        }
        """
        let contents = try DocumentContents(script: text)
        #expect(contents.features.map(\.name) == ["block", "ring", "rod", "sunk", "bored"])
        #expect(abs(try await volume(contents, of: "bored") - (8000 - .pi * 9 * 10)) < 1e-3)
        #expect(contents.script.hasSuffix(text + "\n"), "\(contents.script)")

        // As the app makes it, nothing says the drill is in the plate: it
        // is sketched on the plate, and the plate uses it up.
        var made = contents
        for index in made.features.indices { made.features[index].inBody = nil }
        let block = try feature("block", in: made)
        #expect(made.bodyMembership.values.allSatisfy { $0 == block.id })
        #expect(made.inBodyOrder() == made)
        #expect(made.script == contents.script)
        #expect(abs(try await volume(made, of: "bored") - (8000 - .pi * 9 * 10)) < 1e-3)

        // One that the plate does not use up is a body of its own, after
        // the plate, which it is made from.
        var apart = made
        apart.features.removeAll { $0.name == "bored" }
        #expect(apart.script.contains("\n}\n\nDrill = body() {\n  ring = sketch(on = Plate.block.end) {"), "\(apart.script)")
    }

    @Test func aDatumMadeFromABodyThatIsThenBuiltFromItIsInItsBraces() async throws {
        let text = """
        Base = body(position = [0, 0, 50]) {
          block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          Above = datumPlane([block.end], offset = 5)

          top = sketch(on = Above) {
            e0 = circle(center = [var 10, var 10], radius = var 3)
          }

          bore = extrudeCut(top)
        }
        """
        let contents = try DocumentContents(script: text)
        let block = try feature("block", in: contents), plane = try feature("Above", in: contents)
        #expect(plane.inBody == block.id && contents.bodyMembership[plane.id] == block.id)
        #expect(abs(try await volume(contents, of: "bore") - (4000 - .pi * 9 * 10)) < 1e-3)
        #expect(contents.script.hasSuffix(text + "\n"), "\(contents.script)")

        // As the app makes it, nothing says the plane is in the body: it
        // is made from the body's face, and the body is built from it.
        var made = contents
        for index in made.features.indices { made.features[index].inBody = nil }
        #expect(made.bodyMembership[plane.id] == block.id)
        #expect(made.script == contents.script)
        // Off the face, the block's 10 and 5, wherever the body stands;
        // and the same plane either way.
        let stands = try #require(await Evaluator().evaluate(contents).states[plane.id]?.datum)
        let derived = try #require(await Evaluator().evaluate(made).states[plane.id]?.datum)
        #expect(abs(stands.frame.position.z - 15) < 1e-9, "\(stands.frame.position)")
        #expect(simd_length(stands.frame.position - derived.frame.position) < 1e-9)
        #expect(abs(try await volume(made, of: "bore") - (4000 - .pi * 9 * 10)) < 1e-3)

        // One the body is not built from is no part of it: it is written
        // after the body, and is off the face as the body ends up.
        var spare = made
        var other = plane
        other.id = UUID()
        other.name = "Spare"
        other.inBody = nil
        spare.features.insert(other, at: 2)
        #expect(spare.bodyMembership[other.id] == nil)
        #expect(spare.inBodyOrder().features.map(\.name) == ["block", "Above", "top", "bore", "Spare"])
        #expect(spare.script.hasSuffix("\n}\n\nSpare = datumPlane([Base.block.end], offset = 5)\n"), "\(spare.script)")
    }

    @Test func whatUsesABodyFindsItFinished() async throws {
        let text = """
        Base = body() {
          base = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          raised = move(by = [0, 0, 5])
        }
        top = sketch(on = Base.base.end) {
          c = circle(center = [10, 10], radius = 3)
        }
        peg = extrude(top, length = 3)
        """
        func height(_ contents: DocumentContents) async throws -> Double {
            let top = try feature("top", in: contents)
            return try #require(await Evaluator().evaluate(contents).states[top.id]?.plane).position.z
        }
        // The sketch is on the face where the body, finished, has it.
        let finished = try DocumentContents(script: text)
        #expect(finished.features.map(\.name) == ["base", "raised", "top", "peg"])
        #expect(abs(try await height(finished) - 15) < 1e-9)
        #expect(try DocumentContents(script: finished.script).script == finished.script)

        // A body is built whole, and there is no saying how far along it
        // was: a history that has the sketch before the body is raised is
        // put in the order it is written in, and the sketch goes up with
        // the face.
        var mixed = finished
        mixed.features.swapAt(1, 2)
        #expect(mixed.features.map(\.name) == ["base", "top", "raised", "peg"])
        #expect(abs(try await height(mixed) - 10) < 1e-9)
        #expect(mixed.script == finished.script)
        let whole = mixed.inBodyOrder()
        #expect(whole.features.map(\.name) == ["base", "raised", "top", "peg"])
        #expect(abs(try await height(whole) - 15) < 1e-9)
        #expect(whole.inBodyOrder() == whole && whole.inBodyOrder(since: mixed) == whole)
        #expect(failure(text.replacingOccurrences(of: "on = Base.base.end", with: "on = Base.base.end, after = Base.base"))
            == ScriptError(line: 5, "'sketch' does not take an argument 'after'."))

        // Outside braces the order of the lines is nothing: each is read
        // after what it names.
        let lines = text.components(separatedBy: "\n")
        let turned = try DocumentContents(script: (lines.suffix(4) + lines.prefix(4)).joined(separator: "\n"))
        #expect(turned.features.map(\.name) == ["base", "raised", "top", "peg"])

        // In braces it is the order things are done in.
        #expect(failure("A = body() {\n  a = box()\n  b = cut(c)\n  c = cylinder(union = false)\n}") == ScriptError(
            line: 3,
            "'c' is made after this, and by nothing that can be read before it. "
                + "In a body's braces each statement comes after what it names."
        ))
        #expect(failure("A = body() {\n  a = box()\n}\nB = body() {\n  b = box()\n  c = cut(A)\n}")
            == ScriptError(line: 6, "'A' is a body. What is named is a statement in its braces: the last of them is the body as it ends up."))
    }

    @Test func bodiesThatEachNeedTheOtherAreBuiltInTurns() async throws {
        // A lid on the box, and then a hole in the box under the lid's
        // top: neither is built whole before the other. Each is declared
        // as the body it is, and the order they are built in is worked
        // out from what each statement needs.
        let text = """
        Box = body() {
          box = box(length = 20, width = 20, height = 10, position = [10, 10, 5])

          under = sketch(on = Lid.lid.end) {
            e0 = circle(center = [10, 10], radius = 2)
          }

          hole = extrudeCut(under)
        }

        Lid = body() {
          rim = sketch(on = Box.box.end) {
            e0 = circle(center = [10, 10], radius = 6)
          }

          lid = extrude(rim, length = 3)
        }
        """
        let contents = try DocumentContents(script: text)
        // The box, the lid made from it, and what is done to the box from
        // the lid: the box's still, and two bodies as declared.
        #expect(contents.features.map(\.name) == ["box", "rim", "lid", "under", "hole"])
        let box = try feature("box", in: contents), hole = try feature("hole", in: contents)
        #expect(hole.target == box.id && hole.bodyName == nil)
        #expect(contents.bodies.filter(\.isShown).map(\.label) == ["Box", "Lid"])
        let evaluation = await Evaluator().evaluate(contents)
        #expect(contents.features.allSatisfy { evaluation.states[$0.id]?.error == nil })
        #expect(abs(try await volume(contents, of: "hole") - (4000 - .pi * 4 * 10)) < 1e-3)
        #expect(evaluation.model.parts.count == 2)
        // Written as it was declared, and read back the same.
        let saved = contents.script
        #expect(saved.contains("\nBox = body() {\n  box = box(") && saved.contains("\n  hole = extrudeCut(under)\n}\n\nLid = body() {\n"), "\(saved)")
        #expect(!saved.contains("Box 2") && !saved.contains("from ="))
        let again = try DocumentContents(script: saved)
        #expect(again.features.map(\.name) == contents.features.map(\.name) && again.script == saved)
        #expect(contents.inBodyOrder() == contents && contents.inBodyOrder(since: contents) == contents)

        // What is built when, and that the two are in turns.
        let order = contents.buildOrder
        #expect(order.steps.map(\.name) == ["box", "rim", "lid", "under", "hole"])
        #expect(order.steps.map(\.body) == ["Box", "Lid", "Lid", "Box", "Box"])
        #expect(order.steps[3].needs == [try feature("lid", in: contents).id])
        #expect(order.turns == ["Box", "Lid"] && order.rings.isEmpty)

        // What is built from what, which the list draws between bodies.
        let needed = contents.buildNeeds.map { need in
            "\(contents.feature(need.needed)?.name ?? "?") > \(contents.feature(need.needing)?.name ?? "?")"
        }
        #expect(Set(needed) == ["box > rim", "rim > lid", "lid > under", "under > hole", "box > hole"])

        // A history with each body's features together, as the text has
        // them, is put in the same order.
        var together = contents
        together.features = ["box", "under", "hole", "rim", "lid"].map { name in contents.features.first { $0.name == name }! }
        #expect(together.inBodyOrder() == contents)
        // And whichever body is written first.
        let lines = text.components(separatedBy: "\n")
        let turned = try DocumentContents(script: (lines.suffix(7) + [""] + lines.prefix(9)).joined(separator: "\n"))
        #expect(turned.features.map(\.name) == ["box", "rim", "lid", "under", "hole"])
        #expect(turned.script == saved)

        // Each goes as far as it can before it waits for the other: what
        // of the box needs nothing of the lid is built before the lid.
        let far = try DocumentContents(script: text.replacingOccurrences(
            of: "  under = sketch(",
            with: "  plain = sketch(on = box.end) {\n    e0 = circle(center = [4, 4], radius = 1)\n  }\n\n  under = sketch("
        ))
        #expect(far.features.map(\.name) == ["box", "plain", "rim", "lid", "under", "hole"])
        #expect(try DocumentContents(script: far.script).script == far.script)

        // A statement in one body's braces that another body is built
        // from, by name.
        let named = try DocumentContents(script: """
        Box = body() {
          box = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          hole = extrudeCut(Lid.under)
        }
        Lid = body() {
          rim = sketch(on = Box.box.end) {
            e0 = circle(center = [10, 10], radius = 6)
          }
          lid = extrude(rim, length = 3)
          under = sketch(on = lid.end) {
            e0 = circle(center = [10, 10], radius = 2)
          }
        }
        """)
        #expect(named.features.map(\.name) == ["box", "rim", "lid", "under", "hole"])
        #expect(abs(try await volume(named, of: "hole") - (4000 - .pi * 4 * 10)) < 1e-3)
        #expect(try DocumentContents(script: named.script).script == named.script)

        // Three that go round.
        let three = try DocumentContents(script: """
        Knob = body() {
          grip = sketch(on = Lid.lid.end) {
            e0 = circle(center = [10, 10], radius = 2)
          }
          knob = extrude(grip, length = 4)
        }
        """ + "\n" + text.replacingOccurrences(of: "on = Lid.lid.end", with: "on = Knob.knob.end"))
        #expect(three.features.map(\.name) == ["box", "rim", "lid", "grip", "knob", "under", "hole"])
        #expect(three.buildOrder.turns == ["Box", "Lid", "Knob"])
        let built = await Evaluator().evaluate(three)
        #expect(three.features.allSatisfy { built.states[$0.id]?.error == nil } && built.model.parts.count == 3)
        #expect(try DocumentContents(script: three.script).script == three.script)

        // What is said to be in a body, and needs one made from it, stays
        // in it and is built after that one.
        let said = try DocumentContents(script: """
        A = body() {
          a = box(position = [5, 5, 5])
          s = sketch(on = B.b.end) {
          }
        }
        B = body() {
          t = sketch(on = A.a.end) {
            e0 = circle(center = [1, 1], radius = 1)
          }
          b = extrude(t, length = 1)
        }
        """)
        #expect(said.features.map(\.name) == ["a", "t", "b", "s"])
        #expect(try feature("s", in: said).inBody == feature("a", in: said).id)
        #expect(try DocumentContents(script: said.script).script == said.script)
    }

    @Test func aBodyMadeInAnotherIsBuiltInTurnsWithWhatNeedsIt() async throws {
        // A tool made in the plate, shaped by a peg that is made from a
        // sketch written after the tool in the plate's braces: the sketch
        // is built out of its turn, and the text stays as it is.
        let text = """
        Plate = body() {
          plate = box(length = 40, width = 20, height = 10, position = [20, 10, 5])

          Drill = body() {
            rod = cylinder(radius = 3, height = 10, position = [0, 0, 5])

            notch = sketch(on = Peg.peg.end) {
              e0 = circle(center = [0, 0], radius = 1)
            }

            cutRod = extrudeCut(notch)
          }

          mark = sketch(on = plate.end) {
            e0 = circle(center = [30, 10], radius = 2)
          }
        }

        Peg = body() {
          peg = extrude(Plate.mark, length = 4)
        }
        """
        let contents = try DocumentContents(script: text)
        #expect(contents.features.map(\.name) == ["plate", "rod", "mark", "peg", "notch", "cutRod"])
        #expect(contents.inBodyOrder() == contents)
        let evaluation = await Evaluator().evaluate(contents)
        #expect(contents.features.allSatisfy { evaluation.states[$0.id]?.error == nil })
        let saved = contents.script
        #expect(saved.contains("\n  Drill = body() {\n") && saved.contains("\n  mark = sketch(on = plate.end) {"), "\(saved)")
        let again = try DocumentContents(script: saved)
        #expect(again.features.map(\.name) == contents.features.map(\.name) && again.script == saved)
    }

    @Test func featuresThatEachNeedAnotherAreToldTheirCircularDependency() async throws {
        // The box is made from the lid's top, and the lid from the box's:
        // the document opens, and each of them says why it is not built,
        // by the bodies that need each other and what of each needs what.
        let text = """
        Box = body() {
          base = sketch(on = Lid.lid.end) {
            e0 = circle(center = [10, 10], radius = 8)
          }

          box = extrude(base, length = 10)
        }

        Lid = body() {
          rim = sketch(on = Box.box.end) {
            e0 = circle(center = [10, 10], radius = 6)
          }

          lid = extrude(rim, length = 3)
        }
        """
        let contents = try DocumentContents(script: text)
        #expect(contents.features.map(\.name) == ["base", "box", "rim", "lid"])
        let order = contents.buildOrder
        #expect(order.rings.map { $0.count } == [4] && order.steps.count == 4)
        let evaluation = await Evaluator().evaluate(contents)
        let circular = "Circular dependency between Box and Lid: base in Box needs lid, and rim in Lid needs box. "
            + "Neither can be built first."
        for feature in contents.features where !feature.isSketch {
            #expect(evaluation.states[feature.id]?.error == circular)
        }
        // Said once for them all, with nothing else that did not build.
        #expect(evaluation.circular == [circular] && evaluation.otherFailures == 0 && evaluation.failures > 0)
        #expect(evaluation.model.parts.isEmpty)
        #expect(try DocumentContents(script: contents.script).script == contents.script)

        // Three round a ring are told the way round, from the first.
        let three = try DocumentContents(script: text.replacingOccurrences(of: "on = Lid.lid.end", with: "on = Knob.knob.end") + """


        Knob = body() {
          stem = sketch(on = Lid.lid.end) {
            e0 = circle(center = [10, 10], radius = 2)
          }

          knob = extrude(stem, length = 4)
        }
        """)
        let round = await Evaluator().evaluate(three)
        #expect(round.circular == [
            "Circular dependency among Box, Knob and Lid: base in Box needs knob, stem in Knob needs lid, "
                + "and rim in Lid needs box. None of them can be built first.",
        ], "\(round.circular)")
        #expect(round.otherFailures == 0 && round.model.parts.isEmpty)

        // A solid in no body is named as itself, and what builds on the
        // ring without being in it did not build for something else.
        let loose = try DocumentContents(script: """
        base = sketch(on = Lid.lid.end) {
          e0 = circle(center = [10, 10], radius = 8)
        }

        post = extrude(base, length = 10)

        Lid = body() {
          rim = sketch(on = post.end) {
            e0 = circle(center = [10, 10], radius = 6)
          }

          lid = extrude(rim, length = 3)
        }
        """)
        let alone = await Evaluator().evaluate(loose)
        #expect(alone.circular.count == 1, "\(alone.circular)")
        #expect(alone.circular.first?.hasPrefix("Circular dependency ") == true && alone.circular.first?.contains(" in Lid needs ") == true)
        // A statement that names by itself what comes after it in the
        // same braces, with nothing to read first, is told so.
        #expect(failure("A = body() {\n  a = box()\n  b = extrudeCut(s)\n  s = sketch(on = b.end) {\n  }\n}")?.line == 3)
    }

    @Test func thingsInTurnsGoAsFarAsTheyCan() {
        // Two runs, the second needed by the first's second thing and
        // needing its first.
        let needs = [1: [2], 3: [0]]
        #expect(NeedOrder.inTurns([[0, 1], [2, 3]]) { needs[$0] ?? [] }.order == [0, 2, 3, 1])
        // Put back in runs where each began, it comes out the same.
        #expect(NeedOrder.inTurns([[0, 1], [2, 3]]) { needs[$0] ?? [] }.stuck.isEmpty)
        // The run that cannot begin waits for the one that can.
        #expect(NeedOrder.inTurns([[0, 1], [2, 3]]) { [0: [2], 3: [1]][$0] ?? [] }.order == [2, 0, 1, 3])
        // What is further on in a run is built out of its turn where
        // nothing can go on in turn.
        #expect(NeedOrder.inTurns([[0, 1, 2], [3]]) { [1: [3], 3: [2]][$0] ?? [] }.order == [0, 2, 3, 1])
        // What needs itself is left, as written.
        let ring = NeedOrder.inTurns([[0, 1], [2]]) { [1: [2], 2: [1]][$0] ?? [] }
        #expect(ring.order == [0, 1, 2] && ring.stuck == [1, 2])
    }

    /// A part's braces hold what is in it, a part in it too, and nothing
    /// there says the part it is in.
    @Test func aPartHoldsWhatIsInItInItsBraces() throws {
        let text = """
        @cadmium(version = \(Cadmium.version))
        @settings(defaultLengthUnit = mm)

        Rig = part(position = [10, 0, 0]) {
          stand = box(length = 10, width = 10, height = 10, position = [5, 5, 5])

          Frame = part() {
            Rail = body() {
              rail = box(length = 40, width = 4, height = 4, position = [20, 2, 2])
              drill = cylinder(radius = 1, height = 4, position = [0, 0, 2], union = false)
              bored = cut(drill)
            }
          }
        }

        loose = sphere(radius = 3)

        """
        let contents = try DocumentContents(script: text)
        let partOf = contents.partOf
        func home(_ name: String) throws -> String? {
            try partOf[try feature(name, in: contents).id].flatMap { contents.feature($0)?.name }
        }
        #expect(try home("stand") == "Rig" && home("Frame") == "Rig" && home("rail") == "Frame" && home("loose") == nil)
        #expect(contents.script == text, "\(contents.script)")
        // As it was written before parts had braces, it is read the same
        // and written with them.
        let flat = try DocumentContents(script: """
        Rig = part(position = [10, 0, 0]) {
          stand = box(length = 10, width = 10, height = 10, position = [5, 5, 5])
          Frame = part() {
            Rail = body() {
              rail = box(length = 40, width = 4, height = 4, position = [20, 2, 2])
              drill = cylinder(radius = 1, height = 4, position = [0, 0, 2], union = false)
              bored = cut(drill)
            }
          }
        }
        loose = sphere(radius = 3)
        """)
        #expect(flat.script == text, "\(flat.script)")
        #expect(failure("P = part() {\n  Q = part()\n  block = box(in = Q)\n}") == ScriptError(
            line: 3, "What is in a part's braces is in that part, and says no 'in'."
        ))
        #expect(failure("part() {\n  block = box()\n}") == ScriptError(
            line: 1, "A part with braces is given a name: Fixture = part() { … }."
        ))
    }

    @Test func aBodyWithNothingMadeInItIsABody() throws {
        var contents = try DocumentContents(script: """
        Plate = body() {
          pad = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
        }
        Lid = body() {
        }
        Knob = body() {
          ring = sketch(on = XY) {
            c = circle(center = [20, 0], radius = 3)
          }
        }
        """)
        let empty = contents.features.filter(\.isEmptyBody)
        #expect(empty.map(\.name).sorted() == ["Knob", "Lid"])
        // Nothing is made of it yet: no bill of materials counts it.
        #expect(contents.table(of: BillOfMaterials(name: "All")).rows.map(\.label) == ["Plate"])
        let ring = try #require(contents.features.first { $0.name == "ring" })
        let knob = try #require(empty.first { $0.name == "Knob" })
        let lid = try #require(empty.first { $0.name == "Lid" })
        #expect(ring.inBody == knob.id)
        // Only the one with nothing drawn in it has nothing but its origin.
        #expect(contents.bareBodies == [lid.id])
        #expect(contents.tree.filter(\.isEmptyBody).count == 2)
        // Each is a row of the list, and no feature is listed for it.
        let rows = contents.tree.compactMap { node -> String? in
            if case let .body(label, _, _) = node.content { label } else { nil }
        }
        #expect(Set(rows) == ["Plate", "Knob", "Lid"])
        let knobRow = try #require(contents.tree.first { $0.id == "body-\(knob.id.uuidString)" })
        #expect(knobRow.children.map(\.featureID) == [ring.id] && knobRow.features.contains(knob.id))
        // Written as it was read, and read back the same.
        let written = try String(decoding: contents.encoded(), as: UTF8.self)
        #expect(written.contains("Lid = body() {\n}"))
        #expect(written.contains("Knob = body() {\n  ring = sketch(on = XY) {"))
        let again = try String(decoding: DocumentContents(script: written).encoded(), as: UTF8.self)
        #expect(again == written)
        // A pad onto it, from the sketch drawn in it, is the body from then on.
        let swept = contents.sweep(ring.id, as: .pad, onto: knob.id)
        let pad = try #require(swept)
        let filled = contents.fillEmptyBodies()
        #expect(filled == [knob.id: pad.id])
        #expect(!contents.features.contains { $0.id == knob.id })
        #expect(contents.feature(pad.id)?.target == nil && contents.feature(pad.id)?.bodyName == "Knob")
        #expect(contents.feature(ring.id)?.inBody == pad.id)
        #expect(contents.body(containing: pad.id)?.label == "Knob")
        // So is a solid of its own swept from a sketch drawn in one, as
        // the Extrude tool makes it.
        let drawn = contents.add(.sketch(Feature.Sketch()), named: "Sketch")
        contents.putLastSketch(in: lid.id)
        let own = contents.add(.extrude(Feature.Extrude(sketch: drawn.id)), named: "Extrude")
        contents.releaseSketches(usedBy: own.id)
        #expect(contents.feature(drawn.id)?.inBody == lid.id)
        let filledAgain = contents.fillEmptyBodies()
        #expect(filledAgain == [lid.id: own.id])
        #expect(contents.feature(own.id)?.bodyName == "Lid" && contents.feature(drawn.id)?.inBody == own.id)
        #expect(!contents.features.contains { $0.isEmptyBody })
        // And a solid made on its own, given to one: a box added while it is active.
        var third = try DocumentContents(script: "Holder = part() {\n  Cap = body() {\n  }\n}")
        let cap = try #require(third.features.first { $0.isEmptyBody })
        let box = third.add(.box(Feature.Box()), named: "Box")
        let given = third.fillEmptyBody(cap.id, with: box.id)
        #expect(given && third.body(containing: box.id)?.label == "Cap" && !third.features.contains { $0.isEmptyBody })
        #expect(third.feature(box.id)?.container == cap.container && cap.container != nil)
        // A cut has nothing to take from, and leaves it empty.
        var other = try DocumentContents(script: "Lid = body() {\n  s = sketch(on = XY) {\n    c = circle(center = [0, 0], radius = 3)\n  }\n}")
        let hollow = try #require(other.features.first { $0.isEmptyBody })
        let sketch = try #require(other.features.first { $0.isSketch })
        let pocket = other.sweep(sketch.id, as: .pocket, onto: hollow.id)
        let left = other.fillEmptyBodies()
        #expect(pocket != nil && left.isEmpty && other.features.contains { $0.isEmptyBody })
    }

    @Test func whatWorksOnABodyIsInItsBraces() {
        let block = "block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])\n"
        let edge = "edges = [edge(block.end, block.u_max)]"
        #expect(failure(block + "round = fillet(block, radius = 2, \(edge))") == ScriptError(
            line: 2, "'fillet' works on a body, and is written in that body's braces: Name = body() { … }."
        ))
        #expect(failure("B = body() {\n" + block + "round = fillet(block, radius = 2, \(edge))\n}") == ScriptError(
            line: 3, "In a body's braces 'fillet' works on the body as it stands, and names no solid."
        ))
        // No solid in its braces yet is a body with nothing made in it.
        #expect(failure("B = body() {\n  s = sketch(on = XY) {\n  }\n}") == nil)
        #expect(failure("B = body() {\n  round = fillet(radius = 2, edges = [])\n}") == ScriptError(
            line: 2,
            "'fillet' has no solid to work on yet: the first statement in a body's braces makes one, "
                + "or the body says the solid it starts from, body(from = Solid)."
        ))
        #expect(failure("B = body() {\n" + block + "D = drawing() {\n}\n}") == ScriptError(
            line: 3, "'drawing' is no part of a body: it is written outside the braces."
        ))
        #expect(failure("P = part()\nB = body() {\n  block = box(in = P)\n}") == ScriptError(
            line: 3, "What is in a body's braces is in the body's part: the body is in the part's braces."
        ))
        #expect(failure("B = body() {\n" + block + "round = fillet(radius = 2, union = false, \(edge))\n}") == ScriptError(
            line: 3, "'union = false' is said of what makes a solid, which it leaves a solid of its own."
        ))
        #expect(failure(block + "B = body() {\n  b = box()\n}\nB = body() {\n  c = box()\n}")?.message == "There is already something named 'B'.")
        // A name is its braces' own: a body may be called what something in it is.
        #expect(failure("block = body() {\n" + block + "}") == nil)
        #expect(failure(block + "block = body() {\n  b = box()\n}")?.message == "There is already something named 'block'.")
        #expect(failure("body() {\n" + block + "}") == ScriptError(line: 1, "A body is given a name: Bracket = body() { … }."))
    }

    @Test func aSolidWithNothingDoneToItNeedsNoBraces() throws {
        let text = """
        block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
        pad = extrude(outline, length = 5)
        outline = sketch(on = XY) {
          c = circle(center = [0, 0], radius = 3)
        }
        """
        let contents = try DocumentContents(script: text)
        // Each after what it names.
        #expect(contents.features.map(\.name) == ["block", "outline", "pad"])
        #expect(contents.features.allSatisfy { $0.bodyName == nil && $0.inBody == nil })
        let saved = contents.script
        #expect(!saved.contains("body("), "\(saved)")
        #expect(try DocumentContents(script: saved).script == saved)
    }
}

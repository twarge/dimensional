// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import Testing

@testable import DimensionalCore

/// A document with any file in a newer version of Cadmium than this
/// Dimensional's is refused whole, and nothing is written over it.
struct NewerCadmiumTests {
    static let model = """
    @cadmium(version = \(Cadmium.version))
    @settings(defaultLengthUnit = mm)

    Plate = box(length = 40, width = 30, height = 5)

    """

    static let newer = Cadmium.version + 1

    /// What a newer Dimensional might write: a statement this one has never
    /// heard of, and an argument it does not know on one it has.
    static func newerText(_ statement: String) -> String {
        """
        @cadmium(version = \(newer))

        \(statement)
        Glimmer = sparkle(Plate, brightness = 3)

        """
    }

    static func package(with path: String, _ text: String) throws -> DocumentPackage {
        var package = DocumentPackage(try DocumentContents(script: model))
        package.files[path] = Data(text.utf8)
        return package
    }

    @Test(arguments: [
        ("Parts/Bracket.cadmium", "Bracket = part() {\n  Lug = box(length = 5, width = 5, height = 5, fillet = 1)\n}"),
        ("Drawings/Sheet.cadmium", "Sheet = drawing(of = [Plate], size = A3, sparkle = true) {\n  front = view(front, gap = 4)\n}"),
        ("Studies/Stress.cadmium", "Stress = stressStudy(mesh = fine, glow = true) {\n}"),
        ("exports.cadmium", "export(step, flavour = 2)"),
        ("bom.cadmium", "bom(\"Parts List\", colour = red)"),
        ("Materials/Invar.cadmium", "material(\"Invar\", density = 8.1, shine = 1)"),
        ("Drawings/Moved/Sheet.cadmium", "note(\"anywhere\")"),
    ])
    func aNewerFileOfAnyKindIsRefusedNamingIt(path: String, statement: String) throws {
        let package = try Self.package(with: path, Self.newerText(statement))
        #expect(throws: NewerCadmium(path: path, version: Self.newer)) { try package.contents() }
        #expect(throws: NewerCadmium(path: path, version: Self.newer)) { try Cadmium.refuseNewer(package.files) }
    }

    @Test func aNewerModelIsRefusedNamingIt() throws {
        var package = DocumentPackage(try DocumentContents(script: Self.model))
        package.files[DocumentPackage.modelFile] = Data(Self.newerText("Plate = box(length = 40, width = 30, height = 5)").utf8)
        #expect(throws: NewerCadmium(path: DocumentPackage.modelFile, version: Self.newer)) { try package.contents() }
    }

    @Test func aNewerDocumentOfOneFileIsRefused() throws {
        let text = Self.newerText("Plate = box(length = 40, width = 30, height = 5)")
        #expect(throws: NewerCadmium(path: nil, version: Self.newer)) { try DocumentContents(script: text) }
        #expect(throws: NewerCadmium(path: nil, version: Self.newer)) {
            try DocumentContents.open(Data(text.utf8), fileExtension: "cadmium", name: "Plate")
        }
    }

    /// Whatever a newer version has made of the rest, a mark this one
    /// cannot read among it, the version is what is said of it.
    @Test func theVersionIsFirstAndReadBeforeTheRest() {
        let newer = "@cadmium(version = \(Self.newer))\n@settings(precision = <3>)\n"
        #expect(throws: NewerCadmium(path: nil, version: Self.newer)) { try DocumentContents(script: newer) }
        #expect(throws: ScriptError(line: 2, "@cadmium(version = …) is written first, before any other attribute: it says how the rest is read.")) {
            try DocumentContents(script: "@settings(defaultLengthUnit = mm)\n@cadmium(version = 1)\n")
        }
    }

    @Test func theRefusalNamesTheFileAndBothVersionsAndSaysWhatToDo() {
        let said = NewerCadmium(path: "Drawings/Sheet.cadmium", version: Self.newer).localizedDescription
        #expect(said.hasPrefix("Drawings/Sheet.cadmium was saved by a newer Dimensional"))
        #expect(said.contains("version \(Self.newer) of Cadmium"))
        #expect(said.contains("up to version \(Cadmium.version)"))
        #expect(said.contains("Update Dimensional"))
        #expect(NewerCadmium(path: nil, version: Self.newer).localizedDescription.hasPrefix("This document was saved"))
    }

    @Test func thisVersionAndNoVersionAreRead() throws {
        #expect(try DocumentContents(script: Self.model).features.count == 1)
        // A file that says none was written by hand, and is in this one.
        #expect(try DocumentContents(script: "Plate = box(length = 40, width = 30, height = 5)").features.count == 1)
        let package = try Self.package(with: "Drawings/Sheet.cadmium", """
        Sheet = drawing(of = [Plate], size = A3) {
          front = view(front)
        }

        """)
        #expect(try package.contents().drawings.count == 1)
    }

    @Test func aRefusedPackageIsLeftAsItWasOnDisk() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("NewerCadmium-\(UUID().uuidString)", isDirectory: true)
        let document = folder.appendingPathComponent("Plate.dimensional", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let package = try Self.package(with: "Drawings/Sheet.cadmium", Self.newerText("note(\"x\")"))
        try package.write(to: document)
        let before = try DocumentPackage(directory: document).files

        #expect(throws: NewerCadmium(path: "Drawings/Sheet.cadmium", version: Self.newer)) {
            try DocumentPackage(directory: document).contents()
        }
        // Nor is anything saved over it, whatever would be saved.
        let older = DocumentPackage(try DocumentContents(script: Self.model))
        #expect(throws: NewerCadmium(path: "Drawings/Sheet.cadmium", version: Self.newer)) { try older.update(document) }
        #expect(try DocumentPackage(directory: document).files == before)
        #expect(throws: NewerCadmium.self) { try Cadmium.refuseNewer(at: document) }

        // A document of one file, the same.
        let one = folder.appendingPathComponent("Plate.cadmium")
        try Data(Self.newerText("note(\"x\")").utf8).write(to: one)
        #expect(throws: NewerCadmium(path: "Plate.cadmium", version: Self.newer)) { try Cadmium.refuseNewer(at: one) }
        // And nothing there is nothing to refuse.
        try Cadmium.refuseNewer(at: folder.appendingPathComponent("Nothing.dimensional"))
    }

    @Test func aFileKeptApartIsNotTheDocumentsToRefuse() throws {
        // Another document kept inside this one's package, or a hidden
        // file, is not read as part of it.
        var package = try Self.package(with: "Old/Other.dimensional/model.cadmium", Self.newerText("note(\"x\")"))
        package.files[".history/model.cadmium"] = Data(Self.newerText("note(\"x\")").utf8)
        #expect(try package.contents().features.count == 1)
    }

    @Test func theHeaderIsAsStrictAsTheRest() {
        func failure(_ text: String) -> String? {
            do {
                _ = try DocumentContents(script: text)
                return nil
            } catch {
                return (error as? ScriptError)?.message ?? "\(error)"
            }
        }
        let plate = "\nPlate = box(length = 40, width = 30, height = 5)"
        #expect(failure("@cadmium(version = 1, flavour = 2)" + plate) == "'cadmium' does not take an argument 'flavour'.")
        #expect(failure("@settings(defaultLengthUnit = mm, sparkle = true)" + plate) == "'settings' does not take an argument 'sparkle'.")
        #expect(failure("@dimensional(format = 9)" + plate)?.hasPrefix("There is no attribute '@dimensional'") == true)
        #expect(failure("@cadmium(version = 0)" + plate)?.hasPrefix("Expected the version of Cadmium") == true)
        #expect(failure("@cadmium(version = 1.5)" + plate)?.hasPrefix("Expected the version of Cadmium") == true)
        #expect(failure("@cadmium(version = \"1\")" + plate)?.hasPrefix("Expected the version of Cadmium") == true)
        #expect(failure("Plate = box(length = 40, width = 30, height = 5)\n@cadmium(version = 1)")?
            .hasPrefix("An attribute such as @cadmium(…) is written at the top") == true)
        // In a package, said as the file's.
        var package = DocumentPackage(files: [DocumentPackage.modelFile: Data(Self.model.utf8)])
        package.files["exports.cadmium"] = Data("@cadmium(version = 1, flavour = 2)\n\nexport(step)\n".utf8)
        #expect(throws: ScriptError.self) { try package.contents() }
    }
}

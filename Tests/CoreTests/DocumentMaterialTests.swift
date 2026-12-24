// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import Testing
import simd

@testable import DimensionalCore

/// The document's own materials: complete in themselves or derived from
/// another, kept a file each in the package's Materials folder, and as
/// good as the app's own wherever a solid is made of one.
@Suite struct DocumentMaterialTests {
    /// A block made of nothing yet.
    private func block() throws -> DocumentContents {
        try DocumentContents(script: "Block = box(length = 10, width = 20, height = 30, position = [5, 10, 15])")
    }

    /// What reading `files` says is wrong with them.
    private func mistake(in files: [String: Data]) -> String? {
        do {
            _ = try DocumentPackage(files: files).contents()
            return nil
        } catch let error as ScriptError {
            return error.message
        } catch {
            return error.localizedDescription
        }
    }

    /// What giving `contents` these materials is refused for.
    private func refusal(_ materials: [DocumentMaterial], in contents: DocumentContents) -> String? {
        var contents = contents
        do {
            try contents.setMaterials(materials)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// A complete material and a derived one are each a file of the
    /// Materials folder, saying no more than they must, and come back as
    /// they were: through a package, a folder on disk, and one file.
    @Test func materialsAreFilesOfTheirOwnAndComeBack() throws {
        var contents = try block()
        var invar = DocumentMaterial(name: "Invar 36", copying: .steel)
        invar.grade = "Fe–36Ni, annealed"
        invar.figures[.thermalExpansion] = 1.2
        invar.figures[.density] = 8050
        invar.note = "Its expansion rises quickly above 200 °C."
        var anodized = DocumentMaterial(name: "Black Anodized", base: "aluminum")
        anodized.color = SIMD3(28, 28, 30) / 255
        anodized.figures[.emissivity] = 0.85
        // Said, and the same as its base's: not kept.
        anodized.figures[.density] = 2700
        try contents.setMaterials([invar, anodized])
        #expect(contents.materials[1].figures == [.emissivity: 0.85])
        let made = try #require(contents.material(named: "black anodized"))
        contents.setMaterial(made, ofBodyContaining: contents.features[0].id)

        let package = DocumentPackage(contents)
        #expect(package.files.keys.sorted() == ["Materials/Black Anodized.cadmium", "Materials/Invar 36.cadmium", "model.cadmium"])
        func text(_ path: String) -> String { String(decoding: package.files[path] ?? Data(), as: UTF8.self) }
        #expect(text("Materials/Black Anodized.cadmium") == """
        @cadmium(version = 1)

        material("Black Anodized", base = "aluminum", color = "#1c1c1e", emissivity = 0.85)

        """)
        // Every figure it must say, a resistivity in powers of ten, and
        // nothing a complete material has anyway: it is opaque, and of
        // steel's roughness and loss, which are not what one has unsaid.
        #expect(text("Materials/Invar 36.cadmium") == """
        @cadmium(version = 1)

        material("Invar 36", group = "Metals", grade = "Fe–36Ni, annealed", color = [0.62, 0.63, 0.64], metal = true, roughness = 0.36, \
        density = 8050, youngsModulus = 205, poissonsRatio = 0.29, yieldStrength = 370, lossFactor = 0.0002, \
        thermalConductivity = 51.9, thermalExpansion = 1.2, specificHeat = 486, emissivity = 0.3, \
        electricalResistivity = 1.59e-7, relativePermeability = 100, note = "Its expansion rises quickly above 200 °C.")

        """)
        #expect(text("model.cadmium").contains("material = \"Black Anodized\""))

        let opened = try package.contents()
        #expect(opened.materials.map(\.name) == ["Black Anodized", "Invar 36"])
        #expect(opened.ownMaterials.sorted { $0.name < $1.name } == contents.ownMaterials.sorted { $0.name < $1.name })
        #expect(opened.features[0].material == made)
        #expect(opened.features[0].material?.properties.density == 2700)
        #expect(opened.features[0].material?.emissivity == 0.85)
        #expect(opened.material(named: "Invar 36")?.properties.electricalResistivity == 1.59e-7)
        #expect(DocumentPackage(opened).files == package.files)

        // Through a folder on disk and back.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("materials-\(UUID().uuidString).dimensional")
        defer { try? FileManager.default.removeItem(at: folder) }
        try package.update(folder)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Materials/Invar 36.cadmium").path))
        #expect(DocumentPackage(try DocumentContents.open(folder).contents).files == package.files)
        // One deleted goes from the folder, and the folder with the last.
        var fewer = try DocumentContents.open(folder).contents
        fewer.setMaterial(nil, ofBodyContaining: fewer.features[0].id)
        try fewer.setMaterials([])
        try DocumentPackage(fewer).update(folder)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("Materials").path))

        // As one file, where there is no folder: the materials are said
        // in the text, before what is made of them.
        let single = try DocumentContents(data: try contents.encoded())
        #expect(contents.script.contains("material(\"Black Anodized\", base = \"aluminum\""))
        #expect(single.script == contents.script)
        #expect(DocumentPackage(single).files == package.files)
    }

    /// A derived material has from its base whatever it does not say, as
    /// the base now is; what it says is its own until it is given back.
    @Test func aDerivedMaterialReadsThroughItsBase() throws {
        var contents = try block()
        let stock = DocumentMaterial(name: "Stock", copying: .aluminum)
        var hard = DocumentMaterial(name: "Hard Stock", base: "Stock")
        hard.figures[.yieldStrength] = 500
        var coated = DocumentMaterial(name: "Coated", base: "hard-stock")
        coated.isMetal = false
        try contents.setMaterials([stock, hard, coated])
        var made = try #require(contents.material(named: "Coated"))
        #expect(made.yieldStrength == 500)
        #expect(made.properties.density == 2700)
        #expect(made.properties.thermalConductivity == PartMaterial.aluminum.properties.thermalConductivity)
        #expect(!made.isMetal && !made.isBuiltIn)
        contents.setMaterial(made, ofBodyContaining: contents.features[0].id)

        // The base changed shows in all that is derived from it, and in
        // the solid made of that.
        var materials = contents.materials
        materials[0].figures[.density] = 2810
        materials[0].color = SIMD3(0.5, 0.5, 0.5)
        try contents.setMaterials(materials)
        made = try #require(contents.material(named: "Coated"))
        #expect(made.properties.density == 2810)
        #expect(made.color == SIMD3(0.5, 0.5, 0.5))
        #expect(contents.features[0].material == made)
        #expect(contents.material(named: "Hard Stock")?.properties.density == 2810)

        // Its own stays its own whatever the base does, and given back
        // is the base's again.
        materials = contents.materials
        materials[0].figures[.yieldStrength] = 300
        try contents.setMaterials(materials)
        #expect(contents.material(named: "Coated")?.yieldStrength == 500)
        materials = contents.materials
        materials[1].figures[.yieldStrength] = nil
        try contents.setMaterials(materials)
        #expect(contents.material(named: "Coated")?.yieldStrength == 300)
        #expect(contents.materials[1].saysNothing)
        #expect(contents.features[0].material?.yieldStrength == 300)

        // Derived from one of the app's, it follows what only those have
        // until it says the figure itself: a glass's index from color to
        // color, a plastic's loss with rate.
        var crown = DocumentMaterial(name: "Tinted Crown", base: "glass")
        crown.color = SIMD3(0.2, 0.4, 0.3)
        var flat = DocumentMaterial(name: "Flat Crown", base: "glass")
        flat.figures[.refractiveIndex] = 1.6
        var dead = DocumentMaterial(name: "Dead Nylon", base: "nylon")
        dead.figures[.lossFactor] = 0.1
        try contents.setMaterials(contents.materials + [crown, flat, dead])
        let tinted = try #require(contents.material(named: "Tinted Crown"))
        #expect(tinted.refractiveIndex(at: 486.13) == PartMaterial.glass.refractiveIndex(at: 486.13))
        #expect(tinted.abbeNumber != nil && tinted.isTransparent)
        // Its dispersion can be its own, by the terms of a data sheet.
        var own = DocumentMaterial(name: "Melt 7", base: "glass")
        own.sellmeier = [SIMD2(1.73759695, 0.013188707), SIMD2(0.313747346, 0.0623068142), SIMD2(1.89878101, 155.23629)]
        own.transmits = 400...2000
        let whole = DocumentMaterial(name: "Whole Melt", copying: .sLAH64)
        try contents.setMaterials(contents.materials + [own, whole])
        let melt = try #require(contents.material(named: "Melt 7"))
        #expect(melt.refractiveIndex(at: 976) == PartMaterial.nSF11.refractiveIndex(at: 976) && melt.refractiveIndex(at: 300) == nil)
        #expect(abs((melt.properties.refractiveIndex ?? 0) - 1.78472) < 1e-4)
        #expect(contents.material(named: "Whole Melt")?.refractiveIndex(at: 976) == PartMaterial.sLAH64.refractiveIndex(at: 976))
        let read = try DocumentPackage(files: DocumentPackage(contents).files).contents()
        for name in ["Melt 7", "Whole Melt"] {
            #expect(read.material(named: name)?.properties.sellmeier == contents.material(named: name)?.properties.sellmeier)
            #expect(read.material(named: name)?.properties.transmits == contents.material(named: name)?.properties.transmits)
        }
        let level = try #require(contents.material(named: "Flat Crown"))
        #expect(level.refractiveIndex(at: 486.13) == 1.6 && level.refractiveIndex(at: 656.27) == 1.6)
        #expect(contents.material(named: "Dead Nylon")?.response(hz: 1, celsius: 60).loss == 0.1)
        #expect(PartMaterial.nylon.response(hz: 1, celsius: 60).loss != PartMaterial.nylon.response(hz: 1000, celsius: 20).loss)
        // Without a figure a material may be without: said as 0.
        var opaque = DocumentMaterial(name: "Painted Glass", base: "glass")
        opaque.figures[.refractiveIndex] = 0
        opaque.figures[.opacity] = 1
        try contents.setMaterials(contents.materials + [opaque])
        #expect(contents.material(named: "Painted Glass")?.properties.refractiveIndex == nil)
        #expect(contents.material(named: "Painted Glass")?.isTransparent == false)
    }

    /// No material is derived from itself, however many are in between,
    /// nor from one there is none of: said in the app and in a file.
    @Test func aMaterialIsNotDerivedFromItself() throws {
        let contents = try block()
        let a = DocumentMaterial(name: "A", base: "C")
        let b = DocumentMaterial(name: "B", base: "A")
        let c = DocumentMaterial(name: "C", base: "B")
        #expect(refusal([a, b, c], in: contents) == "'A' is derived from 'C' is derived from 'B' is derived from 'A': a material cannot be derived from itself.")
        #expect(refusal([DocumentMaterial(name: "Loop", base: "loop")], in: contents) == "'Loop' is derived from itself.")
        #expect(refusal([DocumentMaterial(name: "Orphan", base: "Unobtainium")], in: contents)?
            .hasPrefix("'Orphan' is derived from 'Unobtainium', and there is no material 'Unobtainium'") == true)
        // Nothing was changed by what was refused.
        #expect(contents.materials.isEmpty)

        let files = [
            "model.cadmium": Data("Block = box(length = 1, width = 1, height = 1, position = [0.5, 0.5, 0.5], material = \"One\")\n".utf8),
            "Materials/One.cadmium": Data("material(\"One\", base = \"Two\")\n".utf8),
            "Materials/Two.cadmium": Data("material(\"Two\", base = \"One\", density = 5)\n".utf8),
        ]
        #expect(mistake(in: files) == "In Materials/One.cadmium: 'One' is derived from 'Two' is derived from 'One': a material cannot be derived from itself.")
    }

    /// What a solid weighs is its volume at its material's density, the
    /// derived material's own where it says one.
    @Test func aSolidWeighsWhatItsDerivedMaterialSays() async throws {
        let contents = try DocumentContents(script: """
        @cadmium(version = 1)
        @settings(defaultLengthUnit = mm)

        material("Dense", base = "aluminum", density = 5400)

        Block = box(length = 10, width = 20, height = 30, position = [5, 10, 15], material = "dense")
        """)
        #expect(contents.materials.first?.base == "aluminum")
        #expect(contents.features[0].material?.name == "Dense")
        let evaluation = await Evaluator().evaluate(contents)
        let report = contents.valueReport(measuring: evaluation)
        #expect(report.measured.first { $0.name == "mass of Block" }?.value == "32.4 g")
        // And what is built is made of it, for all that is worked out
        // from what is built.
        let part = try #require(evaluation.model.parts.first)
        #expect(part.object.material?.properties.density == 5400)
        #expect(part.object.material?.properties.youngsModulus == PartMaterial.aluminum.properties.youngsModulus)
    }

    /// A solid made of a material whose file is gone from the package is
    /// a mistake said plainly, not a solid of something else.
    @Test func aMissingMaterialFileIsSaid() throws {
        var contents = try block()
        let stock = DocumentMaterial(name: "Stock", copying: .brass)
        try contents.setMaterials([stock, DocumentMaterial(name: "Plated", base: "Stock")])
        contents.setMaterial(try #require(contents.material(named: "Plated")), ofBodyContaining: contents.features[0].id)
        var files = DocumentPackage(contents).files
        #expect(mistake(in: files) == nil)

        // The base's file gone: the one derived from it cannot be worked out.
        let base = files.removeValue(forKey: "Materials/Stock.cadmium")
        #expect(mistake(in: files) == "In Materials/Plated.cadmium: 'Plated' is derived from 'Stock', and there is no material 'Stock': "
            + "it is none of the app's, and the document has none of that name in its Materials folder.")
        // The solid's own gone.
        files["Materials/Stock.cadmium"] = base
        files.removeValue(forKey: "Materials/Plated.cadmium")
        let said = try #require(mistake(in: files))
        #expect(said.hasPrefix("'Plated' is not a material: it is none of the app's, and the document has no material of that name in its Materials folder."))
        // A folder spelled as one was before the folders had capitals is read.
        files.removeValue(forKey: "Materials/Stock.cadmium")
        files["materials/Stock.cadmium"] = base
        files["materials/Plated.cadmium"] = Data("material(\"Plated\", base = \"Stock\")\n".utf8)
        #expect(mistake(in: files) == nil)
    }

    /// A name is the app's or the document's, never both; and a complete
    /// material says every figure there is nothing for unless said.
    @Test func namesAndFiguresThatCannotBeAreRefused() throws {
        let contents = try block()
        func complete(_ name: String) -> DocumentMaterial { DocumentMaterial(name: name, copying: .copper) }
        #expect(refusal([complete("Aluminium")], in: contents) == "'Aluminium' is the app's own Aluminum: a material of the document's is called something else.")
        #expect(refusal([complete("stainless-steel")], in: contents)?.contains("the app's own Stainless Steel") == true)
        #expect(refusal([complete("Bronze"), complete("bronze")], in: contents)?.contains("told apart only by case") == true)
        #expect(refusal([complete("  ")], in: contents) == "A material needs a name.")
        var soft = complete("Soft")
        soft.figures[.poissonsRatio] = 0.7
        #expect(refusal([soft], in: contents) == "In 'Soft': Poisson's Ratio is from 0 to 0.5.")
        var bare = DocumentMaterial(name: "Bare")
        bare.figures[.density] = 1000
        #expect(refusal([bare], in: contents)?.hasPrefix("'Bare' is derived from nothing, and does not say its youngsModulus, poissonsRatio, yieldStrength") == true)
        // In a file too, with the line.
        #expect(throws: ScriptError.self) {
            try DocumentContents(script: "material(\"Steel\", base = \"copper\")")
        }
        #expect(throws: ScriptError.self) {
            try DocumentContents(script: "Block = box(length = 1, width = 1, height = 1, position = [0.5, 0.5, 0.5]) {\n material(\"X\", base = \"copper\")\n}")
        }
    }

    /// Every material is in a group: one of the app's, the one its base is
    /// in, or one of its own naming, kept with it; and a complete one that
    /// says none is refused.
    @Test func everyMaterialIsInAGroup() throws {
        var contents = try block()
        #expect(contents.materialGroups.map(\.name) == ["Metals", "Plastics", "Glass", "Ceramics & Crystals", "Other"])
        #expect(contents.materialGroups.flatMap(\.materials).count == PartMaterial.allCases.count)
        #expect(PartMaterial.brass.group == "Metals" && PartMaterial.sLAH64.group == "Glass" && PartMaterial.wood.group == "Other")

        var titanium = DocumentMaterial(name: "Grade 5", copying: .steel)
        titanium.group = "Titanium Alloys"
        var pure = DocumentMaterial(name: "Grade 2", base: "Grade 5")
        pure.figures[.yieldStrength] = 275
        let anodized = DocumentMaterial(name: "Anodized", base: "aluminum")
        var filled = DocumentMaterial(name: "Filled", base: "aluminum")
        filled.group = " plastics "
        try contents.setMaterials([titanium, pure, anodized, filled])
        func groups(_ contents: DocumentContents) -> [String: [String]] {
            Dictionary(uniqueKeysWithValues: contents.materialGroups.map { group in
                (group.name, group.materials.filter { !$0.isBuiltIn }.map(\.name).sorted())
            })
        }
        let expected = [
            "Metals": ["Anodized"], "Plastics": ["Filled"], "Glass": [], "Ceramics & Crystals": [], "Other": [],
            "Titanium Alloys": ["Grade 2", "Grade 5"],
        ]
        #expect(groups(contents) == expected)
        #expect(contents.materialGroups.last?.name == "Titanium Alloys")
        // Only what differs from the base's is said, and it all comes back.
        #expect(contents.materials.map(\.group) == ["Titanium Alloys", nil, nil, "Plastics"])
        let package = DocumentPackage(contents)
        #expect(String(decoding: package.files["Materials/Filled.cadmium"] ?? Data(), as: UTF8.self)
            .contains("material(\"Filled\", base = \"aluminum\", group = \"Plastics\")"))
        #expect(groups(try package.contents()) == expected)

        // The base moved takes along what is derived from it.
        var materials = contents.materials
        materials[0].group = "Metals"
        try contents.setMaterials(materials)
        #expect(groups(contents)["Metals"] == ["Anodized", "Grade 2", "Grade 5"] && groups(contents)["Titanium Alloys"] == nil)

        materials[0].group = nil
        #expect(refusal(materials, in: contents)?.hasPrefix("'Grade 5' is derived from nothing, and does not say its group:") == true)
        materials[0].group = "  "
        #expect(refusal(materials, in: contents) == "In 'Grade 5': a group is named in one line, as group = \"Metals\".")
    }

    /// A material in use is not deleted; one renamed is followed by the
    /// solids made of it and by what is derived from it.
    @Test func aMaterialInUseStaysAndARenameIsFollowed() throws {
        var contents = try block()
        let stock = DocumentMaterial(name: "Stock", copying: .brass)
        let plated = DocumentMaterial(name: "Plated", base: "Stock")
        try contents.setMaterials([stock, plated])
        contents.setMaterial(try #require(contents.material(named: "Plated")), ofBodyContaining: contents.features[0].id)
        #expect(refusal([stock], in: contents) == "Block is made of 'Plated': make it of something else first.")
        #expect(refusal([plated], in: contents) == "'Stock' is what 'Plated' is derived from: derive it from something else, or delete it, first.")

        var materials = contents.materials
        materials[0].name = "Bar Stock"
        materials[1].name = "Nickel Plated"
        try contents.setMaterials(materials)
        #expect(contents.materials[1].base == "Bar Stock")
        #expect(contents.features[0].material?.name == "Nickel Plated")
        let package = DocumentPackage(contents)
        #expect(package.files.keys.sorted() == ["Materials/Bar Stock.cadmium", "Materials/Nickel Plated.cadmium", "model.cadmium"])
        #expect(try package.contents().features[0].material == contents.features[0].material)

        // With the solid made of something else, both can go.
        contents.setMaterial(.brass, ofBodyContaining: contents.features[0].id)
        try contents.setMaterials([])
        #expect(DocumentPackage(contents).files.keys.sorted() == ["model.cadmium"])

        // A solid made of a material the document was never given, as one
        // brought in from another document, has it written with it.
        var foreign = PartMaterial.copper
        foreign.name = "Beryllium Copper"
        foreign.title = "Beryllium Copper"
        foreign.isBuiltIn = false
        foreign.yieldStrength = 1000
        contents.setMaterial(foreign, ofBodyContaining: contents.features[0].id)
        let kept = try DocumentPackage(contents).contents()
        #expect(kept.materials.map(\.name) == ["Beryllium Copper"])
        #expect(kept.features[0].material?.yieldStrength == 1000)
    }

    /// A material is one pointer wide whatever it says, so a feature, which
    /// has one in it, is no larger for it. Features are passed about by the
    /// hundred: when a material was its figures laid end to end, every
    /// feature was a third larger and a deep build ran out of stack.
    @Test func aFeatureIsNoLargerForItsMaterial() {
        #expect(MemoryLayout<PartMaterial?>.size == MemoryLayout<UnsafeRawPointer>.size)
        let besidesItsKind = MemoryLayout<Feature>.size - MemoryLayout<Feature.Kind>.size
        #expect(besidesItsKind <= 400, "A feature is \(besidesItsKind) bytes besides its kind.")
    }
}

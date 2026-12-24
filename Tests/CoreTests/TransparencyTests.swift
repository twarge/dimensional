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

/// A color FreeCAD packed into bytes, read back.
private func isNear(_ a: SIMD3<Float>?, _ b: SIMD3<Float>) -> Bool {
    guard let a else { return false }
    return simd_reduce_max(simd_abs(a - b)) <= 0.5 / 255
}

/// One view provider of a `GuiDocument.xml` as FreeCAD up to 0.21 writes it
/// (as FreeCAD 0.20 wrote `FEMBox.FCStd`'s): a packed `ShapeColor`, the
/// material it is part of, and `Transparency`, a percent.
private func oldViewProvider(_ name: String, color: UInt32, percent: Int) -> String {
    """
            <ViewProvider name="\(name)" expanded="0">
                <Properties Count="3" TransientCount="0">
                    <Property name="ShapeColor" type="App::PropertyColor" status="1">
                        <PropertyColor value="\(color)"/>
                    </Property>
                    <Property name="ShapeMaterial" type="App::PropertyMaterial" status="1">
                        <PropertyMaterial ambientColor="858993408" diffuseColor="\(color)" specularColor="0" emissiveColor="0" shininess="0.2000000029802322" transparency="\(String(format: "%.16f", Double(percent) / 100))"/>
                    </Property>
                    <Property name="Transparency" type="App::PropertyPercent" status="1">
                        <Integer value="\(percent)"/>
                    </Property>
                </Properties>
            </ViewProvider>
    """
}

private func guiDocument(_ providers: [String]) -> Data {
    Data("""
    <?xml version='1.0' encoding='utf-8'?>
    <Document SchemaVersion="1" HasExpansion="1">
        <ViewProviderData Count="\(providers.count)">
    \(providers.joined(separator: "\n"))
        </ViewProviderData>
    </Document>
    """.utf8)
}

/// FreeCAD's transparency: see docs/design/import-export.md.
/// `Transparency.FCStd` (see `Tests/Fixtures/transparency.py`) was saved by
/// FreeCAD 26.3 with its window, offscreen.
@Suite struct TransparencyTests {
    @Test func aMaterialListGivesEachMaterialsTransparency() {
        // The bytes FreeCAD 26.3 wrote for a box it shows half clear: one
        // material, whose diffuse color's alpha byte is 0xFF all the same.
        let bytes: [UInt8] = [
            0x01, 0x00, 0x00, 0x00,
            0xFF, 0x55, 0x55, 0x55, 0xFF, 0x80, 0x79, 0x72, 0xFF, 0x88, 0x88, 0x88, 0xFF, 0x00, 0x00, 0x00,
            0x66, 0x66, 0x66, 0x3F, 0x00, 0x00, 0x00, 0x3F,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        ]
        let materials = FCStdAppearance.materials(inMaterialList: Data(bytes), version: 3)
        #expect(materials.count == 1)
        #expect(materials.first?.transparency == 0.5)
        #expect(isNear(materials.first?.diffuse, SIMD3(0x72, 0x79, 0x80) / 255))
        #expect(FCStdAppearance.opacity(transparency: 0.5) == 0.5)
        // 80% as a float is 0.800000011920929; what shows is a fifth.
        #expect(FCStdAppearance.opacity(transparency: 0.8) == 0.2)
        #expect(FCStdAppearance.opacity(transparency: 0) == 1)
        #expect(FCStdAppearance.opacity(transparency: .nan) == 1)
    }

    @Test func freeCADFromOnePointOhSaysItInEachShapesAppearance() throws {
        let shown = FCStdAppearance.shown(in: try ZipArchive(data: try fixture("Transparency.FCStd")))
        #expect(shown.opacities["Half"] == 0.5)
        #expect(shown.opacities["Kept"] == 0.5)
        // Given the body, which FreeCAD passes on to what is in it.
        #expect(shown.opacities["Faint"] == 0.2)
        #expect(shown.opacities["Pad"] == 0.2)
        // Opaque is said by saying nothing.
        #expect(shown.opacities["Opaque"] == nil)
        #expect(isNear(shown.colors["Opaque"], SIMD3(0.80, 0.20, 0.20)))
        #expect(isNear(shown.colors["Half"], SIMD3(0.20, 0.45, 0.85)))
        #expect(isNear(shown.colors["Pad"], SIMD3(0.25, 0.75, 0.35)))
    }

    @Test func freeCADUpToPointTwentyOneSaysItAsAPercent() throws {
        // 0xCCCCCC00, FreeCAD's gray, 40% clear; and an opaque red.
        let xml = guiDocument([
            oldViewProvider("Box", color: 3_435_973_632, percent: 40),
            oldViewProvider("Red", color: 4_278_190_080, percent: 0),
        ])
        let shown = FCStdAppearance.shown(guiDocument: xml) { _ in nil }
        #expect(shown.opacities == ["Box": 0.6])
        #expect(isNear(shown.colors["Box"], SIMD3(repeating: 0.8)))
        #expect(isNear(shown.colors["Red"], SIMD3(1, 0, 0)))

        // FreeCAD 0.20's own file: an opaque box.
        let fem = FCStdAppearance.shown(in: try ZipArchive(data: try fixture("FEMBox.FCStd")))
        #expect(!fem.colors.isEmpty)
        #expect(fem.opacities.isEmpty)
    }

    @Test func theAppearanceWinsOverThePercentBesideIt() {
        // FreeCAD keeps the two in step; where they differ, the newer says.
        let provider = """
                <ViewProvider name="Box" expanded="0">
                    <Properties Count="2" TransientCount="0">
                        <Property name="ShapeAppearance" type="App::PropertyMaterialList" status="1">
                            <MaterialList file="ShapeAppearance" version="3"/>
                        </Property>
                        <Property name="Transparency" type="App::PropertyPercent" status="1">
                            <Integer value="50"/>
                        </Property>
                    </Properties>
                </ViewProvider>
        """
        var payload = Data([0x01, 0x00, 0x00, 0x00])
        for packed: UInt32 in [0x3333_33FF, 0x1A80_E6FF, 0, 0] {
            withUnsafeBytes(of: packed.littleEndian) { payload.append(contentsOf: $0) }
        }
        for value: Float in [0.2, 0.25] {
            withUnsafeBytes(of: value.bitPattern.littleEndian) { payload.append(contentsOf: $0) }
        }
        payload.append(Data(count: 12))
        let shown = FCStdAppearance.shown(guiDocument: guiDocument([provider])) { file in
            file == "ShapeAppearance" ? payload : nil
        }
        #expect(shown.opacities == ["Box": 0.75])
        #expect(isNear(shown.colors["Box"], SIMD3(0x1A, 0x80, 0xE6) / 255))
    }

    @Test func aSeeThroughFreeCADPartIsImportedAndDrawnSeeThrough() async throws {
        let imported = try FCStdImport(data: try fixture("Transparency.FCStd"))
        #expect(imported.skipped.isEmpty)
        let features = imported.contents.features
        func opacity(_ name: String) throws -> Double? {
            try #require(features.first { $0.name == name }, "\(name)").opacity
        }
        #expect(try opacity("Opaque") == nil)
        #expect(try opacity("Half") == 0.5)
        #expect(try opacity("Pad") == 0.2)
        // A sketch's own is the fill of its faces in FreeCAD.
        #expect(try opacity("Square") == nil)
        // The shape FreeCAD stored, standing in, and the move that puts it
        // where its placement does, which is what is drawn.
        let kept = try #require(features.first { $0.name == "Kept" })
        guard case .step = kept.kind else {
            Issue.record("Kept should stand in as its stored shape, not \(kept.kindTitle).")
            return
        }
        // Said once for the body, where it starts; the move drawn is in it.
        #expect(kept.opacity == 0.5)
        #expect(try opacity("Kept 2") == nil)

        let evaluation = await Evaluator().evaluate(imported.contents)
        #expect(evaluation.failures == 0)
        let parts = evaluation.model.parts.filter { !$0.isSketch }
        var drawn = [String: Float]()
        for part in parts { drawn[part.object.label] = part.object.shownOpacity }
        #expect(drawn == ["Opaque": 1, "Half": 0.5, "Pad": 0.2, "Kept 2": 0.5])
        #expect(parts.filter(\.object.isSeenThrough).count == 3)
    }

    @Test func anOpacityIsSavedInTheScriptAndReadBack() async throws {
        let imported = try FCStdImport(data: try fixture("Transparency.FCStd")).contents
        let script = imported.script
        #expect(script.contains("opacity = 0.5"))
        #expect(script.contains("opacity = 0.2"))
        let again = try DocumentContents(script: script)
        #expect(again.features.map(\.opacity) == imported.features.map(\.opacity))
        #expect(again.script == script)

        // Written by hand, and changed.
        var contents = try DocumentContents(script: "Pane = box(length = 10, width = 10, height = 1, position = [5, 5, 0.5], opacity = 0.3)\n")
        #expect(contents.features[0].opacity == 0.3)
        contents.features[0].opacity = nil
        #expect(!contents.script.contains("opacity"))
        #expect(throws: ScriptError.self) {
            try DocumentContents(script: "Pane = box(length = 10, width = 10, height = 1, position = [5, 5, 0.5], opacity = 1.5)\n")
        }
    }

    @Test func aPartsOwnOpacityWinsOverItsMaterials() async throws {
        #expect(DimensionalObject(name: "a", label: "a").shownOpacity == 1)
        #expect(DimensionalObject(name: "a", label: "a", material: .glass).shownOpacity == PartMaterial.glass.opacity)
        #expect(DimensionalObject(name: "a", label: "a", material: .glass, opacity: 1).shownOpacity == 1)
        #expect(!DimensionalObject(name: "a", label: "a", material: .glass, opacity: 1).isSeenThrough)
        #expect(DimensionalObject(name: "a", label: "a", material: .aluminum, opacity: 0.4).shownOpacity == 0.4)

        // What the evaluator draws carries it, and a cut face with it.
        var contents = try DocumentContents(script: "Pane = box(length = 10, width = 10, height = 10, position = [5, 5, 5], opacity = 0.4)\n")
        var evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.model.parts.map(\.object.opacity) == [0.4])
        // And what is built onto it, which is in its body and drawn as the
        // body says.
        let placement = Placement(position: SIMD3(0, 0, 20))
        contents.add(.move(Feature.Move(target: contents.features[0].id, placement: placement)), named: "Moved")
        evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.model.parts.map(\.object.opacity) == [0.4])
    }
}

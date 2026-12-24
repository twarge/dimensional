// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// `Colours.step` (see `Tests/Fixtures/colours.py`): a plate of 3100 mm²,
/// blue as a solid with its top face of 1200 picked out in red, and a peg
/// of 471 whose every face is yellow, as FreeCAD writes them.
private func coloredStep() throws -> Data {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures").appendingPathComponent("Colours.step")
    return try Data(contentsOf: url)
}

private let blue = SIMD3<Float>(0.2, 0.4, 0.8)

/// The whole of `Colours.step` as one feature, as a document saved before
/// files were opened piece by piece has it, and as a FreeCAD import's stand-in
/// is.
private func wholeFile() throws -> DocumentContents {
    var contents = DocumentContents()
    let text = try #require(String(data: try coloredStep(), encoding: .utf8))
    contents.add(.step(Feature.StepImport(text: text)), named: "Colors")
    return contents
}

/// A STEP file's colors: see docs/design/import-export.md.
@Suite struct StepColorTests {
    /// The one part an evaluation draws.
    private func drawn(_ contents: DocumentContents) async throws -> DimensionalPart {
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        #expect(evaluation.model.parts.count == 1)
        return try #require(evaluation.model.parts.first)
    }

    @Test func aWholeFileIsDrawnInTheColorOfMostOfIt() async throws {
        let contents = try wholeFile()
        let feature = try #require(contents.features.first)
        // The color is the file's, not the document's: it is read from the
        // file each time it is built, and nothing is written for it.
        #expect(feature.color == nil)
        let evaluation = await Evaluator().evaluate(contents)
        let info = try #require(evaluation.states[feature.id]?.infoInBody)
        #expect(info.solids == 2)
        #expect(isClose(try #require(info.color), blue))
        // Blue covers 1900 mm², the red top 1200 and the yellow peg 471.
        let part = try await drawn(contents)
        #expect(isClose(try #require(part.object.color), blue))
        #expect(part.mesh.vertices.allSatisfy { isClose($0.color, blue) })
        // Saved and read again, it is still the file's color.
        let again = try await drawn(try DocumentContents(script: contents.script))
        #expect(isClose(try #require(again.object.color), blue))
    }

    @Test func aColorTheDocumentGivesWins() async throws {
        // As a FreeCAD import gives a stand-in the color FreeCAD showed it in.
        var contents = try wholeFile()
        let green = SIMD3<Float>(0.1, 0.7, 0.2)
        contents.features[0].color = green
        #expect(try await drawn(contents).object.color == green)
    }

    @Test func aMovedImportIsStillTheColorOfItsFile() async throws {
        var contents = try wholeFile()
        let imported = contents.features[0]
        let placement = Placement(position: SIMD3(0, 0, 20))
        let move = contents.add(.move(Feature.Move(target: imported.id, placement: placement)), named: "Moved")
        #expect(isClose(try #require(try await drawn(contents).object.color), blue))
        // A move given a color of its own is drawn in that.
        let index = try #require(contents.features.firstIndex { $0.id == move.id })
        contents.features[index].color = SIMD3(1, 1, 1)
        #expect(try await drawn(contents).object.color == SIMD3(1, 1, 1))
    }

    @Test func aShapeFreeCADStoredHasNoColorOfItsFileToGive() async throws {
        // BREP carries no colors, so a stand-in written from one is drawn
        // in the color FreeCAD's view data gives it, or none: `StandIns.FCStd`
        // was saved without its window, so none.
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures").appendingPathComponent("StandIns.FCStd")
        let contents = try FCStdImport(data: try Data(contentsOf: url)).contents
        let evaluation = await Evaluator().evaluate(contents)
        let standIns = contents.features.filter { if case .step = $0.kind { true } else { false } }
        #expect(!standIns.isEmpty)
        for feature in standIns {
            #expect(feature.color == nil)
            #expect(evaluation.states[feature.id]?.infoInBody?.color == nil, "\(feature.name)")
        }
        #expect(evaluation.model.parts.allSatisfy { $0.object.color == Evaluator.defaultColor })
    }
}

/// A STEP file of several solids opens as a part holding a feature for each,
/// as FreeCAD opens one: see docs/design/import-export.md.
@Suite struct StepPieceTests {
    private func opened() throws -> DocumentContents {
        try DocumentContents.open(try coloredStep(), fileExtension: "step", name: "Colors").contents
    }

    @Test func aFileOfSeveralSolidsOpensAsAPartOfPieces() async throws {
        let contents = try opened()
        let part = try #require(contents.features.first)
        #expect(part.isPart && part.name == "Colors")
        let pieces = Array(contents.features.dropFirst())
        #expect(pieces.map(\.label) == ["Plate", "Peg"])
        #expect(pieces.allSatisfy { $0.container == part.id })
        let keys = pieces.map { feature -> String? in
            if case let .step(step) = feature.kind { step.piece } else { nil }
        }
        #expect(keys == ["Plate#37", "Peg#206"])

        // Each is a solid of its own, drawn in its own color.
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        #expect(evaluation.model.parts.count == 2)
        let plate = try #require(evaluation.states[pieces[0].id]?.info)
        let peg = try #require(evaluation.states[pieces[1].id]?.info)
        #expect(plate.solids == 1 && abs(plate.volume - 6000) < 1e-6)
        #expect(peg.solids == 1 && abs(peg.volume - 250 * Double.pi) < 1e-3)
        func color(of feature: Feature) throws -> SIMD3<Float> {
            let id = try #require(evaluation.partID(of: feature.id))
            return try #require(evaluation.model.parts.first { $0.id == id }?.object.color)
        }
        #expect(isClose(try color(of: pieces[0]), blue))
        #expect(isClose(try color(of: pieces[1]), SIMD3(0.95, 0.8, 0.1)))
    }

    @Test func thePiecesOfAFileAreOneFileInThePackage() throws {
        let contents = try opened()
        let package = DocumentPackage(contents)
        let imports = package.files.keys.filter { $0.hasPrefix(DocumentPackage.importsFolder + "/") }
        #expect(imports.count == 1)
        // The history is the model's file and the parts' files together.
        let model = package.files.keys.sorted().filter { $0.hasSuffix(".cadmium") }
            .map { String(decoding: package.files[$0] ?? Data(), as: UTF8.self) }.joined()
        #expect(model.components(separatedBy: "importStep(\"\(imports[0])\"").count == 3)
        #expect(model.contains("piece = \"Plate#37\"") && model.contains("piece = \"Peg#206\""))
        let read = try package.contents()
        #expect(read.script == contents.script)
        // Read back, the pieces share one text again.
        let texts = read.features.compactMap { feature -> String? in
            if case let .step(step) = feature.kind { step.text } else { nil }
        }
        #expect(texts.count == 2 && texts[0] == texts[1])
    }

    @Test func asOneFileThePiecesOfAFileHoldItOnce() throws {
        let contents = try opened()
        let script = contents.script
        #expect(script.components(separatedBy: "FILE_SCHEMA(").count == 2)
        #expect(script.contains("Peg = importStep(sameFileAs = Plate, piece = \"Peg#206\""))
        let read = try DocumentContents(script: script)
        #expect(read.script == script)
        #expect(read.features.count == 3)
    }

    @Test func aFileOfOneSolidIsOneFeature() throws {
        let block = try Kernel.run(["op": "block", "frame": Placement.identity.frame, "size": [5.0, 5.0, 5.0], "name": "b"])
        let text = try Kernel.step(block, name: "part")
        let contents = try DocumentContents.open(Data(text.utf8), fileExtension: "step", name: "Block").contents
        #expect(contents.features.count == 1)
        guard case let .step(step) = try #require(contents.features.first).kind else {
            Issue.record("not an import")
            return
        }
        #expect(step.piece == nil)
    }
}

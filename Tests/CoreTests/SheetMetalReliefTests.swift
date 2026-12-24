// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// A sheet 40 by 20 and 1 thick, and a wall off its end at x = 40 whose
/// relief and miter the tests change. Its edge runs from y = 20 to y = 0, so
/// end 1 (the first gap's, the first miter's) is at y = 20.
private let relievedSheet = """
Body = body() {
  Outline = sketch(on = XY) {
    e0 = line(start = [var 0, var 0], end = [var 40, var 0])
    e1 = line(start = [var 40, var 0], end = [var 40, var 20])
    e2 = line(start = [var 40, var 20], end = [var 0, var 20])
    e3 = line(start = [var 0, var 20], end = [var 0, var 0])
  }
  Base = sheet(Outline, thickness = 1)
  Flange = bend(edge = edge(Base.e1, Base.end), angle = 90deg, radius = 2, length = 10, gap = [4, 1], relief = [1.5, 2], reliefLeastGap = 2, miter = [30deg, 0deg])
}
Flat = unfold(face = Body.Base.end, kFactor = 0.5)
"""

private func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>, within slack: Double = 1e-6) -> Bool {
    simd_reduce_max(abs(a - b)) <= slack
}

/// The SheetMetal add-on's reliefs and miters: a wall's relief cuts and its
/// mitered ends, in the script, built, and imported from FreeCAD.
@Suite struct SheetMetalReliefTests {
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

    /// The bend of a wall 15 wide, round a radius of 2 through a right angle.
    private let bend = 15 * Double.pi / 4 * (9 - 4)
    /// Its flat, 10 long, turned in 30° at one end.
    private let miteredFlat = 15 * 10 - 10 * 10 * tan(Double.pi / 6) / 2

    @Test func aRelievedMiteredWallIsBuiltFromTheScript() async throws {
        let made = try await built(relievedSheet)
        guard case let .bend(flange) = try #require(made.contents.features.first { $0.name == "Flange" }).kind else {
            Issue.record("not a bend")
            return
        }
        #expect(flange.reliefWidth == 1.5 && flange.reliefDepth == 2 && flange.reliefLeastGap == 2)
        #expect(flange.reliefShape == .rectangle && flange.reliefFactor == nil)
        #expect(flange.miterStart == 30 && flange.miterEnd == 0)

        // A relief 1.5 by 2 at end 1, whose gap of 4 is more than 2; none at
        // end 2, whose gap is 1. The bend is square, the flat mitered.
        let wall = try info(made, "Flange")
        #expect(abs(wall.volume - (800 - 3 + bend + miteredFlat)) < 1e-6, "\(wall.volume)")
        #expect(near(wall.min, SIMD3(0, 0, 0)) && near(wall.max, SIMD3(43, 20, 13)), "\(wall.min) \(wall.max)")
        // Laid flat, the relief is cut from the flat sheet and the wall's
        // flat is mitered as it was.
        let flat = try info(made, "Flat")
        #expect(abs(flat.volume - (800 - 3 + 15 * 2.5 * Double.pi / 2 + miteredFlat)) < 1e-6, "\(flat.volume)")
        #expect(abs(flat.max.x - (40 + 2.5 * Double.pi / 2 + 10)) < 1e-9)

        // Round, and sized by the thickness: 0.7 each way, a half circle on
        // 0.35 of straight.
        let round = relievedSheet.replacingOccurrences(of: "reliefLeastGap = 2", with: "reliefFactor = 0.7, reliefShape = round, reliefLeastGap = 2")
        let rounded = try await built(round)
        let slot = 0.7 * 0.35 + Double.pi * 0.35 * 0.35 / 2
        #expect(abs(try info(rounded, "Flange").volume - (800 - slot + bend + miteredFlat)) < 1e-6)
        // Turned out at end 1, the wall widens from its corner at y = 16,
        // its gap in from y = 20, to past the sheet.
        let out = try await built(relievedSheet.replacingOccurrences(of: "miter = [30deg, 0deg]", with: "miter = [-40deg, 10deg]"))
        #expect(abs(try info(out, "Flange").max.y - (16 + 10 * tan(40 * Double.pi / 180))) < 1e-9)
    }

    @Test func reliefsAndMitersAreWrittenAsTheyWereRead() throws {
        let contents = try DocumentContents(script: relievedSheet)
        let once = contents.script
        #expect(once.contains("gap = [4, 1], relief = [1.5, 2], reliefLeastGap = 2, miter = [30deg, 0deg])"), "\(once)")
        #expect(try DocumentContents(script: once).script == once)

        let more = relievedSheet.replacingOccurrences(
            of: "reliefLeastGap = 2, miter = [30deg, 0deg]",
            with: "reliefFactor = 0.7, reliefShape = round, miter = [-12.5deg, 0.5rad]"
        )
        let written = try DocumentContents(script: more).script
        let degrees = ScriptNumber.degrees(0.5 * 180 / .pi)
        #expect(written.contains("relief = [1.5, 2], reliefFactor = 0.7, reliefShape = round, miter = [-12.5deg, \(degrees)])"), "\(written)")
        #expect(try DocumentContents(script: written).script == written)
        // A plain bend says none of it.
        let plain = relievedSheet.replacingOccurrences(of: ", relief = [1.5, 2], reliefLeastGap = 2, miter = [30deg, 0deg]", with: "")
        let bare = try DocumentContents(script: plain).script
        #expect(!bare.contains("relief") && !bare.contains("miter"))

        // A relief of no negative size, of a shape there is, and a miter of
        // no more than 80° from square.
        let relief = "relief = [1.5, 2]", miter = "miter = [30deg, 0deg]"
        for (said, wrong) in [
            (relief, "relief = [-1, 2]"), (relief, "relief = [1.5, 2], reliefShape = oval"),
            (relief, "relief = [1.5, 2], reliefFactor = 0.7mm"), (miter, "miter = [85deg, 0deg]"), (miter, "miter = [10deg]"),
        ] {
            #expect(throws: ScriptError.self, "\(wrong)") {
                try DocumentContents(script: relievedSheet.replacingOccurrences(of: said, with: wrong))
            }
        }
    }

    /// What the inspector sets is the feature's to build, and a formula can
    /// drive each of the numbers it shows.
    @Test func reliefsAndMitersSetOnTheFeatureAreBuilt() async throws {
        let plain = relievedSheet.replacingOccurrences(of: ", relief = [1.5, 2], reliefLeastGap = 2, miter = [30deg, 0deg]", with: "")
        var contents = try DocumentContents(script: plain)
        let index = try #require(contents.features.firstIndex { $0.name == "Flange" })
        guard case var .bend(flange) = contents.features[index].kind else {
            Issue.record("not a bend")
            return
        }
        flange.reliefWidth = 1.5
        flange.reliefDepth = 2
        flange.reliefLeastGap = 2
        contents.features[index].kind = .bend(flange)
        let keys = contents.features[index].numbers.map(\.key)
        for title in ["Miter at Start", "Miter at End", "Relief Width", "Relief Depth", "Relief Least Gap"] {
            #expect(keys.contains(Feature.formulaKey(title)), "\(title)")
        }
        let miter = try #require(contents.features[index].numbers.first { $0.key == Feature.formulaKey("Miter at Start") })
        #expect(miter.unit == "°")
        miter.write(&contents.features[index], 30)
        let evaluation = await Evaluator().evaluate(contents)
        let wall = try #require(evaluation.states[contents.features[index].id]?.info)
        #expect(abs(wall.volume - (800 - 3 + bend + miteredFlat)) < 1e-6, "\(wall.volume)")
        // With a factor, the factor is the number shown in place of the size.
        flange.reliefFactor = 0.7
        contents.features[index].kind = .bend(flange)
        let factored = contents.features[index].numbers.map(\.key)
        #expect(factored.contains(Feature.formulaKey("Relief Factor")) && !factored.contains(Feature.formulaKey("Relief Width")))
    }

    // MARK: Imported

    private func imported() throws -> FCStdImport {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/SheetMetal.FCStd")
        return try FCStdImport(data: Data(contentsOf: url))
    }

    /// The fifth sheet of `Tests/Fixtures/sheetmetal.py`, whose walls have
    /// reliefs and miters; what each measures is in the other import test.
    @Test func theAddOnsReliefsAndMitersAreImportedAsTheirs() async throws {
        let imported = try imported()
        let contents = imported.contents
        // By its object's name: two are labeled otherwise there.
        let labels = ["Backed": "Relieved Tray", "Pressed": "Relieved Tray Unfold"]
        func feature(_ name: String) throws -> Feature { try #require(contents.features.first { $0.name == labels[name] ?? name }) }
        func bend(_ name: String) throws -> Feature.Bend {
            guard case let .bend(bend) = try feature(name).kind else {
                Issue.record("\(name) is not a bend")
                return Feature.Bend(target: UUID(), edge: EdgeReference(a: "", b: ""))
            }
            return bend
        }
        for name in ["Board", "Notched", "Rounded", "Factored", "Backed", "Pressed", "Mitred", "Onward"] {
            #expect(imported.report.first { $0.object == name }?.outcome == .translated, "\(name)")
        }

        // A square relief at the end whose gap of 3 is more than the least,
        // 1; none at the other, whose gap is 0.5.
        let notched = try bend("Notched")
        #expect(notched.reliefShape == .rectangle && notched.reliefWidth == 1.5 && notched.reliefDepth == 2)
        #expect(notched.reliefLeastGap == 1 && notched.reliefFactor == nil)
        #expect(Set([notched.gapStart, notched.gapEnd]) == [3, 0.5])
        // Round, and mitered at each end with AutoMiter off: each miter goes
        // with its end's gap, which way round the edge runs.
        let rounded = try bend("Rounded")
        #expect(rounded.reliefShape == .round && rounded.reliefWidth == 2 && rounded.reliefDepth == 2.5)
        let pairs = [[rounded.gapStart, rounded.miterStart], [rounded.gapEnd, rounded.miterEnd]]
        #expect(Set(pairs) == [[5, 25], [2.5, 15]], "\(pairs)")
        // Sized by the thickness, whatever its own width and depth.
        let factored = try bend("Factored")
        #expect(factored.reliefFactor == 0.7 && factored.reliefWidth == 3)
        #expect(Set([factored.miterStart, factored.miterEnd]) == [20, 0])
        // Set inside the edge, with round reliefs too shallow for a half circle.
        let backed = try bend("Backed")
        #expect(backed.position == .inside && backed.reliefShape == .round && backed.reliefDepth == 0.5)
        #expect(try feature("Pressed").kindTitle == "Unfold")
        #expect(try feature("Pressed").label == "Relieved Tray Unfold")
        // FreeCAD's miter angles with AutoMiter on, along one edge, leave the
        // wall square, as the add-on does.
        let mitered = try bend("Mitred")
        #expect(mitered.miterStart == 0 && mitered.miterEnd == 0)
        #expect(try bend("Onward").target == (try feature("Mitred")).id)
    }

    /// Factored is mitered at one end and its gaps are the same: built
    /// mitered at the other, it is as big and reaches as far, and only its
    /// center tells the two apart.
    @Test func aWallMiteredAtOneEndIsToldFromOneMiteredAtTheOtherByItsCenter() async throws {
        var contents = try imported().contents
        let index = try #require(contents.features.firstIndex { $0.name == "Factored" })
        let right = await Evaluator().evaluate(contents)
        let built = try #require(right.states[contents.features[index].id]?.info)
        guard case var .bend(factored) = contents.features[index].kind else {
            Issue.record("not a bend")
            return
        }
        (factored.miterStart, factored.miterEnd) = (factored.miterEnd, factored.miterStart)
        contents.features[index].kind = .bend(factored)
        let other = await Evaluator().evaluate(contents)
        let swapped = try #require(other.states[contents.features[index].id]?.info)
        #expect(abs(swapped.volume - built.volume) < 1e-6)
        #expect(near(swapped.min, built.min) && near(swapped.max, built.max))
        #expect(simd_length(swapped.center - built.center) > 1e-2, "\(swapped.center) \(built.center)")
    }
}

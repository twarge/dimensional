// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

@testable import DimensionalCore
import Foundation
import simd
import Testing

/// What a number follows is written where the number is, `radius = var 30 <=
/// holes / 2`, and read back onto the number it was written on
/// (ScriptFormulas.swift).
@Suite struct FormulaPlacementTests {
    private static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()

    private static func files(of package: URL) throws -> [String: Data] {
        var files = [String: Data]()
        let walk = try #require(FileManager.default.enumerator(at: package, includingPropertiesForKeys: [.isRegularFileKey]))
        for case let url as URL in walk where (try url.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true {
            let path = url.path.dropFirst(package.path.count + 1)
            files[String(path)] = try Data(contentsOf: url)
        }
        return files
    }

    /// Every document the repository has, by its file's name.
    private static func documents() throws -> [(name: String, contents: DocumentContents)] {
        var found = [(String, DocumentContents)]()
        for folder in [folder.appendingPathComponent("Fixtures"), folder.deletingLastPathComponent().appendingPathComponent("Examples")] {
            for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                switch url.pathExtension {
                case "FCStd": found.append((url.lastPathComponent, try FCStdImport(data: try Data(contentsOf: url)).contents))
                case "dimensional": found.append((url.lastPathComponent, try DocumentPackage(files: try files(of: url)).contents()))
                default: break
                }
            }
        }
        // And what none of them has: a regular solid, a mirror through a
        // plane of its own, a datum plane off a face.
        found.append(("the rest", try DocumentContents(script: """
        Block = body() {
          block = box(length = 20, width = 10, height = 5)
          above = datumPlane([block.end], offset = 5)
          copy = mirror(origin = [20, 0, 0], normal = [1, 0, 0])
        }
        Die = icosahedron(edge = 10, position = [0, 40, 0])
        """, settling: false)))
        return found
    }

    /// Every number of every feature there is a document of, given a
    /// formula, is written with it and read back with it: none is left out
    /// for being what it would be anyway, and none is written where another
    /// is read.
    @Test func everyNumberOfEveryFeatureKeepsItsFormula() throws {
        var kinds = Set<String>()
        for (name, document) in try Self.documents() {
            var contents = document
            for index in contents.features.indices {
                contents.features[index].formulas = [:]
                contents.features[index].tolerances = [:]
                // Those the statement has an argument for, as the feature
                // is: each with what it follows and what it may be out by,
                // every third with only the one and every third only the
                // other.
                for (count, number) in contents.features[index].numbers.enumerated() where !number.paths.isEmpty {
                    if count % 3 != 1 { contents.features[index].formulas[number.key] = "\(number.key) of it + 1" }
                    if count % 3 != 2 {
                        contents.features[index].tolerances[number.key] = count % 2 == 0
                            ? SizeTolerance(0.25) : SizeTolerance(upper: 0.5, lower: 0.125)
                    }
                }
                if !contents.features[index].formulas.isEmpty { kinds.insert(contents.features[index].kindTitle) }
            }
            let read: DocumentContents
            do {
                read = try DocumentContents(script: contents.script, files: [:], settling: false)
            } catch {
                let line = (error as? ScriptError).map { contents.script.split(separator: "\n", omittingEmptySubsequences: false)[$0.line - 1] }
                Issue.record("\(name): \(error.localizedDescription) \(line ?? "")")
                continue
            }
            for feature in contents.features where !feature.formulas.isEmpty || !feature.tolerances.isEmpty {
                let back = try #require(read.features.first { $0.name == feature.name }, "\(name): \(feature.name)")
                let lost = Set(feature.formulas.keys).subtracting(back.formulas.keys).sorted()
                let moved = feature.formulas.filter { back.formulas[$0.key] != nil && back.formulas[$0.key] != $0.value }.keys.sorted()
                #expect(lost.isEmpty && moved.isEmpty, "\(name): \(feature.name), a \(feature.kindTitle): lost \(lost), moved \(moved)")
                // What it may be out by is read back to the figures written.
                let out = feature.tolerances.filter { key, tolerance in
                    guard let read = back.tolerances[key] else { return true }
                    return abs(read.upper - tolerance.upper) > 1e-9 || abs(read.lower - tolerance.lower) > 1e-9
                }.keys.sorted()
                #expect(
                    out.isEmpty && back.tolerances.count == feature.tolerances.count,
                    "\(name): \(feature.name), a \(feature.kindTitle): tolerances lost or moved \(out)"
                )
            }
        }
        // Enough kinds of feature that it is a test of them.
        #expect(kinds.count > 40, "\(kinds.sorted())")
    }

    @Test func aFormulaIsWrittenAfterItsNumberAndReadFromThere() throws {
        var contents = try DocumentContents(script: """
        @settings(defaultLengthUnit = mm)

        Ball = sphere(radius = var 100 <= overall, position = [var 50 <= overall / 2, var -50 <= -overall / 2, 0])
        Ring = torus(majorRadius = var 20 <= ring, minorRadius = 2, union = false)
        """)
        #expect(contents.features[0].formulas == [
            "radius": "overall", "placementPositionX": "overall / 2", "placementPositionY": "-overall / 2",
        ])
        // The number is the one written, whatever the formula would come to.
        #expect(contents.features[0].number("radius")?.value == 100)
        #expect(contents.features[1].formulas == ["majorRadius": "ring"])
        #expect(contents.script.contains(
            "Ball = sphere(radius = var 100 <= overall, position = [var 50 <= overall / 2, var -50 <= -overall / 2, 0])"
        ))
        #expect(contents.script.contains("Ring = torus(majorRadius = var 20 <= ring, minorRadius = 2)"))

        // A number left out for being what it is anyway is written, to
        // have its formula on it: where it stands, and its turn.
        contents.features[1].formulas = ["placementPositionZ": "lift", "placementAngle": "tilt"]
        #expect(contents.script.contains(
            "Ring = torus(majorRadius = 20, minorRadius = 2, position = [0, 0, var 0 <= lift], axis = [0, 0, 1], angle = var 0deg <= tilt)"
        ))
        let again = try DocumentContents(script: contents.script)
        #expect(again.features[1].formulas == ["placementPositionZ": "lift", "placementAngle": "tilt"])
    }

    @Test func aToleranceIsWrittenAfterItsNumberAndBeforeWhatItFollows() throws {
        var contents = try DocumentContents(script: """
        @settings(defaultLengthUnit = mm)

        Ring = torus(majorRadius = 20 ± 0.1, minorRadius = var 2 ±[+0.05, -0.02] <= ring / 10, angle = 30deg +/- 0.5deg, axis = [0, 0, 1])
        """)
        #expect(contents.features[0].tolerances == [
            "majorRadius": SizeTolerance(0.1), "minorRadius": SizeTolerance(upper: 0.05, lower: 0.02),
            "placementAngle": SizeTolerance(0.5),
        ])
        #expect(contents.features[0].formulas == ["minorRadius": "ring / 10"])
        #expect(contents.script.contains(
            "Ring = torus(majorRadius = 20 ± 0.1, minorRadius = var 2 ±[+0.05, -0.02] <= ring / 10, axis = [0, 0, 1], angle = 30deg ± 0.5deg)"
        ))
        // A number left out for being what it is anyway is written, to
        // have on it what it may be out by.
        contents.features[0].tolerances = ["placementPositionX": SizeTolerance(0.2)]
        contents.features[0].formulas = [:]
        #expect(contents.script.contains("position = [0 ± 0.2, 0, 0]"))
        #expect(try DocumentContents(script: contents.script).features[0].tolerances == ["placementPositionX": SizeTolerance(0.2)])
    }

    @Test func aFormulaRunsToTheEndOfItsArgument() throws {
        // Brackets of its own are passed over, and one that would end
        // early is in quotes.
        var contents = try DocumentContents(script: """
        Block = box(length = var 8 <= pow(2, 3) mm, width = var 10 <= "max(a, b), c", height = var 5 <= (a + b) / 2)
        """)
        #expect(contents.features[0].formulas == ["length": "pow(2, 3) mm", "width": "max(a, b), c", "height": "(a + b) / 2"])
        #expect(contents.script.contains(
            "box(length = var 8 <= pow(2, 3) mm, width = var 10 <= \"max(a, b), c\", height = var 5 <= (a + b) / 2)"
        ))
        // Past the first arrow, a `<=` is Calcium's own, which compares.
        let compared = "length = var 3 <= if a <= b then a else b"
        let comparing = try DocumentContents(script: "Block = box(\(compared), width = 10, height = 10)")
        #expect(comparing.features[0].formulas == ["length": "if a <= b then a else b"])
        #expect(comparing.script.contains(compared))
        contents.features[0].formulas = ["length": "a]"]
        #expect(contents.script.contains("length = var 8 <= \"a]\""))
    }

    @Test func aSketchDimensionFollowsWhatIsWrittenAfterIt() throws {
        let contents = try DocumentContents(script: """
        Plate = body() {
          Ring = sketch(on = XY) {
            rim = circle(center = [0, 0], radius = 5)
            diameter(rim, var 10 <= hole diameter)
          }
        }
        """, settling: false)
        guard case let .sketch(sketch) = contents.features[0].kind else { return }
        #expect(sketch.constraints.first?.formula == "hole diameter")
        #expect(contents.script.contains("diameter(rim, var 10 <= hole diameter)"))
    }

    @Test func aFormulaOnWhatNoFormulaDrivesIsRefused() {
        func refused(_ script: String) -> String? {
            do {
                _ = try DocumentContents(script: script, settling: false)
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        // No number of a box is called that.
        #expect(refused("Block = box(length = 10, width = 10, height = 10, color = [var 1 <= red, 0, 0])")?
            .contains("'color[0]' of 'box' cannot follow a formula") == true)
        // What a sketch draws is where its constraints put it.
        #expect(refused("""
        Ring = sketch(on = XY) {
          rim = circle(center = [var 0 <= across, 0], radius = 5)
        }
        """)?.contains("cannot follow a formula") == true)
        #expect(refused("Block = box(length = var 10 <= , width = 10, height = 10)")?.contains("says after the arrow") == true)
        // Written after an `=`, as it once was, it is told of the arrow.
        #expect(refused("Block = box(length = var 10 ± 0.1 = wall, width = 10, height = 10)")?
            .contains("var 10 <= width / 2") == true)
    }
}

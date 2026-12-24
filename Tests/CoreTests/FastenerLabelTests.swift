// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import Testing
@testable import DimensionalCore

/// What a fastener is called where nobody has called it anything: what it
/// is, "M4×12 ISO 4762 ×4", following it as it changes, and never written.
@Suite struct FastenerLabelTests {
    /// A block 40 × 40 × 10 with a hole drilled as `hole` says at each
    /// corner of `marks`, two more circles in `pair`, and `fasten` after
    /// it.
    private static func text(_ hole: String, _ fasten: String) -> String {
        """
        Body = body() {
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
          drill = hole(marks, \(hole))
        }
        Screws = \(fasten)
        """
    }

    private static func clearance(_ thread: String) -> String {
        #"extent = throughAll, clearance = { size = "\#(thread)" }"#
    }

    private func screws(_ contents: DocumentContents) throws -> Feature {
        try #require(contents.features.first { $0.name == "Screws" })
    }

    /// Changes the feature called `name` as `change` says, and names the
    /// fasteners again, as an edit does.
    private func edit(_ contents: inout DocumentContents, _ name: String, _ change: (inout Feature) -> Void) throws {
        let index = try #require(contents.features.firstIndex { $0.name == name })
        change(&contents.features[index])
        contents.nameFasteners()
    }

    private func fasten(_ contents: inout DocumentContents, _ name: String = "Screws", _ change: (inout Feature.Fastener) -> Void) throws {
        try edit(&contents, name) { feature in
            guard case var .fastener(fastener) = feature.kind else { return }
            change(&fastener)
            feature.kind = .fastener(fastener)
        }
    }

    @Test func screwsInHolesAreCalledWhatTheyAreAndHowMany() throws {
        let contents = try DocumentContents(script: Self.text(Self.clearance("M4x0.7"), "fasten(Body.drill, length = 12)"))
        let feature = try screws(contents)
        #expect(feature.label == "M4×12 ISO 4762 ×4")
        #expect(feature.automaticLabel == "M4×12 ISO 4762 ×4" && !feature.isNamed)
        // Nothing of it is written: it is worked out again when read.
        #expect(contents.script.contains("Screws = fasten(Body.drill, length = 12)"), "\(contents.script)")
        #expect(!contents.script.contains("label ="), "\(contents.script)")
        #expect(try DocumentContents(script: contents.script).script == contents.script)
        // A nut and washers with them: still called by the screw.
        let nutted = try DocumentContents(script: Self.text(
            Self.clearance("M4x0.7"), "fasten(Body.drill, head = hex, length = 20, washer = true, nut = { washer = true })"
        ))
        #expect(try screws(nutted).label == "M4×20 ISO 4017 ×4")
    }

    @Test func theLabelFollowsTheLengthTheStandardTheSizeAndTheHoles() throws {
        var contents = try DocumentContents(script: Self.text(Self.clearance("M4x0.7"), "fasten(Body.drill, length = 12)"))
        try fasten(&contents) { $0.length = 16 }
        #expect(try screws(contents).label == "M4×16 ISO 4762 ×4")
        try fasten(&contents) { $0.choose(standard: "ISO7380-1") }
        #expect(try screws(contents).label == "M4×16 ISO 7380-1 ×4")
        // The holes drilled for a larger screw: the screw is their size.
        let larger = try DocumentContents(script: Self.text(Self.clearance("M5x0.8"), "fasten(Body.drill, length = 12)"))
        #expect(try screws(larger).label == "M5×12 ISO 4762 ×4")
        // Drilled at the two circles of the other sketch instead.
        let pair = try #require(contents.features.first { $0.name == "pair" })
        try edit(&contents, "drill") { feature in
            guard case var .hole(hole) = feature.kind else { return }
            hole.sketch = pair.id
            feature.kind = .hole(hole)
        }
        #expect(try screws(contents).label == "M4×16 ISO 7380-1 ×2")
        // One hole: no count.
        var one = try DocumentContents(script: Self.text(Self.clearance("M4x0.7"), "fasten(Body.drill, length = 12)"))
        try edit(&one, "pair") { feature in
            guard case var .sketch(sketch) = feature.kind else { return }
            for index in sketch.geometry.indices.dropFirst() { sketch.geometry[index].isConstruction = true }
            feature.kind = .sketch(sketch)
        }
        try edit(&one, "drill") { feature in
            guard case var .hole(hole) = feature.kind else { return }
            hole.sketch = pair.id
            feature.kind = .hole(hole)
        }
        #expect(try screws(one).label == "M4×12 ISO 4762")
    }

    @Test func aFastenerOfItsOwnIsCalledWhatItIs() throws {
        let contents = try DocumentContents(script: """
            Screw = fastener("ISO4762", size = "M6", length = 20)
            Screw 2 = fastener("ISO4032", size = "M6")
            nut = fastener("ISO4032", size = "M6")
            """)
        let cap = try #require(contents.features.first { $0.name == "Screw" })
        let nut = try #require(contents.features.first { $0.name == "Screw 2" })
        #expect(cap.label == "M6×20 ISO 4762" && nut.label == "M6 ISO 4032")
        // One somebody named is called that.
        #expect(contents.features.last?.label == "nut")
        // Made in the window, under the name the tool gives it.
        var made = DocumentContents()
        made.add(.fastener(Feature.Fastener(standard: "ISO7380-1", size: "M3", length: 8)), named: "Screw")
        made.nameFasteners()
        #expect(made.features.first?.label == "M3×8 ISO 7380-1")
        #expect(DocumentContents(features: made.features).features.first?.label == "M3×8 ISO 7380-1")
        // What is not a fastener is called by its name.
        let block = try DocumentContents(script: "block = box(length = 10, width = 10, height = 10, position = [5, 5, 5])")
        #expect(block.features.first?.label == "block" && block.features.first?.automaticLabel == nil)
    }

    @Test func aNameOfTheUsersOwnIsKept() throws {
        var contents = try DocumentContents(script: Self.text(Self.clearance("M4x0.7"), "fasten(Body.drill, length = 12)"))
        let id = try screws(contents).id
        func named() throws -> Feature { try #require(contents.feature(id)) }
        contents.rename(id, to: "Lid screws")
        #expect(try named().label == "Lid screws" && named().isNamed)
        #expect(contents.script.contains("Lid screws = fasten("), "\(contents.script)")
        // It stays when what they are changes.
        try fasten(&contents, "Lid screws") { $0.length = 20 }
        #expect(try named().label == "Lid screws")
        #expect(try named().automaticLabel == "M4×20 ISO 4762 ×4")
        // Emptied, they go by what they are again.
        contents.rename(id, to: "")
        #expect(try named().label == "M4×20 ISO 4762 ×4" && !named().isNamed)
        #expect(contents.script.contains("Screw = fasten("), "\(contents.script)")
        // Set to what they are called anyway, it is no name of its own:
        // it goes on following them.
        contents.rename(id, to: "M4×20 ISO 4762 ×4")
        #expect(try !named().isNamed)
        try fasten(&contents, "Screw") { $0.length = 25 }
        #expect(try named().label == "M4×25 ISO 4762 ×4")
    }

    @Test func inchScrewsSayTheirKindAsWellAsTheirStandard() throws {
        // ASME B18.3 has socket head, button head and flat head screws,
        // and set screws: its code alone does not say which.
        let quarter = try DocumentContents(script: Self.text(Self.clearance("1/4-20 UNC"), "fasten(Body.drill, length = 0.75in)"))
        #expect(try screws(quarter).label == "1/4-20×3/4 socket head cap screw, ASME B18.3 ×4")
        let eight = try DocumentContents(script: Self.text(Self.clearance("#8-32 UNC"), "fasten(Body.drill, head = button, length = 0.5in)"))
        #expect(try screws(eight).label == "#8-32×1/2 button head socket screw, ASME B18.3 ×4")
    }

    @Test func noTwoStandardsAreCalledTheSame() {
        // Two kinds called alike would be one in a label: each standard's
        // designation is its own, ASME B18.6.1's four wood screws told
        // apart by their drive and head.
        let alike = Dictionary(grouping: FastenerCatalog.standards, by: \.designation).filter { $0.value.count > 1 }
        #expect(alike.isEmpty, "\(alike.mapValues { $0.map(\.id) })")
    }

    @Test func aFastenerRenamedOnMergingIsStillCalledWhatItIs() throws {
        var contents = try DocumentContents(script: Self.text(Self.clearance("M4x0.7"), "fasten(Body.drill, length = 12)"))
        let other = try DocumentContents(script: """
            Screws = fastener("ISO4762", size = "M6", length = 20)
            Spare = fastener("ISO4762", size = "M6", length = 20)
            """)
        contents.merge(other)
        contents.nameFasteners()
        let merged = try #require(contents.features.first { $0.name == "Screws 2" })
        #expect(merged.label == "M6×20 ISO 4762" && !merged.isNamed)
        #expect(contents.features.first { $0.name == "Spare" }?.label == "Spare")
        #expect(try screws(contents).label == "M4×12 ISO 4762 ×4")
    }
}

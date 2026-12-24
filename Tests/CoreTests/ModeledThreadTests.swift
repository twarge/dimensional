// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// `Threads.FCStd` (see `Tests/Fixtures/threads.py`, which prints what
/// FreeCAD measures): holes with FreeCAD's threads, two of them modeled;
/// and modeled threads where cutting them once failed.
@Suite struct ModeledThreadTests {
    private static func fixture(_ name: String) throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures").appendingPathComponent(name)
        return try Data(contentsOf: url)
    }

    /// Each hole: what FreeCAD measures the block at once it is drilled
    /// and tapped, its Diameter, and the thread it says.
    static let holes: [(String, Double, Double, HoleThread)] = [
        ("Left", 4710.5729, 5.026, HoleThread(size: "M6x1", tolerance: "6H", depth: 3, isLeftHanded: true, isModeled: true)),
        ("Inch", 4702.4779, 5.1, HoleThread(size: "1/4-20 UNC", tolerance: "2B", isModeled: true)),
        ("Runout", 4603.6505, 5, HoleThread(size: "M6x1", tolerance: "4G", isTapped: true)),
    ]

    @Test func aThreadComesInAsFreeCADSaysItAndMeasuresAsFreeCADs() async throws {
        let imported = try FCStdImport(data: try Self.fixture("Threads.FCStd"))
        let contents = imported.contents
        #expect(imported.skipped.isEmpty, "\(imported.skipped)")
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        for (name, volume, diameter, thread) in Self.holes {
            let entry = try #require(imported.report.first { $0.object == name })
            let made = try #require(contents.features.first { $0.name == name }, "\(name): \(entry.outcome)")
            guard case let .hole(hole) = made.kind else {
                Issue.record("\(name) is a \(made.kindTitle): \(entry.outcome)")
                continue
            }
            #expect(abs(hole.diameter - diameter) < 1e-9, "\(name): \(hole.diameter)")
            #expect(hole.thread == thread, "\(name): \(String(describing: hole.thread))")
            #expect(entry.outcome == .translated, "\(name): \(entry.outcome)")
            // As FreeCAD's, to what its B-spline faces round the helix are
            // from the exact one.
            let info = try #require(evaluation.states[made.id]?.infoInBody, "\(name) is not built")
            #expect(abs(info.volume - volume) < 0.01, "\(name) measures \(info.volume)")
        }
    }

    /// FreeCAD's Tapped (DIN76): DIN 76's runout for the pitch short of a
    /// blind hole's depth, as FreeCAD 26.3 gives it (its ThreadDepth, in
    /// threads.py's TRUTH lines and measured of it at other sizes).
    @Test func aTappedThreadStopsDIN76sRunoutShortOfTheHole() {
        // 1/4-20's 1.27 takes the next row, 1.5's.
        #expect(HoleThread.runout(pitch: 25.4 / 20) == 7.3)
        let tapped = HoleThread(size: "M6x1", isTapped: true)
        #expect(abs((tapped.length(inHoleOf: 10) ?? 0) - 4.9) < 1e-9)
        #expect(tapped.length(inHoleOf: 4) == 0)
        // Right through, it goes right through.
        #expect(tapped.length(inHoleOf: nil) == nil)
        // A length of its own is its length; as deep as the hole, none.
        #expect(HoleThread(size: "M6x1", depth: 8).length(inHoleOf: 20) == 8)
        #expect(HoleThread(size: "M6x1").length(inHoleOf: 20) == nil)
        // M12 in a hole 20 deep to the tip of a 118° point: 20 less 8.3.
        var hole = Feature.Hole(sketch: UUID(), target: UUID())
        hole.diameter = 10.2
        hole.point = 118
        hole.isDepthToTip = true
        hole.depth = 20 - hole.pointLength
        hole.thread = HoleThread(size: "M12x1.75", isTapped: true)
        #expect(abs((hole.threadAsCut?.depth ?? 0) - 11.7) < 1e-9)
        #expect(hole.threadAsCut?.isTapped == false)
    }

    /// A ⌀31.75 shaft 66 long, turned about Z from a sketch on XZ, with what
    /// `rest` drills in its end, `turned.e2`.
    private static func shaft(_ rest: String) -> String {
        """
        @settings(defaultLengthUnit = mm)

        Shaft = body() {
          outline = sketch(on = XZ) {
            e0 = line(start = [0, 0], end = [15.875, 0])
            e1 = line(start = [15.875, 0], end = [15.875, 66])
            e2 = line(start = [15.875, 66], end = [0, 66])
            e3 = line(start = [0, 66], end = [0, 0])
          }
          turned = revolve(outline, axis = Y, angle = 360deg)
          \(rest)
        }
        """
    }

    /// How much the feature called `name` leaves of the solid.
    private static func volume(_ text: String, of name: String) async throws -> Double {
        let contents = try DocumentContents(script: text)
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        let id = try #require(contents.features.first { $0.name == name }?.id)
        #expect(evaluation.states[id]?.error == nil, "\(evaluation.states[id]?.error ?? "")")
        return try #require(evaluation.states[id]?.infoInBody?.volume)
    }

    /// A 1/2-13 down the axis of a turned shaft, the Widget's: 34 turns of
    /// thread, more than the sixteen springrep follows round a bore it moves
    /// onto the shaft's axis. A hair off the axis it moves nothing, so on it
    /// the same is cut away as 0.05 off it.
    @Test func aLongThreadIsCutDownTheAxisOfATurnedShaft() async throws {
        func cut(at x: Double) async throws -> Double {
            try await Self.volume(Self.shaft("""
            marks = sketch(on = turned.e2) {
                a = point(at = [\(x), 0])
              }
              drilled = hole(marks, extent = throughAll, thread = { size = "1/2-13 UNC", class = "2B", modeled = true }, diameter = 10.71626)
            """), of: "drilled")
        }
        async let centered = cut(at: 0)
        async let beside = cut(at: 0.05)
        let (on, off) = try await (centered, beside)
        #expect(abs(on - off) < 0.05, "\(on), \(off)")
    }

    /// A long thread in a boss, and the boss and its hole patterned: each
    /// copy's bore is down the axis of the boss it is in, and takes away as
    /// much as the first.
    @Test func aLongThreadInABossIsPatternedWithIt() async throws {
        let text = """
        @settings(defaultLengthUnit = mm)

        Plate = body() {
          outline = sketch(on = XY) {
            e0 = circle(center = [0, 0], radius = 30)
          }
          plate = extrude(outline, length = 3)
          ring = sketch(on = plate.end) {
            e0 = circle(center = [20, 0], radius = 5)
          }
          boss = extrude(ring, length = 22)
          bosses = circularPattern([boss], instances = 3, axis = [0, 0, 1], center = [0, 0, 0])
          marks = sketch(on = boss.end) {
            a = point(at = [20, 0])
          }
          drilled = hole(marks, depth = 20, thread = { size = "M4x0.7", modeled = true }, diameter = 3.3)
          holes = circularPattern([drilled], instances = 3, axis = [0, 0, 1], center = [0, 0, 0])
        }
        """
        let contents = try DocumentContents(script: text)
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        func volume(_ name: String) throws -> Double {
            let id = try #require(contents.features.first { $0.name == name }?.id)
            return try #require(evaluation.states[id]?.infoInBody?.volume)
        }
        let (bosses, drilled, holes) = try (volume("bosses"), volume("drilled"), volume("holes"))
        let one = bosses - drilled
        #expect(one > .pi * 1.65 * 1.65 * 20, "\(one)")
        #expect(abs(bosses - holes - 3 * one) < 0.01, "\(holes), \(one)")
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// Move to Face: a sketch already drawn, put on a flat face, and the history
/// put in an order that finds the face.
@Suite struct SketchToFaceTests {
    private func names(_ contents: DocumentContents) -> [String] { contents.features.map(\.name) }

    private func id(_ name: String, in contents: DocumentContents) throws -> UUID {
        try #require(contents.features.first { $0.name == name }).id
    }

    private func state(_ name: String, in contents: DocumentContents, _ built: Evaluation) throws -> Evaluation.State {
        try #require(built.states[try id(name, in: contents)])
    }

    @Test func aFaceMadeLaterTakesTheSketchAndWhatIsBuiltFromIt() async throws {
        // A boss drawn on the ground before the block it belongs on, and a
        // cap on the boss's end.
        var contents = try DocumentContents(script: """
        pin = sketch(on = XY) {
          c = circle(center = [5, 5], radius = 2)
        }
        boss = extrude(pin, length = 3)
        cap = sketch(on = boss.end) {
          c = circle(center = [5, 5], radius = 1)
        }
        knob = extrude(cap, length = 1)
        block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
        """)
        #expect(contents.putSketch(try id("pin", in: contents), on: "block.end") == nil)
        #expect(names(contents) == ["block", "pin", "boss", "cap", "knob"])
        let built = await Evaluator().evaluate(contents)
        for name in names(contents) {
            #expect(try state(name, in: contents, built).error == nil, "\(name) builds")
        }
        let boss = try #require(try state("boss", in: contents, built).info)
        #expect(abs(boss.min.z - 10) < 1e-6 && abs(boss.max.z - 13) < 1e-6, "the boss stands on the block")
        let knob = try #require(try state("knob", in: contents, built).info)
        #expect(abs(knob.max.z - 14) < 1e-6, "and the knob on the boss")
        // It reads back as a sketch on the face.
        #expect(contents.script.contains("pin = sketch(on = block.end)"))
    }

    @Test func aFaceMadeEarlierLeavesTheOrder() async throws {
        var contents = try DocumentContents(script: """
        Body = body() {
          block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          pin = sketch(on = XY) {
            c = circle(center = [5, 5], radius = 2)
          }
          boss = extrude(pin, length = 3)
        }
        """)
        let before = names(contents)
        #expect(contents.putSketch(try id("pin", in: contents), on: "block.end") == nil)
        #expect(names(contents) == before)
        let built = await Evaluator().evaluate(contents)
        let boss = try #require(try state("boss", in: contents, built).info)
        #expect(abs(boss.max.z - 13) < 1e-6, "the boss is on the block's top: \(boss.max.z)")
    }

    @Test func aFaceMadeFromTheSketchIsRefused() throws {
        var contents = try DocumentContents(script: """
        Body = body() {
          block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          top = sketch(on = block.end) {
            c = circle(center = [5, 5], radius = 2)
          }
          boss = extrude(top, length = 3)
        }
        """)
        let before = contents
        let refused = contents.putSketch(try id("top", in: contents), on: "boss.end")
        #expect(refused?.contains("is made from") == true)
        #expect(contents == before, "nothing changed")
    }

    @Test func aSketchOnADatumLetsItGo() throws {
        var contents = try DocumentContents(script: """
        block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
        pin = sketch(on = offsetPlane(XY, offset = 8)) {
          c = circle(center = [5, 5], radius = 2)
        }
        """)
        let pin = try id("pin", in: contents)
        #expect(contents.putSketch(pin, on: "block.end") == nil)
        guard case let .sketch(sketch) = contents.feature(pin)?.kind else {
            Issue.record("pin is a sketch")
            return
        }
        #expect(sketch.attachment?.face == "block.end" && sketch.datum == nil)
    }

    @Test func aDatumPlaneMadeLaterTakesTheSketchAndWhatIsBuiltFromIt() async throws {
        // A boss drawn on the ground before the block, and before the
        // plane held over the block's top that it belongs on.
        var contents = try DocumentContents(script: """
        pin = sketch(on = XY) {
          c = circle(center = [5, 5], radius = 2)
        }
        boss = extrude(pin, length = 3)
        block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
        above = datumPlane([block.end], offset = 5)
        """)
        let pin = try id("pin", in: contents)
        #expect(contents.putSketch(pin, onDatum: try id("above", in: contents)) == nil)
        #expect(names(contents) == ["block", "above", "pin", "boss"])
        guard case let .sketch(sketch) = contents.feature(pin)?.kind else {
            Issue.record("pin is a sketch")
            return
        }
        #expect(sketch.datum?.datum == (try id("above", in: contents)) && sketch.attachment == nil)
        let built = await Evaluator().evaluate(contents)
        for name in names(contents) {
            #expect(try state(name, in: contents, built).error == nil, "\(name) builds")
        }
        let boss = try #require(try state("boss", in: contents, built).info)
        #expect(abs(boss.min.z - 15) < 1e-6 && abs(boss.max.z - 18) < 1e-6, "the boss stands on the plane: \(boss.min.z)")
        // It reads back as a sketch on the datum.
        #expect(contents.script.contains("pin = sketch(on = above)"))
        let read = try DocumentContents(script: contents.script)
        #expect(read.features.map(\.name) == names(contents))
    }

    @Test func aSketchOnAFaceGoesOntoADatumPlaneAndLetsTheFaceGo() throws {
        var contents = try DocumentContents(script: """
        block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
        above = datumPlane([block.end], offset = 5)
        pin = sketch(on = block.end) {
          c = circle(center = [5, 5], radius = 2)
        }
        """)
        let before = names(contents)
        let pin = try id("pin", in: contents), above = try id("above", in: contents)
        #expect(contents.putSketch(pin, onDatum: above) == nil)
        #expect(names(contents) == before, "a plane made earlier leaves the order")
        guard case let .sketch(sketch) = contents.feature(pin)?.kind else {
            Issue.record("pin is a sketch")
            return
        }
        #expect(sketch.datum?.datum == above && sketch.attachment == nil)
    }

    @Test func aDatumThatIsNoPlaneOrIsMadeFromTheSketchIsRefused() throws {
        var contents = try DocumentContents(script: """
        pin = sketch(on = XY) {
          c = circle(center = [5, 5], radius = 2)
        }
        boss = extrude(pin, length = 3)
        over = datumPlane([boss.end], offset = 2)
        spindle = datumAxis([X])
        """)
        let before = contents
        let pin = try id("pin", in: contents)
        // A plane held off the boss cannot carry the sketch the boss is made from.
        #expect(contents.putSketch(pin, onDatum: try id("over", in: contents))?.contains("is made from") == true)
        #expect(contents.putSketch(pin, onDatum: try id("spindle", in: contents))?.contains("is not a plane") == true)
        #expect(contents.putSketch(pin, onDatum: try id("boss", in: contents))?.contains("not a plane") == true)
        #expect(contents == before, "nothing changed")
    }
}

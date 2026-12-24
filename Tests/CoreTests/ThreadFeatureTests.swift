// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// The Thread feature (ThreadFeature.swift): a thread on a cylindrical face,
/// a shaft's or a bore's.
@Suite struct ThreadFeatureTests {
    /// A block 30 square and 10 high with a rod `radius` round standing 20
    /// on it, and `thread` after.
    static func shaft(radius: Double = 5, _ thread: String) -> String {
        """
        @settings(defaultLengthUnit = mm)

        Shaft = body() {
          base = sketch(on = XY) {
            bottom = line(start = [-15, -15], end = [15, -15])
            right = line(start = [15, -15], end = [15, 15])
            top = line(start = [15, 15], end = [-15, 15])
            left = line(start = [-15, 15], end = [-15, -15])
            coincident([bottom.end, right.start])
            coincident([right.end, top.start])
            coincident([top.end, left.start])
            coincident([left.end, bottom.start])
          }
          block = extrude(base, length = 10)
          end = sketch(on = offsetPlane(XY, offset = 10)) {
            c = circle(center = [0, 0], radius = \(ScriptNumber.text(radius)))
            diameter(c, \(ScriptNumber.text(2 * radius)))
          }
          rod = extrude(end, length = 20)
          \(thread)
        }
        """
    }

    /// A block 30 square and 20 high with a bore `radius` round 15 deep
    /// down from its top, and `thread` after.
    static func bore(radius: Double = 4.25, _ thread: String) -> String {
        """
        @settings(defaultLengthUnit = mm)

        Nut = body() {
          base = sketch(on = XY) {
            bottom = line(start = [-15, -15], end = [15, -15])
            right = line(start = [15, -15], end = [15, 15])
            top = line(start = [15, 15], end = [-15, 15])
            left = line(start = [-15, 15], end = [-15, -15])
            coincident([bottom.end, right.start])
            coincident([right.end, top.start])
            coincident([top.end, left.start])
            coincident([left.end, bottom.start])
          }
          block = extrude(base, length = 20)
          mouth = sketch(on = offsetPlane(XY, offset = 20)) {
            c = circle(center = [0, 0], radius = \(ScriptNumber.text(radius)))
            diameter(c, \(ScriptNumber.text(2 * radius)))
          }
          pocket = extrudeCut(mouth, length = 15)
          \(thread)
        }
        """
    }

    /// The document `text` built: it, how it built, and the thread's state.
    private func built(_ text: String) async throws -> (DocumentContents, Evaluation, Evaluation.State?) {
        let contents = try DocumentContents(script: text)
        let evaluation = await Evaluator().evaluate(contents)
        let thread = contents.features.first { if case .thread = $0.kind { true } else { false } }
        return (contents, evaluation, thread.flatMap { evaluation.states[$0.id] })
    }

    // MARK: Cadmium

    @Test func itIsWrittenWithOnlyWhatIsChosen() throws {
        let plain = try DocumentContents(script: Self.shaft(#"thread(face = rod.c, size = "M10x1.5")"#))
        let made = try #require(plain.features.compactMap { if case let .thread(t) = $0.kind { t } else { nil } }.first)
        #expect(made.face == FaceReference("rod.c"))
        #expect(made.thread == HoleThread(size: "M10x1.5"))
        #expect(made.length == nil && made.offset == 0 && !made.isReversed)
        // Cosmetic, the whole face, from its open end, right-handed, its
        // usual class: none of it said.
        #expect(plain.script.contains(#"thread(face = rod.c, size = "M10x1.5")"#), "\(plain.script)")

        let said = #"thread(face = rod.c, size = "M10x1.25", class = "4g6g", length = 12, offset = 2, leftHanded = true, modeled = true, reversed = true)"#
        let full = try DocumentContents(script: Self.shaft(said))
        let thread = try #require(full.features.compactMap { if case let .thread(t) = $0.kind { t } else { nil } }.first)
        #expect(thread.thread == HoleThread(size: "M10x1.25", tolerance: "4g6g", depth: 12, isLeftHanded: true, isModeled: true))
        #expect(thread.offset == 2 && thread.isReversed)
        #expect(full.script.contains(said), "\(full.script)")
        #expect(try DocumentContents(script: full.script).script == full.script)
    }

    @Test func whatItCannotSayIsRefused() {
        for wrong in [
            #"thread(face = rod.c)"#,
            #"thread(size = "M10x1.5")"#,
            #"thread(face = rod.c, size = "M10x1.5", length = 0)"#,
            #"thread(face = rod.c, size = "M10x1.5", offset = -1)"#,
            #"thread(face = rod.c, size = "M10x1.5", depth = 3)"#,
        ] {
            #expect(throws: (any Error).self, "\(wrong)") { try DocumentContents(script: Self.shaft(wrong)) }
        }
    }

    // MARK: Sizes

    @Test func aFaceIsSizedByItsDiameter() {
        // A shaft by its major diameter: coarse first, then the fine.
        #expect(ThreadSize.matching(diameter: 10, isInner: false).map(\.name) == ["M10x1.5", "M10x1.25", "M10x1"])
        #expect(ThreadSize.matching(diameter: 6.35, isInner: false).map(\.name) == ["1/4-20 UNC", "1/4-28 UNF"])
        // A bore by its tap drill.
        // 3/8-24's Q drill, ⌀8.43, is near enough to be offered too.
        #expect(ThreadSize.matching(diameter: 8.5, isInner: true).map(\.name) == ["M10x1.5", "3/8-24 UNF"])
        #expect(ThreadSize.matching(diameter: 5.1054, isInner: true).map(\.name) == ["1/4-20 UNC"])
        // Off every size: none fits, and the nearest is offered.
        #expect(ThreadSize.matching(diameter: 10.4, isInner: false).isEmpty)
        #expect(ThreadSize.nearest(diameter: 10.4, isInner: false)?.name == "M10x1.5")
        #expect(ThreadSize.nearest(diameter: 8.4, isInner: true, among: HoleStandard.unifiedCoarse.sizes)?.name == "3/8-16 UNC")
        // Its class, where it says none, the usual one of its kind.
        let thread = Feature.Thread(target: UUID(), face: FaceReference("rod.c"), thread: HoleThread(size: "M10x1.5"))
        #expect(thread.designation(isInner: false) == "M10×1.5-6g")
        #expect(thread.designation(isInner: true) == "M10×1.5-6H")
        let unified = Feature.Thread(target: UUID(), face: FaceReference("rod.c"), thread: HoleThread(size: "1/4-20 UNC", isLeftHanded: true))
        #expect(unified.designation(isInner: false) == "1/4-20 UNC-2A LH")
    }

    // MARK: The face

    @Test func aShaftIsThreadedFromItsTipAndABoreFromItsMouth() async throws {
        let (_, shaftBuilt, shaft) = try await built(Self.shaft(#"thread(face = rod.c, size = "M10x1.5")"#))
        #expect(shaftBuilt.failures == 0)
        let rod = try #require(shaft?.threadFace)
        #expect(abs(rod.radius - 5) < 1e-6 && abs(rod.length - 20) < 1e-6 && !rod.isInner)
        #expect(simd_distance(rod.start, SIMD3(0, 0, 30)) < 1e-6, "\(rod.start)")
        #expect(simd_distance(rod.axis, SIMD3(0, 0, -1)) < 1e-9)
        // Its tip is open; its foot stands on the block.
        #expect(rod.isStartOpen && !rod.isEndOpen)
        #expect(shaft?.warning == nil)

        let (_, boreBuilt, nut) = try await built(Self.bore(#"thread(face = pocket.c, size = "M10x1.5")"#))
        #expect(boreBuilt.failures == 0)
        let hole = try #require(nut?.threadFace)
        #expect(abs(hole.radius - 4.25) < 1e-6 && abs(hole.length - 15) < 1e-6 && hole.isInner)
        #expect(simd_distance(hole.start, SIMD3(0, 0, 20)) < 1e-6, "\(hole.start)")
        #expect(simd_distance(hole.axis, SIMD3(0, 0, -1)) < 1e-9)
        #expect(hole.isStartOpen && !hole.isEndOpen)

        // From the other end where it says so.
        let (_, _, reversed) = try await built(Self.shaft(#"thread(face = rod.c, size = "M10x1.5", reversed = true)"#))
        let back = try #require(reversed?.threadFace)
        #expect(simd_distance(back.start, SIMD3(0, 0, 10)) < 1e-6 && !back.isStartOpen && back.isEndOpen)
    }

    @Test func aSizeTheFaceIsNotIsSaid() async throws {
        let (_, evaluation, state) = try await built(Self.shaft(#"thread(face = rod.c, size = "M12x1.75")"#))
        #expect(evaluation.failures == 0)
        #expect(state?.warning?.contains("⌀10") == true, "\(state?.warning ?? "")")
        #expect(state?.warning?.contains("M10×1.5") == true, "\(state?.warning ?? "")")
        // A face that is no cylinder is refused.
        let (_, flat, _) = try await built(Self.shaft(#"thread(face = block.end, size = "M10x1.5")"#))
        #expect(flat.failures == 1)
    }

    @Test func aCosmeticThreadLeavesTheSolidAsItWas() async throws {
        let (contents, evaluation, _) = try await built(Self.shaft(#"thread(face = rod.c, size = "M10x1.5")"#))
        let rod = try #require(contents.features.first { $0.name == "rod" }?.id)
        let thread = try #require(contents.features.last?.id)
        let before = try #require(evaluation.states[rod]?.info?.volume)
        let after = try #require(evaluation.states[thread]?.info?.volume)
        #expect(abs(before - after) < 1e-9)
    }

    // MARK: Modeled

    /// What the groove of an ISO thread `pitch` takes from a shaft at its
    /// major radius `major`, over `length`: its section, P·5H/8 less the
    /// ridge's, about its centroid.
    private func grooved(major: Double, pitch: Double, length: Double) -> Double {
        let height = 1.25 * 0.8660254037844386 * pitch / 2
        let (atRoot, atMouth) = (pitch / 4, 7 * pitch / 8)
        let section = (atRoot + atMouth) / 2 * height
        let centroid = major - height + height * (atRoot + 2 * atMouth) / (3 * (atRoot + atMouth))
        return section * 2 * Double.pi * centroid * length / pitch
    }

    @Test func aModeledShaftThreadIsCutIntoIt() async throws {
        let (contents, evaluation, _) = try await built(Self.shaft(#"thread(face = rod.c, size = "M10x1.5", modeled = true)"#))
        #expect(evaluation.failures == 0)
        let rod = try #require(contents.features.first { $0.name == "rod" }?.id)
        let thread = try #require(contents.features.last?.id)
        let before = try #require(evaluation.states[rod]?.info)
        let after = try #require(evaluation.states[thread]?.info)
        // Cut, not grown: no taller and no wider.
        #expect(abs(after.max.z - 30) < 1e-6 && after.max.x <= 15 + 1e-6, "\(after.max)")
        // As much as its groove holds over the rod but for the half pitch
        // or so short of the block.
        let taken = before.volume - after.volume
        let expected = grooved(major: 5 - 0.0315 / 2, pitch: 1.5, length: 20 - 0.75)
        #expect(abs(taken / expected - 1) < 0.08, "took \(taken), expected about \(expected)")
    }

    @Test func aModeledBoreThreadIsCutOutOfIt() async throws {
        let (contents, evaluation, _) = try await built(Self.bore(#"thread(face = pocket.c, size = "M10x1.5", modeled = true)"#))
        #expect(evaluation.failures == 0)
        let pocket = try #require(contents.features.first { $0.name == "pocket" }?.id)
        let thread = try #require(contents.features.last?.id)
        let before = try #require(evaluation.states[pocket]?.info)
        let after = try #require(evaluation.states[thread]?.info)
        #expect(abs(after.max.z - 20) < 1e-6 && abs(after.min.z) < 1e-6)
        let taken = before.volume - after.volume
        // Out from the ⌀8.5 bore to the ⌀10 major: the groove, P/8 across at
        // the major and its flanks 60° apart, is about two fifths of the ring
        // between them, a pitch or so short of the bottom.
        let ring = Double.pi * (25 - 4.25 * 4.25) * 15
        let groove = (1.5 / 8 + (1.5 / 8 + 2 * 0.75 * tan(Double.pi / 6))) / 2 / 1.5
        #expect(abs(taken / (ring * groove * 14.2 / 15) - 1) < 0.08, "took \(taken) of a ring of \(ring)")
        // Left-handed, the same taken the other way round.
        let (_, leftBuilt, _) = try await built(Self.bore(#"thread(face = pocket.c, size = "M10x1.5", leftHanded = true, modeled = true)"#))
        #expect(leftBuilt.failures == 0)
    }

    @Test func aShaftTurnedToTheMinorHasItsRidgesAdded() async throws {
        // ⌀8.4, a little over M10×1.5's minor ⌀8.38.
        let (contents, evaluation, _) = try await built(Self.shaft(radius: 4.2, #"thread(face = rod.c, size = "M10x1.5", modeled = true)"#))
        #expect(evaluation.failures == 0)
        let rod = try #require(contents.features.first { $0.name == "rod" }?.id)
        let thread = try #require(contents.features.last?.id)
        let before = try #require(evaluation.states[rod]?.info)
        let after = try #require(evaluation.states[thread]?.info)
        #expect(after.volume > before.volume, "\(before.volume) → \(after.volume)")
        // Out to about the major, and not past the rod's tip.
        let widest = try #require(evaluation.states[thread]?.info)
        #expect(abs(after.max.z - 30) < 1e-6, "\(after.max)")
        #expect(widest.max.x < 15 + 1e-6)
    }

    @Test func aModeledThreadOfALengthStopsThere() async throws {
        func taken(_ text: String) async throws -> Double {
            let (contents, evaluation, _) = try await built(text)
            #expect(evaluation.failures == 0)
            let rod = try #require(contents.features.first { $0.name == "rod" }?.id)
            let thread = try #require(contents.features.last?.id)
            return try #require(evaluation.states[rod]?.info?.volume) - (try #require(evaluation.states[thread]?.info?.volume))
        }
        let wholeTaken = try await taken(Self.shaft(#"thread(face = rod.c, size = "M10x1.5", modeled = true)"#))
        let shortTaken = try await taken(Self.shaft(#"thread(face = rod.c, size = "M10x1.5", length = 8, offset = 2, modeled = true)"#))
        #expect(shortTaken > 0 && shortTaken < wholeTaken * 0.6, "\(shortTaken) of \(wholeTaken)")
    }

    // MARK: Drawings

    @Test func aDrawingCallsOutAShaftsThreadAndABores() async throws {
        let text = Self.shaft(#"thread(face = rod.c, size = "M10x1.5")"#)
        let contents = try DocumentContents(script: text)
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let id = try #require(contents.features.last?.id)
        let sources = await evaluator.drawingSources([id], in: contents)
        let threads = try #require(sources.first?.threads)
        #expect(threads.count == 1)
        #expect(threads.first?.designation == "M10×1.5-6g")
        #expect(threads.first?.isFullLength == true)
        #expect(abs((threads.first?.minor ?? 0) - (10 - 1.0825318 * 1.5)) < 1e-3)

        // The shaft's diameter dimension says its thread.
        var with = contents
        var drawing = with.addDrawing(of: sources.map(\.feature), extents: SIMD3(30, 30, 30))
        drawing.keepLayout()
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        var said = [String]()
        for dimension in drawing.dimensions {
            guard let view = drawing.view(dimension.view), let measure = geometry.measure(dimension, on: view),
                  let lines = drawing.callout(of: dimension, measure, on: view, in: geometry)
            else { continue }
            said += lines
        }
        #expect(said.contains("M10×1.5-6g"), "\(said)")
        let sheet = drawing.rendered(geometry)
        #expect(sheet.strokes.contains { $0.weight == .thin && $0.points.count > 30 }, "the end view's three quarters of a circle")

        // A bore's, as a hole's thread is.
        let bore = try DocumentContents(script: Self.bore(#"thread(face = pocket.c, size = "M10x1.5", length = 12)"#))
        let boring = Evaluator()
        _ = await boring.evaluate(bore)
        let last = try #require(bore.features.last?.id)
        let holes = await boring.drawingSources([last], in: bore).first?.holes ?? []
        let spec = try #require(holes.first { $0.thread != nil }, "\(holes)")
        #expect(spec.thread?.designation == "M10×1.5-6H")
        #expect(abs((spec.thread?.depth ?? 0) - 12) < 1e-6)
        #expect(spec.callout(count: 1).first == "M10×1.5-6H ↧12")
    }
}

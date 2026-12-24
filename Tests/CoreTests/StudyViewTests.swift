// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// How a study is looked at, kept with the study: written and read back,
/// and the cut that slides in and out as the camera goes there.
@Suite struct StudyViewTests {
    private func study(_ contents: DocumentContents) -> StudyView? {
        for feature in contents.features {
            switch feature.kind {
            case let .structural(.study(study)): return study.view
            case let .thermal(study): return study.view
            default: continue
            }
        }
        return nil
    }

    @Test func aStressStudysViewAndCutAreReadBackAsWritten() throws {
        let text = """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "steel")
        Study = stress(resolution = 64, azimuth = 114.6deg, elevation = 51.5deg, roll = 3deg, zoom = 1.4, target = [50, 5, 5], fitRadius = 60, orthographic = true, section = { normal = [0, -1, 0], offset = -5 })
        """
        let contents = try DocumentContents(script: text)
        let view = try #require(study(contents))
        #expect(abs(view.azimuth - 114.6 * .pi / 180) < 1e-5 && abs(view.elevation - 51.5 * .pi / 180) < 1e-5)
        #expect(abs(view.roll - 3 * .pi / 180) < 1e-6 && abs(view.zoom - 1.4) < 1e-6)
        #expect(view.target == [50, 5, 5] && view.fitRadius == 60 && view.projection == "orthographic")
        // The cut: across Y at 5, with what is beyond it kept.
        let cut = try #require(view.section)
        #expect(cut.axis == .y && cut.isFlipped && abs(cut.position - 5) < 1e-12)

        // Written, it is read back the same; and written again, the same text.
        let written = contents.script
        #expect(written.contains("section = { normal = [0, -1, 0], offset = -5 }") && written.contains("orthographic = true"), "\(written)")
        let again = try DocumentContents(script: written)
        #expect(study(again) == view)
        #expect(again.script == written)
    }

    @Test func aHeatStudyKeepsAViewToo() throws {
        let text = """
        Block = box(length = 20, width = 20, height = 5, position = [10, 10, 2.5], material = "aluminum")
        Study = thermal(medium = "air", ambient = 25, boundary = fixed, margin = 20mm, resolution = 64, azimuth = 30deg, elevation = 20deg)
        """
        let contents = try DocumentContents(script: text)
        let view = try #require(study(contents))
        #expect(abs(view.azimuth - .pi / 6) < 1e-6 && view.section == nil && view.projection == "perspective")
        #expect(study(try DocumentContents(script: contents.script)) == view)
    }

    @Test func aStudyNotYetLookedAtSaysNothingOfAView() throws {
        let text = """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "steel")
        Study = stress(resolution = 64)
        """
        let contents = try DocumentContents(script: text)
        #expect(study(contents) == nil)
        #expect(!contents.script.contains("azimuth") && !contents.script.contains("section"))
    }

    @Test func aCutOnASlantIsKeptExactly() throws {
        var view = StudyView(azimuth: 0.7, elevation: 0.3)
        let slanted = SectionPlane(origin: SIMD3(1.25, -3.5, 8), normal: simd_normalize(SIMD3(1, 2, -2)))
        view.section = slanted
        var contents = try DocumentContents(script: """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "steel")
        Study = stress(resolution = 64)
        """)
        guard case var .structural(.study(study)) = contents.features[1].kind else {
            Issue.record("no study")
            return
        }
        study.view = view
        contents.features[1].kind = .structural(.study(study))
        let read = try #require(self.study(try DocumentContents(script: contents.script)))
        let cut = try #require(read.section)
        // The same plane: facing the same way, and through the same place.
        #expect(simd_length(cut.normal - slanted.normal) < 1e-12)
        #expect(abs(simd_dot(cut.origin - slanted.origin, slanted.normal)) < 1e-9)
        #expect(read.azimuth == view.azimuth && read.elevation == view.elevation)
    }

    @Test func halfAViewIsAMistakeSaidPlainly() {
        let text = """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "steel")
        Study = stress(resolution = 64, azimuth = 30deg)
        """
        #expect(throws: (any Error).self) { try DocumentContents(script: text) }
    }

    // MARK: The cut's slide

    private var box: DimensionalBounds {
        var bounds = DimensionalBounds()
        bounds.expand(to: SIMD3(0, 0, 0))
        bounds.expand(to: SIMD3(60, 50, 40))
        return bounds
    }
    private let low = SIMD3<Double>(0, 0, 0), high = SIMD3<Double>(60, 50, 40)

    /// How much of the box `plane` cuts away, as a distance along its normal.
    private func cutAway(_ plane: SectionPlane) -> Double { max(0, plane.reach(low: low, high: high).ahead) }

    @Test func aCutMadeComesInFromOutsideTheModel() throws {
        let goal = SectionPlane(axis: .y, position: 25, isFlipped: true)
        let slide = SectionSlide(from: nil, to: goal, bounds: box)
        let start = try #require(slide.plane(at: 0))
        #expect(cutAway(start) == 0, "at the start nothing is cut away")
        #expect(start.normal == goal.normal)
        // It sweeps one way, through what it takes away, and stops at its place.
        var last = cutAway(start)
        for step in 1...20 {
            let plane = try #require(slide.plane(at: Double(step) / 20))
            #expect(cutAway(plane) >= last)
            last = cutAway(plane)
        }
        #expect(slide.plane(at: 1) == goal)
        #expect(abs(last - 25) < 1e-9)
    }

    @Test func aCutClosedGoesOutTheWayItCame() throws {
        let from = SectionPlane(axis: .x, position: 30)
        let slide = SectionSlide(from: from, to: nil, bounds: box)
        #expect(slide.plane(at: 0) == from)
        var last = cutAway(from)
        for step in 1..<20 {
            let plane = try #require(slide.plane(at: Double(step) / 20))
            #expect(cutAway(plane) <= last)
            last = cutAway(plane)
        }
        // Clear of the model just before the end, and no cut at it.
        #expect(cutAway(try #require(slide.plane(at: 0.999))) == 0)
        #expect(slide.plane(at: 1) == nil)
    }

    @Test func betweenTwoCutsThatFaceAlikeItMovesAlong() throws {
        let from = SectionPlane(axis: .z, position: 10), goal = SectionPlane(axis: .z, position: 30)
        let slide = SectionSlide(from: from, to: goal, bounds: box)
        let half = try #require(slide.plane(at: 0.5))
        #expect(abs(half.position - 20) < 1e-9 && half.axis == .z)
        #expect(slide.plane(at: 1) == goal)
    }

    @Test func betweenTwoThatDoNotOneGoesOutAndTheOtherComesIn() throws {
        let from = SectionPlane(axis: .x, position: 30), goal = SectionPlane(axis: .y, position: 25, isFlipped: true)
        let slide = SectionSlide(from: from, to: goal, bounds: box)
        #expect(try #require(slide.plane(at: 0.25)).normal == from.normal)
        // Half way neither cuts anything: the model is whole for a moment.
        let half = try #require(slide.plane(at: 0.5))
        #expect(cutAway(half) == 0 && half.normal == goal.normal)
        #expect(try #require(slide.plane(at: 0.75)).normal == goal.normal)
        #expect(slide.plane(at: 1) == goal)
    }

    @Test func withNoCutEitherEndThereIsNone() {
        #expect(SectionSlide(from: nil, to: nil, bounds: box).plane(at: 0.5) == nil)
        // And an empty model has nothing to stand clear of.
        let goal = SectionPlane(axis: .x, position: 0)
        #expect(SectionSlide(from: nil, to: goal, bounds: DimensionalBounds()).plane(at: 1) == goal)
    }
}

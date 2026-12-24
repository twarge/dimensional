// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

private func rectangle(_ sketch: inout Feature.Sketch, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) {
    sketch.add(.line(from: SIMD2(x0, y0), to: SIMD2(x1, y0)))
    sketch.add(.line(from: SIMD2(x1, y0), to: SIMD2(x1, y1)))
    sketch.add(.line(from: SIMD2(x1, y1), to: SIMD2(x0, y1)))
    sketch.add(.line(from: SIMD2(x0, y1), to: SIMD2(x0, y0)))
}

/// Two circles of radius 10, their centers 10 apart: three regions.
private func twoCircles() -> Feature.Sketch {
    var sketch = Feature.Sketch()
    sketch.add(.circle(center: SIMD2(0, 0), radius: 10))
    sketch.add(.circle(center: SIMD2(10, 0), radius: 10))
    return sketch
}

/// A 40 by 30 plate with a hole of radius 5 in it.
private func plateWithHole() -> Feature.Sketch {
    var sketch = Feature.Sketch()
    rectangle(&sketch, 0, 0, 40, 30)
    sketch.add(.circle(center: SIMD2(20, 15), radius: 5))
    return sketch
}

/// The area two circles of radius r, d apart, share.
private func lens(_ r: Double, _ d: Double) -> Double {
    2 * r * r * acos(d / (2 * r)) - d / 2 * (4 * r * r - d * d).squareRoot()
}

/// The volume of the sketch's regions pulled 10 up.
private func volume(_ sketch: Feature.Sketch, regions: [SketchRegionID]) async throws -> Double {
    var contents = DocumentContents()
    let profile = contents.add(.sketch(sketch), named: "Sketch")
    var extrude = Feature.Extrude(sketch: profile.id)
    extrude.regions = regions
    let pad = contents.add(.extrude(extrude), named: "Pad")
    let state = try #require(await Evaluator().evaluate(contents).states[pad.id])
    if let error = state.error { throw KernelError(error) }
    return try #require(state.info?.volume)
}

@Suite("Sketch regions")
struct SketchRegionTests {
    @Test func circlesThatCrossAreThreeRegions() throws {
        let regions = twoCircles().regions
        #expect(regions.regions.count == 3)
        #expect(Set(regions.regions.map(\.id)).count == 3)
        let areas = regions.regions.map(\.area).sorted()
        let shared = lens(10, 10)
        let alone = .pi * 100 - shared
        #expect(abs(areas[0] - shared) / shared < 0.002)
        #expect(abs(areas[1] - alone) / alone < 0.002)
        #expect(abs(areas[2] - alone) / alone < 0.002)
        // The lens is inside both, on the left of each going round.
        let middle = try #require(regions.region(at: SIMD2(5, 0)))
        #expect(middle.id.description == "[e0, e1]")
        #expect(regions.region(at: SIMD2(-5, 0))?.id.description == "[e0, right(e1)]")
        #expect(regions.region(at: SIMD2(15, 0))?.id.description == "[right(e0), e1]")
        #expect(regions.region(at: SIMD2(30, 0)) == nil)
    }

    @Test func aLoopInsideARegionIsAHoleInItAndARegionOfItsOwn() throws {
        let regions = plateWithHole().regions
        #expect(regions.regions.count == 2)
        let plate = try #require(regions.region(at: SIMD2(2, 2)))
        #expect(plate.holes.count == 1)
        #expect(abs(plate.area - (1200 - .pi * 25)) < 0.1)
        #expect(plate.id.description == "[e0, e1, e2, e3]")
        let disc = try #require(regions.region(at: SIMD2(20, 15)))
        #expect(disc.holes.isEmpty)
        #expect(disc.id.description == "[e4]")
    }

    @Test func aLineAcrossARegionCutsItInTwoAndAStubBoundsNothing() throws {
        var sketch = Feature.Sketch()
        rectangle(&sketch, 0, 0, 40, 30)
        // Wall to wall, ending on the sides' middles.
        sketch.add(.line(from: SIMD2(15, 0), to: SIMD2(15, 30)))
        // A stub from the top into the air.
        sketch.add(.line(from: SIMD2(30, 30), to: SIMD2(30, 20)))
        // And one from outside, crossing the left side, to end on the first.
        sketch.add(.line(from: SIMD2(-5, 10), to: SIMD2(15, 10)))
        // One crossing the left side and ending in the air bounds nothing.
        sketch.add(.line(from: SIMD2(-5, 25), to: SIMD2(10, 25)))
        let regions = sketch.regions
        #expect(regions.regions.count == 3)
        let areas = regions.regions.map(\.area).sorted()
        #expect(abs(areas[0] - 150) < 1e-6)
        #expect(abs(areas[1] - 300) < 1e-6)
        #expect(abs(areas[2] - 750) < 1e-6)
    }

    @Test func aGridOfLinesOverARectangleIsNineRegions() {
        var sketch = Feature.Sketch()
        rectangle(&sketch, 0, 0, 30, 30)
        sketch.add(.line(from: SIMD2(10, -5), to: SIMD2(10, 35)))
        sketch.add(.line(from: SIMD2(20, -5), to: SIMD2(20, 35)))
        sketch.add(.line(from: SIMD2(-5, 10), to: SIMD2(35, 10)))
        sketch.add(.line(from: SIMD2(-5, 20), to: SIMD2(35, 20)))
        let regions = sketch.regions
        #expect(regions.regions.count == 9)
        #expect(Set(regions.regions.map(\.id)).count == 9)
        #expect(regions.regions.allSatisfy { abs($0.area - 100) < 1e-6 })
    }

    @Test func aRegionKeepsItsNameWhenOtherCurvesComeAndGo() throws {
        var sketch = plateWithHole()
        let plate = try #require(sketch.regions.region(at: SIMD2(2, 2))).id
        let disc = try #require(sketch.regions.region(at: SIMD2(20, 15))).id
        // Another hole, and the first moved.
        sketch.add(.circle(center: SIMD2(8, 8), radius: 3))
        var moved = sketch.geometry[4]
        moved.center = SIMD2(30, 20)
        sketch.removeGeometry([4])
        sketch.add(moved)
        let now = sketch.regions
        #expect(now.regions.count == 3)
        #expect(now.region(plate)?.holes.count == 2)
        #expect(now.region(disc)?.contains(SIMD2(30, 20)) == true)
        // Its outline changed by a corner cut off, the two sides trimmed
        // back to it (a trimmed line keeps its tag): the region most like it.
        var cut = plateWithHole()
        cut.geometry[0].start = SIMD2(5, 0)
        cut.geometry[3].end = SIMD2(0, 5)
        cut.add(.line(from: SIMD2(0, 5), to: SIMD2(5, 0)))
        #expect(cut.regions.region(plate) == nil)
        let resolved = cut.regions.resolve([plate, disc])
        #expect(resolved[0]?.contains(SIMD2(20, 2)) == true)
        #expect(resolved[1]?.id == disc)
        // Gone altogether: nothing answers.
        var bare = Feature.Sketch()
        rectangle(&bare, 100, 100, 110, 110)
        #expect(bare.regions.resolve([disc]) == [nil])
    }

    @Test func aRegionIsWrittenByTheNamesOfItsCurves() throws {
        let id = SketchRegionID(
            sides: [.init("e3", isLeft: true), .init("e1", isLeft: false), .init("rim", isLeft: true), .init("e2", isLeft: true)],
            ordinal: 2
        )
        #expect(id.description == "[right(e1), e2, e3, rim, 2]")
        #expect(id.names == ["e1", "e2", "e3", "rim"])
    }

    @Test func anExtrusionOfSomeRegionsIsOfThoseAlone() async throws {
        let circles = twoCircles()
        let regions = circles.regions
        let middle = try #require(regions.region(at: SIMD2(5, 0))).id
        let left = try #require(regions.region(at: SIMD2(-5, 0))).id
        let shared = lens(10, 10)
        #expect(abs(try await volume(circles, regions: [middle]) - shared * 10) / (shared * 10) < 1e-6)
        let both = try await volume(circles, regions: [middle, left])
        #expect(abs(both - .pi * 1000) / (.pi * 1000) < 1e-6)
        let whole = try await volume(circles, regions: regions.regions.map(\.id))
        let union = (2 * .pi * 100 - shared) * 10
        #expect(abs(whole - union) / union < 1e-6)

        let plate = plateWithHole()
        let plateRegion = try #require(plate.regions.region(at: SIMD2(2, 2))).id
        let disc = try #require(plate.regions.region(at: SIMD2(20, 15))).id
        #expect(abs(try await volume(plate, regions: [plateRegion]) - (1200 - .pi * 25) * 10) < 1e-3)
        #expect(abs(try await volume(plate, regions: [disc]) - .pi * 250) < 1e-3)
        #expect(abs(try await volume(plate, regions: [plateRegion, disc]) - 12000) < 1e-3)
        // None is the whole sketch, as it always was: the plate with its hole.
        #expect(abs(try await volume(plate, regions: []) - (1200 - .pi * 25) * 10) < 1e-3)
    }

    @Test func aPieceOfAnEllipseBoundsARegionExactly() async throws {
        var sketch = Feature.Sketch()
        sketch.add(.ellipse(center: SIMD2(0, 0), majorRadius: 20, minorRadius: 10, rotation: 0))
        sketch.add(.line(from: SIMD2(0, -15), to: SIMD2(0, 15)))
        let regions = sketch.regions
        #expect(regions.regions.count == 2)
        let right = try #require(regions.region(at: SIMD2(10, 0))).id
        // Half the ellipse: π·20·10 / 2, pulled 10.
        #expect(abs(try await volume(sketch, regions: [right]) - .pi * 1000) < 1e-3)
    }

    @Test func aRegionNoLongerThereIsAnError() async throws {
        let id = SketchRegionID(sides: ["e7", "e8", "e9"].map { .init($0, isLeft: true) })
        await #expect(throws: KernelError.self) { try await volume(plateWithHole(), regions: [id]) }
    }

    @Test func aRevolutionOfOneRegion() async throws {
        // Two squares side by side off the axis, sharing a side: turn the
        // outer one alone, a ring 10 to 20 out, 10 high.
        var sketch = Feature.Sketch()
        rectangle(&sketch, 10, 0, 30, 10)
        sketch.add(.line(from: SIMD2(20, 0), to: SIMD2(20, 10)))
        let outer = try #require(sketch.regions.region(at: SIMD2(25, 5))).id
        var contents = DocumentContents()
        let profile = contents.add(.sketch(sketch), named: "Sketch")
        var revolve = Feature.Revolve(sketch: profile.id)
        revolve.regions = [outer]
        let turned = contents.add(.revolve(revolve), named: "Turned")
        let state = try #require(await Evaluator().evaluate(contents).states[turned.id])
        #expect(state.error == nil)
        let expected = Double.pi * (900 - 400) * 10
        #expect(abs(try #require(state.info?.volume) - expected) / expected < 1e-6)
    }

    @Test func regionsAreWrittenAndReadBack() throws {
        var contents = DocumentContents()
        let sketch = contents.add(.sketch(twoCircles()), named: "Sketch")
        var extrude = Feature.Extrude(sketch: sketch.id)
        extrude.regions = [
            SketchRegionID(sides: [.init("e0", isLeft: true), .init("e1", isLeft: true)]),
            SketchRegionID(sides: [.init("e0", isLeft: true), .init("e1", isLeft: false)]),
        ]
        contents.add(.extrude(extrude), named: "Pad")
        let text = contents.script
        #expect(text.contains("Pad = extrude(Sketch, length = 10, regions = [[e0, e1], [e0, right(e1)]])"))
        let back = try DocumentContents(script: text)
        #expect(back.script == text)
        guard case let .extrude(read)? = back.features.last?.kind else { throw KernelError("No extrusion came back.") }
        #expect(read.regions == extrude.regions)
        // Not a region: a string, nothing, a side said otherwise than by
        // `right(…)`, a number that is not last or is not 2 or more.
        for wrong in [#"["e0 e1"]"#, "[]", "[e0, left(e1)]", "[e0, -e1]", "[2, e0]", "[e0, e1, 1]", "[e0, right(e1, e0)]"] {
            let changed = text.replacingOccurrences(of: "[e0, e1], [e0", with: "\(wrong), [e0")
            #expect(changed != text)
            #expect(throws: ScriptError.self) { try DocumentContents(script: changed) }
        }
        // The second of two alike reads back as it is written.
        let second = text.replacingOccurrences(of: "[e0, e1], [e0", with: "[e0, e1, 2], [e0")
        guard case let .extrude(alike)? = try DocumentContents(script: second).features.last?.kind else {
            throw KernelError("No extrusion came back.")
        }
        #expect(alike.regions.first?.ordinal == 2)
    }

    @Test func aSketchKeptShownIsDrawnThoughItIsUsed() async throws {
        var contents = DocumentContents()
        let sketch = contents.add(.sketch(plateWithHole()), named: "Sketch")
        let pad = contents.add(.extrude(Feature.Extrude(sketch: sketch.id)), named: "Pad")
        let evaluator = Evaluator()
        func drawn() async -> (sketch: Bool, pad: Bool, used: Bool) {
            let evaluation = await evaluator.evaluate(contents)
            let parts = Set(evaluation.model.parts.map(\.id))
            let sketchPart = evaluation.partID(of: sketch.id), padPart = evaluation.partID(of: pad.id)
            return (
                sketchPart.map(parts.contains) ?? false, padPart.map(parts.contains) ?? false,
                evaluation.states[sketch.id]?.isConsumed == true
            )
        }
        // Swept whole, it is used up: the pad alone is drawn.
        #expect(await drawn() == (false, true, true))

        // Shown, it is drawn with the pad, and is no less used.
        contents.toggleShown([sketch.id], used: [sketch.id])
        #expect(contents.feature(sketch.id)?.isShown == true)
        #expect(await drawn() == (true, true, true))

        // The document's text says so, and reads back the same.
        let text = contents.script
        #expect(text.contains("shown = true"))
        let read = try DocumentContents(script: text)
        #expect(read.features.first { $0.isSketch }?.isShown == true)
        #expect(read.script == text)
        // A solid built on is in what was built: it is not kept shown.
        #expect(throws: ScriptError.self) {
            try DocumentContents(script: "b = box(length = 2, width = 2, height = 2, position = [1, 1, 1], shown = true)")
        }

        // Hidden, it goes; shown again, it is back.
        contents.toggleShown([sketch.id], used: [sketch.id])
        #expect(contents.feature(sketch.id)?.isShown == false && contents.feature(sketch.id)?.isHidden == false)
        #expect(await drawn() == (false, true, true))

        // One nothing is built from is hidden and shown as anything is.
        contents.toggleShown([sketch.id], used: [])
        #expect(contents.feature(sketch.id)?.isHidden == true)
        // And hidden so, it takes showing once it is used: one press.
        contents.toggleShown([sketch.id], used: [sketch.id])
        #expect(contents.feature(sketch.id)?.isHidden == false && contents.feature(sketch.id)?.isShown == true)
        #expect(await drawn() == (true, true, true))
    }
}

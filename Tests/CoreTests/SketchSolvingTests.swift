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

private func snap(_ x: Double, _ y: Double) -> SketchSnap { SketchSnap(SIMD2(x, y)) }

/// A rectangle as the rectangle tool draws it, roughly 30 by 20 from the
/// origin.
private func rectangle() throws -> Feature.Sketch {
    var sketch = Feature.Sketch()
    let plan = try #require(SketchPlanner.rectangle(from: snap(0, 0), to: snap(31, 19), base: 0))
    try sketch.draw(plan)
    return sketch
}

@Suite struct SketchSolvingTests {
    @Test func aDrawnRectangleHasFourFreedoms() throws {
        let sketch = try rectangle()
        #expect(sketch.geometry.count == 4)
        let state = try sketch.solved().state
        #expect(state.status == .underConstrained(4))
    }

    @Test func dimensionsDriveTheGeometry() throws {
        var sketch = try rectangle()
        // Pin a corner, then say how wide and how tall.
        try sketch.constrain([SketchConstraintSpec(.coincident, SketchElement(geometry: 0, point: .start), .origin)])
        try sketch.constrain([SketchConstraintSpec(.distance, .curve(0), value: 31)])
        try sketch.constrain([SketchConstraintSpec(.distance, .curve(1), value: 19)])
        #expect(try sketch.solved().state.status == .fullyConstrained)

        let width = try #require(sketch.constraints.firstIndex { $0.type == "Distance" })
        try sketch.setDatum(30, constraint: width)
        try sketch.setDatum(20, constraint: width + 1)
        var box = (low: SIMD2(Double.infinity, .infinity), high: SIMD2(-Double.infinity, -.infinity))
        for piece in sketch.geometry {
            for point in [piece.start, piece.end] {
                box.low = simd_min(box.low, point)
                box.high = simd_max(box.high, point)
            }
        }
        #expect(simd_distance(box.low, SIMD2(0, 0)) < 1e-6)
        #expect(simd_distance(box.high, SIMD2(30, 20)) < 1e-6)
    }

    @Test func redundantAndConflictingConstraintsAreRefused() throws {
        var sketch = try rectangle()
        let before = sketch
        // The rectangle tool already made this side level.
        #expect(throws: Feature.Sketch.Refusal.redundant) {
            try sketch.constrain([SketchConstraintSpec(.horizontal, .curve(0))])
        }
        #expect(throws: Feature.Sketch.Refusal.self) {
            try sketch.constrain([SketchConstraintSpec(.vertical, .curve(0))])
        }
        #expect(sketch == before)
    }

    @Test func deletingAPieceTakesItsConstraintsAndRenumbersTheRest() throws {
        var sketch = try rectangle()
        try sketch.constrain([SketchConstraintSpec(.distance, .curve(3), value: 19)])
        let tags = sketch.geometry.map(\.tag)
        sketch.removeGeometry([1])
        #expect(sketch.geometry.map(\.id) == [0, 1, 2])
        // Tags, which face names are made of, do not move.
        #expect(sketch.geometry.map(\.tag) == [tags[0], tags[2], tags[3]])
        #expect(sketch.constraints.allSatisfy { $0.elements.allSatisfy { $0.geometry < 3 } })
        let distance = try #require(sketch.constraints.first { $0.type == "Distance" })
        #expect(distance.elements == [.curve(2)])
        // A new piece never takes a deleted one's tag.
        let added = sketch.add(.line(from: .zero, to: SIMD2(1, 1)))
        #expect(!tags.contains(sketch.geometry[added].tag))
        #expect(try !sketch.solved().state.hasConflicts)
    }

    @Test func aDimensionChangesTheSolidSweptFromTheSketch() async throws {
        var sketch = try rectangle()
        try sketch.constrain([SketchConstraintSpec(.distance, .curve(0), value: 31)])
        try sketch.constrain([SketchConstraintSpec(.distance, .curve(1), value: 19)])
        var contents = DocumentContents()
        let profile = contents.add(.sketch(sketch), named: "Sketch")
        let pad = contents.add(.extrude(Feature.Extrude(sketch: profile.id)), named: "Pad")
        let evaluator = Evaluator()
        var volume = await evaluator.evaluate(contents).states[pad.id]?.infoInBody?.volume ?? 0
        #expect(abs(volume - 31 * 19 * 10) < 1e-6)

        let width = try #require(sketch.constraints.firstIndex { $0.type == "Distance" })
        try sketch.setDatum(40, constraint: width)
        contents.features[0].kind = .sketch(sketch)
        volume = await evaluator.evaluate(contents).states[pad.id]?.infoInBody?.volume ?? 0
        #expect(abs(volume - 40 * 19 * 10) < 1e-6)
    }

    @Test func constructionGeometryStaysOutOfTheProfile() throws {
        var sketch = try rectangle()
        let axis = sketch.add(.line(from: SIMD2(-5, 10), to: SIMD2(40, 10), construction: true))
        sketch.add(.point(SIMD2(3, 3)))
        #expect(sketch.segments.count == 4)
        #expect(!sketch.segments.contains { $0.id == sketch.geometry[axis].tag })
    }

    @Test func aFreeCADSketchKeepsItsConstraints() async throws {
        let opened = try DocumentContents.open(
            fixture("TwoLengthsPadCyclicExpr.FCStd"), fileExtension: "FCStd", name: "TwoLengths"
        )
        let sketches = opened.contents.features.compactMap { feature -> Feature.Sketch? in
            if case let .sketch(sketch) = feature.kind { sketch } else { nil }
        }
        let sketch = try #require(sketches.first)
        #expect(sketch.constraints.count == 2)
        #expect(try sketch.solved().state.status == .fullyConstrained)

        // Its radius is a dimension now: change it and the circle follows.
        var changed = sketch
        let radius = try #require(changed.constraints.first { $0.isDimensional && $0.type != "Distance" } ?? changed.constraints.first { $0.isDimensional })
        try changed.setDatum(radius.value * 2, constraint: radius.id)
        #expect(changed.geometry != sketch.geometry)
    }

    @Test func draggingACornerCarriesASizedRectangle() throws {
        var sketch = try rectangle()
        try sketch.constrain([SketchConstraintSpec(.distance, .curve(0), value: 31)])
        try sketch.constrain([SketchConstraintSpec(.distance, .curve(1), value: 19)])
        let corner = SketchElement(geometry: 0, point: .start)
        let state = try sketch.solve(moving: [SketchMove(corner, to: SIMD2(7, -3))], analyze: false)
        #expect(!state.hasConflicts)
        #expect(isClose(sketch.geometry[0].start, SIMD2(7, -3)))
        // Still the same rectangle, somewhere else.
        #expect(abs(simd_distance(sketch.geometry[0].start, sketch.geometry[0].end) - 31) < 1e-6)
        #expect(abs(simd_distance(sketch.geometry[1].start, sketch.geometry[1].end) - 19) < 1e-6)
    }
}

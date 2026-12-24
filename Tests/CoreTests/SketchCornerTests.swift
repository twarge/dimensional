// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

private func snap(_ x: Double, _ y: Double) -> SketchSnap { SketchSnap(SIMD2(x, y)) }

/// A rectangle 30 by 20 with a corner on the origin and both sizes given:
/// nothing left free.
private func sizedRectangle() throws -> Feature.Sketch {
    var sketch = Feature.Sketch()
    try sketch.draw(try #require(SketchPlanner.rectangle(from: snap(0, 0), to: snap(30, 20), base: 0)))
    try sketch.constrain([SketchConstraintSpec(.coincident, SketchElement(geometry: 0, point: .start), .origin)])
    try sketch.constrain([SketchConstraintSpec(.distance, .curve(0), value: 30)])
    try sketch.constrain([SketchConstraintSpec(.distance, .curve(1), value: 20)])
    return sketch
}

/// The volume of a sketch pulled 10 up, and the sketch as it comes back
/// from being written out and read again.
private func swept(_ sketch: Feature.Sketch) async throws -> (volume: Double, reread: Feature.Sketch) {
    var contents = DocumentContents()
    let profile = contents.add(.sketch(sketch), named: "Sketch")
    let pad = contents.add(.extrude(Feature.Extrude(sketch: profile.id)), named: "Pad")
    let state = try #require(await Evaluator().evaluate(contents).states[pad.id])
    #expect(state.error == nil)
    let back = try DocumentContents(script: contents.script)
    #expect(back.script == contents.script)
    guard case let .sketch(reread)? = back.features.first?.kind else {
        throw KernelError("The sketch did not come back.")
    }
    return (try #require(state.info?.volume), reread)
}

private func length(_ piece: SketchGeometry) -> Double { simd_distance(piece.start, piece.end) }

@Suite("Squares")
struct SketchSquareTests {
    @Test func theFarCornerGoesAsFarAsThePointerWentFurthest() {
        #expect(SketchPlanner.squareCorner(SIMD2(7, 3), from: SIMD2(1, 1)) == SIMD2(7, 7))
        #expect(SketchPlanner.squareCorner(SIMD2(-2, 9), from: SIMD2(1, 1)) == SIMD2(-7, 9))
        #expect(SketchPlanner.squareCorner(SIMD2(4, -1), from: SIMD2(1, 1)) == SIMD2(4, -2))
    }

    @Test func aSquareIsARectangleWithTwoSidesNextToEachOtherEqual() throws {
        let plain = try #require(SketchPlanner.rectangle(from: snap(1, 2), to: snap(9, 5), base: 3))
        let square = try #require(SketchPlanner.rectangle(from: snap(1, 2), to: snap(9, 5), base: 3, square: true))
        #expect(square.constraints == plain.constraints + [SketchConstraintSpec(.equal, .curve(3), .curve(4))])
        #expect(square.geometry.map(\.start) == [SIMD2(1, 2), SIMD2(9, 2), SIMD2(9, 10), SIMD2(1, 10)])
        // Without it, nothing is different.
        #expect(SketchPlanner.rectangle(from: snap(1, 2), to: snap(9, 5), base: 3, square: false) == plain)
    }

    @Test func aSnapIsKeptOnlyWhereTheSquaresCornerIs() throws {
        let onCurve = SketchSnap(SIMD2(9, 5), target: .curve(.curve(0)))
        let moved = try #require(SketchPlanner.rectangle(from: snap(1, 2), to: onCurve, base: 3, square: true))
        #expect(moved.autoConstraints.isEmpty)
        let there = SketchSnap(SIMD2(9, 10), target: .curve(.curve(0)))
        let kept = try #require(SketchPlanner.rectangle(from: snap(1, 2), to: there, base: 3, square: true))
        #expect(kept.autoConstraints.count == 1)
    }

    @Test func aSquareStaysOneWhenSizedAndWhenDragged() throws {
        var sketch = Feature.Sketch()
        try sketch.draw(try #require(SketchPlanner.rectangle(from: snap(0, 0), to: snap(8, 5), base: 0, square: true)))
        // Where it is, and one size.
        #expect(try sketch.solved().state.status == .underConstrained(3))
        try sketch.constrain([SketchConstraintSpec(.distance, .curve(2), value: 8)])
        try sketch.setDatum(12, constraint: sketch.constraints.count - 1)
        #expect(sketch.geometry.allSatisfy { abs(length($0) - 12) < 1e-6 })
        // Another size is one too many.
        #expect(throws: Feature.Sketch.Refusal.self) {
            try sketch.constrain([SketchConstraintSpec(.distance, .curve(1), value: 12)])
        }

        var free = Feature.Sketch()
        try free.draw(try #require(SketchPlanner.rectangle(from: snap(0, 0), to: snap(8, 5), base: 0, square: true)))
        let corner = SketchElement(geometry: 1, point: .end)
        #expect(try !free.solve(moving: [SketchMove(corner, to: SIMD2(15, 11))], analyze: false).hasConflicts)
        let side = length(free.geometry[0])
        #expect(abs(side - 8) > 1)
        #expect(free.geometry.allSatisfy { abs(length($0) - side) < 1e-6 })
    }

    @Test func aCenterSquareIsSquareAboutItsMiddle() throws {
        let plan = try #require(SketchPlanner.centerRectangle(center: snap(5, 5), corner: snap(8, 6), base: 0, square: true))
        #expect(plan.constraints.contains(SketchConstraintSpec(.equal, .curve(0), .curve(1))))
        #expect(plan.geometry[0].start == SIMD2(2, 2) && plan.geometry[2].start == SIMD2(8, 8))
        var sketch = Feature.Sketch()
        try sketch.draw(plan)
        #expect(try sketch.solved().state.status == .underConstrained(3))
        let plain = try #require(SketchPlanner.centerRectangle(center: snap(5, 5), corner: snap(8, 6), base: 0))
        #expect(!plain.constraints.contains { $0.kind == .equal })
    }
}

@Suite("Sketch corners")
struct SketchCornerTests {
    @Test func aCornerIsFoundByItsPointOrItsTwoLines() throws {
        let sketch = try sizedRectangle()
        let byPoint = try sketch.geometry.corner(at: SIMD2(30, 0))
        #expect(byPoint == SketchCorner(SketchElement(geometry: 0, point: .end), SketchElement(geometry: 1, point: .start)))
        #expect(try sketch.geometry.corner(between: 0, and: 1) == byPoint)
        #expect(throws: Feature.Sketch.ToolRefusal.noCorner) { try sketch.geometry.corner(between: 0, and: 2) }
        #expect(throws: Feature.Sketch.ToolRefusal.noCorner) { try sketch.geometry.corner(at: SIMD2(15, 0)) }
    }

    @Test func aFilletIsAnArcTangentToBothLinesWithItsRadiusGiven() async throws {
        var sketch = try sizedRectangle()
        let dimension = try sketch.fillet([sketch.geometry.corner(at: SIMD2(30, 0))], radius: 4)

        let arc = try #require(sketch.geometry.last)
        #expect(arc.kind == .arc && abs(arc.radius - 4) < 1e-6)
        #expect(isClose(arc.center, SIMD2(26, 4)))
        // Counter-clockwise from the bottom, which it leaves along, to the
        // side, which it meets going straight up.
        #expect(isClose(arc.start, SIMD2(26, 0)) && isClose(arc.end, SIMD2(30, 4)))
        #expect(isClose(sketch.geometry[0].end, arc.start) && isClose(sketch.geometry[1].start, arc.end))
        #expect(abs(simd_dot(arc.start - arc.center, sketch.geometry[0].end - sketch.geometry[0].start)) < 1e-6)
        #expect(abs(simd_dot(arc.end - arc.center, sketch.geometry[1].end - sketch.geometry[1].start)) < 1e-6)

        let radius = sketch.constraints[dimension]
        #expect(radius.kind == .radius && radius.value == 4 && radius.elements == [.curve(arc.id)])
        #expect(sketch.constraints.filter { $0.kind == .tangent }.count == 2)
        // It was fully constrained, and still is.
        #expect(try sketch.solved().state.status == .fullyConstrained)

        let (volume, reread) = try await swept(sketch)
        #expect(abs(volume - (30 * 20 - (16 - Double.pi * 4)) * 10) < 1e-3)
        #expect(reread.geometry.count == sketch.geometry.count)
        #expect(reread.constraints.map(\.type) == sketch.constraints.map(\.type))
        #expect(reread.constraints.map(\.elements) == sketch.constraints.map(\.elements))
        for (one, other) in zip(reread.geometry, sketch.geometry) {
            #expect(one.kind == other.kind && one.isConstruction == other.isConstruction)
            #expect(isClose(one.start, other.start) && (one.kind == .point || isClose(one.end, other.end)))
        }
    }

    @Test func whatWasMeasuredToTheCornerStillIs() throws {
        var sketch = try sizedRectangle()
        try sketch.fillet([sketch.geometry.corner(at: SIMD2(30, 0))], radius: 4)
        // The corner is a construction point now, on both lines, and the
        // width runs to it.
        let corner = try #require(sketch.geometry.first { $0.kind == .point })
        #expect(corner.isConstruction && isClose(corner.start, SIMD2(30, 0)))
        let virtual = SketchElement(geometry: corner.id, point: .start)
        #expect(sketch.constraints.filter { $0.kind == .pointOnObject && $0.elements.first == virtual }.count == 2)
        let width = try #require(sketch.constraints.first { $0.kind == .distance && $0.value == 30 })
        #expect(width.elements == [SketchElement(geometry: 0, point: .start), virtual])
        let height = try #require(sketch.constraints.first { $0.kind == .distance && $0.value == 20 })
        #expect(height.elements == [virtual, SketchElement(geometry: 1, point: .end)])

        // So a wider rectangle is wider by all of it, and the round stays.
        try sketch.setDatum(40, constraint: width.id)
        #expect(isClose(sketch.geometry[1].end, SIMD2(40, 20)))
        #expect(isClose(sketch.geometry[0].end, SIMD2(36, 0)))
        #expect(abs((sketch.geometry.last?.radius ?? 0) - 4) < 1e-6)

        // The corner that was on the origin: its point is, and the lines
        // still run through it.
        try sketch.fillet([sketch.geometry.corner(at: .zero)], radius: 3)
        #expect(sketch.constraints.contains { $0.kind == .coincident && $0.elements.contains(.origin) })
        #expect(isClose(sketch.geometry[0].start, SIMD2(3, 0)) && isClose(sketch.geometry[3].end, SIMD2(0, 3)))
        #expect(try sketch.solved().state.status == .fullyConstrained)
    }

    @Test func aCornerNothingElseIsHeldToLeavesNoPoint() throws {
        var sketch = Feature.Sketch()
        try sketch.draw(try #require(SketchPlanner.rectangle(from: snap(0, 0), to: snap(30, 20), base: 0)))
        try sketch.fillet([sketch.geometry.corner(at: SIMD2(30, 20))], radius: 5)
        #expect(sketch.geometry.map(\.kind) == [.line, .line, .line, .line, .arc])
        // Where it is and how big, as before: the radius took the one
        // freedom the arc brought.
        #expect(try sketch.solved().state.status == .underConstrained(4))
    }

    @Test func severalCornersShareOneRadius() async throws {
        var sketch = try sizedRectangle()
        let corners = try [SIMD2(0.0, 0), SIMD2(30, 0), SIMD2(30, 20), SIMD2(0, 20)].map { try sketch.geometry.corner(at: $0) }
        let dimension = try sketch.fillet(corners, radius: 4)
        let arcs = sketch.geometry.filter { $0.kind == .arc }
        #expect(arcs.count == 4)
        #expect(sketch.constraints.filter { $0.kind == .radius }.count == 1)
        #expect(sketch.constraints.filter { $0.kind == .equal }.count == 3)
        #expect(try sketch.solved().state.status == .fullyConstrained)
        var (volume, _) = try await swept(sketch)
        #expect(abs(volume - (600 - (64 - Double.pi * 16)) * 10) < 1e-3)

        // One number changes them all, and the outline is still 30 by 20.
        try sketch.setDatum(6, constraint: dimension)
        #expect(sketch.geometry.filter { $0.kind == .arc }.allSatisfy { abs($0.radius - 6) < 1e-6 })
        (volume, _) = try await swept(sketch)
        #expect(abs(volume - (600 - (144 - Double.pi * 36)) * 10) < 1e-3)
    }

    @Test func twoSidesHeldEqualAreCutBackAlike() throws {
        var sketch = Feature.Sketch()
        try sketch.draw(try #require(SketchPlanner.rectangle(from: snap(0, 0), to: snap(20, 5), base: 0, square: true)))
        // The corner between the two sides the square holds equal: nothing
        // has to stand in for either.
        try sketch.fillet([sketch.geometry.corner(between: 0, and: 1)], radius: 4)
        #expect(sketch.geometry.map(\.kind) == [.line, .line, .line, .line, .arc])
        try sketch.chamfer([sketch.geometry.corner(between: 2, and: 3)], distance: 3)
        try sketch.constrain([SketchConstraintSpec(.distance, .curve(2), value: 17)])
        #expect(abs(length(sketch.geometry[3]) - 17) < 1e-6)
        #expect(abs(length(sketch.geometry[0]) - 16) < 1e-6 && abs(length(sketch.geometry[1]) - 16) < 1e-6)
    }

    @Test func aSquareStaysSquareWithOneCornerRounded() throws {
        var sketch = Feature.Sketch()
        try sketch.draw(try #require(SketchPlanner.rectangle(from: snap(0, 0), to: snap(20, 5), base: 0, square: true)))
        try sketch.constrain([SketchConstraintSpec(.coincident, SketchElement(geometry: 0, point: .start), .origin)])
        // The corner between the right side, which is held equal to the
        // bottom, and the top, which is not.
        try sketch.fillet([sketch.geometry.corner(between: 1, and: 2)], radius: 4)
        try sketch.constrain([SketchConstraintSpec(.distance, .curve(0), value: 20)])
        try sketch.setDatum(30, constraint: sketch.constraints.count - 1)
        #expect(isClose(sketch.geometry[0].end, SIMD2(30, 0)))
        #expect(isClose(sketch.geometry[1].end, SIMD2(30, 26)))
        #expect(isClose(sketch.geometry[2].start, SIMD2(26, 30)))
        #expect(isClose(sketch.geometry[3].start, SIMD2(0, 30)))
    }

    @Test func aChamferIsALineAcrossEvenlySetBack() async throws {
        var sketch = try sizedRectangle()
        let dimension = try sketch.chamfer([sketch.geometry.corner(at: SIMD2(30, 20))], distance: 5)
        let across = try #require(sketch.geometry.last)
        #expect(across.kind == .line && !across.isConstruction)
        #expect(isClose(sketch.geometry[1].end, SIMD2(30, 15)) && isClose(sketch.geometry[2].start, SIMD2(25, 20)))
        #expect(isClose(across.start, SIMD2(30, 15)) && isClose(across.end, SIMD2(25, 20)))
        let distance = sketch.constraints[dimension]
        #expect(distance.kind == .distance && distance.value == 5)
        #expect(try sketch.solved().state.status == .fullyConstrained)

        var (volume, reread) = try await swept(sketch)
        #expect(abs(volume - (600 - 12.5) * 10) < 1e-3)
        #expect(reread.constraints.map(\.elements) == sketch.constraints.map(\.elements))

        // The one distance sets both setbacks, and the sizes are still the
        // rectangle's own.
        try sketch.setDatum(8, constraint: dimension)
        #expect(isClose(sketch.geometry[1].end, SIMD2(30, 12)) && isClose(sketch.geometry[2].start, SIMD2(22, 20)))
        let width = try #require(sketch.constraints.first { $0.kind == .distance && $0.value == 30 })
        try sketch.setDatum(50, constraint: width.id)
        #expect(isClose(sketch.geometry[2].start, SIMD2(42, 20)) && isClose(sketch.geometry[1].start, SIMD2(50, 0)))
        (volume, _) = try await swept(sketch)
        #expect(abs(volume - (1000 - 32) * 10) < 1e-3)
    }

    @Test func severalChamfersShareOneDistance() async throws {
        var sketch = try sizedRectangle()
        let corners = try [SIMD2(0.0, 0), SIMD2(30, 0), SIMD2(30, 20), SIMD2(0, 20)].map { try sketch.geometry.corner(at: $0) }
        let dimension = try sketch.chamfer(corners, distance: 3)
        #expect(try sketch.solved().state.status == .fullyConstrained)
        try sketch.setDatum(4, constraint: dimension)
        let (volume, _) = try await swept(sketch)
        #expect(abs(volume - (600 - 4 * 8) * 10) < 1e-3)
    }

    @Test func whatCannotBeCutIsRefusedAndLeavesTheSketchAlone() throws {
        var sketch = try sizedRectangle()
        let before = sketch
        let corner = try sketch.geometry.corner(at: SIMD2(30, 0))
        // The side is 20 long.
        #expect(throws: Feature.Sketch.ToolRefusal.tooLarge) { try sketch.fillet([corner], radius: 20) }
        #expect(throws: Feature.Sketch.ToolRefusal.tooLarge) { try sketch.chamfer([corner], distance: 25) }
        // Two corners on the one side have to share it.
        let two = try [corner, sketch.geometry.corner(at: SIMD2(30, 20))]
        #expect(throws: Feature.Sketch.ToolRefusal.tooLarge) { try sketch.fillet(two, radius: 11) }
        #expect(throws: Feature.Sketch.ToolRefusal.tooLarge) { try sketch.chamfer(two, distance: 11) }
        #expect(sketch == before)
        #expect(sketch.geometry.cornerPreview(corner, .fillet, size: 20) == nil)
        #expect(sketch.geometry.cornerPreview(corner, .chamfer, size: 5)?.kind == .line)

        // A corner an arc ends at.
        var slot = Feature.Sketch()
        try slot.draw(try #require(SketchPlanner.slot(from: snap(0, 0), to: snap(20, 0), edge: snap(0, 4), base: 0)))
        let joint = slot.geometry[0].end
        #expect(throws: Feature.Sketch.ToolRefusal.notLines) { try slot.geometry.corner(at: joint) }
        #expect(throws: Feature.Sketch.ToolRefusal.notLines) { try slot.geometry.corner(between: 0, and: 1) }
        #expect(Feature.Sketch.ToolRefusal.notLines.errorDescription?.contains("arc") == true)
    }

    @Test func draggingAwayFromACornerSetsTheSize() throws {
        let sketch = try sizedRectangle()
        let corner = try sketch.geometry.corner(at: SIMD2(30, 0))
        // A point on the arc of radius 4, where it is nearest the corner.
        let onArc = SIMD2(26, 4) + SIMD2(1, -1) / 2.0.squareRoot() * 4
        #expect(abs((sketch.geometry.cornerSize(corner, .fillet, through: onArc) ?? 0) - 4) < 1e-9)
        // The middle of a chamfer 5 back.
        #expect(abs((sketch.geometry.cornerSize(corner, .chamfer, through: SIMD2(27.5, 2.5)) ?? 0) - 5) < 1e-9)
    }
}

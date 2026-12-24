// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

private func at(_ x: Double, _ y: Double) -> SketchSnap { SketchSnap(SIMD2(x, y)) }

private func end(_ piece: Int, _ point: SketchElement.Point) -> SketchElement {
    SketchElement(geometry: piece, point: point)
}

/// Two sloped lines apart, neither level nor plumb, so nothing is
/// straightened: the first from (1, 1) to (10, 4), the second from (20, 6)
/// to (30, 12).
private func twoLines() throws -> Feature.Sketch {
    var sketch = Feature.Sketch()
    try sketch.draw(try #require(SketchPlanner.line(from: at(1, 1), to: at(10, 4), base: 0)))
    try sketch.draw(try #require(SketchPlanner.line(from: at(20, 6), to: at(30, 12), base: 1)))
    return sketch
}

@Suite struct SketchConnectingTests {
    @Test func aSnapHeldIsKeptALittleFurtherAndGivesWayToAPoint() throws {
        let geometry = try twoLines().geometry
        let tip = SketchSnap.Target.point(end(0, .end))
        let line = SketchSnap.Target.curve(.curve(0))
        // Past its reach nothing is caught, but what was held is still.
        let past = SIMD2(10.6, 4.0)
        #expect(SketchSnapper.snap(past, in: geometry, tolerance: 0.5).target == nil)
        let held = SketchSnapper.snap(past, in: geometry, tolerance: 0.5, holding: tip)
        #expect(held.target == tip && held.point == SIMD2(10, 4))
        #expect(SketchSnapper.snap(SIMD2(10.8, 4), in: geometry, tolerance: 0.5, holding: tip).target == nil)
        // A point held is kept where the line alone would have been found.
        let along = SIMD2(9.45, 3.75)
        #expect(SketchSnapper.snap(along, in: geometry, tolerance: 0.5).target == line)
        #expect(SketchSnapper.snap(along, in: geometry, tolerance: 0.5, holding: tip).target == tip)
        // The line held gives way to its end, the more particular of them.
        #expect(SketchSnapper.snap(SIMD2(9.8, 4.2), in: geometry, tolerance: 0.5, holding: line).target == tip)
        // And what is not allowed is neither found nor held.
        let none = SketchSnapper.snap(SIMD2(9.8, 4.2), in: geometry, tolerance: 0.5, holding: tip) { _ in false }
        #expect(none.target == nil)
    }

    @Test func aDraggedEndIsCaughtByAnotherAndLettingGoJoinsThem() throws {
        var sketch = try twoLines()
        let tip = end(0, .end)
        #expect(sketch.joined(with: tip) == [tip])
        #expect(sketch.catching([SketchMove(tip, to: SIMD2(15, 5))], within: 0.5) == nil)

        let caught = try #require(sketch.catching([SketchMove(tip, to: SIMD2(19.7, 6.2))], within: 0.5))
        #expect(caught.connection.element == tip)
        #expect(caught.connection.snap.target == .point(end(1, .start)))
        #expect(isClose(caught.connection.snap.point, SIMD2(20, 6)))
        #expect(isClose(caught.geometry[0].end, SIMD2(20, 6)))
        // The line it was dragged to has not moved, nor its own far end.
        #expect(isUnmoved(caught.geometry[1], sketch.geometry[1]))
        #expect(isClose(caught.geometry[0].start, SIMD2(1, 1)))
        // Nothing is joined until it is let go.
        #expect(sketch.constraints.isEmpty)

        // Held a little further out than it was caught from, then let go of.
        sketch.geometry = caught.geometry
        let still = sketch.catching([SketchMove(tip, to: SIMD2(19.4, 5.9))], within: 0.5, holding: caught.connection)
        #expect(still?.connection.element == tip && still?.connection.snap.target == caught.connection.snap.target)
        #expect(still.map { isClose($0.geometry[0].end, SIMD2(20, 6)) } == true)
        #expect(sketch.catching([SketchMove(tip, to: SIMD2(19.4, 5.9))], within: 0.5) == nil)
        #expect(sketch.catching([SketchMove(tip, to: SIMD2(20.5, 4.9))], within: 0.5, holding: caught.connection) == nil)

        let isJoined = sketch.connect(caught.connection)
        #expect(isJoined)
        #expect(sketch.constraints.map(\.kind) == [.coincident])
        #expect(sketch.constraints[0].elements == [tip, end(1, .start)])
        #expect(sketch.joined(with: tip) == [tip, end(1, .start)])
        // Joined, the end is not caught again by what it is joined to, nor
        // by the line that now starts at it; and joining it twice is refused.
        #expect(sketch.catching([SketchMove(tip, to: SIMD2(20.1, 6.1))], within: 0.5) == nil)
        #expect(sketch.catching([SketchMove(tip, to: SIMD2(22.1, 7.3))], within: 0.5) == nil)
        let isJoinedAgain = sketch.connect(caught.connection)
        #expect(!isJoinedAgain)
        #expect(sketch.constraints.count == 1)
    }

    @Test func aPointIsCaughtByAMiddleACurveAnAxisAndTheOrigin() throws {
        var sketch = try twoLines()
        try sketch.draw(try #require(SketchPlanner.circle(center: at(30, 30), rim: at(35, 30), base: 2)))
        let tip = end(0, .end)

        let middle = try #require(sketch.catching([SketchMove(tip, to: SIMD2(25.2, 9.1))], within: 0.5))
        #expect(middle.connection.snap.target == .midpoint(1))
        #expect(isClose(middle.geometry[0].end, SIMD2(25, 9)))

        let onLine = try #require(sketch.catching([SketchMove(tip, to: SIMD2(22.1, 7.3))], within: 0.5))
        #expect(onLine.connection.snap.target == .curve(.curve(1)))
        #expect(sketch.geometry[1].distance(to: onLine.geometry[0].end) < 1e-6)

        let onCircle = try #require(sketch.catching([SketchMove(tip, to: SIMD2(35.2, 30.1))], within: 0.5))
        #expect(onCircle.connection.snap.target == .curve(.curve(2)))
        #expect(abs(simd_distance(onCircle.geometry[0].end, SIMD2(30, 30)) - 5) < 1e-6)
        #expect(isUnmoved(onCircle.geometry[2], sketch.geometry[2]))

        let axis = try #require(sketch.catching([SketchMove(tip, to: SIMD2(12, 0.2))], within: 0.5))
        #expect(axis.connection.snap.target == .curve(.horizontalAxis))
        #expect(isClose(axis.geometry[0].end, SIMD2(12, 0)))

        let origin = try #require(sketch.catching([SketchMove(tip, to: SIMD2(0.2, -0.2))], within: 0.5))
        #expect(origin.connection.snap.target == .point(.origin))
        #expect(isClose(origin.geometry[0].end, .zero))

        // Let go on the middle, it is held there; and on the circle, on it.
        var halved = sketch
        halved.geometry = middle.geometry
        let isHalved = halved.connect(middle.connection)
        #expect(isHalved)
        #expect(halved.constraints.map(\.kind) == [.symmetric])
        #expect(halved.catching([SketchMove(tip, to: SIMD2(25.2, 9.1))], within: 0.5) == nil)
        var rimmed = sketch
        rimmed.geometry = onCircle.geometry
        let isRimmed = rimmed.connect(onCircle.connection)
        #expect(isRimmed)
        #expect(rimmed.constraints.map(\.kind) == [.pointOnObject])
        #expect(rimmed.catching([SketchMove(tip, to: SIMD2(34.9, 30.6))], within: 0.5) == nil)
    }

    @Test func aCornerIsNotCaughtByTheShapeItIsACornerOf() throws {
        var sketch = Feature.Sketch()
        try sketch.draw(try #require(SketchPlanner.rectangle(from: at(5, 5), to: at(36, 24), base: 0)))
        let corner = end(0, .end)
        #expect(isClose(sketch.geometry[0].end, SIMD2(36, 5)))
        #expect(sketch.joined(with: corner) == [corner, end(1, .start)])
        // Its neighbor along the side, which would leave the side no length.
        #expect(sketch.catching([SketchMove(corner, to: SIMD2(5.2, 5.1))], within: 0.5) == nil)
        // The corner opposite, which would leave the rectangle no size.
        #expect(sketch.catching([SketchMove(corner, to: SIMD2(5.1, 24.2))], within: 0.5) == nil)
        // The far side's middle, and the far side: its own sides would have
        // to leave where they are for it to get there.
        #expect(sketch.catching([SketchMove(corner, to: SIMD2(20.3, 24.2))], within: 0.5) == nil)
        #expect(sketch.catching([SketchMove(corner, to: SIMD2(30, 24.2))], within: 0.5) == nil)
        // The sides that meet at it.
        #expect(sketch.catching([SketchMove(corner, to: SIMD2(36.2, 12))], within: 0.5) == nil)
        // Something apart from the rectangle catches it as it would any point.
        try sketch.draw(try #require(SketchPlanner.line(from: at(50, 2), to: at(60, 9), base: 4)))
        let caught = try #require(sketch.catching([SketchMove(corner, to: SIMD2(49.8, 2.1))], within: 0.5))
        #expect(caught.connection.snap.target == .point(end(4, .start)))
        #expect(isClose(caught.geometry[0].end, SIMD2(50, 2)) && isClose(caught.geometry[1].start, SIMD2(50, 2)))
        #expect(isUnmoved(caught.geometry[4], sketch.geometry[4]))
    }

    @Test func aCurveCarriedWholeIsCaughtByItsEndsAndOnlyByPoints() throws {
        let sketch = try twoLines()
        func carried(by step: SIMD2<Double>) -> [SketchMove] {
            [SketchMove(end(0, .start), to: SIMD2(1, 1) + step), SketchMove(end(0, .end), to: SIMD2(10, 4) + step)]
        }
        // Its end comes within reach of the other line's start: the whole
        // line goes the little further, as it is.
        let caught = try #require(sketch.catching(carried(by: SIMD2(10.2, 2.1)), within: 0.5))
        #expect(caught.connection.element == end(0, .end))
        #expect(caught.connection.snap.target == .point(end(1, .start)))
        #expect(isClose(caught.geometry[0].end, SIMD2(20, 6)))
        #expect(isClose(caught.geometry[0].start, SIMD2(11, 3)))
        // Its start to the other's end, likewise.
        let other = try #require(sketch.catching(carried(by: SIMD2(28.9, 11.2)), within: 0.5))
        #expect(other.connection.element == end(0, .start))
        #expect(isClose(other.geometry[0].start, SIMD2(30, 12)) && isClose(other.geometry[0].end, SIMD2(39, 15)))
        // Carried across the other line, or its middle, it is not caught.
        #expect(sketch.catching(carried(by: SIMD2(12.1, 3.3)), within: 0.5) == nil)
        #expect(sketch.catching(carried(by: SIMD2(15.1, 5.1)), within: 0.5) == nil)
    }

    @Test func whatCannotReachIsNotCaughtAndWhatCaughtNeverMoves() throws {
        var sketch = try twoLines()
        // The first line pinned at its start and held to its length: its
        // end can only go round.
        try sketch.constrain([SketchConstraintSpec(.coincident, end(0, .start), .origin)])
        let length = simd_distance(sketch.geometry[0].start, sketch.geometry[0].end)
        try sketch.constrain([SketchConstraintSpec(.distance, .curve(0), value: length)])
        let tip = end(0, .end)
        #expect(sketch.catching([SketchMove(tip, to: SIMD2(20.1, 6.1))], within: 0.5) == nil)
        // Where it can reach, the other line stays as it is and the end
        // comes onto it.
        var other = sketch
        let near = simd_normalize(SIMD2(3.0, 1.0)) * length
        try other.draw(try #require(SketchPlanner.line(from: SketchSnap(near), to: at(40, -9), base: 2)))
        let caught = try #require(other.catching([SketchMove(tip, to: near + SIMD2(0.2, 0.1))], within: 0.5))
        #expect(caught.connection.snap.target == .point(end(2, .start)))
        #expect(isUnmoved(caught.geometry[2], other.geometry[2]))
        #expect(isClose(caught.geometry[0].end, near))
        #expect(isClose(caught.geometry[0].start, .zero))
    }
}

/// Whether a piece is where it was.
private func isUnmoved(_ now: SketchGeometry, _ before: SketchGeometry) -> Bool {
    now.kind == before.kind && isClose(now.start, before.start, tolerance: 1e-9)
        && isClose(now.end, before.end, tolerance: 1e-9) && isClose(now.center, before.center, tolerance: 1e-9)
        && abs(now.radius - before.radius) < 1e-9
}

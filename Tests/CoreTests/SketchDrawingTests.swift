// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

// The geometry behind drawing in a sketch — arcs, picking, snapping, and the
// plans each tool hands the core — without a core or a window.

private func line(_ id: Int, _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> SketchGeometry {
    SketchGeometry(id: id, kind: .line, start: a, end: b)
}

private func circle(_ id: Int, _ center: SIMD2<Double>, _ radius: Double) -> SketchGeometry {
    SketchGeometry(id: id, kind: .circle, center: center, radius: radius)
}

private func arc(_ id: Int, _ center: SIMD2<Double>, _ radius: Double, _ from: Double, _ to: Double)
    -> SketchGeometry
{
    let drafted = SketchGeometry.arc(center: center, radius: radius, from: from, to: to)
    return SketchGeometry(
        id: id, kind: drafted.kind, start: drafted.start, end: drafted.end, center: center,
        radius: radius, startAngle: from, endAngle: to
    )
}

@Suite("Sketch angles")
struct SketchAngleTests {
    @Test func counterClockwiseTurnIsInHalfOpenRange() {
        #expect(abs(SketchAngles.counterClockwise(from: 0, to: .pi / 2) - .pi / 2) < 1e-12)
        #expect(abs(SketchAngles.counterClockwise(from: .pi / 2, to: 0) - 3 * .pi / 2) < 1e-12)
        // The same direction twice is a full turn, not nothing.
        #expect(abs(SketchAngles.counterClockwise(from: 1, to: 1) - 2 * .pi) < 1e-12)
        #expect(abs(SketchAngles.counterClockwise(from: -.pi / 2, to: 4 * .pi) - .pi / 2) < 1e-9)
    }

    @Test func sweepUnwrapsPastAHalfTurn() {
        // Pointer going round counterclockwise from 0 in steps: the sweep keeps
        // growing rather than jumping to negative at π.
        var sweep = 0.0
        for step in 1...30 {
            let angle = Double(step) * 0.2
            let wrapped = atan2(sin(angle), cos(angle))
            sweep = SketchAngles.unwrappedSweep(previous: sweep, start: 0, current: wrapped)
            #expect(abs(sweep - angle) < 1e-9)
        }
    }

    @Test func sweepRunsNegativeClockwise() {
        var sweep = 0.0
        for step in 1...20 {
            let angle = -Double(step) * 0.25
            sweep = SketchAngles.unwrappedSweep(previous: sweep, start: 0.3, current: 0.3 + angle)
            #expect(abs(sweep - angle) < 1e-9)
        }
    }
}

@Suite("Sketch geometry")
struct SketchGeometryTests {
    @Test func lineDistanceIsToTheSegment() {
        let piece = line(0, SIMD2(0, 0), SIMD2(10, 0))
        #expect(abs(piece.distance(to: SIMD2(5, 3)) - 3) < 1e-12)
        // Past the end, the distance is to the end, not to the infinite line.
        #expect(abs(piece.distance(to: SIMD2(13, 4)) - 5) < 1e-12)
    }

    @Test func arcDistanceRespectsItsSweep() {
        // A quarter arc in the first quadrant, radius 5.
        let piece = arc(0, .zero, 5, 0, .pi / 2)
        #expect(abs(piece.distance(to: SIMD2(0, 7)) - 2) < 1e-9)
        // Directly opposite the sweep, the nearest point is an end, not the
        // circle the arc lies on.
        let opposite = SIMD2(-6.0, -6.0)
        let expected = min(simd_distance(opposite, SIMD2(5, 0)), simd_distance(opposite, SIMD2(0, 5)))
        #expect(abs(piece.distance(to: opposite) - expected) < 1e-9)
    }

    @Test func pointsAreTheOnesTheSolverNames() {
        #expect(line(0, .zero, SIMD2(1, 0)).pointPositions == [.start, .end])
        #expect(circle(0, .zero, 1).pointPositions == [.center])
        #expect(arc(0, .zero, 1, 0, 1).pointPositions == [.start, .end, .center])
        #expect(SketchGeometry.point(SIMD2(2, 3)).location(of: .start) == SIMD2(2, 3))
        #expect(circle(0, SIMD2(4, 4), 1).location(of: .start) == nil)
    }

    @Test func arcEndsFollowItsAngles() {
        let piece = SketchGeometry.arc(center: SIMD2(1, 1), radius: 2, from: .pi / 2, to: .pi)
        #expect(isClose(piece.start, SIMD2(1, 3)))
        #expect(isClose(piece.end, SIMD2(-1, 1)))
        #expect(abs(piece.sweep - .pi / 2) < 1e-12)
        let polyline = piece.polyline()
        #expect(isClose(polyline.first!, piece.start) && isClose(polyline.last!, piece.end))
    }
}

@Suite("Sketch picking")
struct SketchHitTestTests {
    let geometry = [
        line(0, SIMD2(0, 0), SIMD2(10, 0)),
        line(1, SIMD2(10, 0), SIMD2(10, 8)),
        circle(2, SIMD2(20, 20), 3),
    ]

    @Test func anEndWinsOverItsOwnLine() {
        // Right at the corner the two ends tie on distance; either is a point.
        let picked = SketchHitTest.element(at: SIMD2(9.9, 0.1), in: geometry, tolerance: 0.5)
        #expect(picked?.isPoint == true)
        #expect(picked?.geometry == 0 || picked?.geometry == 1)
    }

    @Test func midLinePicksTheCurve() {
        #expect(SketchHitTest.element(at: SIMD2(5, 0.2), in: geometry, tolerance: 0.5) == .curve(0))
    }

    @Test func centerAndRim() {
        #expect(SketchHitTest.element(at: SIMD2(20.1, 19.9), in: geometry, tolerance: 0.5)
                == SketchElement(geometry: 2, point: .center))
        #expect(SketchHitTest.element(at: SIMD2(23.2, 20), in: geometry, tolerance: 0.5) == .curve(2))
    }

    @Test func originAndAxesLoseToRealGeometry() {
        // The line's start sits on the origin: the line's end point wins.
        #expect(SketchHitTest.element(at: SIMD2(0.1, 0.1), in: geometry, tolerance: 0.5)
                == SketchElement(geometry: 0, point: .start))
        #expect(SketchHitTest.element(at: SIMD2(0.1, 0.1), in: [], tolerance: 0.5) == .origin)
        // Along the X axis where a line lies, the line; elsewhere the axis.
        #expect(SketchHitTest.element(at: SIMD2(4, 0.1), in: geometry, tolerance: 0.5) == .curve(0))
        #expect(SketchHitTest.element(at: SIMD2(-30, 0.1), in: geometry, tolerance: 0.5) == .horizontalAxis)
        #expect(SketchHitTest.element(at: SIMD2(0.2, -30), in: geometry, tolerance: 0.5) == .verticalAxis)
        #expect(SketchHitTest.element(at: SIMD2(-30, -30), in: geometry, tolerance: 0.5) == nil)
    }

    @Test func everythingUnderAClickStartsWithWhatItPicks() {
        // At the corner: both ends that meet there, then the two lines,
        // then the X axis the first of them lies along.
        let corner = SketchHitTest.elements(at: SIMD2(9.9, 0.1), in: geometry, tolerance: 0.5)
        #expect(corner.first == SketchHitTest.element(at: SIMD2(9.9, 0.1), in: geometry, tolerance: 0.5))
        #expect(Set(corner) == [
            SketchElement(geometry: 0, point: .end), SketchElement(geometry: 1, point: .start), .curve(0), .curve(1),
            .horizontalAxis,
        ])
        #expect(corner.prefix(2).allSatisfy(\.isPoint) && corner.dropFirst(2).allSatisfy { !$0.isPoint })
        #expect(corner.last == .horizontalAxis)
        // At the origin, where a line starts: its end, the origin, the
        // line, and the two axes it lies along and across.
        #expect(SketchHitTest.elements(at: SIMD2(0.1, 0.05), in: geometry, tolerance: 0.5)
                == [SketchElement(geometry: 0, point: .start), .origin, .curve(0), .horizontalAxis, .verticalAxis])
        // Two lines one on the other: the one drawn first, then the other.
        let stacked = geometry + [line(3, SIMD2(2, 0), SIMD2(8, 0))]
        #expect(SketchHitTest.elements(at: SIMD2(5, 0.2), in: stacked, tolerance: 0.5) == [.curve(0), .curve(3), .horizontalAxis])
        #expect(SketchHitTest.elements(at: SIMD2(-30, -30), in: geometry, tolerance: 0.5).isEmpty)
    }
}

@Suite("Sketch snapping")
struct SketchSnapTests {
    let geometry = [
        line(0, SIMD2(0, 10), SIMD2(10, 10)),
        circle(1, SIMD2(30, 30), 5),
    ]

    @Test func pointsBeforeMidpointsBeforeCurvesBeforeAxes() {
        let end = SketchSnapper.snap(SIMD2(10.2, 10.1), in: geometry, tolerance: 0.5)
        #expect(end.target == .point(SketchElement(geometry: 0, point: .end)))
        #expect(end.point == SIMD2(10, 10))

        let middle = SketchSnapper.snap(SIMD2(5.1, 10.3), in: geometry, tolerance: 0.5)
        #expect(middle.target == .midpoint(0))
        #expect(middle.point == SIMD2(5, 10))

        let onLine = SketchSnapper.snap(SIMD2(2, 10.3), in: geometry, tolerance: 0.5)
        #expect(onLine.target == .curve(.curve(0)))
        #expect(isClose(onLine.point, SIMD2(2, 10)))

        let onCircle = SketchSnapper.snap(SIMD2(35.3, 30), in: geometry, tolerance: 0.5)
        #expect(onCircle.target == .curve(.curve(1)))
        #expect(isClose(onCircle.point, SIMD2(35, 30)))

        let axis = SketchSnapper.snap(SIMD2(-7, 0.3), in: geometry, tolerance: 0.5)
        #expect(axis.target == .curve(.horizontalAxis))
        #expect(axis.point == SIMD2(-7, 0))

        let origin = SketchSnapper.snap(SIMD2(0.2, -0.2), in: geometry, tolerance: 0.5)
        #expect(origin.target == .point(.origin))

        let nothing = SketchSnapper.snap(SIMD2(-7, -7), in: geometry, tolerance: 0.5)
        #expect(nothing.target == nil && nothing.point == SIMD2(-7, -7))
    }

    @Test func pendingStartClosesThePolyline() {
        let snap = SketchSnapper.snap(
            SIMD2(50.1, 50), in: geometry, tolerance: 0.5, pendingStart: SIMD2(50, 50)
        )
        #expect(snap.target == .pendingStart)
    }

    @Test func impliedConstraints() {
        let new = SketchElement(geometry: 9, point: .start)
        #expect(SketchSnapper.constraint(placing: new, at: SketchSnap(.zero, target: .point(.origin)))
                == SketchConstraintSpec(.coincident, new, .origin))
        #expect(SketchSnapper.constraint(placing: new, at: SketchSnap(.zero, target: .curve(.curve(1))))
                == SketchConstraintSpec(.pointOnObject, new, .curve(1)))
        #expect(SketchSnapper.constraint(placing: new, at: SketchSnap(.zero, target: .midpoint(0)))
                == SketchConstraintSpec(.symmetric, SketchElement(geometry: 0, point: .start),
                                        SketchElement(geometry: 0, point: .end), new))
        #expect(SketchSnapper.constraint(placing: new, at: SketchSnap(.zero)) == nil)
    }

    @Test func straighteningIsForWobblesOnly() {
        #expect(SketchSnapper.straightening(from: .zero, to: SIMD2(10, 0.3)) == .horizontal)
        #expect(SketchSnapper.straightening(from: .zero, to: SIMD2(-10, 0.3)) == .horizontal)
        #expect(SketchSnapper.straightening(from: .zero, to: SIMD2(0.2, -10)) == .vertical)
        #expect(SketchSnapper.straightening(from: .zero, to: SIMD2(10, 2)) == nil)
    }

    @Test func revalidationDropsTargetsThatMovedOn() {
        let snap = SketchSnap(SIMD2(10, 10), target: .point(SketchElement(geometry: 0, point: .end)))
        #expect(snap.revalidated(against: geometry) == snap)
        // The line is gone (an undo), or something else now sits at its
        // position: the point stays, the constraint it implied does not.
        #expect(snap.revalidated(against: []) == SketchSnap(SIMD2(10, 10)))
        #expect(snap.revalidated(against: [line(0, SIMD2(0, 0), SIMD2(4, 4))]) == SketchSnap(SIMD2(10, 10)))
        let origin = SketchSnap(.zero, target: .point(.origin))
        #expect(origin.revalidated(against: []) == origin)
    }
}

@Suite("Sketch plans")
struct SketchPlanTests {
    @Test func rectangleIsFreeCADsRectangle() throws {
        let plan = try #require(SketchPlanner.rectangle(
            from: SketchSnap(SIMD2(1, 2)), to: SketchSnap(SIMD2(5, 7)), base: 3
        ))
        #expect(plan.geometry.map(\.kind) == [.line, .line, .line, .line])
        #expect(plan.geometry[0].start == SIMD2(1, 2) && plan.geometry[0].end == SIMD2(5, 2))
        #expect(plan.geometry[2].start == SIMD2(5, 7) && plan.geometry[3].end == SIMD2(1, 2))
        let kinds = plan.constraints.map(\.kind)
        #expect(kinds.filter { $0 == .coincident }.count == 4)
        #expect(plan.constraints.filter { $0.kind == .horizontal }.map(\.first) == [.curve(3), .curve(5)])
        #expect(plan.constraints.filter { $0.kind == .vertical }.map(\.first) == [.curve(4), .curve(6)])
        // Every corner joins an end to the next side's start.
        for spec in plan.constraints where spec.kind == .coincident {
            #expect(spec.first.point == .end && spec.second?.point == .start)
            #expect((spec.first.geometry - 3 + 1) % 4 == (spec.second!.geometry - 3))
        }
        #expect(plan.autoConstraints.isEmpty)
    }

    @Test func rectangleSnapsItsCorners() throws {
        let plan = try #require(SketchPlanner.rectangle(
            from: SketchSnap(.zero, target: .point(.origin)),
            to: SketchSnap(SIMD2(5, 7), target: .curve(.curve(0))),
            base: 1
        ))
        #expect(plan.autoConstraints == [
            SketchConstraintSpec(.coincident, SketchElement(geometry: 1, point: .start), .origin),
            SketchConstraintSpec(.pointOnObject, SketchElement(geometry: 2, point: .end), .curve(0)),
        ])
    }

    @Test func degenerateShapesMakeNoPlan() {
        #expect(SketchPlanner.rectangle(from: SketchSnap(.zero), to: SketchSnap(SIMD2(5, 0)), base: 0) == nil)
        #expect(SketchPlanner.line(from: SketchSnap(.zero), to: SketchSnap(.zero), base: 0) == nil)
        #expect(SketchPlanner.circle(center: SketchSnap(.zero), rim: SketchSnap(.zero), base: 0) == nil)
        #expect(SketchPlanner.arc(center: SketchSnap(.zero), start: SketchSnap(SIMD2(1, 0)),
                                  end: SketchSnap(SIMD2(1, 0)), sweep: 0, base: 0) == nil)
    }

    @Test func lineCarriesItsSnapsAndStraightening() throws {
        let plan = try #require(SketchPlanner.line(
            from: SketchSnap(.zero, target: .point(.origin)), to: SketchSnap(SIMD2(10, 0.2)), base: 4
        ))
        #expect(plan.constraints.isEmpty)
        #expect(plan.autoConstraints == [
            SketchConstraintSpec(.coincident, SketchElement(geometry: 4, point: .start), .origin),
            SketchConstraintSpec(.horizontal, .curve(4)),
        ])
    }

    @Test func circleRimOnAPointPutsThePointOnTheCircle() throws {
        let existing = SketchElement(geometry: 0, point: .end)
        let plan = try #require(SketchPlanner.circle(
            center: SketchSnap(.zero), rim: SketchSnap(SIMD2(3, 4), target: .point(existing)), base: 2
        ))
        #expect(plan.geometry[0].radius == 5)
        #expect(plan.autoConstraints == [SketchConstraintSpec(.pointOnObject, existing, .curve(2))])
    }

    @Test func arcCounterclockwiseKeepsTheClickedOrder() throws {
        let plan = try #require(SketchPlanner.arc(
            center: SketchSnap(.zero), start: SketchSnap(SIMD2(2, 0), target: .point(.origin)),
            end: SketchSnap(SIMD2(0, 9)), sweep: .pi / 2, base: 0
        ))
        let piece = plan.geometry[0]
        #expect(abs(piece.radius - 2) < 1e-12)
        #expect(isClose(piece.start, SIMD2(2, 0)) && isClose(piece.end, SIMD2(0, 2)))
        #expect(plan.autoConstraints == [
            SketchConstraintSpec(.coincident, SketchElement(geometry: 0, point: .start), .origin),
        ])
    }

    @Test func arcClockwiseIsStoredTheOtherWayRound() throws {
        let startTarget = SketchElement(geometry: 5, point: .end)
        let plan = try #require(SketchPlanner.arc(
            center: SketchSnap(.zero), start: SketchSnap(SIMD2(2, 0), target: .point(startTarget)),
            end: SketchSnap(SIMD2(0, -2)), sweep: -.pi / 2, base: 7
        ))
        let piece = plan.geometry[0]
        // Counter-clockwise from the end click to the start click.
        #expect(isClose(piece.start, SIMD2(0, -2)) && isClose(piece.end, SIMD2(2, 0)))
        #expect(abs(piece.sweep - .pi / 2) < 1e-12)
        // So the start click's snap belongs to the arc's end.
        #expect(plan.autoConstraints == [
            SketchConstraintSpec(.coincident, SketchElement(geometry: 7, point: .end), startTarget),
        ])
    }

    @Test func arcLongWayRound() throws {
        let plan = try #require(SketchPlanner.arc(
            center: SketchSnap(.zero), start: SketchSnap(SIMD2(1, 0)),
            end: SketchSnap(SIMD2(0, -1)), sweep: 3 * .pi / 2, base: 0
        ))
        #expect(abs(plan.geometry[0].sweep - 3 * .pi / 2) < 1e-9)
    }

    @Test func openPolyline() throws {
        let plan = try #require(SketchPlanner.polyline([
            SketchSnap(.zero, target: .point(.origin)),
            SketchSnap(SIMD2(10, 0)),
            SketchSnap(SIMD2(10, 0)),  // the double-click's second click
            SketchSnap(SIMD2(13, 6), target: .curve(.curve(0))),
        ], base: 2))
        #expect(plan.geometry.count == 2)
        #expect(plan.constraints == [
            SketchConstraintSpec(.coincident, SketchElement(geometry: 2, point: .end),
                                 SketchElement(geometry: 3, point: .start)),
        ])
        #expect(plan.autoConstraints.contains(SketchConstraintSpec(.horizontal, .curve(2))))
        #expect(plan.autoConstraints.contains(
            SketchConstraintSpec(.coincident, SketchElement(geometry: 2, point: .start), .origin)))
        // The last vertex's snap goes on the end of the last line.
        #expect(plan.autoConstraints.contains(
            SketchConstraintSpec(.pointOnObject, SketchElement(geometry: 3, point: .end), .curve(0))))
    }

    @Test func closedPolylineJoinsBackToItsStart() throws {
        let plan = try #require(SketchPlanner.polyline([
            SketchSnap(SIMD2(0, 0)), SketchSnap(SIMD2(10, 1)), SketchSnap(SIMD2(5, 8)),
            SketchSnap(SIMD2(0.1, 0.1), target: .pendingStart),
        ], base: 0))
        #expect(plan.geometry.count == 3)
        #expect(plan.geometry[2].end == SIMD2(0, 0))
        #expect(plan.constraints.count == 3)
        #expect(plan.constraints.last == SketchConstraintSpec(
            .coincident, SketchElement(geometry: 2, point: .end), SketchElement(geometry: 0, point: .start)))
    }

    @Test func polylineNeedsTwoDistinctPoints() {
        #expect(SketchPlanner.polyline([SketchSnap(.zero)], base: 0) == nil)
        #expect(SketchPlanner.polyline([SketchSnap(.zero), SketchSnap(.zero)], base: 0) == nil)
        // Back to the start after one segment is no profile.
        #expect(SketchPlanner.polyline([
            SketchSnap(.zero), SketchSnap(SIMD2(5, 5)), SketchSnap(.zero, target: .pendingStart),
        ], base: 0) == nil)
    }
}

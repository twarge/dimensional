// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

// Which constraints the sketch bar offers for a selection, and what each one
// adds — the same function the bar calls, checked against FreeCAD's own rules.

@Suite("Constraint applicability")
struct ConstraintApplicabilityTests {
    private func offered(_ kinds: [SketchSelectionKind]) -> Set<SketchConstraintCommand> {
        Set(SketchConstraintRules.commands(for: kinds))
    }

    @Test func nothingSelectedOffersNothing() {
        #expect(offered([]).isEmpty)
    }

    @Test func oneLine() {
        #expect(offered([.line]) == [.horizontal, .vertical, .block, .distance, .distanceX, .distanceY, .angle])
    }

    @Test func twoLines() {
        #expect(offered([.line, .line]) == [
            .horizontal, .vertical, .parallel, .perpendicular, .equal, .block, .angle,
        ])
    }

    @Test func manyLines() {
        #expect(offered([.line, .line, .line]) == [.horizontal, .vertical, .parallel, .equal, .block])
    }

    @Test func onePoint() {
        #expect(offered([.point]) == [.lock, .distanceX, .distanceY])
        // The origin is already fixed.
        #expect(offered([.origin]).isEmpty)
    }

    @Test func twoPoints() {
        #expect(offered([.point, .point]) == [
            .coincident, .horizontal, .vertical, .distance, .distanceX, .distanceY,
        ])
        #expect(offered([.point, .origin]) == offered([.point, .point]))
    }

    @Test func pointAndCurve() {
        #expect(offered([.point, .line]) == [.pointOnObject, .distance])
        #expect(offered([.line, .point]) == [.pointOnObject, .distance])
        #expect(offered([.point, .circle]) == [.pointOnObject])
        #expect(offered([.point, .axis]) == [.pointOnObject, .distance])
    }

    @Test func rounds() {
        #expect(offered([.circle]) == [.block, .radius, .diameter])
        #expect(offered([.circle, .arc]) == [.tangent, .equal, .block, .radius, .diameter])
        #expect(offered([.line, .circle]) == [.perpendicular, .tangent, .block])
    }

    @Test func symmetry() {
        #expect(offered([.point, .point, .line]).contains(.symmetric))
        #expect(offered([.point, .point, .axis]).contains(.symmetric))
        #expect(offered([.point, .point, .point]).contains(.symmetric))
        #expect(!offered([.point, .line, .line]).contains(.symmetric))
    }

    @Test func axes() {
        #expect(offered([.line, .axis]) == [.parallel, .perpendicular, .angle])
        #expect(offered([.axis]).isEmpty)
        #expect(offered([.axis, .axis]).isEmpty)
    }
}

@Suite("Constraint specs")
struct ConstraintSpecTests {
    let geometry = [
        SketchGeometry(id: 0, kind: .line, start: SIMD2(0, 0), end: SIMD2(10, 0)),
        SketchGeometry(id: 1, kind: .line, start: SIMD2(10, 0), end: SIMD2(10, 5)),
        SketchGeometry(id: 2, kind: .line, start: SIMD2(8, 2), end: SIMD2(2, 6)),
        SketchGeometry(id: 3, kind: .circle, center: SIMD2(20, 20), radius: 3),
        SketchGeometry(id: 4, kind: .point, start: SIMD2(-3, 4), end: SIMD2(-3, 4)),
    ]

    private func specs(_ command: SketchConstraintCommand, _ selection: [SketchElement]) throws
        -> [SketchConstraintSpec]
    {
        try SketchConstraintRules.specs(for: command, selection: selection, geometry: geometry)
    }

    @Test func dimensionsHoldWhatIsThere() throws {
        #expect(try specs(.distance, [.curve(0)]) == [SketchConstraintSpec(.distance, .curve(0), value: 10)])
        #expect(try specs(.radius, [.curve(3)]) == [SketchConstraintSpec(.radius, .curve(3), value: 3)])
        #expect(try specs(.diameter, [.curve(3)]) == [SketchConstraintSpec(.diameter, .curve(3), value: 6)])
        let point = SketchElement(geometry: 4, point: .start)
        #expect(try specs(.distance, [point, .curve(0)])
                == [SketchConstraintSpec(.distance, point, .curve(0), value: 4)])
        #expect(try specs(.distance, [point, .origin])
                == [SketchConstraintSpec(.distance, point, .origin, value: 5)])
    }

    @Test func horizontalDistanceComesOutPositive() throws {
        // Line 2 runs right to left, so its ends are named the other way round.
        #expect(try specs(.distanceX, [.curve(2)]) == [SketchConstraintSpec(
            .distanceX, SketchElement(geometry: 2, point: .end), SketchElement(geometry: 2, point: .start), value: 6
        )])
        #expect(try specs(.distanceY, [.curve(2)]) == [SketchConstraintSpec(
            .distanceY, SketchElement(geometry: 2, point: .start), SketchElement(geometry: 2, point: .end), value: 4
        )])
        // From the origin, a point keeps its sign.
        let point = SketchElement(geometry: 4, point: .start)
        #expect(try specs(.distanceX, [point]) == [SketchConstraintSpec(.distanceX, point, value: -3)])
    }

    @Test func lockIsTwoCoordinates() throws {
        let point = SketchElement(geometry: 4, point: .start)
        #expect(try specs(.lock, [point]) == [
            SketchConstraintSpec(.distanceX, point, value: -3),
            SketchConstraintSpec(.distanceY, point, value: 4),
        ])
    }

    @Test func angleBetweenLinesIsMeasuredFromWhereTheyMeet() throws {
        // Lines 0 and 1 meet at (10, 0): line 0's end, line 1's start. Away
        // from there, line 0 points left and line 1 up — a right angle,
        // named so it is positive.
        let spec = try #require(try specs(.angle, [.curve(0), .curve(1)]).first)
        #expect(abs(spec.value! - .pi / 2) < 1e-12)
        #expect(Set([spec.first, spec.second!]) == [
            SketchElement(geometry: 0, point: .end), SketchElement(geometry: 1, point: .start),
        ])
        // Whichever order they were selected in.
        let reversed = try #require(try specs(.angle, [.curve(1), .curve(0)]).first)
        #expect(abs(reversed.value! - spec.value!) < 1e-12)
    }

    @Test func angleOfOneLineIsFromTheXAxis() throws {
        let spec = try #require(try specs(.angle, [.curve(2)]).first)
        #expect(abs(spec.value! - atan2(4, -6)) < 1e-12)
    }

    @Test func parallelLinesHaveNoAngle() {
        let parallel = [
            SketchGeometry(id: 0, kind: .line, start: SIMD2(0, 0), end: SIMD2(10, 0)),
            SketchGeometry(id: 1, kind: .line, start: SIMD2(0, 5), end: SIMD2(10, 5)),
        ]
        #expect(throws: SketchConstraintRules.Refusal.parallelLines) {
            try SketchConstraintRules.specs(for: .angle, selection: [.curve(0), .curve(1)], geometry: parallel)
        }
    }

    @Test func pointsInTheSamePlaceHaveNoDistance() {
        #expect(throws: SketchConstraintRules.Refusal.zeroDistance) {
            try specs(.distance, [SketchElement(geometry: 0, point: .end), SketchElement(geometry: 1, point: .start)])
        }
    }

    @Test func refusesWhatDoesNotApply() {
        #expect(throws: SketchConstraintRules.Refusal.notApplicable) {
            try specs(.radius, [.curve(0)])
        }
        // A position the sketch no longer has.
        #expect(throws: SketchConstraintRules.Refusal.selectionChanged) {
            try specs(.horizontal, [.curve(9)])
        }
    }

    @Test func relationshipsNameTheirReferences() throws {
        #expect(try specs(.parallel, [.curve(0), .curve(1), .curve(2)]) == [
            SketchConstraintSpec(.parallel, .curve(0), .curve(1)),
            SketchConstraintSpec(.parallel, .curve(0), .curve(2)),
        ])
        // An axis is only ever the reference.
        #expect(try specs(.parallel, [.horizontalAxis, .curve(2)])
                == [SketchConstraintSpec(.parallel, .curve(2), .horizontalAxis)])
        // A line first for tangency.
        #expect(try specs(.tangent, [.curve(3), .curve(0)]) == [SketchConstraintSpec(.tangent, .curve(0), .curve(3))])
        let a = SketchElement(geometry: 0, point: .start)
        let b = SketchElement(geometry: 2, point: .end)
        let c = SketchElement(geometry: 4, point: .start)
        #expect(try specs(.symmetric, [a, b, c]) == [SketchConstraintSpec(.symmetric, a, b, c)])
        #expect(try specs(.symmetric, [a, .curve(1), b]) == [SketchConstraintSpec(.symmetric, a, b, .curve(1))])
        #expect(try specs(.horizontal, [a, b]) == [SketchConstraintSpec(.horizontal, a, b)])
        #expect(try specs(.coincident, [a, b, c]) == [
            SketchConstraintSpec(.coincident, a, b), SketchConstraintSpec(.coincident, a, c),
        ])
    }

    @Test func solverStatusPrecedence() {
        #expect(SketchSolverState(degreesOfFreedom: 0).status == .fullyConstrained)
        #expect(SketchSolverState(degreesOfFreedom: 3).status == .underConstrained(3))
        #expect(SketchSolverState(degreesOfFreedom: 3, hasConflicts: true, conflicting: [1, 2]).status == .conflicting)
        #expect(SketchSolverState(degreesOfFreedom: -1).status == .overConstrained)
        #expect(SketchSolverState(degreesOfFreedom: 0, hasRedundancies: true, redundant: [4]).status == .redundant)
        #expect(SketchSolverState(degreesOfFreedom: 0, hasRedundancies: true, conflicting: [1], redundant: [4]).flagged == [1, 4])
    }
}

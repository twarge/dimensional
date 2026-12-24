// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

private func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>, within tolerance: Double = 1e-9) -> Bool {
    simd_length(a - b) < tolerance
}

/// A generator of numbers that are the same every run.
private struct Dice {
    var state: UInt64
    mutating func roll() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }
    mutating func point(_ reach: Double = 50) -> SIMD3<Double> {
        SIMD3(roll() - 0.5, roll() - 0.5, roll() - 0.5) * (2 * reach)
    }
    mutating func way() -> SIMD3<Double> {
        while true {
            let v = SIMD3(roll() - 0.5, roll() - 0.5, roll() - 0.5)
            if simd_length(v) > 0.1 { return simd_normalize(v) }
        }
    }
    mutating func move() -> Placement {
        Placement(position: point(), rotation: simd_quatd(angle: (roll() - 0.5) * 5, axis: way()))
    }
}

/// Where one thing has to stand to meet what is asked of it
/// (MateSolving.swift).
@Suite struct MateSolvingTests {
    private let x = SIMD3<Double>(1, 0, 0), y = SIMD3<Double>(0, 1, 0), z = SIMD3<Double>(0, 0, 1)

    @Test func nothingAskedLeavesItWhereTheSeedPutIt() {
        let seed = Placement(position: SIMD3(3, 4, 5), angle: 30)
        let solved = PlacementSolver.solve([], from: seed)
        #expect(near(solved.move.position, seed.position) && abs(solved.move.angle - seed.angle) < 1e-9)
        #expect(solved.freedom.count == 6 && solved.freedom.slides.count == 3 && solved.freedom.turnAxis == nil)
    }

    /// A block's bottom laid on a table: turned the least that faces it
    /// down, about the point held, and dropped onto the plane.
    @Test func aFaceLaidOnAFaceTurnsTheLeastAndSlidesOnlyAlongTheNormal() {
        let tilt = simd_quatd(angle: 0.2, axis: x)
        let down = tilt.act(-z)
        let conditions: [PlacementCondition] = [
            .direction(own: down, onto: -z),
            .pointOnPlane(own: SIMD3(10, 20, 30), at: SIMD3(0, 0, 7), normal: z),
        ]
        let anchor = SIMD3<Double>(10, 20, 30)
        let solved = PlacementSolver.solve(conditions, anchor: anchor)
        #expect(solved.states == [.met, .met])
        // The tilt undone, and nothing else turned.
        #expect(near(solved.move.rotation.act(down), -z))
        #expect(abs(solved.move.rotation.angle - 0.2) < 1e-9)
        // The point held came straight down to the plane.
        #expect(near(solved.move.place(anchor), SIMD3(10, 20, 7)))
        // Free to slide two ways and to spin about the normal.
        #expect(solved.freedom.count == 3 && solved.freedom.slides.count == 2)
        #expect(solved.freedom.slides.allSatisfy { abs($0.z) < 1e-9 })
        #expect(solved.freedom.turnAxis.map { near($0, -z) } == true)
    }

    @Test func aPinInAHoleIsLeftToSlideAlongItAndSpin() {
        let conditions: [PlacementCondition] = [
            .direction(own: x, onto: z),
            .pointOnLine(own: SIMD3(5, 0, 0), at: SIMD3(40, 40, 0), way: z),
        ]
        let solved = PlacementSolver.solve(conditions, from: Placement(position: SIMD3(1, 2, 3)))
        #expect(solved.states == [.met, .met])
        #expect(near(solved.move.rotation.act(x), z))
        let on = solved.move.place(SIMD3(5, 0, 0))
        #expect(abs(on.x - 40) < 1e-9 && abs(on.y - 40) < 1e-9)
        #expect(solved.freedom.count == 2 && solved.freedom.slides.count == 1 && solved.freedom.turns == 1)
        #expect(solved.freedom.slides.first.map { abs(abs($0.z) - 1) < 1e-9 } == true)
    }

    @Test func aFaceAndAHoleLeaveOnlyTheSpin() {
        let conditions: [PlacementCondition] = [
            .direction(own: -z, onto: -z),
            .pointOnPlane(own: .zero, at: SIMD3(0, 0, 10), normal: z),
            .pointOnLine(own: SIMD3(5, 5, 0), at: SIMD3(30, 20, 0), way: z),
        ]
        let solved = PlacementSolver.solve(conditions)
        #expect(solved.states == [.met, .met, .met])
        #expect(near(solved.move.place(SIMD3(5, 5, 0)), SIMD3(30, 20, 10)))
        #expect(solved.freedom.count == 1 && solved.freedom.slides.isEmpty && solved.freedom.turns == 1)
    }

    /// Two bolt holes: the second is met by a twist about the first, and
    /// then nothing is left free.
    @Test func twoHolesClockItAboutTheFirst() {
        // Holes 40 apart on the thing, along its x; on the plate they are
        // 40 apart along y.
        let conditions: [PlacementCondition] = [
            .direction(own: -z, onto: -z),
            .pointOnPlane(own: .zero, at: SIMD3(0, 0, 10), normal: z),
            .pointOnLine(own: SIMD3(5, 5, 0), at: SIMD3(30, 20, 0), way: z),
            .pointOnLine(own: SIMD3(45, 5, 0), at: SIMD3(30, 60, 0), way: z),
        ]
        let solved = PlacementSolver.solve(conditions)
        #expect(solved.states == [.met, .met, .met, .met])
        #expect(near(solved.move.place(SIMD3(5, 5, 0)), SIMD3(30, 20, 10), within: 1e-8))
        #expect(near(solved.move.place(SIMD3(45, 5, 0)), SIMD3(30, 60, 10), within: 1e-8))
        #expect(abs(solved.move.rotation.angle - .pi / 2) < 1e-8)
        #expect(solved.freedom.count == 0)

        // Holes that are not as far apart as the ones they are asked onto
        // cannot both be met, and the miss is said.
        var wrong = conditions
        wrong[3] = .pointOnLine(own: SIMD3(45, 5, 0), at: SIMD3(30, 63, 0), way: z)
        let refused = PlacementSolver.solve(wrong)
        #expect(refused.states[2] == .met)
        guard case let .conflict(_, distance) = refused.states[3] else {
            Issue.record("the fourth condition should be in conflict: \(refused.states)")
            return
        }
        #expect(distance > 1)
    }

    @Test func whatIsAskedTwiceIsRedundantAndWhatCannotBeIsInConflictByHowMuch() {
        let solved = PlacementSolver.solve([
            .pointOnPlane(own: .zero, at: SIMD3(0, 0, 10), normal: z),
            .pointOnPlane(own: .zero, at: SIMD3(50, 0, 10), normal: z),
            .pointOnPlane(own: .zero, at: SIMD3(0, 0, 13), normal: z),
            .direction(own: x, onto: x),
            .direction(own: -x, onto: -x),
            .direction(own: x, onto: -x),
        ])
        #expect(solved.states[0] == .met && solved.states[1] == .redundant)
        #expect(solved.states[2] == .conflict(angle: 0, distance: 3))
        #expect(solved.states[3] == .met && solved.states[4] == .redundant)
        guard case let .conflict(angle, _) = solved.states[5] else {
            Issue.record("a direction asked both ways should be in conflict")
            return
        }
        #expect(abs(angle - .pi) < 1e-9)
        #expect(solved.hasConflict)

        // Another point of it in the same plane is asked something more:
        // that it does not tip.
        let level = PlacementSolver.solve([
            .pointOnPlane(own: .zero, at: SIMD3(0, 0, 10), normal: z),
            .pointOnPlane(own: SIMD3(7, 7, 0), at: SIMD3(50, 0, 10), normal: z),
        ])
        #expect(level.states == [.met, .met] && level.freedom.count == 4)
    }

    /// Two points of it at two points turn it, though no direction is asked.
    @Test func twoPointsTurnAThingThatNothingElseTurns() {
        let solved = PlacementSolver.solve([
            .pointOnPoint(own: .zero, at: SIMD3(1, 2, 3)), .pointOnPoint(own: SIMD3(40, 0, 0), at: SIMD3(1, 2, 43)),
        ], size: 40)
        #expect(solved.states == [.met, .met])
        #expect(near(solved.move.place(SIMD3(40, 0, 0)), SIMD3(1, 2, 43), within: 1e-6))
        #expect(solved.freedom.count == 1 && solved.freedom.slides.isEmpty && solved.freedom.turnAxis != nil)
        #expect(solved.freedom.words == "Turns about Z")
    }

    @Test func twoDirectionsFixTheTurnWhenTheyAreAsFarApartAsAsked() {
        let solved = PlacementSolver.solve([.direction(own: x, onto: y), .direction(own: y, onto: z)])
        #expect(solved.states == [.met, .met])
        #expect(near(solved.move.rotation.act(x), y) && near(solved.move.rotation.act(y), z))
        #expect(solved.freedom.count == 3 && solved.freedom.turns == 0)

        let skew = simd_normalize(SIMD3<Double>(1, 1, 0))
        let refused = PlacementSolver.solve([.direction(own: x, onto: y), .direction(own: skew, onto: z)])
        #expect(refused.states[0] == .met && refused.states[1].isConflict)
    }

    /// The pointer's pull is followed only as far as the conditions leave
    /// the thing free: on a plane it goes under the pointer, in a hole it
    /// slides to where the pointer is nearest.
    @Test func thePullIsFollowedWithinWhatIsLeftFree() {
        let grip = SIMD3<Double>(2, 3, 0)
        // Looking straight down at (25, 35).
        let pull = PlacementPull(own: grip, origin: SIMD3(25, 35, 100), direction: -z)
        let onTable = PlacementSolver.solve(
            [.direction(own: -z, onto: -z), .pointOnPlane(own: .zero, at: SIMD3(0, 0, 10), normal: z)],
            anchor: grip, pull: pull
        )
        #expect(near(onTable.move.place(grip), SIMD3(25, 35, 10)))

        // Looking along x at height 42, with the thing in a hole along z.
        let side = PlacementPull(own: grip, origin: SIMD3(-100, 0, 42), direction: x)
        let inHole = PlacementSolver.solve(
            [.direction(own: z, onto: z), .pointOnLine(own: grip, at: SIMD3(30, 20, 0), way: z)],
            anchor: grip, pull: side
        )
        #expect(near(inHole.move.place(grip), SIMD3(30, 20, 42)))
    }

    /// For each kind of condition, alone and together: a thing put
    /// somewhere, conditions made that it meets there, the start knocked
    /// off, and the answer asked to meet them.
    @Test func conditionsThatCanBeMetAreMetFromAnywhere() {
        var dice = Dice(state: 20261210)
        for round in 0..<200 {
            let truth = dice.move()
            let turn = truth.rotation
            let a = dice.way(), p = dice.point(), q = dice.point(), r = dice.point()
            let n = dice.way(), d = dice.way()
            // What the thing meets where `truth` puts it.
            let all: [PlacementCondition] = [
                .direction(own: a, onto: turn.act(a)),
                .pointOnPlane(own: p, at: truth.place(p) + simd_cross(n, d) * 7, normal: n),
                .pointOnLine(own: q, at: truth.place(q) + d * 11, way: d),
                .pointOnPoint(own: r, at: truth.place(r)),
                .directionAcross(own: d, normal: simd_normalize(simd_cross(turn.act(d), n))),
                .planeOnPoint(own: p, normal: n, at: truth.place(p) + simd_normalize(simd_cross(turn.act(n), d)) * 5),
                .directionAtAngle(own: d, onto: n, angle: PlacementSolver.angle(turn.act(d), n)),
                .pointFromPoint(own: q, at: truth.place(q) + n * 9, distance: 9),
                .pointBesideLine(own: r, at: truth.place(r) + simd_normalize(simd_cross(n, d)) * 6 + d * 4, way: d, distance: 6),
            ]
            // Each alone, then the first with each of the others.
            let sets: [[PlacementCondition]] = all.map { [$0] } + all.dropFirst().map { [all[0], $0] }
            for conditions in sets {
                let solved = PlacementSolver.solve(conditions, from: dice.move(), anchor: dice.point())
                #expect(!solved.hasConflict, "round \(round): \(solved.states)")
                for condition in conditions {
                    switch condition {
                    case let .direction(own, onto):
                        #expect(near(solved.move.rotation.act(own), onto, within: 1e-7), "round \(round)")
                    case let .pointOnPlane(own, at, normal):
                        #expect(abs(simd_dot(solved.move.place(own) - at, normal)) < 1e-6, "round \(round)")
                    case let .pointOnLine(own, at, way):
                        let off = solved.move.place(own) - at
                        #expect(simd_length(off - way * simd_dot(off, way)) < 1e-6, "round \(round)")
                    case let .pointOnPoint(own, at):
                        #expect(near(solved.move.place(own), at, within: 1e-6), "round \(round)")
                    case let .directionAcross(own, normal):
                        #expect(abs(simd_dot(solved.move.rotation.act(own), normal)) < 1e-7, "round \(round)")
                    case let .planeOnPoint(own, normal, at):
                        #expect(abs(simd_dot(at - solved.move.place(own), solved.move.rotation.act(normal))) < 1e-6, "round \(round)")
                    case let .directionAtAngle(own, onto, angle):
                        #expect(abs(PlacementSolver.angle(solved.move.rotation.act(own), onto) - angle) < 1e-7, "round \(round)")
                    case let .pointFromPoint(own, at, distance):
                        #expect(abs(simd_distance(solved.move.place(own), at) - distance) < 1e-6, "round \(round)")
                    case let .pointBesideLine(own, at, way, distance):
                        let off = solved.move.place(own) - at
                        #expect(abs(simd_length(off - way * simd_dot(off, way)) - distance) < 1e-6, "round \(round)")
                    }
                }
            }
        }
    }

    /// How far short a condition in conflict is; nothing for one that is met.
    private func short(_ state: PlacementSolution.State) -> Double {
        if case let .conflict(_, distance) = state { distance } else { 0 }
    }

    /// A direction held at an angle, and a point held a set way off: each
    /// goes the least way there, says what it leaves, and says by how much
    /// it cannot be where what else is asked leaves it no way to go.
    @Test func anAngleAndADistanceAreMetTheNearestWay() {
        // A block flat on a table, its X to be at 30 degrees to the
        // table's: it turns on the table, and no other way.
        let flat: [PlacementCondition] = [.direction(own: z, onto: z), .pointOnPlane(own: .zero, at: .zero, normal: z)]
        var solved = PlacementSolver.solve(flat + [.directionAtAngle(own: x, onto: x, angle: .pi / 6)], from: Placement(position: SIMD3(5, 6, 7)))
        #expect(solved.states == [.met, .met, .met] && near(solved.move.rotation.act(z), z))
        #expect(abs(PlacementSolver.angle(solved.move.rotation.act(x), x) - .pi / 6) < 1e-9 && solved.freedom.count == 2)
        // From 80 degrees round it comes back to 30 the same side, and
        // from the other side to 30 that side.
        for (start, sign) in [(80.0, 1.0), (-50.0, -1.0)] {
            let from = Placement(position: .zero, axis: z, angle: start)
            solved = PlacementSolver.solve(flat + [.directionAtAngle(own: x, onto: x, angle: .pi / 6)], from: from)
            #expect(near(solved.move.rotation.act(x), SIMD3(cos(.pi / 6), sign * sin(.pi / 6), 0)))
        }
        // By itself it is the least turn onto the cone, and leaves five.
        solved = PlacementSolver.solve([.directionAtAngle(own: x, onto: x, angle: .pi / 2)], from: Placement(position: .zero, axis: z, angle: 20))
        #expect(near(solved.move.rotation.act(x), y) && solved.freedom.count == 5)
        // With its X held along the table's it cannot be at 30 to it.
        solved = PlacementSolver.solve([.direction(own: x, onto: x), .direction(own: z, onto: z), .directionAtAngle(own: x, onto: x, angle: .pi / 6)])
        #expect(solved.states[2].isConflict)

        // A corner 10 from a point: straight to or from it, from wherever.
        solved = PlacementSolver.solve([.pointFromPoint(own: .zero, at: .zero, distance: 10)], from: Placement(position: SIMD3(0, 30, 40)))
        #expect(near(solved.move.position, SIMD3(0, 6, 8)) && solved.states == [.met] && solved.freedom.count == 5)
        // On a table as well, it goes over the table to the circle there.
        solved = PlacementSolver.solve(
            [.pointOnPlane(own: .zero, at: SIMD3(0, 0, 6), normal: z), .pointFromPoint(own: .zero, at: .zero, distance: 10)],
            from: Placement(position: SIMD3(3, 0, 0))
        )
        #expect(near(solved.move.position, SIMD3(8, 0, 6)) && solved.states == [.met, .met] && solved.freedom.count == 4)
        // Kept on a line that passes 12 off, it comes as near as that.
        solved = PlacementSolver.solve(
            [.pointOnLine(own: .zero, at: SIMD3(12, 0, 0), way: y), .pointFromPoint(own: .zero, at: .zero, distance: 10)],
            from: Placement(position: SIMD3(12, 5, 0))
        )
        #expect(near(solved.move.position, SIMD3(12, 0, 0)) && abs(short(solved.states[1]) - 2) < 1e-9)
        // And pinned, it is as far off as it is.
        solved = PlacementSolver.solve([.pointOnPoint(own: .zero, at: SIMD3(3, 4, 0)), .pointFromPoint(own: .zero, at: .zero, distance: 10)])
        #expect(abs(short(solved.states[1]) - 5) < 1e-9)

        // A pin 4 from an axis and along it: sideways to it, no way up it.
        solved = PlacementSolver.solve(
            [.direction(own: z, onto: z), .pointBesideLine(own: .zero, at: .zero, way: z, distance: 4)], from: Placement(position: SIMD3(0, 9, 7))
        )
        #expect(near(solved.move.position, SIMD3(0, 4, 7)) && solved.states == [.met, .met] && solved.freedom.count == 3)
        // On the axis itself any way off is as near: it goes one, the
        // same every time.
        solved = PlacementSolver.solve([.pointBesideLine(own: .zero, at: .zero, way: z, distance: 4)], from: Placement(position: SIMD3(0, 0, 7)))
        let again = PlacementSolver.solve([.pointBesideLine(own: .zero, at: .zero, way: z, distance: 4)], from: Placement(position: SIMD3(0, 0, 7)))
        #expect(abs(simd_length(SIMD2(solved.move.position.x, solved.move.position.y)) - 4) < 1e-9 && solved.move.position == again.move.position)
    }

    @Test func theSameQuestionHasTheSameAnswerToTheBit() {
        let conditions: [PlacementCondition] = [
            .direction(own: simd_normalize(SIMD3(1, 2, 3)), onto: simd_normalize(SIMD3(-2, 1, 0.5))),
            .pointOnLine(own: SIMD3(5, 7, 9), at: SIMD3(30, 20, 1), way: simd_normalize(SIMD3(-2, 1, 0.5))),
        ]
        let seed = Placement(position: SIMD3(1, 2, 3), angle: 17)
        let first = PlacementSolver.solve(conditions, from: seed, anchor: SIMD3(1, 1, 1))
        let second = PlacementSolver.solve(conditions, from: seed, anchor: SIMD3(1, 1, 1))
        #expect(first == second)
    }
}

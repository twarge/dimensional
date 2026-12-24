// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// What a drag does to the model on screen, however the view has been
/// turned, tipped or rolled: the model follows the hand.
struct TurntableTests {
    private static let degree: Float = .pi / 180
    /// Just short of straight down or up.
    private static let nearPole: Float = .pi / 2 - 1e-3

    /// Where a point of the model is on screen, x right and y up, in the
    /// model's own units, for a camera looking at the origin.
    private func onScreen(_ point: SIMD3<Float>, _ view: Turntable) -> SIMD2<Float> {
        let axes = view.screenAxes
        return SIMD2(simd_dot(point, axes.right), simd_dot(point, axes.up))
    }

    /// How far a point of the model moves on screen, x right and y up, when
    /// the view is dragged by `drag` points: x right and y down, as the
    /// gestures report it.
    private func motion(of point: SIMD3<Float>, in view: Turntable, dragged drag: SIMD2<Float>) -> SIMD2<Float> {
        onScreen(point, view.orbited(by: drag)) - onScreen(point, view)
    }

    /// Whether a motion on screen goes the way the hand did.
    private func follows(_ motion: SIMD2<Float>, _ drag: SIMD2<Float>) -> Bool {
        let hand = SIMD2(drag.x, -drag.y)
        return simd_length(motion) > 1e-4 && simd_dot(simd_normalize(motion), simd_normalize(hand)) > 0.999
    }

    private func angle(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        acos(max(-1, min(1, simd_dot(simd_normalize(a), simd_normalize(b)))))
    }

    /// Right, left, up and down, a few points each.
    private static let drags: [SIMD2<Float>] = [SIMD2(3, 0), SIMD2(-3, 0), SIMD2(0, -3), SIMD2(0, 3)]

    /// Views from the side, from above and from beneath, level, rolled by
    /// any amount and upside down: the front of the model — the point facing
    /// the eye at the middle of the screen — goes the way the hand goes.
    @Test(arguments: [
        Turntable(),
        Turntable(azimuth: 0.785398, elevation: 0.615480),
        Turntable(azimuth: -.pi / 2),
        Turntable(azimuth: .pi / 2),
        Turntable(azimuth: .pi),
        Turntable(roll: .pi / 2),
        Turntable(roll: -.pi / 2),
        Turntable(roll: .pi),
        Turntable(roll: 0.5235988),  // 30°
        Turntable(azimuth: 0.785398, elevation: 0.615480, roll: .pi / 2),
        Turntable(azimuth: -0.4, elevation: 1.2, roll: -.pi / 2),
        Turntable(azimuth: 2, elevation: -1, roll: .pi),
        // Over the top and under the bottom, upside down.
        Turntable(elevation: .pi),
        Turntable(azimuth: 0.6, elevation: 2.2),
        Turntable(azimuth: -1, elevation: -2.5),
        Turntable(azimuth: 0.6, elevation: 2.2, roll: .pi / 2),
        Turntable(azimuth: -1, elevation: -2.5, roll: .pi),
        Turntable(azimuth: -1, elevation: -2.5, roll: 0.8),
        Turntable(azimuth: -0.4, elevation: 1.2, roll: 1.1),
        Turntable(elevation: .pi / 2, roll: 0.7),
    ])
    func theFrontOfTheModelFollowsTheHand(view: Turntable) {
        for drag in Self.drags {
            let moved = motion(of: view.direction, in: view, dragged: drag)
            #expect(follows(moved, drag), "\(view) dragged \(drag) moved the front \(moved)")
        }
    }

    /// Rolled by any amount, the model turns exactly as it does level, with
    /// the picture turned by the roll — the same turntable, seen with the
    /// head tilted — and never against the hand.
    ///
    /// Not always exactly along it: tipped above or below the horizon, a
    /// spin moves the front less than a tip does, by the cosine of the
    /// elevation, as it does level for a drag on the slant.
    @Test(arguments: [
        Turntable(azimuth: 2, elevation: -1, roll: -2.5),
        Turntable(azimuth: -0.4, elevation: 1.2, roll: 1.1),
        Turntable(azimuth: 0.785398, elevation: 0.615480, roll: 0.3),
        Turntable(azimuth: -1, elevation: -2.5, roll: 0.8),
        Turntable(azimuth: 0.6, elevation: 2.2, roll: -1.9),
    ])
    func aRolledViewTurnsAsTheLevelOneDoesTurnedWithThePicture(view: Turntable) {
        var level = view
        level.roll = 0
        let c = cos(view.roll), s = sin(view.roll)
        // Counterclockwise by the roll, on a screen with y up.
        func rolled(_ v: SIMD2<Float>) -> SIMD2<Float> { SIMD2(v.x * c - v.y * s, v.x * s + v.y * c) }
        for step in 0..<8 {
            let turn = Float(step) * .pi / 4
            let hand = SIMD2(cos(turn), sin(turn)) * 3
            let drag = SIMD2(hand.x, -hand.y)
            let unrolledHand = SIMD2(hand.x * c + hand.y * s, -hand.x * s + hand.y * c)
            let expected = rolled(motion(
                of: level.direction, in: level, dragged: SIMD2(unrolledHand.x, -unrolledHand.y)
            ))
            let moved = motion(of: view.direction, in: view, dragged: drag)
            #expect(simd_length(moved - expected) < 1e-4, "\(view) dragged \(drag): \(moved), level \(expected)")
            #expect(simd_dot(moved, hand) > 0, "\(view) dragged \(drag) moved the front \(moved)")
        }
    }

    /// The case that was reported. Rolled a quarter turn counterclockwise, the
    /// turntable's axis lies across the screen, pointing left, so a drag
    /// right tips the model and a drag up spins it. The drag used to be
    /// taken as if the picture were level: a drag right spun the model about
    /// an axis that now lay across the screen, which lifted its front, and a
    /// drag up tipped it about an axis that now stood upright, which pushed
    /// its front left.
    @Test func aQuarterTurnRollTradesWhatTheDragsDo() {
        let rolled = Turntable(roll: .pi / 2)
        let right = rolled.orbited(by: SIMD2(10, 0))
        #expect(abs(right.azimuth) < 1e-5)
        #expect(abs(right.elevation - 0.1) < 1e-5)
        let up = rolled.orbited(by: SIMD2(0, -10))
        #expect(abs(up.azimuth + 0.1) < 1e-5)
        #expect(abs(up.elevation) < 1e-5)

        // Level, it is the other way about.
        let level = Turntable()
        #expect(abs(level.orbited(by: SIMD2(10, 0)).azimuth + 0.1) < 1e-5)
        #expect(abs(level.orbited(by: SIMD2(0, -10)).elevation + 0.1) < 1e-5)
    }

    /// Looking straight down or up, or nearly, a drag across the screen
    /// turns the model about the screen's up rather than spinning it in
    /// place: the eye moves off the pole by as much as the drag turns, and
    /// the front of the model goes the way the hand goes, rolled or not.
    @Test(arguments: [
        Turntable(elevation: .pi / 2),
        Turntable(elevation: -.pi / 2),
        Turntable(azimuth: 1, elevation: Self.nearPole),
        Turntable(azimuth: 1, elevation: -Self.nearPole),
        Turntable(azimuth: -2, elevation: -1.5446164),  // 88.5° below
        Turntable(elevation: .pi / 2, roll: .pi / 2),
        Turntable(elevation: -.pi / 2, roll: -.pi / 2),
    ])
    func lookingStraightDownOrUpADragAcrossTurnsTheModel(view: Turntable) {
        for drag in [SIMD2<Float>(3, 0), SIMD2(-3, 0)] {
            let turned = view.orbited(by: drag)
            #expect(abs(angle(turned.direction, view.direction) - 0.03) < 1e-4, "\(view) dragged \(drag)")
            #expect(follows(motion(of: view.direction, in: view, dragged: drag), drag))
        }
    }

    /// Tipping the view from straight up to straight down, the picture turns
    /// a little at a time and never over. Up used to fall back to the same
    /// direction looking up as looking down, which is the opposite of the
    /// way +Z points just short of straight up, so at 87.44° below the
    /// horizon the picture turned over: from a Bottom view, a drag down of
    /// about five points spun the model half a turn.
    /// All the way round, over the top and under the bottom too.
    @Test(arguments: [Float(0), 0.7, -2.5])
    func thePictureNeverTurnsOverAsTheViewTips(azimuth: Float) {
        var previous: SIMD3<Float>?
        var largest: Float = 0
        var elevation = -Float.pi
        while elevation <= .pi {
            let up = Turntable(azimuth: azimuth, elevation: elevation).screenAxes.up
            if let previous { largest = max(largest, angle(previous, up)) }
            previous = up
            elevation += 0.01 * Self.degree
        }
        #expect(largest < 0.5 * Self.degree, "up turned by \(largest / Self.degree)° in one step")
    }

    /// Top is a plan: X to the right and Y up. Bottom is FreeCAD's, a half
    /// turn about X from Top — X still to the right, the front at the top —
    /// which is what tipping a Front view down under the model comes to.
    @Test func topAndBottomViewsAreDrawnAsAPlanIs() {
        let top = Turntable(elevation: .pi / 2).screenAxes
        #expect(isClose(top.right, SIMD3(1, 0, 0)))
        #expect(isClose(top.up, SIMD3(0, 1, 0)))

        let bottom = Turntable(elevation: -.pi / 2).screenAxes
        #expect(isClose(bottom.right, SIMD3(1, 0, 0)))
        #expect(isClose(bottom.up, SIMD3(0, -1, 0)))
        let tipped = Turntable(elevation: -Self.nearPole + 0.05).screenAxes
        #expect(angle(tipped.up, bottom.up) < 3 * Self.degree)
        #expect(angle(tipped.right, bottom.right) < 1e-3)
    }

    /// A sketch is faced square on, with its X to the right, whichever way
    /// its plane faces and its X runs. One on a face looking down no longer
    /// needs the picture rolled half a turn to put its X to the right.
    @Test func aSketchIsFacedWithItsXToTheRight() {
        let planes: [(SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3(1, 0, 0), SIMD3(0, 1, 0)),
            (SIMD3(1, 0, 0), SIMD3(0, 0, 1)),
            (SIMD3(0, 1, 0), SIMD3(0, 0, 1)),
            (SIMD3(1, 0, 0), SIMD3(0, -1, 0)),
            (SIMD3(0, 0, 1), SIMD3(-1, 0, 0)),
            (SIMD3(0, 0, -1), SIMD3(1, 0, 0)),
            (simd_normalize(SIMD3(1, -1, 0)), simd_normalize(SIMD3(1, 1, 1))),
        ]
        for (x, y) in planes {
            let y = simd_normalize(y - x * simd_dot(x, y))
            let plane = SketchPlane(origin: .zero, xAxis: x, yAxis: y)
            let view = Turntable(facing: plane)
            let axes = view.screenAxes
            #expect(isClose(axes.right, x, tolerance: 1e-4), "x \(x), y \(y): right \(axes.right)")
            #expect(isClose(axes.up, y, tolerance: 1e-4), "x \(x), y \(y): up \(axes.up)")
            #expect(isClose(axes.toward, plane.normal, tolerance: 1e-4))
        }
        let underneath = Turntable(facing: SketchPlane(origin: .zero, xAxis: SIMD3(1, 0, 0), yAxis: SIMD3(0, -1, 0)))
        #expect(abs(underneath.roll) < 1e-5)
    }

    // MARK: An orbit from start to finish

    /// The views a drag goes through, reported at each of `translations`,
    /// each measured from where the drag began, as the gestures report them.
    private func orbit(_ start: Turntable, through translations: [SIMD2<Float>]) -> [Turntable] {
        var drag = OrbitDrag()
        var view = start
        return translations.map { translation in
            view = drag.turn(view, to: translation)
            return view
        }
    }

    /// Reports every two points along a straight drag.
    private func straight(_ end: SIMD2<Float>) -> [SIMD2<Float>] {
        let count = Int((simd_length(end) / 2).rounded(.up))
        return (1...count).map { end * Float($0) / Float(count) }
    }

    /// From a level view, straight up and down drags only tip the view and
    /// straight left and right drags only turn it about the document's Z, as
    /// a turntable would: the screen's up and right are the turntable's axis
    /// and its tipping axis there, so nothing rolls.
    @Test func fromALevelViewStraightDragsAreATurntables() {
        let start = Turntable(azimuth: 0.785398, elevation: 0.615480)
        let tipped = orbit(start, through: straight(SIMD2(0, -150)))
        for view in tipped {
            #expect(abs(view.azimuth - start.azimuth) < 1e-4)
            #expect(abs(view.roll) < 1e-4)
        }
        #expect(abs(tipped.last!.elevation - (start.elevation - 1.5)) < 1e-3)

        let side = Turntable(azimuth: 0.3)
        let turned = orbit(side, through: straight(SIMD2(250, 0)))
        for view in turned {
            #expect(abs(view.elevation) < 1e-4)
            #expect(abs(view.roll) < 1e-4)
        }
        #expect(abs(turned.last!.azimuth - (0.3 - 2.5)) < 1e-3)
    }

    /// The case that was reported: a drag down used to stop just short of
    /// straight down. It goes on over the top, the picture turning a little
    /// at a time and never over, the camera's axes always whole, and the
    /// model upside down beyond; coming back lands where it began.
    @Test func aDragGoesOnOverTheTopAndComesBack() {
        let start = Turntable(azimuth: 0.3, elevation: 0.2)
        let out = straight(SIMD2(0, 1000))
        let path = out + out.reversed().dropFirst() + [.zero]
        let views = orbit(start, through: path)
        let farthest = views[out.count - 1]
        // 10 radians of tip, kept within ±π, and upside down on the way.
        #expect(abs(farthest.elevation - remainder(0.2 + 10, 2 * .pi)) < 1e-3)
        #expect(abs(farthest.azimuth - start.azimuth) < 1e-3)
        #expect(views.contains { $0.isUpsideDown })
        expectSmooth(start, views)
        #expect(abs(views.last!.azimuth - start.azimuth) < 1e-3)
        #expect(abs(views.last!.elevation - start.elevation) < 1e-3)
    }

    /// The camera's axes stay whole, and the picture turns a little at each
    /// step, never jumping as it would were it turned over: a step of two
    /// points or so turns the view by about 0.02 radians.
    private func expectSmooth(_ start: Turntable, _ views: [Turntable]) {
        var previous = start.screenAxes
        for view in views {
            let axes = view.screenAxes
            for v in [axes.right, axes.up, axes.toward] {
                #expect(v.x.isFinite && v.y.isFinite && v.z.isFinite, "\(view)")
                #expect(abs(simd_length(v) - 1) < 1e-4, "\(view)")
            }
            #expect(angle(previous.up, axes.up) < 0.03, "\(view)")
            #expect(angle(previous.right, axes.right) < 0.03, "\(view)")
            #expect(angle(previous.toward, axes.toward) < 0.03, "\(view)")
            previous = axes
        }
    }

    /// The same for left and right: looking straight down, a drag right
    /// turns the model about the screen's up, as it does anywhere else,
    /// rather than spinning it in place as a turntable would. The eye goes
    /// round past the model's left side, under it, past its right side and
    /// back over the top.
    @Test func leftAndRightGoOnRoundFromStraightDown() {
        let top = Turntable(elevation: .pi / 2)
        let quarter = Float.pi / 2 / Turntable.radiansPerPoint
        // Eighty reports to each quarter turn.
        let views = orbit(top, through: (1...320).map { SIMD2(quarter * Float($0) / 80, 0) })
        func toward(afterQuarters quarters: Int) -> SIMD3<Float> { views[quarters * 80 - 1].screenAxes.toward }
        #expect(isClose(toward(afterQuarters: 1), SIMD3(-1, 0, 0), tolerance: 2e-3))
        #expect(isClose(toward(afterQuarters: 2), SIMD3(0, 0, -1), tolerance: 2e-3))
        #expect(isClose(toward(afterQuarters: 3), SIMD3(1, 0, 0), tolerance: 2e-3))
        // The screen's up, the turning axis, stays where it was throughout.
        for view in views { #expect(isClose(view.screenAxes.up, SIMD3(0, 1, 0), tolerance: 2e-3)) }
        expectSmooth(top, views)
        let end = views.last!.screenAxes, began = top.screenAxes
        #expect(isClose(end.toward, began.toward, tolerance: 2e-3))
        #expect(isClose(end.right, began.right, tolerance: 2e-3))
    }

    /// A drag straight up or down goes round and round: a whole turn of
    /// tip, over the top and under the bottom, brings the view back to
    /// where it began, and on the way the eye passes straight over and
    /// straight under the model.
    @Test(arguments: [Float(-1), 1])
    func aWholeTurnOfTipComesBackToWhereItBegan(sign: Float) {
        let start = Turntable(azimuth: 0.785398, elevation: 0.615480)
        let points = 2 * Float.pi / Turntable.radiansPerPoint
        let views = orbit(start, through: straight(SIMD2(0, sign * points)))
        #expect(views.contains { simd_dot($0.direction, SIMD3(0, 0, 1)) > 0.9999 })
        #expect(views.contains { simd_dot($0.direction, SIMD3(0, 0, -1)) > 0.9999 })
        expectSmooth(start, views)
        let end = views.last!.screenAxes, began = start.screenAxes
        #expect(isClose(end.right, began.right, tolerance: 1e-3))
        #expect(isClose(end.up, began.up, tolerance: 1e-3))
        #expect(isClose(end.toward, began.toward, tolerance: 1e-3))
    }

    /// Over the top from a Front view, the model is seen from behind upside
    /// down: the eye is at the rear and the model's Z points down the screen.
    @Test func overTheTopTheModelIsUpsideDown() {
        let views = orbit(Turntable(), through: straight(SIMD2(0, .pi / Turntable.radiansPerPoint)))
        let over = views.last!
        #expect(over.isUpsideDown)
        let axes = over.screenAxes
        #expect(isClose(axes.toward, SIMD3(0, 1, 0), tolerance: 1e-3))
        #expect(isClose(axes.up, SIMD3(0, 0, -1), tolerance: 1e-3))
        #expect(isClose(axes.right, SIMD3(1, 0, 0), tolerance: 1e-3))
    }

    /// Nothing holds the document's Z upright: a drag round a square leaves
    /// the horizon tilted, as a trackball does, and the same drag taken back
    /// the other way undoes it.
    @Test func aDragRoundASquareTiltsTheHorizonAndBackUndoesIt() {
        let start = Turntable(azimuth: 0.4, elevation: 0.3)
        let corners: [SIMD2<Float>] = [SIMD2(60, 0), SIMD2(60, 60), SIMD2(0, 60), .zero]
        var path: [SIMD2<Float>] = []
        var from = SIMD2<Float>.zero
        for corner in corners {
            let count = 30
            path += (1...count).map { from + (corner - from) * Float($0) / Float(count) }
            from = corner
        }
        let views = orbit(start, through: path)
        #expect(abs(remainder(views.last!.roll, 2 * .pi)) > 0.05)
        expectSmooth(start, views)
        let back = orbit(views.last!, through: path.dropLast().reversed().map { $0 - path.last! } + [-path.last!])
        let end = back.last!.screenAxes, began = start.screenAxes
        #expect(isClose(end.toward, began.toward, tolerance: 1e-3))
        #expect(isClose(end.up, began.up, tolerance: 1e-3))
    }

    /// Every step of any orbit goes with the hand, never against it,
    /// however the view began: rolled, upside down or looking straight down.
    @Test func everyStepOfAnOrbitGoesWithTheHand() {
        let starts = [
            Turntable(roll: .pi / 2),
            Turntable(azimuth: 2, elevation: -0.3, roll: -2.5),
            Turntable(azimuth: 0.785398, elevation: 0.615480, roll: 1.1),
            Turntable(azimuth: 1, elevation: .pi / 2),
            Turntable(azimuth: -0.5, elevation: 2.4, roll: 0.6),
        ]
        let ends: [SIMD2<Float>] = [SIMD2(300, 0), SIMD2(0, -300), SIMD2(-200, 200)]
        for start in starts {
            for end in ends {
                let path = straight(end)
                let views = [start] + orbit(start, through: path)
                for index in path.indices {
                    let step = path[index] - (index == 0 ? .zero : path[index - 1])
                    let before = views[index], after = views[index + 1]
                    // The front of the model as the view was, measured
                    // in the screen as it was and as it is.
                    let moved = onScreen(before.direction, after) - onScreen(before.direction, before)
                    #expect(follows(moved, step), "\(start) towards \(end), step \(index)")
                }
                expectSmooth(start, Array(views.dropFirst()))
            }
        }
    }

    // MARK: Stopping square

    @Test func theNearestSquareViewIsTheOneAViewIsNearlyAt() {
        let nearlyFront = Turntable(azimuth: 0.03, elevation: -0.02, roll: 0.01)
        let front = nearlyFront.squared
        #expect(angle(front.direction, SIMD3(0, -1, 0)) < 1e-4 && angle(front.up, SIMD3(0, 0, 1)) < 1e-4)
        #expect(nearlyFront.angle(to: front) > 1 * Self.degree && nearlyFront.angle(to: front) < 3 * Self.degree)
        // Looking down with the right-hand side at the bottom of the screen
        // is square as well: any axis up, not only the six views with names.
        let plan = Turntable(azimuth: .pi / 2 + 0.02, elevation: .pi / 2 - 0.01).squared
        #expect(angle(plan.direction, SIMD3(0, 0, 1)) < 1e-4 && angle(plan.up, SIMD3(-1, 0, 0)) < 1e-3)
        // A square view is its own, and the two ways of writing one view
        // are no way apart.
        #expect(Turntable().angle(to: Turntable().squared) < 1e-4)
        let one = Turntable(azimuth: 0.4, elevation: 0.3)
        #expect(one.angle(to: Turntable(azimuth: 0.4 + .pi, elevation: .pi - 0.3, roll: .pi)) < 1e-3)
        #expect(abs(one.angle(to: Turntable(azimuth: 0.4, elevation: 0.3, roll: 0.2)) - 0.2) < 1e-3)
    }

    /// The views a drag takes `start` through, `pace` points a report the
    /// way `way` points, a report every `interval` seconds, or with no
    /// times given; and how many of the reports a square view caught.
    private func dragged(
        _ start: Turntable, way: SIMD2<Float>, pace: Float, reports: Int, interval: Double? = 1.0 / 60,
        with drag: OrbitDrag = OrbitDrag()
    ) -> (views: [Turntable], catches: Int, drag: OrbitDrag) {
        var drag = drag, view = start, views = [Turntable](), catches = 0
        for report in 1...reports {
            view = drag.turn(view, to: way * pace * Float(report), catchingAt: interval.map { $0 * Double(report) })
            views.append(view)
            if drag.hasCaught { catches += 1 }
        }
        return (views, catches, drag)
    }

    /// Which way a drag has to go to bring `view` nearer `goal`.
    private func way(from view: Turntable, to goal: Turntable) -> SIMD2<Float> {
        view.orbited(by: SIMD2(10, 0)).angle(to: goal) < view.angle(to: goal) ? SIMD2(1, 0) : SIMD2(-1, 0)
    }

    @Test func aSlowOrbitStopsOnASquareViewAndGoesOnFromIt() {
        let front = Turntable()
        let start = Turntable(azimuth: 21 * Self.degree)
        // Thirty points a second, through the front and out the other side.
        let slow = dragged(start, way: way(from: start, to: front), pace: 0.5, reports: 120)
        #expect(slow.catches == 1)
        let held = slow.views.filter { $0.angle(to: front) < 1e-3 }.count
        // Caught two and a half degrees short, and held until the hand is
        // four past: six and a half degrees of drag, a little over eleven points.
        #expect(held >= 20 && held <= 26, "held for \(held) reports")
        // Then it goes on, from there: nine and a half degrees past by the
        // end, where the hand alone would have had it thirteen.
        let end = slow.views[slow.views.count - 1].angle(to: front) / Self.degree
        #expect(end > 8.5 && end < 10.5, "ended \(end)° past")
        // And nothing jumps: no report moves the view further than being
        // caught does.
        for index in slow.views.indices.dropFirst() {
            #expect(slow.views[index].angle(to: slow.views[index - 1]) <= OrbitDrag.catchAngle + 0.006)
        }

        // Swung through at over two hundred and fifty points a second,
        // nothing stops it.
        let fast = dragged(start, way: way(from: start, to: front), pace: 4.3, reports: 14)
        #expect(fast.catches == 0 && fast.views.allSatisfy { $0.angle(to: front) > 1e-3 })
        // Nor does anything a drag that is given no times, as slow as it likes.
        let plain = dragged(start, way: way(from: start, to: front), pace: 0.5, reports: 120, interval: nil)
        #expect(plain.catches == 0 && plain.views.allSatisfy { $0.angle(to: front) > 1e-3 })
    }

    @Test func aDragLeavesTheSquareViewItSetsOutFromAndIsCaughtComingBack() {
        let front = Turntable()
        // Away, slowly: it goes at once, and is not held where it began.
        let away = dragged(front, way: SIMD2(1, 0), pace: 0.5, reports: 24)
        #expect(away.catches == 0)
        #expect(away.views[3].angle(to: front) > 1 * Self.degree)
        let out = away.views[away.views.count - 1]
        #expect(out.angle(to: front) > 6 * Self.degree)
        // The same drag, brought slowly back, stops on it.
        var drag = away.drag, view = out, catches = 0
        for report in 1...30 {
            view = drag.turn(view, to: SIMD2(12 - 0.5 * Float(report), 0), catchingAt: (24 + Double(report)) / 60)
            if drag.hasCaught { catches += 1 }
            if catches > 0 { break }
        }
        #expect(catches == 1 && view.angle(to: front) < 1e-3 && drag.isHeld)
    }

    // MARK: The view cube

    /// Looks from `toward` with `up` up the screen, to within a hair.
    private func looks(_ view: Turntable, from toward: SIMD3<Float>, up: SIMD3<Float>) -> Bool {
        let axes = view.screenAxes
        return angle(axes.toward, toward) < 1e-3 && angle(axes.up, up) < 1e-3
    }

    /// A click on the cube turns the least way round to the side clicked
    /// and squares the picture to the nearest quarter turn, rather than
    /// standing the model upright: a view rolled a little comes back level,
    /// and one rolled further than an eighth of a turn stays rolled.
    @Test func aClickOnTheCubeKeepsTheNearestSquareRoll() {
        // From Front upright, Top and Right come up as they always have.
        let front = Turntable()
        #expect(looks(front.turned(toLookFrom: SIMD3(0, 0, 1)), from: SIMD3(0, 0, 1), up: SIMD3(0, 1, 0)))
        #expect(looks(front.turned(toLookFrom: SIMD3(1, 0, 0)), from: SIMD3(1, 0, 0), up: SIMD3(0, 0, 1)))
        // Front rolled 30° squares back to level; rolled 60°, to the next
        // quarter turn, X up.
        #expect(looks(Turntable(roll: 30 * Self.degree).turned(toLookFrom: SIMD3(0, -1, 0)),
                      from: SIMD3(0, -1, 0), up: SIMD3(0, 0, 1)))
        #expect(looks(Turntable(roll: 60 * Self.degree).turned(toLookFrom: SIMD3(0, -1, 0)),
                      from: SIMD3(0, -1, 0), up: SIMD3(1, 0, 0)))
        // Top with the right-hand side at the bottom: Front keeps it there.
        let plan = Turntable(toward: SIMD3(0, 0, 1), up: SIMD3(-1, 0, 0), near: Turntable())
        #expect(looks(plan.turned(toLookFrom: SIMD3(0, -1, 0)), from: SIMD3(0, -1, 0), up: SIMD3(-1, 0, 0)))
        // Upside down from over the top, Rear stays upside down.
        let over = Turntable(elevation: .pi - 0.2)
        #expect(looks(over.turned(toLookFrom: SIMD3(0, 1, 0)), from: SIMD3(0, 1, 0), up: SIMD3(0, 0, -1)))
        // An edge, upright and rolled a quarter turn.
        let edge = simd_normalize(SIMD3<Float>(1, -1, 0))
        #expect(looks(front.turned(toLookFrom: SIMD3(1, -1, 0)), from: edge, up: SIMD3(0, 0, 1)))
        #expect(looks(Turntable(roll: -.pi / 2).turned(toLookFrom: SIMD3(1, -1, 0)),
                      from: edge, up: simd_normalize(SIMD3(-1, -1, 0))))
    }

    /// From a corner six axes can be up, a sixth of a turn apart, and the
    /// one nearest is: upright, Z; rolled 50°, the axis that was 60° round.
    @Test func aCornerIsSquaredToTheNearestOfSixAxes() {
        let corner = SIMD3<Float>(1, -1, 1)
        let iso = Turntable(azimuth: .pi / 4, elevation: asin(1 / sqrt(3)))
        let level = iso.turned(toLookFrom: corner)
        #expect(level.angle(to: iso) < 1e-3)
        let rolled = Turntable(azimuth: .pi / 4, elevation: asin(1 / sqrt(3)), roll: 50 * Self.degree)
        let turned = rolled.turned(toLookFrom: corner)
        let up = turned.screenAxes.up
        let axes: [SIMD3<Float>] = [SIMD3(1, 0, 0), SIMD3(-1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, -1, 0)]
        let along = axes.map { simd_normalize($0 - simd_normalize(corner) * simd_dot($0, simd_normalize(corner))) }
        #expect(along.contains { angle($0, up) < 1e-3 })
        #expect(abs(turned.angle(to: iso) - 60 * Self.degree) < 1e-3)
    }
}

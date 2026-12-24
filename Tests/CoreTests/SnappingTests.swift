// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

private func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>, within tolerance: Double = 1e-6) -> Bool {
    simd_length(a - b) < tolerance
}

/// The landmarks of a block from `low` to `high`, as part `part`: its six
/// faces numbered -x, +x, -y, +y, -z, +z from 1, and its eight corners.
private func block(_ low: SIMD3<Double>, _ high: SIMD3<Double>, part: Int) -> [Landmark] {
    var found = [Landmark]()
    for axis in 0..<3 {
        var normal = SIMD3<Double>.zero
        normal[axis] = 1
        found.append(Landmark(.plane(at: low, normal: -normal), part: part, element: .face(axis * 2 + 1)))
        found.append(Landmark(.plane(at: high, normal: normal), part: part, element: .face(axis * 2 + 2)))
    }
    for x in [low.x, high.x] {
        for y in [low.y, high.y] {
            for z in [low.z, high.z] { found.append(Landmark(.point(SIMD3(x, y, z)), part: part)) }
        }
    }
    return found
}

private let bottom = DimensionalElement.face(5), top = DimensionalElement.face(6)

/// What a thing being dragged lines up with (Snapping.swift).
@Suite struct SnappingTests {
    /// A base 60 × 40 × 10 at the origin, as part 1, and a lid 30 × 20 × 5
    /// standing beside it on the same floor, as part 2.
    private let base = block(.zero, SIMD3(60, 40, 10), part: 1)
    private let lidLow = SIMD3<Double>(80, 0, 0), lidHigh = SIMD3<Double>(110, 20, 5)
    private var lid: [Landmark] { block(lidLow, lidHigh, part: 2) }
    private var lidCenter: SIMD3<Double> { (lidLow + lidHigh) / 2 }

    /// The lid held by a point of its top, with the pointer looking
    /// straight down at `(x, y)`: the plain drag slides it level.
    private func query(
        lookingDownAt x: Double, _ y: Double, grip: SIMD3<Double>? = nil, over: DimensionalElement? = nil,
        fixed: [Landmark]? = nil, moving: [Landmark]? = nil, reach: Double = 1, held: [Snap] = []
    ) -> SnapQuery {
        let grip = grip ?? SIMD3(85, 5, 5)
        return SnapQuery(
            moving: (moving ?? lid).centered(on: lidCenter), fixed: fixed ?? base, grip: grip, center: lidCenter, size: 30,
            seed: Placement(position: SIMD3(x - grip.x, y - grip.y, 0)),
            rayOrigin: SIMD3(x, y, 200), rayDirection: SIMD3(0, 0, -1), over: over.map { (1, $0) }, reach: reach, held: held
        )
    }

    @Test func draggedOverATopFaceItLandsOnItUnderThePointer() {
        let result = Snapping.snap(query(lookingDownAt: 20, 15, over: top))
        #expect(result.snaps.map(\.kind) == [.touching])
        #expect(result.snaps.first?.moving.element == bottom && result.snaps.first?.fixed.element == top)
        // Its bottom on the base's top, the point held still under the pointer.
        #expect(near(result.move.position, SIMD3(20 - 85, 15 - 5, 10)))
        #expect(abs(result.move.angle) < 1e-9)
        #expect(result.freedom.count == 3 && result.freedom.slides.count == 2)
    }

    @Test func overNothingItSlidesWhereThePointerAsks() {
        // Far from the base in every way that could line up: off to the
        // side, and lifted off the floor they both stood on.
        var asked = query(lookingDownAt: 200, 137)
        asked.seed.position.z = 3
        let result = Snapping.snap(asked)
        #expect(result.snaps.isEmpty)
        #expect(near(result.move.position, SIMD3(200 - 85, 137 - 5, 3)))
        #expect(result.freedom.count == 6)
    }

    /// Two things that stand on one floor are level underneath, which is a
    /// snap like any other: the lid then slides on that floor, under the
    /// pointer, until it is taken off it.
    @Test func whatStandsOnTheSameFloorSlidesOnIt() {
        let result = Snapping.snap(query(lookingDownAt: 200, 137))
        #expect(result.snaps.map(\.kind) == [.flush])
        #expect(result.snaps.first?.moving.element == bottom && result.snaps.first?.fixed.element == bottom)
        #expect(near(result.move.position, SIMD3(200 - 85, 137 - 5, 0)))
    }

    /// On the base, a side that comes within reach of level with a side of
    /// the base goes level with it, and no further off than that.
    @Test func aSideNearlyLevelWithASideGoesLevel() {
        // The lid's low x side 0.4 short of the base's low x side.
        let nearly = Snapping.snap(query(lookingDownAt: 5.4, 17, over: top))
        #expect(nearly.snaps.map(\.kind) == [.touching, .flush])
        #expect(abs(nearly.move.position.x - (0 - 80)) < 1e-9 && abs(nearly.move.position.z - 10) < 1e-9)
        #expect(abs(nearly.move.position.y - (17 - 5)) < 1e-9)
        #expect(nearly.freedom.slides.count == 1)

        let far = Snapping.snap(query(lookingDownAt: 7.5, 17, over: top))
        #expect(far.snaps.map(\.kind) == [.touching])
        #expect(abs(far.move.position.x - (7.5 - 85)) < 1e-9)
    }

    @Test func aCornerNearACornerGoesOntoIt() {
        // The lid's low corner 0.3 and 0.5 from the base's top corner.
        let result = Snapping.snap(query(lookingDownAt: 5.3, 5.5, over: top))
        #expect(result.snaps.first?.kind == .touching)
        #expect(near(result.move.place(lidLow), SIMD3(0, 0, 10)))
        #expect(result.freedom.slides.isEmpty)
    }

    /// A snap that has hold keeps it half as far again as it took to catch.
    @Test func aSnapWithHoldKeepsItALittleLonger() {
        let caught = Snapping.snap(query(lookingDownAt: 5.4, 17, over: top))
        let flush = caught.snaps.filter { $0.kind == .flush }
        #expect(flush.count == 1)
        let fresh = Snapping.snap(query(lookingDownAt: 6.3, 17, over: top))
        #expect(fresh.snaps.map(\.kind) == [.touching])
        let kept = Snapping.snap(query(lookingDownAt: 6.3, 17, over: top, held: flush))
        #expect(kept.snaps.map(\.kind) == [.touching, .flush])
        let gone = Snapping.snap(query(lookingDownAt: 6.8, 17, over: top, held: flush))
        #expect(gone.snaps.map(\.kind) == [.touching])
    }

    /// A hole in the lid over a hole in the base: in line once it is
    /// nearly so, and then only the spin is left.
    @Test func aHoleNearlyOverAHoleGoesInLine() {
        let z = SIMD3<Double>(0, 0, 1)
        let drilled = base + [Landmark(.axis(at: SIMD3(30, 20, 0), way: z, radius: 3, isInner: true), part: 1, element: .face(7))]
        let plate = lid + [Landmark(.axis(at: SIMD3(95, 10, 0), way: -z, radius: 3, isInner: true), part: 2, element: .face(7))]
        // The grip is 10 and 5 from the lid's hole; the pointer puts the
        // hole 0.6 off the base's.
        let result = Snapping.snap(query(lookingDownAt: 20.6, 15, over: top, fixed: drilled, moving: plate))
        #expect(result.snaps.map(\.kind) == [.touching, .coaxial])
        #expect(result.snaps.last?.isFlipped == true)
        #expect(near(result.move.place(SIMD3(95, 10, 0)), SIMD3(30, 20, 10)))
        #expect(result.freedom.count == 1 && result.freedom.slides.isEmpty)

        // A shaft too big for the hole is not offered it.
        let peg = lid + [Landmark(.axis(at: SIMD3(95, 10, 0), way: z, radius: 4, isInner: false), part: 2, element: .face(7))]
        let refused = Snapping.snap(query(lookingDownAt: 20.6, 15, over: top, fixed: drilled, moving: peg))
        #expect(refused.snaps.map(\.kind) == [.touching])
    }

    /// A pin pressed by its side and taken over a hole's wall goes in the
    /// hole, however far its axis was from it.
    @Test func whatWasPressedGoesOntoWhatIsUnderThePointer() {
        let z = SIMD3<Double>(0, 0, 1)
        let hole = Landmark(.axis(at: SIMD3(30, 20, 0), way: z, radius: 3, isInner: true), part: 1, element: .face(7))
        let pin = [Landmark(.axis(at: SIMD3(100, 50, 0), way: z, radius: 3, isInner: false), part: 2, element: .face(1))]
        var asked = SnapQuery(
            moving: pin, fixed: base + [hole], grip: SIMD3(103, 50, 8), center: SIMD3(100, 50, 6), size: 12,
            seed: Placement(position: SIMD3(33 - 103, 22 - 50, 0)), rayOrigin: SIMD3(33, 22, 200),
            rayDirection: -z, over: (1, .face(7)), reach: 1
        )
        // Not pressed by its round side, it only slides.
        #expect(Snapping.snap(asked).snaps.isEmpty)
        asked.pressed = (2, .face(1))
        let result = Snapping.snap(asked)
        #expect(result.snaps.map(\.kind) == [.coaxial])
        let foot = result.move.place(SIMD3(100, 50, 0))
        #expect(abs(foot.x - 30) < 1e-9 && abs(foot.y - 20) < 1e-9)
        #expect(result.freedom.count == 2)
    }

    /// A lid a few degrees round from the base it lands on is turned
    /// square with it, about the point held.
    @Test func whatLandsAskewIsSquaredUp() {
        func spun(by degrees: Double) -> [Landmark] {
            let spin = Placement(position: .zero, rotation: simd_quatd(angle: degrees * .pi / 180, axis: SIMD3(0, 0, 1)))
            let about = Placement(position: lidCenter).then(spin).then(Placement(position: -lidCenter))
            return lid.map { $0.moved(by: about) }
        }
        let little = Snapping.snap(query(lookingDownAt: 20, 15, over: top, moving: spun(by: 6)))
        #expect(little.snaps.map(\.kind) == [.touching, .square])
        #expect(abs(little.move.rotation.angle - 6 * .pi / 180) < 1e-9)
        // The point held is still under the pointer, on the base.
        #expect(near(little.move.place(SIMD3(85, 5, 5)), SIMD3(20, 15, 15)))
        #expect(little.freedom.count == 2 && little.freedom.slides.count == 2)

        let lot = Snapping.snap(query(lookingDownAt: 20, 15, over: top, moving: spun(by: 25)))
        #expect(lot.snaps.map(\.kind) == [.touching])
        #expect(abs(lot.move.rotation.angle) < 1e-9)
    }

    /// A thing's own planes, axes and origin line up with those of other
    /// things and of the part worked in, and with nothing of a solid.
    @Test func originsLineUpWithOrigins() {
        // The lid's origin is its low corner. Lifted clear of the floor and
        // taken to where that is 0.5 from the document's YZ plane.
        let origins = Landmark.origin(at: .identity)
        var asked = query(lookingDownAt: 5.5, 105, fixed: origins, moving: lid + Landmark.origin(at: Placement(position: lidLow)))
        asked.seed.position.z = 3
        let result = Snapping.snap(asked)
        #expect(result.snaps.count == 1 && result.snaps.first?.kind == .flush)
        #expect(result.snaps.first?.moving.isDatum == true && result.snaps.first?.fixed.isDatum == true)
        #expect(abs(result.move.place(lidLow).x) < 1e-9 && abs(result.move.place(lidLow).y - 100) < 1e-9)

        // The base's own faces are not what an origin plane is level with:
        // the lid's XZ origin plane 0.4 past the base's far side does
        // nothing, though the side of the lid itself is there too and does.
        asked = query(lookingDownAt: 205, 45.4, fixed: base, moving: Landmark.origin(at: Placement(position: lidLow)))
        asked.seed.position.z = 3
        #expect(Snapping.snap(asked).snaps.isEmpty)

        // Origin on origin: all three planes, said once each at most.
        asked = query(lookingDownAt: 5.3, 5.2, fixed: origins, moving: Landmark.origin(at: Placement(position: lidLow)))
        asked.seed.position.z = 0.4
        let onto = Snapping.snap(asked)
        #expect(near(onto.move.place(lidLow), .zero))
        #expect(onto.snaps.allSatisfy { $0.moving.isDatum && $0.fixed.isDatum })
    }

    /// A lid tilted a little is turned flat as it lands; one tilted a lot
    /// has no face that faces the base, and only slides.
    @Test func aFaceIsTurnedTheLittleItNeedsToLand() {
        func tilted(by degrees: Double) -> [Landmark] {
            let tilt = Placement(position: .zero, rotation: simd_quatd(angle: degrees * .pi / 180, axis: SIMD3(1, 0, 0)))
            let about = Placement(position: lidCenter).then(tilt).then(Placement(position: -lidCenter))
            return lid.map { $0.moved(by: about) }
        }
        let little = Snapping.snap(query(lookingDownAt: 20, 15, over: top, moving: tilted(by: 8)))
        #expect(little.snaps.map(\.kind) == [.touching])
        #expect(abs(little.move.rotation.angle - 8 * .pi / 180) < 1e-9)
        let lot = Snapping.snap(query(lookingDownAt: 20, 15, over: top, moving: tilted(by: 30)))
        #expect(lot.snaps.isEmpty)
    }

    // MARK: By a handle

    /// The lid standing 0.3 out of level with the base's low y side, held
    /// by the middle of it and slid to 0.4 short of the base's high x side,
    /// with the pointer looking straight down at where that puts it.
    private func slid(by handle: HandleSlide?, to seed: SIMD3<Double> = SIMD3(-19.6, 0, 0)) -> SnapQuery {
        let out = SIMD3<Double>(0, 0.3, 0)
        let grip = lidCenter + out
        var asked = SnapQuery(
            moving: block(lidLow + out, lidHigh + out, part: 2).centered(on: grip), fixed: base, grip: grip, center: grip,
            size: 30, seed: Placement(position: seed), rayOrigin: grip + seed + SIMD3(0, 0, 200),
            rayDirection: SIMD3(0, 0, -1), reach: 1
        )
        asked.kept = handle?.conditions(holding: grip) ?? []
        return asked
    }

    /// Dragged by hand it goes against the base's side and level with its
    /// low y side at once; slid by the arrow along x it goes against the
    /// side, which is along the arrow, and stays out of level, which is not.
    @Test func slidByAnArrowItLinesUpOnlyAlongTheArrow() {
        let byHand = Snapping.snap(slid(by: nil))
        #expect(byHand.snaps.contains { $0.kind == .touching } && byHand.snaps.count(where: { $0.kind == .flush }) == 2)
        #expect(near(byHand.move.position, SIMD3(-20, -0.3, 0)))

        let byArrow = Snapping.snap(slid(by: .along(SIMD3(1, 0, 0))))
        #expect(byArrow.snaps.map(\.kind) == [.touching])
        #expect(byArrow.snaps.first?.moving.element == .face(1) && byArrow.snaps.first?.fixed.element == .face(2))
        #expect(near(byArrow.move.position, SIMD3(-20, 0, 0), within: 1e-9))
        #expect(abs(byArrow.move.angle) < 1e-9)
        // Lined up, the arrow has nowhere left to slide it.
        #expect(byArrow.freedom.slides.isEmpty)
    }

    /// With nothing near along the arrow it is where the arrow has it, free
    /// to slide along the arrow and no other way.
    @Test func slidByAnArrowWithNothingNearItIsWhereTheArrowHasIt() {
        let result = Snapping.snap(slid(by: .along(SIMD3(1, 0, 0)), to: SIMD3(-12, 0, 0)))
        #expect(result.snaps.isEmpty)
        #expect(near(result.move.position, SIMD3(-12, 0, 0), within: 1e-9))
        #expect(result.freedom.slides.count == 1 && abs(abs(result.freedom.slides[0].x) - 1) < 1e-9)
    }

    /// The arrow square to the base's side cannot take the lid to it,
    /// however near it stands.
    @Test func anArrowSquareToWhatIsNearLinesUpWithNothing() {
        // 0.4 short of the side already, and slid along it.
        let out = SIMD3<Double>(-19.6, 0.3, 0)
        let grip = lidCenter + out
        var asked = SnapQuery(
            moving: block(lidLow + out, lidHigh + out, part: 2).centered(on: grip), fixed: base, grip: grip, center: grip,
            size: 30, seed: Placement(position: SIMD3(0, 6, 0)), rayOrigin: grip + SIMD3(0, 6, 200),
            rayDirection: SIMD3(0, 0, -1), reach: 1
        )
        asked.kept = HandleSlide.along(SIMD3(0, 1, 0)).conditions(holding: grip)
        let result = Snapping.snap(asked)
        #expect(result.snaps.isEmpty)
        #expect(near(result.move.position, SIMD3(0, 6, 0), within: 1e-9))
    }

    /// A tile slides it over its plane: against the side and level with
    /// the other, both, and never off the floor.
    @Test func slidByATileItLinesUpInTheTilesPlane() {
        let result = Snapping.snap(slid(by: .over(normal: SIMD3(0, 0, 1)), to: SIMD3(-19.6, 0.1, 0)))
        #expect(Set(result.snaps.map { "\($0.kind)" }) == ["touching", "flush"] && result.snaps.count == 2)
        #expect(near(result.move.position, SIMD3(-20, -0.3, 0), within: 1e-9))
        #expect(abs(result.move.angle) < 1e-9 && result.freedom.slides.isEmpty)
    }

    /// No handle that slides a thing turns it: the lid tilted a little is
    /// laid on the base's top by hand, with the turn that takes, and by the
    /// gizmo's dot is not.
    @Test func aHandleThatSlidesDoesNotTurnTheThing() {
        let tilt = Placement(position: .zero, rotation: simd_quatd(angle: 8 * .pi / 180, axis: SIMD3(1, 0, 0)))
        let about = Placement(position: lidCenter).then(tilt).then(Placement(position: -lidCenter))
        var asked = query(lookingDownAt: 20, 15, over: top, moving: lid.map { $0.moved(by: about) })
        #expect(Snapping.snap(asked).snaps.map(\.kind) == [.touching])
        asked.kept = HandleSlide.anywhere.conditions(holding: asked.grip)
        let held = Snapping.snap(asked)
        #expect(!held.snaps.contains { $0.kind == .touching || $0.kind == .square })
        #expect(abs(held.move.angle) < 1e-9)
    }
}

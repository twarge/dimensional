// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import simd
import Testing
@testable import DimensionalCore

/// Fingers landing and lifting in the middle of moving the view.
struct FingerDragTests {
    private typealias Finger = FingerDrag.Finger

    private func one(_ x: Double, _ y: Double) -> [Finger] { [Finger(id: 1, at: [x, y])] }
    private func two(_ x: Double, _ y: Double, _ u: Double, _ v: Double) -> [Finger] {
        [Finger(id: 2, at: [u, v]), Finger(id: 1, at: [x, y])]
    }

    @Test("One finger slides, two going the same way turn, and either takes over from the other without a jump")
    func handsOver() {
        var drag = FingerDrag()
        #expect(drag.report(one(100, 100), at: 0) == [])
        #expect(drag.report(one(105, 100), at: 0.01) == [])
        #expect(!drag.hasBegun)
        #expect(drag.report(one(120, 100), at: 0.02) == [])
        #expect(drag.report(one(150, 110), at: 0.03) == [.carry(from: [120, 100], to: [150, 110], scale: 1)])

        // It lands far off: neither the middle of the fingers nor their
        // spread, both new, moves anything.
        #expect(drag.report(two(150, 110, 350, 110), at: 0.04) == [])
        #expect(drag.report(two(155, 110, 351, 110), at: 0.05) == [])
        #expect(drag.report(two(160, 110, 360, 110), at: 0.06) == [])
        #expect(drag.report(two(170, 130, 370, 130), at: 0.07) == [.orbit([10, 20], ended: false)])

        // The first lifts. The other slides nothing until it has settled,
        // and then only by what it goes from there.
        let ended = drag.report([Finger(id: 2, at: [370, 130])], at: 0.08)
        #expect(ended == [.orbit([10, 20], ended: true)])
        #expect(drag.report([Finger(id: 2, at: [440, 130])], at: 0.1) == [])
        #expect(drag.report([Finger(id: 2, at: [450, 130])], at: 0.2) == [])
        #expect(drag.report([Finger(id: 2, at: [455, 137])], at: 0.21) == [.carry(from: [450, 130], to: [455, 137], scale: 1)])
        #expect(drag.report([], at: 0.22) == [])
    }

    @Test("A finger on a part drags it from where it landed, and a second puts it back and has the view")
    func drags() {
        var drag = FingerDrag(holds: true)
        _ = drag.report(one(100, 100), at: 0)
        #expect(drag.report(one(105, 100), at: 0.01) == [])
        #expect(drag.report(one(115, 100), at: 0.02) == [.press([100, 100]), .drag([15, 0], ended: false)])
        #expect(drag.report(one(130, 110), at: 0.03) == [.drag([30, 10], ended: false)])
        #expect(drag.report([], at: 0.04) == [.drag([30, 10], ended: true)])

        var joined = FingerDrag(holds: true)
        _ = joined.report(one(100, 100), at: 0)
        _ = joined.report(one(120, 100), at: 0.01)
        #expect(joined.report(two(120, 100, 320, 100), at: 0.02) == [.putBack([20, 0])])
        _ = joined.report(two(130, 100, 330, 100), at: 0.03)
        #expect(joined.report(two(140, 100, 340, 100), at: 0.04) == [.orbit([10, 0], ended: false)])
        _ = joined.report(one(140, 100), at: 0.05)
        _ = joined.report(one(140, 100), at: 0.2)
        // The one left slides the view, and takes hold of nothing again.
        #expect(joined.report(one(150, 100), at: 0.21) == [.carry(from: [140, 100], to: [150, 100], scale: 1)])

        // Two that land all but together never take hold of anything.
        var pinch = FingerDrag(holds: true)
        _ = pinch.report(one(100, 100), at: 0)
        _ = pinch.report(one(104, 100), at: 0.01)
        #expect(pinch.report(two(104, 100, 300, 100), at: 0.02) == [])
    }

    /// Where a point of the model has gone after `steps`, in points.
    private func moved(_ point: SIMD2<Double>, by steps: [FingerDrag.Step]) -> SIMD2<Double>? {
        steps.reduce(point) { point, step in
            guard let point, case let .carry(from, to, scale) = step else { return nil }
            return to + (point - from) * scale
        }
    }

    @Test("What two pinching fingers took hold of stays under both", arguments: [
        // Evenly toward the middle; one finger still; and sliding as well.
        [SIMD2(20.0, 20.0), SIMD2(-20.0, -20.0)],
        [SIMD2(0.0, 0.0), SIMD2(-40.0, -40.0)],
        [SIMD2(60.0, 60.0), SIMD2(10.0, 10.0)],
    ])
    func holds(going: [SIMD2<Double>]) throws {
        let landed: [SIMD2<Double>] = [[100, 100], [300, 300]]
        var drag = FingerDrag()
        var steps = drag.report(two(landed[0].x, landed[0].y, landed[1].x, landed[1].y), at: 0)
        // The first is under way before the other sets off, as they do.
        for i in 1...20 {
            let part = Double(i) / 20
            let a = landed[0] + going[0] * part, b = landed[1] + going[1] * max(0, part * 2 - 1)
            steps += drag.report(two(a.x, a.y, b.x, b.y), at: Double(i) * 0.01)
        }
        for (start, way) in zip(landed, going) {
            let now = try #require(moved(start, by: steps))
            #expect(simd_distance(now, start + way) < 1e-9)
        }
    }

    @Test("While a tool draws, a second finger takes the point back, none is placed, and two never turn the sketch")
    func drawing() {
        var drag = FingerDrag(points: true)
        _ = drag.report(one(0, 0), at: 0)
        #expect(drag.report(one(20, 0), at: 0.01) == [.point([20, 0])])
        #expect(drag.report(two(20, 0, 120, 0), at: 0.02) == [.unpoint])
        #expect(drag.report(two(30, 0, 130, 0), at: 0.03) == [.carry(from: [70, 0], to: [80, 0], scale: 1)])
        #expect(drag.report(one(30, 0), at: 0.04) == [])
        #expect(drag.report(one(90, 0), at: 1) == [])
        #expect(drag.report([], at: 1.1) == [])

        var alone = FingerDrag(points: true)
        _ = alone.report(one(0, 0), at: 0)
        _ = alone.report(one(20, 0), at: 0.01)
        #expect(alone.report([], at: 0.02) == [.place([20, 0])])
    }
}

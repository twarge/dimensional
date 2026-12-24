// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// How the camera goes from one view to another: the easing of a move, and
/// the way the view turns part way through one.
struct CameraTurnTests {
    private func close(_ a: SIMD3<Float>, _ b: SIMD3<Float>, within: Float = 1e-4) -> Bool {
        simd_distance(a, b) < within
    }

    /// Starts and ends at rest and with no jolt: speed and acceleration
    /// nothing at both ends, and it never goes back or overshoots.
    @Test func smootherstepSetsOffAndArrivesAtRest() {
        #expect(Easing.smootherstep(0) == 0)
        #expect(Easing.smootherstep(1) == 1)
        #expect(abs(Easing.smootherstep(0.5) - 0.5) < 1e-6)
        // Wide enough that a Float's roundoff, divided by h², stays small:
        // the true second difference there is about 10h.
        let h: Float = 1e-2
        for end: Float in [0, 1] {
            let a = Easing.smootherstep(end - h), b = Easing.smootherstep(end), c = Easing.smootherstep(end + h)
            #expect(abs(c - a) / (2 * h) < 1e-2, "speed at \(end)")
            #expect(abs(c - 2 * b + a) / (h * h) < 0.5, "acceleration at \(end)")
        }
        var last: Float = 0
        for step in 1...100 {
            let value = Easing.smootherstep(Float(step) / 100)
            #expect(value >= last && value <= 1)
            last = value
        }
    }

    /// The orientation's quaternion carries the screen's axes.
    @Test func orientationCarriesTheScreenAxes() {
        let view = Turntable(azimuth: 0.7, elevation: 0.4, roll: 0.3)
        let (right, up, toward) = view.screenAxes
        let q = view.orientation
        #expect(close(q.act(SIMD3(1, 0, 0)), right))
        #expect(close(q.act(SIMD3(0, 1, 0)), up))
        #expect(close(q.act(SIMD3(0, 0, 1)), toward))
    }

    /// Between upright views the horizon stays level: the model's Z goes
    /// up the screen and never leans, all the way from Front to Isometric.
    @Test func uprightTurnKeepsTheHorizonLevel() {
        let front = Turntable(azimuth: 0, elevation: 0)
        let isometric = Turntable(azimuth: 0.785398, elevation: 0.615480)
        for step in 0...20 {
            let view = front.interpolated(to: isometric, fraction: Float(step) / 20)
            #expect(abs(simd_dot(view.screenAxes.right, SIMD3(0, 0, 1))) < 1e-5)
            #expect(view.roll == 0)
        }
    }

    /// From Top to Right, through the pole: the picture turns about one
    /// fixed axis at one rate — the same angle between any two steps the
    /// same fraction apart — and lands exactly on Right.
    @Test func turnFromThePoleIsOneSteadyRotation() {
        let top = Turntable(azimuth: 0, elevation: .pi / 2)
        let right = Turntable(azimuth: .pi / 2, elevation: 0)
        var angles: [Float] = []
        var last = top.orientation
        for step in 1...10 {
            let view = top.interpolated(to: right, fraction: Float(step) / 10)
            let now = view.orientation
            angles.append(2 * acos(min(1, abs(simd_dot(now.vector, last.vector)))))
            last = now
        }
        let mean = angles.reduce(0, +) / Float(angles.count)
        for angle in angles { #expect(abs(angle - mean) < 1e-3) }
        let end = top.interpolated(to: right, fraction: 0.9999)
        #expect(close(end.direction, right.direction, within: 1e-3))
        #expect(close(end.up, right.up, within: 1e-3))
    }

    /// The short way round: from just one side of the rear to just the
    /// other, it passes behind and not through the front.
    @Test func turnGoesTheShortWayRound() {
        let a = Turntable(azimuth: .pi - 0.2, elevation: 0.3)
        let b = Turntable(azimuth: -.pi + 0.2, elevation: 0.3)
        let middle = a.interpolated(to: b, fraction: 0.5)
        #expect(close(middle.direction, Turntable(azimuth: .pi, elevation: 0.3).direction))
    }
}

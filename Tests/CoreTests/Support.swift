// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import simd

@testable import DimensionalCore

extension Feature.Box {
    /// A new box that reaches from the origin, where a new one is about
    /// it: for the tests that say where a box's faces are from its corner.
    static var cornered: Feature.Box {
        var box = Feature.Box()
        box.corner = .identity
        return box
    }
}

func isClose(_ a: SIMD3<Float>, _ b: SIMD3<Float>, tolerance: Float = 1e-5) -> Bool {
    simd_length(a - b) <= tolerance
}

func isClose(_ a: SIMD2<Double>, _ b: SIMD2<Double>, tolerance: Double = 1e-5) -> Bool {
    simd_length(a - b) <= tolerance
}

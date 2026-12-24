// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// What is measured or laid out where a solid was built, taken to where its
// part stands: see `DocumentContents.frames`.

extension SolidInfo {
    /// The same solid where `frame` puts it. Its box is the box about the
    /// one it had, which for a solid that was turned is roomier than its
    /// own.
    func placed(by frame: Placement) -> SolidInfo {
        var placed = self
        // Its center is told where this puts it, once it is measured.
        placed.frame = self.frame.map(frame.then) ?? frame
        var low = SIMD3<Double>(repeating: .greatestFiniteMagnitude), high = -low
        for corner in 0..<8 {
            let point = frame.place(SIMD3(
                corner & 1 == 0 ? min.x : max.x, corner & 2 == 0 ? min.y : max.y, corner & 4 == 0 ? min.z : max.z
            ))
            low = simd_min(low, point)
            high = simd_max(high, point)
        }
        placed.min = low
        placed.max = high
        return placed
    }
}

extension DecalFrame {
    /// The frame of the same face of a solid that `frame` has placed.
    func placed(by frame: Placement) -> DecalFrame {
        var placed = self
        placed.origin = frame.place(origin)
        placed.x = frame.rotation.act(x)
        placed.y = frame.rotation.act(y)
        placed.normal = frame.rotation.act(normal)
        return placed
    }
}

extension Placement {
    /// The same placement as a matrix, for what draws it.
    public var matrix: simd_float4x4 {
        let turn = simd_float3x3(simd_quatf(vector: SIMD4<Float>(rotation.vector)))
        return simd_float4x4(columns: (
            SIMD4(turn.columns.0, 0), SIMD4(turn.columns.1, 0), SIMD4(turn.columns.2, 0),
            SIMD4(SIMD3<Float>(position), 1)
        ))
    }

    /// Whether it turns the axes onto one another: by quarter turns, or
    /// not at all. A box along the axes is then still one.
    var isSquare: Bool {
        [xAxis, yAxis, zAxis].allSatisfy { axis in
            (0..<3).contains { abs(abs(axis[$0]) - 1) < 1e-12 }
        }
    }
}

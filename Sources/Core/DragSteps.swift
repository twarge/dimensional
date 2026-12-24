// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// How big the steps of a handle's drag are, as chosen where the handles
/// are (the app's Drag Steps): the size that suits the view, a size given,
/// or none.
public enum StepSize: Equatable, Sendable {
    case automatic
    case off
    case every(Double)

    /// As a setting keeps it: zero for the size that suits the view, less
    /// than zero for none, and otherwise the size.
    public init(stored: Double) {
        self = stored > 0 ? .every(stored) : stored < 0 ? .off : .automatic
    }

    public var stored: Double {
        switch self {
        case .automatic: 0
        case .off: -1
        case let .every(size): size > 0 ? size : 0
        }
    }

    /// The step it comes to where the one that suits the view is
    /// `automatic`: nil for none.
    public func size(automatic: Double) -> Double? {
        switch self {
        case .automatic: automatic
        case .off: nil
        case let .every(size): size > 0 ? size : automatic
        }
    }
}

/// The round numbers a drag goes by: the steps a handle stops on, and the
/// marks among them that the hand is told of (the app's `Haptics`).
///
/// Both are a matter of the view: a millimeter that is forty points wide
/// on screen is a mark worth stopping on, and one that is a tenth of a
/// point is not.
public enum DragSteps {
    /// One, five, ten: each a whole number of the one before it, so a
    /// mark is always on a step.
    private static let rounds: [Double] = [0.01, 0.05, 0.1, 0.5, 1, 5, 10, 50, 100, 500]

    /// The roundest size that is not under `points` on a screen where a
    /// point is `unitsPerPoint` of the model.
    public static func round(unitsPerPoint: Double, points: Double) -> Double {
        rounds.first { $0 >= unitsPerPoint * points } ?? 1000
    }

    /// The step a slide stops on: the roundest that is not under a few
    /// points.
    public static func step(unitsPerPoint: Double) -> Double {
        round(unitsPerPoint: unitsPerPoint, points: 4)
    }

    /// How far apart the marks that are felt are: the roundest that leaves
    /// room between one and the next for the sizes that are on neither.
    public static func mark(unitsPerPoint: Double) -> Double {
        round(unitsPerPoint: unitsPerPoint, points: 20)
    }

    /// The turn a turning handle stops on where none has been chosen, in
    /// degrees.
    public static let turn = 5.0

    /// A slide or a turn brought to a whole number of `step`s from zero,
    /// which is where the drag began; as it is where there is no step.
    public static func stepped(_ value: Double, by step: Double?) -> Double {
        guard let step, step > 0 else { return value }
        return (value / step).rounded() * step + 0
    }

    /// A slide brought to whole steps along each of `axes`, which are of
    /// unit length and square to one another: the ones the handle slides
    /// on. `free` is what the snaps in force leave it to slide in, where
    /// there are any: what a snap has fixed is the snap's, and only an axis
    /// that is still free is stepped along.
    public static func stepped(
        _ slide: SIMD3<Double>, along axes: [SIMD3<Double>], by step: Double?, free: [SIMD3<Double>]? = nil
    ) -> SIMD3<Double> {
        guard let step, step > 0 else { return slide }
        var stepped = slide
        for axis in axes {
            if let free {
                // What of the axis the free directions do not hold.
                let held = free.reduce(axis) { $0 - $1 * simd_dot(axis, $1) }
                guard simd_length(held) < 1e-6 else { continue }
            }
            let along = simd_dot(slide, axis)
            stepped += axis * (self.stepped(along, by: step) - along)
        }
        return stepped
    }

    /// Whether a size that was `before` and is now `after` has come onto a
    /// mark, every `mark` from zero, that it was not on already.
    public static func landed(from before: Double, to after: Double, on mark: Double) -> Bool {
        guard mark > 0 else { return false }
        let at = (after / mark).rounded() * mark
        return abs(after - at) < mark * 1e-6 && abs(before - at) >= mark * 1e-6
    }

    /// A size an arrow has been pulled to, as it comes out.
    ///
    /// It is caught by the mark it is near, from within a few points of
    /// it, and held a little further than it took to catch it, so that it
    /// does not flicker at the edge; anywhere else it is brought to a whole
    /// number of `fine`, so that the numbers that come out are ones to
    /// read. The marks are never closer than ten of `fine`: whole
    /// millimeters, where sizes come out in tenths. `current` is the size
    /// as it stands, which says whether a mark holds it already; `landed`
    /// is whether this brought it onto one.
    public static func caught(
        _ raw: Double, from current: Double, unitsPerPoint: Double, fine: Double
    ) -> (value: Double, landed: Bool) {
        let mark = max(self.mark(unitsPerPoint: unitsPerPoint), fine * 10)
        let at = (raw / mark).rounded() * mark
        let isHeld = abs(current - at) < fine / 2
        let reach = max(unitsPerPoint * (isHeld ? 6 : 4), fine / 2)
        guard abs(raw - at) <= reach else {
            let per = (1 / fine).rounded()
            // Zero comes out as zero, not as less than nothing.
            return ((raw * per).rounded() / per + 0, false)
        }
        return (at + 0, !isHeld)
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// A B-spline curve said by its poles, as FreeCAD and OpenCascade say one:
/// a degree, the poles with a weight each, and the distinct knots with how
/// many times each counts. Unequal weights make it rational.
///
/// An open one's knots count `poles + degree + 1` in all; one that counts
/// `degree + 1` at each end (clamped) starts on its first pole and ends on
/// its last. A periodic one lists each pole once and its knots over one
/// period, the first and the last a period apart and counting the same,
/// the counts but the last adding up to the number of poles.
///
/// The kernel (Kernel/src/sketch/bspline.rs) reads it the same way; the
/// points here are for drawing it and finding the nearest point on it.
public struct SketchBSpline: Hashable, Sendable, Codable {
    public var degree: Int
    public var poles: [SIMD2<Double>]
    /// One for each pole.
    public var weights: [Double]
    /// Distinct, rising.
    public var knots: [Double]
    /// How many times each knot counts.
    public var multiplicities: [Int]
    public var isPeriodic: Bool

    public init(
        degree: Int, poles: [SIMD2<Double>], weights: [Double]? = nil, knots: [Double], multiplicities: [Int],
        periodic: Bool = false
    ) {
        self.degree = degree
        self.poles = poles
        self.weights = weights ?? Array(repeating: 1, count: poles.count)
        self.knots = knots
        self.multiplicities = multiplicities
        self.isPeriodic = periodic
    }

    /// The knots a curve over `poles` takes when none are given: evenly
    /// spaced a unit apart, an open one clamped to its first and last pole.
    public static func uniformKnots(poles: Int, degree: Int, periodic: Bool) -> (knots: [Double], multiplicities: [Int]) {
        if periodic {
            return ((0...poles).map(Double.init), Array(repeating: 1, count: poles + 1))
        }
        let spans = max(1, poles - degree)
        var multiplicities = Array(repeating: 1, count: spans + 1)
        multiplicities[0] = degree + 1
        multiplicities[spans] = degree + 1
        return ((0...spans).map(Double.init), multiplicities)
    }

    /// The curve on `poles` with evenly spaced knots (see `uniformKnots`).
    public static func uniform(
        poles: [SIMD2<Double>], degree: Int = 3, weights: [Double]? = nil, periodic: Bool = false
    ) -> SketchBSpline {
        let (knots, multiplicities) = uniformKnots(poles: poles.count, degree: degree, periodic: periodic)
        return SketchBSpline(
            degree: degree, poles: poles, weights: weights, knots: knots, multiplicities: multiplicities,
            periodic: periodic
        )
    }

    /// Whether its knots are the ones `uniform` would give it.
    public var hasUniformKnots: Bool {
        let (knots, multiplicities) = Self.uniformKnots(poles: poles.count, degree: degree, periodic: isPeriodic)
        return knots == self.knots && multiplicities == self.multiplicities
    }

    public var isRational: Bool {
        guard let first = weights.first else { return false }
        return weights.contains { abs($0 - first) > 1e-12 * first }
    }

    /// An open curve that starts on its first pole and ends on its last.
    public var isClamped: Bool {
        !isPeriodic && multiplicities.first == degree + 1 && multiplicities.last == degree + 1
    }

    /// What makes it something OpenCascade would not take, or nil.
    public var problem: String? {
        let (p, n, m) = (degree, poles.count, knots.count)
        if p < 1 { return "A B-spline's degree is at least 1." }
        if n <= p { return "A B-spline of degree \(p) needs more than \(p) poles." }
        if weights.count != n { return "A B-spline needs a weight for each pole." }
        if weights.contains(where: { !($0 > 0 && $0.isFinite) }) { return "A B-spline's weights are above 0." }
        if m < 2 || multiplicities.count != m {
            return "A B-spline has two knots or more, and a multiplicity for each."
        }
        if zip(knots, knots.dropFirst()).contains(where: { $1 <= $0 }) { return "A B-spline's knots rise." }
        if multiplicities.contains(where: { $0 < 1 }) { return "A B-spline's knots each count once or more." }
        if isPeriodic {
            if multiplicities[0] != multiplicities[m - 1] {
                return "A periodic B-spline's first and last knots count the same."
            }
            if multiplicities.contains(where: { $0 > p }) {
                return "A periodic B-spline's knots count \(p) times at most."
            }
            if multiplicities.dropLast().reduce(0, +) != n {
                return "A periodic B-spline's knots, but the last, count once for each pole."
            }
        } else {
            if multiplicities.contains(where: { $0 > p + 1 }) || multiplicities.dropFirst().dropLast().contains(where: { $0 > p }) {
                return "A B-spline's knots count \(p + 1) times at most, and inner knots \(p)."
            }
            if multiplicities.reduce(0, +) != n + p + 1 {
                return "A B-spline of \(n) poles and degree \(p) has knots counting \(n + p + 1) in all."
            }
        }
        return nil
    }

    // MARK: Evaluating

    /// Its knots written out one by one, with its poles and weights, as
    /// the textbooks evaluate it; a periodic one unrolled by `degree` poles
    /// and a period of knots (see `flat` in Kernel/src/sketch/bspline.rs,
    /// which says why the knots fall where they do).
    private var flat: (knots: [Double], poles: [SIMD2<Double>], weights: [Double]) {
        let (p, n, m) = (degree, poles.count, knots.count)
        func repeated(_ count: Int) -> [Double] {
            zip(knots.prefix(count), multiplicities).flatMap { Array(repeating: $0, count: $1) }
        }
        guard isPeriodic else { return (repeated(m), poles, weights) }
        let period = knots[m - 1] - knots[0]
        let one = repeated(m - 1)
        func at(_ j: Int) -> Double {
            let (turns, place) = (j >= 0 ? j / n : -((-j + n - 1) / n), ((j % n) + n) % n)
            return one[place] + Double(turns) * period
        }
        let shift = multiplicities[0] - 1 - p
        return (
            (0...(n + 2 * p)).map { at($0 + shift) },
            (0..<(n + p)).map { poles[$0 % n] },
            (0..<(n + p)).map { weights[$0 % n] }
        )
    }

    /// The parameter's range over the curve.
    public var domain: ClosedRange<Double> {
        guard problem == nil else { return 0...1 }
        let flat = flat
        return flat.knots[degree]...flat.knots[flat.poles.count]
    }

    /// The point at `t`, by de Boor's steps on the weighted poles.
    public func point(at t: Double) -> SIMD2<Double> {
        guard problem == nil else { return poles.first ?? .zero }
        let flat = flat
        return Self.point(at: t, degree: degree, flat.knots, flat.poles, flat.weights)
    }

    private static func point(
        at t: Double, degree p: Int, _ u: [Double], _ poles: [SIMD2<Double>], _ weights: [Double]
    ) -> SIMD2<Double> {
        let n = poles.count
        var k = p
        while k + 1 < n, u[k + 1] <= t { k += 1 }
        var d: [SIMD3<Double>] = (0...p).map { j in
            let (q, w) = (poles[k - p + j], weights[k - p + j])
            return SIMD3(q.x * w, q.y * w, w)
        }
        if p > 0 {
            for r in 1...p {
                for j in stride(from: p, through: r, by: -1) {
                    let i = k - p + j
                    let width = u[i + p + 1 - r] - u[i]
                    let a = width == 0 ? 0 : (t - u[i]) / width
                    d[j] = d[j - 1] * (1 - a) + d[j] * a
                }
            }
        }
        return SIMD2(d[p].x, d[p].y) / d[p].z
    }

    public var start: SIMD2<Double> { point(at: domain.lowerBound) }
    public var end: SIMD2<Double> { point(at: domain.upperBound) }

    /// Whether it comes back to where it began.
    public var isClosed: Bool {
        isPeriodic || simd_distance(start, end) < 1e-9 * max(1, simd_length(start))
    }

    /// Points along it, `perSpan` to each knot span, close enough together
    /// to draw.
    public func polyline(perSpan: Int = 24) -> [SIMD2<Double>] {
        guard problem == nil else { return poles }
        let flat = flat
        let range = domain
        var cuts = [range.lowerBound]
        cuts += flat.knots.filter { $0 > range.lowerBound && $0 < range.upperBound }
        cuts.append(range.upperBound)
        var out = [SIMD2<Double>]()
        for (a, b) in zip(cuts, cuts.dropFirst()) where b > a {
            for step in 0..<perSpan {
                let t = a + (b - a) * Double(step) / Double(perSpan)
                out.append(Self.point(at: t, degree: degree, flat.knots, flat.poles, flat.weights))
            }
        }
        out.append(Self.point(at: range.upperBound, degree: degree, flat.knots, flat.poles, flat.weights))
        return out
    }

    /// As the kernel and the solver take it, without a name.
    var kernelForm: [String: Any] {
        var form: [String: Any] = [
            "degree": degree, "poles": poles.map(\.array), "knots": knots, "mults": multiplicities,
            "periodic": isPeriodic,
        ]
        if isRational { form["weights"] = weights }
        return form
    }
}

extension [SketchConstraint] {
    /// The poles of the B-spline at `position` that a pole circle holds, as
    /// FreeCAD ties them (see "BSplineControlPoint"): those move with their
    /// circle's center, not by hand.
    public func tiedPoles(of position: Int) -> Set<Int> {
        Set(compactMap { constraint in
            guard constraint.type == "BSplineControlPoint", constraint.elements.count == 2,
                  constraint.elements[1].geometry == position else { return nil }
            return Int(exactly: constraint.value.rounded())
        })
    }
}

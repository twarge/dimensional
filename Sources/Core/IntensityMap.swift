// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// How bright the light on a detector is from place to place, estimated from
/// where the rays crossed it, and how wide the beam is.
///
/// Each ray's light is spread over a small Gaussian, as wide each way as
/// Scott's rule has it: wider where the spot is wider, and narrower the more
/// rays there are. A spot long one way and short the other is so smoothed
/// little across it. The cuts are worked out each at its own scale and not
/// read off the picture, whose squares may be coarser than the beam is thin.
public struct IntensityMap: Sendable, Equatable {
    /// The light along a line across the detector through the beam's middle.
    public struct Cut: Sendable, Equatable {
        /// Where the first sample is from the middle, and how far apart they are.
        public var start: Double
        public var step: Double
        /// The light at each, as a share of the brightest there is.
        public var values: [Double]
        /// Four times the standard deviation of the light (D4σ), of the rays
        /// themselves with no smoothing: what ISO 11146 calls the width.
        public var fourSigma: Double

        /// How wide the cut is at `share` of its own highest, between the
        /// furthest places either side that are as bright.
        public func width(at share: Double) -> Double {
            guard let top = values.max(), top > 0 else { return 0 }
            let level = top * share
            guard let first = values.firstIndex(where: { $0 >= level }),
                  let last = values.lastIndex(where: { $0 >= level }) else { return 0 }
            func between(_ inside: Int, _ outside: Int) -> Double {
                guard values.indices.contains(outside) else { return Double(inside) }
                let part = (values[inside] - level) / max(values[inside] - values[outside], .leastNormalMagnitude)
                return Double(inside) + part * Double(outside - inside)
            }
            return (between(last, last + 1) - between(first, first - 1)) * step
        }

        /// The full width at half the maximum.
        public var halfMaximum: Double { width(at: 0.5) }
        /// The full width at 1/e² of the maximum.
        public var thirteenPercent: Double { width(at: exp(-2)) }

        /// The Gaussian of the same `fourSigma`, as high as the cut, at
        /// `place` from the middle: what the beam is set against.
        public func gaussian(at place: Double) -> Double {
            guard fourSigma > 0 else { return 0 }
            let x = place / (fourSigma / 4)
            return (values.max() ?? 0) * exp(-x * x / 2)
        }
    }

    /// How many squares the map has each way, an odd number, the middle one
    /// on the beam's middle.
    public static let cells = 161

    /// The middle of the light, along the detector's width and height.
    public var center: SIMD2<Double>
    /// How far the map reaches from the middle each way.
    public var reach: Double
    /// How bright each square is, 1 the brightest: along the width, from the
    /// lowest row up.
    public var values: [Float]
    public var acrossWidth: Cut
    public var acrossHeight: Cut
    /// The standard deviation of what each ray is spread over, each way.
    public var smoothing: SIMD2<Double>
    /// The brightest place, as a share of all the light sent in a square
    /// millimeter: W/mm² for each watt.
    public var peak: Double

    /// The fewest rays there is a picture to be made from.
    public static let fewest = 20

    /// Of a spot whose rays are all one image's; nil of too few of them.
    /// `scale` smooths more or less than is worked out.
    public init?(_ spot: SpotDiagram, scale: Double = 1) {
        let points = spot.points.filter { $0.weight > 0 }
        guard points.count >= Self.fewest else { return nil }
        let total = points.reduce(0) { $0 + $1.weight }
        let center = points.reduce(SIMD2<Double>.zero) { $0 + $1.position * $1.weight } / total
        let variance = points.reduce(SIMD2<Double>.zero) { sum, point in
            let off = point.position - center
            return sum + off * off * point.weight
        } / total
        let deviation = SIMD2(variance.x.squareRoot(), variance.y.squareRoot())

        /// How far off the middle holds `share` of the light, along `axis`,
        /// and how wide the half of it nearest the middle one is.
        func spans(_ axis: Int) -> (far: Double, half: Double) {
            let sorted = points.map { (at: $0.position[axis], weight: $0.weight) }.sorted { $0.at < $1.at }
            func place(_ share: Double) -> Double {
                var held = 0.0
                for one in sorted {
                    held += one.weight
                    if held >= share * total { return one.at }
                }
                return sorted.last!.at
            }
            return (max(place(0.995) - center[axis], center[axis] - place(0.005)), place(0.75) - place(0.25))
        }
        let across = [spans(0), spans(1)]
        // Scott's rule in two dimensions, for as many rays as would be as
        // telling were they all as bright, and by the middle half of the
        // light where a few stray rays make the deviation wide.
        let squares = points.reduce(0) { $0 + $1.weight * $1.weight }
        let rule = pow(total * total / squares, -1.0 / 6) * max(scale, 1e-3)
        var smoothing = SIMD2<Double>.zero
        for axis in 0..<2 {
            let middle = across[axis].half / 1.349
            smoothing[axis] = rule * (middle > deviation[axis] * 1e-3 ? min(middle, deviation[axis]) : deviation[axis])
        }
        // Light with no width one way is given some, less than can be seen:
        // a thousandth of the other way, and not under a nanometer.
        let least = max(smoothing.max() * 1e-3, 1e-6)
        smoothing = simd_max(smoothing, SIMD2(repeating: least))
        let reaches = [0, 1].map { across[$0].far * 1.15 + 3 * smoothing[$0] }

        self.center = center
        self.smoothing = smoothing
        self.reach = reaches.max()!

        // The picture: each ray shared among the four squares about it, and
        // then the squares spread each way in turn.
        let cells = Self.cells, middle = Double(cells / 2)
        let side = reach / (middle + 0.5)
        var field = [Double](repeating: 0, count: cells * cells)
        for point in points {
            let at = (point.position - center) / side + middle
            let low = SIMD2(at.x.rounded(.down), at.y.rounded(.down))
            guard low.x >= 0, low.y >= 0, low.x < Double(cells - 1), low.y < Double(cells - 1) else { continue }
            let part = at - low, index = Int(low.y) * cells + Int(low.x)
            field[index] += point.weight * (1 - part.x) * (1 - part.y)
            field[index + 1] += point.weight * part.x * (1 - part.y)
            field[index + cells] += point.weight * (1 - part.x) * part.y
            field[index + cells + 1] += point.weight * part.x * part.y
        }
        let drawn = simd_max(smoothing / side, SIMD2(repeating: 0.7))
        for row in 0..<cells {
            let line = Self.spread(Array(field[row * cells..<(row + 1) * cells]), by: drawn.x)
            field.replaceSubrange(row * cells..<(row + 1) * cells, with: line)
        }
        for column in 0..<cells {
            let line = Self.spread((0..<cells).map { field[$0 * cells + column] }, by: drawn.y)
            for row in 0..<cells { field[row * cells + column] = line[row] }
        }
        let brightest = field.max() ?? 0
        guard brightest > 0 else { return nil }
        values = field.map { Float($0 / brightest) }

        // The cuts: what of each ray's spread light is on the line, shared
        // out along it and spread along it.
        func cut(_ axis: Int) -> Cut {
            let samples = 241, half = Double(samples / 2)
            let other = 1 - axis, step = reaches[axis] / half
            var line = [Double](repeating: 0, count: samples)
            for point in points {
                let off = (point.position - center)
                let from = off[other] / smoothing[other]
                guard abs(from) < 6 else { continue }
                let at = off[axis] / step + half, low = at.rounded(.down)
                guard low >= 0, low < Double(samples - 1) else { continue }
                let light = point.weight * exp(-from * from / 2) / (smoothing[other] * (2 * Double.pi).squareRoot())
                line[Int(low)] += light * (1 - (at - low))
                line[Int(low) + 1] += light * (at - low)
            }
            line = Self.spread(line, by: smoothing[axis] / step).map { $0 / step / total }
            return Cut(start: -reaches[axis], step: step, values: line, fourSigma: 4 * deviation[axis])
        }
        var (width, height) = (cut(0), cut(1))
        let density = max(brightest / total / (side * side), width.values.max()!, height.values.max()!)
        width.values = width.values.map { $0 / density }
        height.values = height.values.map { $0 / density }
        (acrossWidth, acrossHeight) = (width, height)
        peak = density * spot.throughput
    }

    /// `line` with each of its samples spread over a Gaussian of `deviation`
    /// samples.
    private static func spread(_ line: [Double], by deviation: Double) -> [Double] {
        let far = min(Int((deviation * 4).rounded(.up)), line.count)
        var kernel = (-far...far).map { exp(-Double($0 * $0) / (2 * deviation * deviation)) }
        let sum = kernel.reduce(0, +)
        for index in kernel.indices { kernel[index] /= sum }
        var out = [Double](repeating: 0, count: line.count)
        for (index, light) in line.enumerated() where light != 0 {
            for at in max(index - far, 0)...min(index + far, line.count - 1) { out[at] += light * kernel[at - index + far] }
        }
        return out
    }

    /// The colors intensity is drawn in, darkest first and evenly spread:
    /// each lighter than the one before, so that brighter light always looks
    /// brighter (matplotlib's inferno).
    public static let ramp: [SIMD3<Float>] = [
        0x000004, 0x1B0C42, 0x4B0C6B, 0x781C6D, 0xA52C60, 0xCF4446, 0xED6925, 0xFB9A06, 0xF7D03C, 0xFCFFA4,
    ].map { (hex: Int) in SIMD3(Float(hex >> 16 & 255), Float(hex >> 8 & 255), Float(hex & 255)) / 255 }

    /// The color of a share of the brightest.
    public static func color(_ share: Float) -> SIMD3<Float> {
        let along = min(max(share, 0), 1) * Float(ramp.count - 1)
        let low = min(Int(along), ramp.count - 2)
        return simd_mix(ramp[low], ramp[low + 1], SIMD3(repeating: along - Float(low)))
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// Light followed through the model, from its light sources to wherever each
/// ray ends: on the detector, on a part that stops it, or out of the model.
///
/// What each part is to light is read from what it is made of and how its
/// faces are finished. A part of a material that passes light — glass,
/// fused silica, quartz, silicon — bends it by that material's index at the
/// source's wavelength. A face with a mirror or high-reflection coating, or
/// a polished face of a metal, turns it back. Everything else stops it, which
/// is how a mount that clips a beam is found. The kernel follows the rays
/// against the solids' exact surfaces (`Kernel/src/optics.rs`).
public struct OpticalAnalysis: Sendable {
    public enum End: String, Decodable, Sendable {
        case detector, stopped, escaped, lost
    }

    public struct Ray: Sendable {
        /// The light source it left.
        public var source: UUID
        public var path: [SIMD3<Double>]
        public var end: End
        /// The share of its light left at its end.
        public var weight: Double
        /// Where it crossed the detector, along the detector's width and height.
        public var at: SIMD2<Double>?
        public var direction: SIMD3<Double>
        /// Each stretch of its path times the index it ran through.
        public var opticalLength: Double
        /// In nanometers.
        public var wavelength: Double = 587.6
    }

    public var rays: [Ray] = []
    /// What first-order (paraxial) optics says of each source and the
    /// lenses on its axis.
    public var firstOrder: [FirstOrder] = []
    /// Where the detector was when the rays were caught: where it is
    /// placed, or where it moved itself to if it follows focus.
    public var detectorPlacement: Placement?
    /// How far a detector that follows focus moved itself, along the way it
    /// faces, from where it is placed.
    public var focusMove: Double?
    /// The detector the rays were caught on, if the document has one.
    public var detector: UUID?
    /// What arrived on the detector.
    public var spot: SpotDiagram?
    /// Why nothing was traced, when a document with a light source could not be.
    public var problem: String?

    public func count(_ end: End) -> Int { rays.count { $0.end == end } }

    /// First-order optics for one source and the lenses on its axis.
    public struct FirstOrder: Sendable {
        public var source: UUID
        /// The wavelength these are at: the source's first.
        public var wavelength: Double
        /// How many lenses are on the source's axis, ahead of it.
        public var lenses: Int
        /// Of the lenses together.
        public var focalLength: Double?
        /// From the last lens's back vertex to the focus of light from far away.
        public var backFocalDistance: Double?
        /// From a point source to the first lens's front vertex; nil for a beam.
        public var objectDistance: Double?
        /// From the last lens's back vertex to the image; nil when it is at
        /// infinity. For a beam, the back focal distance.
        public var imageDistance: Double?
        /// Where the image is.
        public var image: SIMD3<Double>?
        /// How large the image is to the object, negative when it is upside
        /// down; nil for a beam.
        public var magnification: Double?
        /// The image distance at each of the source's wavelengths: how far
        /// apart the colors come to focus.
        public var colors: [(wavelength: Double, imageDistance: Double)] = []
    }
}

/// Where rays crossed a detector: the picture an optical system is judged by.
public struct SpotDiagram: Sendable, Equatable {
    public struct Point: Sendable, Equatable {
        /// Where it crossed, along the detector's width and height.
        public var position: SIMD2<Double>
        /// How far it moves across the detector for each unit the detector
        /// moves along the way it faces.
        public var slope: SIMD2<Double>
        public var weight: Double
        public var source: UUID
        /// In nanometers.
        public var wavelength: Double = 587.6
    }

    public var points: [Point]
    /// How many rays set out, arrived or not.
    public var launched: Int

    public init(points: [Point], launched: Int) {
        self.points = points
        self.launched = launched
    }

    private var total: Double { points.reduce(0) { $0 + $1.weight } }

    /// The middle of the light that arrived.
    public var centroid: SIMD2<Double> {
        let total = total
        guard total > 0 else { return .zero }
        return points.reduce(SIMD2<Double>.zero) { $0 + $1.position * $1.weight } / total
    }

    /// The root-mean-square distance of the light from its middle.
    public var rmsRadius: Double {
        let total = total, center = centroid
        guard total > 0 else { return 0 }
        return (points.reduce(0) { $0 + simd_length_squared($1.position - center) * $1.weight } / total).squareRoot()
    }

    /// How far the furthest ray is from the middle.
    public var geometricRadius: Double {
        let center = centroid
        return points.reduce(0) { max($0, simd_length($1.position - center)) }
    }

    /// The share of the light sent that arrived: what was not clipped on the
    /// way and not lost to reflection at each surface.
    public var throughput: Double { launched > 0 ? total / Double(launched) : 0 }

    /// The radius about the middle that holds `fraction` of the light that arrived.
    public func encircled(_ fraction: Double) -> Double {
        let total = total, center = centroid
        guard total > 0 else { return 0 }
        var held = 0.0
        for point in points.sorted(by: { simd_length_squared($0.position - center) < simd_length_squared($1.position - center) }) {
            held += point.weight
            if held >= fraction * total - 1e-12 { return simd_length(point.position - center) }
        }
        return geometricRadius
    }

    /// The spot with the detector moved `distance` along the way it faces:
    /// each ray carried on, or back, in a straight line.
    public func shifted(by distance: Double) -> SpotDiagram {
        var moved = self
        for index in moved.points.indices { moved.points[index].position += moved.points[index].slope * distance }
        return moved
    }

    /// The wavelengths that arrived, shortest first.
    public var wavelengths: [Double] { Array(Set(points.map(\.wavelength))).sorted() }

    /// Only the light of one wavelength.
    public func only(_ wavelength: Double) -> SpotDiagram {
        var only = self
        only.points = points.filter { $0.wavelength == wavelength }
        return only
    }

    /// About `most` of its rays, from all over it, where it has more: as
    /// many as a drawing of it shows.
    public func thinned(to most: Int) -> SpotDiagram {
        guard points.count > most else { return self }
        var few = self
        few.points = points.indices.filter { Feature.LightSource.isDrawn($0, of: points.count, most: most) }.map { points[$0] }
        return few
    }

    /// The RMS distance of the light from the middle of its own source's
    /// spot: the RMS radius when there is one source, and with several, how
    /// sharp each image is, leaving out how far apart they are.
    public var spread: Double {
        var sum = 0.0, total = 0.0
        for (_, points) in Dictionary(grouping: points, by: \.source) {
            let own = SpotDiagram(points: points, launched: 0)
            let weight = points.reduce(0) { $0 + $1.weight }
            sum += own.rmsRadius * own.rmsRadius * weight
            total += weight
        }
        return total > 0 ? (sum / total).squareRoot() : 0
    }

    /// How far to move the detector for the sharpest spot, and how sharp
    /// (`spread`) it is there. Each source's squared spread is a parabola
    /// in the distance, so their sum is too and this is its lowest point,
    /// not a search.
    public var bestFocus: (shift: Double, rmsRadius: Double) {
        guard total > 0 else { return (0, 0) }
        var cross = 0.0, spread = 0.0
        for (_, points) in Dictionary(grouping: points, by: \.source) {
            let weight = points.reduce(0) { $0 + $1.weight }
            guard weight > 0 else { continue }
            let center = points.reduce(SIMD2<Double>.zero) { $0 + $1.position * $1.weight } / weight
            let drift = points.reduce(SIMD2<Double>.zero) { $0 + $1.slope * $1.weight } / weight
            for point in points {
                cross += simd_dot(point.position - center, point.slope - drift) * point.weight
                spread += simd_length_squared(point.slope - drift) * point.weight
            }
        }
        guard spread > 1e-18 else { return (0, self.spread) }
        let shift = -cross / spread
        return (shift, shifted(by: shift).spread)
    }
}

extension Feature.LightSource {
    /// The rays it sends, at least `rays` of them, each carrying as much of
    /// its light as any other, and the same ones every time.
    public func emitted() -> [(origin: SIMD3<Double>, direction: SIMD3<Double>)] {
        shape == .bar ? barRays() : roundRays()
    }

    /// A point's rays or a beam's. In a regular pattern one goes down the
    /// middle with rings of six, twelve, eighteen… about it, as many rings
    /// as it takes. In an even one they wind out from the middle, each a
    /// golden angle on from the last.
    private func roundRays() -> [(origin: SIMD3<Double>, direction: SIMD3<Double>)] {
        var out = [(origin: SIMD3<Double>, direction: SIMD3<Double>)]()
        /// One ray, `share` of the way from the middle to the edge.
        func send(_ share: Double, _ around: Double) {
            if shape == .point {
                let lean = halfAngle * .pi / 180 * share
                let direction = SIMD3(sin(lean) * cos(around), sin(lean) * sin(around), cos(lean))
                out.append((placement.position, placement.rotation.act(direction)))
            } else {
                let offset = SIMD3(radius * share * cos(around), radius * share * sin(around), 0)
                out.append((placement.place(offset), placement.zAxis))
            }
        }
        let count = max(rays, 1)
        switch pattern {
        case .regular:
            var rings = 0
            while 1 + 3 * rings * (rings + 1) < count { rings += 1 }
            send(0, 0)
            for ring in stride(from: 1, through: rings, by: 1) {
                for step in 0..<(6 * ring) {
                    send(Double(ring) / Double(rings), 2 * .pi * Double(step) / Double(6 * ring))
                }
            }
        case .even:
            let golden = Double.pi * (3 - 5.0.squareRoot())
            for index in 0..<count { send(((Double(index) + 0.5) / Double(count)).squareRoot(), golden * Double(index)) }
        case .random:
            var chance = Chance(seed: seed)
            for _ in 0..<count { send(chance.next().squareRoot(), 2 * .pi * chance.next()) }
        }
        return out
    }

    /// Numbers by chance from 0 to 1, neither of them included, the same
    /// ones for the same seed on any machine (SplitMix64).
    private struct Chance {
        var state: UInt64

        init(seed: Int) { state = UInt64(bitPattern: Int64(seed)) }

        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var bits = state
            bits = (bits ^ (bits >> 30)) &* 0xBF58_476D_1CE4_E5B9
            bits = (bits ^ (bits >> 27)) &* 0x94D0_49BB_1331_11EB
            bits ^= bits >> 31
            return (Double(bits >> 12) + 0.5) / 4_503_599_627_370_496
        }
    }

    /// Whether the thing at `index`, of `count`, is one of about `most` that
    /// are drawn of them: spread through the whole, and not every so many,
    /// which would take one side of a pattern and leave the other.
    static func isDrawn(_ index: Int, of count: Int, most: Int) -> Bool {
        count <= most || (Double(index) * 0.618033988749895).truncatingRemainder(dividingBy: 1) < Double(most) / Double(count)
    }

    /// The widest far field a bar is given, in degrees.
    public static let widestFarField = 120.0

    /// The nearest to what was typed that each can be.
    public static func slowOrder(_ typed: Double) -> Double { min(max(typed, slowOrders.lowerBound), slowOrders.upperBound) }
    public static func emitters(_ typed: Double) -> Int { Int(min(max(typed.rounded(), 1), Double(mostEmitters))) }

    /// The seed nearest what was typed: a whole number, 1 or more.
    public static func seed(_ typed: Double) -> Int { Int(min(max(typed.rounded(), 1), 1_000_000_000)) }

    /// `angle` as near as a bar's far field can be to it.
    public static func farField(_ angle: Double) -> Double { min(max(angle, 0), widestFarField) }

    /// How far from its middle light `width` across at half its maximum has
    /// fallen to 1/e²: the half angle a beam's divergence is quoted at. Of a
    /// Gaussian, or with an `order` over 2, of a flatter-topped one.
    public static func halfAngle(ofWidth width: Double, order: Double = singleMode) -> Double {
        width / 2 * pow(2 / log(2.0), 1 / order)
    }

    /// Where along its slow axis a ray starts that is `along` of the way
    /// through all its stripes, from -0.5 to 0.5: as much of the light in each
    /// stripe, and even along it.
    func start(_ along: Double) -> Double {
        guard emitters > 1 else { return along * stripe }
        // Counted out from the middle, where an odd one stands and an even
        // number are half a pitch off it, so that what is even stays so.
        let isOdd = emitters % 2 == 1
        let past = min(abs(along), 0.5) * Double(emitters) + (isOdd ? 0.5 : 0)
        let index = Double(min(Int(past), (emitters - 1) / 2))
        let place = (index + (isOdd ? 0 : 0.5)) * pitch + (past - index - 0.5) * stripe
        return along.sign == .minus ? -place : place
    }

    /// The angles that share out light flatter-topped than a Gaussian,
    /// exp(−ln 2 · |2θ/width|^order): a super-Gaussian.
    struct FlatTop {
        /// How much of the light is within each of evenly spaced angles from
        /// the middle, of all of it.
        private var held: [Double]
        private var step: Double

        /// `width` in radians, the full width at half the maximum. No light
        /// is sent past a right angle.
        init(width: Double, order: Double) {
            let steps = 4096
            let far = min(width / 2 * pow(40 / log(2.0), 1 / order), .pi / 2)
            step = far / Double(steps)
            func light(_ angle: Double) -> Double { exp(-log(2.0) * pow(2 * angle / width, order)) }
            held = [0]
            for index in 0..<steps {
                let at = Double(index) * step
                // Simpson's rule, a step at a time.
                held.append(held[index] + (light(at) + 4 * light(at + step / 2) + light(at + step)) * step / 6)
            }
            let all = held[steps]
            held = held.map { $0 / all }
        }

        /// The angle either side of the middle that holds `share` of it.
        func angle(holding share: Double) -> Double {
            var (low, high) = (0, held.count - 1)
            while high - low > 1 {
                let middle = (low + high) / 2
                if held[middle] <= share { low = middle } else { high = middle }
            }
            let part = held[high] > held[low] ? (share - held[low]) / (held[high] - held[low]) : 0
            return (Double(low) + min(max(part, 0), 1)) * step
        }
    }

    /// A bar's rays: more of them where there is more light, a Gaussian in
    /// angle across its fast axis and as flat-topped as `slowOrder` has it
    /// across its slow one, starting evenly along each of its stripes.
    private func barRays() -> [(origin: SIMD3<Double>, direction: SIMD3<Double>)] {
        // Standard deviations, in radians: half of the 1/e² half angle.
        let fast = Self.halfAngle(ofWidth: fastAngle) / 2 * .pi / 180
        let slow = Self.halfAngle(ofWidth: slowAngle) / 2 * .pi / 180
        // A single mode's by the Gaussian itself, which needs no table.
        let flat = slowOrder > Self.singleMode && slowAngle > 0 ? FlatTop(width: slowAngle * .pi / 180, order: slowOrder) : nil
        func slowOff(_ share: Double) -> Double { flat?.angle(holding: share) ?? Self.angle(holding: share, deviation: slow) }
        func fastOff(_ share: Double) -> Double { Self.angle(holding: share, deviation: fast) }
        let count = max(rays, 1)
        var out = [(origin: SIMD3<Double>, direction: SIMD3<Double>)]()
        /// One ray, by the slope it leaves at across each axis and how far
        /// along the stripes it starts, from -0.5 to 0.5.
        func send(_ up: Double, _ across: Double, _ along: Double) {
            out.append((
                placement.place(SIMD3(0, start(along), 0)), placement.rotation.act(simd_normalize(SIMD3(up, across, 1)))
            ))
        }
        /// The slope that has `share` of the light on the low side of it.
        func slope(_ share: Double, _ angle: (Double) -> Double) -> Double {
            let off = 2 * share - 1
            return (off < 0 ? -1 : 1) * tan(angle(min(abs(off), 1 - 1e-12)))
        }
        // Steps of 1/g and 1/g², where g³ = g + 1, fill a square evenly at
        // any count.
        let g = 1.324717957244746
        switch pattern {
        case .regular:
            // As many columns as rows, or all of them one way where the
            // light has no width the other.
            let columns = fast == 0 && slow > 0 ? 1 : slow == 0 && fast > 0 ? count : Int(Double(count).squareRoot().rounded(.up))
            let rows = (count + columns - 1) / columns
            for row in 0..<rows {
                for column in 0..<columns {
                    // Counted from the middle, so that the ray across from
                    // each starts across from it on the stripe too.
                    let (i, j) = (Double(column) - Double(columns - 1) / 2, Double(row) - Double(rows - 1) / 2)
                    let place = i / g + j / (g * g)
                    send(
                        slope((Double(column) + 0.5) / Double(columns), fastOff), slope((Double(row) + 0.5) / Double(rows), slowOff),
                        place - place.rounded()
                    )
                }
            }
        case .even:
            // In fours that mirror one another across both axes, so that
            // their middle is the source's. The fast angles step evenly
            // through the light, and the rest go by the sequence.
            let fours = (count + 3) / 4
            func fraction(_ index: Int, _ step: Double) -> Double { (0.5 + Double(index) * step).truncatingRemainder(dividingBy: 1) }
            for index in 0..<fours {
                let up = tan(fastOff((Double(index) + 0.5) / Double(fours)))
                let across = tan(slowOff(fraction(index, 1 / g)))
                let along = fraction(index, 1 / (g * g)) - 0.5
                for (over, side) in [(1.0, 1.0), (-1, 1), (1, -1), (-1, -1)] { send(over * up, side * across, side * along) }
            }
        case .random:
            var chance = Chance(seed: seed)
            for _ in 0..<count { send(slope(chance.next(), fastOff), slope(chance.next(), slowOff), chance.next() - 0.5) }
        }
        return out
    }

    /// The angle either side of the middle that holds `share` of a Gaussian
    /// of light whose standard deviation is `deviation`, in radians. What
    /// the Gaussian has past a right angle no source sends, and its light
    /// is shared among the rest.
    static func angle(holding share: Double, deviation: Double) -> Double {
        guard deviation > 0 else { return 0 }
        let held = share * erf(.pi / 2 / (deviation * 2.0.squareRoot()))
        // Winitzki's inverse of the error function, then Newton's method.
        let a = 0.147, l = log(1 - held * held), b = 2 / (.pi * a) + l / 2
        var x = max((b * b - l / a).squareRoot() - b, 0).squareRoot()
        for _ in 0..<4 { x -= (erf(x) - held) / (2 / Double.pi.squareRoot() * exp(-x * x)) }
        return x * deviation * 2.0.squareRoot()
    }

    /// Roughly the color of light of `wavelength` nanometers: what is past
    /// either end of what can be seen is drawn dark red or violet.
    public static func color(of wavelength: Double) -> SIMD3<Float> {
        let stops: [(Double, SIMD3<Float>)] = [
            (380, SIMD3(0.55, 0.2, 0.9)), (440, SIMD3(0.3, 0.3, 1)), (490, SIMD3(0.1, 0.8, 0.95)),
            (530, SIMD3(0.2, 0.9, 0.3)), (580, SIMD3(1, 0.9, 0.2)), (620, SIMD3(1, 0.45, 0.15)),
            (700, SIMD3(0.9, 0.12, 0.12)), (1100, SIMD3(0.6, 0.1, 0.1)),
        ]
        guard let above = stops.firstIndex(where: { $0.0 >= wavelength }) else { return stops[stops.count - 1].1 }
        guard above > 0 else { return stops[0].1 }
        let (low, high) = (stops[above - 1], stops[above])
        return simd_mix(low.1, high.1, SIMD3(repeating: Float((wavelength - low.0) / (high.0 - low.0))))
    }
}

extension PartMaterial {
    /// The refractive index at `wavelength`, in nanometers, for what light
    /// passes: by its Sellmeier equation where there is one, else its one
    /// figure at every wavelength. Nil where it passes none of that color.
    public func refractiveIndex(at wavelength: Double) -> Double? {
        guard let index = self.properties.refractiveIndex else { return nil }
        if let transmits = self.properties.transmits, !transmits.contains(wavelength) { return nil }
        guard let terms = self.properties.sellmeier else { return index }
        return Self.refractiveIndex(terms, at: wavelength)
    }

    static func refractiveIndex(_ sellmeier: [SIMD2<Double>], at wavelength: Double) -> Double? {
        let square = (wavelength / 1000) * (wavelength / 1000)
        let index = (1 + sellmeier.reduce(0) { $0 + $1.x * square / (square - $1.y) }).squareRoot()
        return index.isFinite ? index : nil
    }

    /// The wavelength its lenses are spoken of at, in nanometers: helium's
    /// yellow, or for what passes none of that an infrared line it passes.
    public var designWavelength: Double {
        guard let transmits = self.properties.transmits, !transmits.contains(587.56) else { return 587.56 }
        return [10600, 4000, 1550].first(where: transmits.contains) ?? (transmits.lowerBound + transmits.upperBound) / 2
    }

    /// Its Abbe number: how little its index changes across the visible,
    /// (n_d − 1) / (n_F − n_C). Nil for what does not pass light or has one
    /// index at every wavelength.
    public var abbeNumber: Double? {
        guard self.properties.sellmeier != nil, let d = refractiveIndex(at: 587.56), let f = refractiveIndex(at: 486.13),
              let c = refractiveIndex(at: 656.27) else { return nil }
        return (d - 1) / (f - c)
    }
}

/// One refracting surface met along an axis, for first-order optics.
public struct ParaxialSurface: Sendable, Hashable {
    /// Where it crosses the axis, along it.
    public var z: Double
    /// One over its radius of curvature: 0 flat.
    public var curvature: Double
    /// The index of what is past it.
    public var indexAfter: Double

    public init(z: Double, curvature: Double, indexAfter: Double) {
        self.z = z
        self.curvature = curvature
        self.indexAfter = indexAfter
    }
}

/// First-order optics: rays near the axis and at small angles, where a
/// system of spherical surfaces is exactly a focal length and a pair of
/// principal planes. What the traced rays should come close to, and what
/// their aberrations are measured from.
public enum Paraxial {
    /// Carries a ray at height `y` and slope `u` from `z` through the
    /// surfaces, starting in index `n`; its height and slope past the last,
    /// and where that is.
    public static func trace(
        y: Double, u: Double, from z: Double, through surfaces: [ParaxialSurface], index n: Double
    ) -> (y: Double, u: Double, z: Double) {
        var (y, u, z, n) = (y, u, z, n)
        for surface in surfaces {
            y += u * (surface.z - z)
            z = surface.z
            // n′u′ = nu − y c (n′ − n)
            u = (n * u - y * surface.curvature * (surface.indexAfter - n)) / surface.indexAfter
            n = surface.indexAfter
        }
        return (y, u, z)
    }

    /// The effective focal length: from the rear principal plane to the
    /// focus of light from far away. Nil when the surfaces do not focus.
    public static func focalLength(_ surfaces: [ParaxialSurface], outside n: Double = 1) -> Double? {
        guard let first = surfaces.first else { return nil }
        let out = trace(y: 1, u: 0, from: first.z, through: surfaces, index: n)
        guard abs(out.u) > 1e-15 else { return nil }
        return -1 / out.u
    }

    /// Where the image of a point on the axis at `object` is, along the
    /// axis, and how large it is to the object; for light from far away
    /// (`object` nil), the back focus. Nil when the image is at infinity.
    public static func image(
        of object: Double?, through surfaces: [ParaxialSurface], outside n: Double = 1
    ) -> (z: Double, magnification: Double?)? {
        guard let first = surfaces.first else { return nil }
        let start: (y: Double, u: Double, z: Double) = object.map { (0, 1e-3, $0) } ?? (1, 0, first.z)
        let out = trace(y: start.y, u: start.u, from: start.z, through: surfaces, index: n)
        guard abs(out.u) > 1e-15 else { return nil }
        let z = out.z - out.y / out.u
        // The Lagrange invariant: n u y is the same in object and image.
        return (z, object == nil ? nil : start.u / out.u)
    }
}

extension Feature.LensFace {
    /// One over its radius at the vertex: 0 flat.
    public var curvature: Double { radius == 0 ? 0 : 1 / radius }

    /// Whether it is a sphere or flat, and in a cylinder lens a circle.
    public var isSpherical: Bool { (radius == 0 || conic == 0) && aspheric.allSatisfy { $0 == 0 } }

    /// All that tells it from another.
    var key: [Double] { [radius, conic] + aspheric }

    /// The same face of a lens turned round. Taken from 0, so that a flat
    /// one is 0 still and not −0.
    public var turned: Self { Self(radius: 0 - radius, conic: conic, aspheric: aspheric.map { 0 - $0 }) }

    /// Whether its curve goes as far from the axis as `height`: a circle or
    /// an ellipse comes round again before some height.
    public func reaches(_ height: Double) -> Bool {
        radius == 0 || (1 + conic) * height * height <= radius * radius
    }

    /// How far it stands ahead of its vertex at `height` from the axis, and
    /// how steep it is there. Nothing where it does not reach.
    func curve(at height: Double) -> (sag: Double, slope: Double) {
        guard reaches(height) else { return (0, 0) }
        let root = (1 - (1 + conic) * height * height * curvature * curvature).squareRoot()
        var sag = curvature * height * height / (1 + root), slope = root > 0 ? curvature * height / root : .infinity
        var power = height * height * height
        for (index, term) in aspheric.enumerated() {
            sag += term * power * height
            slope += Double(2 * index + 4) * term * power
            power *= height * height
        }
        return (sag, slope)
    }

    public func sag(at height: Double) -> Double { curve(at: height).sag }

    /// Its curve from one height to another as a spline to sweep or turn, in
    /// `[along, height]`, with its vertex at `vertex`: cubic pieces end to
    /// end, each with the curve's own place and slope at its ends, and as
    /// many as bring the slope between them within 1e-5, and so the curve
    /// within a few nanometers. Light is bent by the equation itself
    /// (`asked`), and every piece is one more to look for it on.
    func spline(from start: Double, to end: Double, vertex: Double, name: String) -> [String: Any] {
        func at(_ height: Double) -> (sag: Double, slope: Double) {
            let (sag, slope) = curve(at: abs(height))
            return (sag, height < 0 ? -slope : slope)
        }
        var pieces = 16
        while pieces < 512 {
            let step = (end - start) / Double(pieces)
            let worst = (0..<pieces).lazy.map { index -> Double in
                let low = start + Double(index) * step
                let (a, b) = (at(low), at(low + step))
                // A cubic by its ends is furthest from the slope it is to
                // have a little under a quarter of the way along.
                let t = 0.211324865
                let slope = 6 * t * (1 - t) * (b.sag - a.sag) / step + (1 - t) * (1 - 3 * t) * a.slope + t * (3 * t - 2) * b.slope
                return abs(slope - at(low + t * step).slope)
            }.max() ?? 0
            if worst < 1e-5 { break }
            pieces *= 2
        }
        let step = (end - start) / Double(pieces)
        var poles = [[Double]]()
        for index in 0...pieces {
            let height = index == pieces ? end : start + Double(index) * step
            let (sag, slope) = at(height)
            if index > 0 { poles.append([vertex + sag - slope * step / 3, height - step / 3]) }
            if index == 0 || index == pieces { poles.append([vertex + sag, height]) }
            if index < pieces { poles.append([vertex + sag + slope * step / 3, height + step / 3]) }
        }
        return [
            "t": "bspline", "degree": 3, "poles": poles, "knots": (0...pieces).map(Double.init),
            "mults": (0...pieces).map { $0 == 0 || $0 == pieces ? 4 : 2 }, "n": name,
        ]
    }

    /// As the kernel's tracer is given it, for a lens standing at
    /// `placement`: `z` from its front vertex along its axis, and for a
    /// cylinder lens which way it runs. Nil for one the kernel has exactly.
    func asked(at placement: Placement, z: Double, along: SIMD3<Double>? = nil) -> [String: Any]? {
        guard !isSpherical else { return nil }
        var asked: [String: Any] = [
            "o": placement.place(SIMD3(0, 0, z)).array, "z": placement.zAxis.array,
            "curvature": curvature, "conic": conic, "terms": aspheric,
        ]
        if let along { asked["along"] = along.array }
        return asked
    }

    /// Why it cannot be the `face` of a lens that reaches `rim` from its
    /// axis, if it cannot.
    func problem(_ face: String, rim: Double, isCylinder: Bool) -> String? {
        if aspheric.count > Self.mostTerms { return "The \(face) face has more than \(Self.mostTerms) aspheric terms." }
        if reaches(rim) { return nil }
        let (size, shape, edge) = isCylinder ? ("height", "cylinder", "edge") : ("diameter", "sphere", "rim")
        return conic == 0
            ? "The \(face) face's radius is less than half the \(size): a \(shape) that small does not reach the \(edge)."
            : "The \(face) face's curve comes round before the \(edge): it needs a larger radius or a smaller conic constant."
    }
}

extension Feature.Lens {
    /// Its thickness at its rim.
    public var edgeThickness: Double { thickness(at: diameter / 2) }

    /// Its thickness along its axis at `height` from it.
    func thickness(at height: Double) -> Double { thickness + back.sag(at: height) - front.sag(at: height) }

    /// Whether its faces are apart everywhere: a sphere's are closest at
    /// one end or the other, and an asphere's may be anywhere.
    var isWhole: Bool {
        if front.isSpherical, back.isSpherical { return edgeThickness > 1e-6 }
        return (0...64).allSatisfy { thickness(at: diameter / 2 * Double($0) / 64) > 1e-6 }
    }

    /// Why it cannot be made, if it cannot.
    public var problem: String? {
        if diameter <= 0 { return "A lens needs a diameter." }
        if thickness <= 0 { return "A lens needs a thickness." }
        for (name, face) in [("front", front), ("back", back)] {
            if let problem = face.problem(name, rim: diameter / 2, isCylinder: false) { return problem }
        }
        if !isWhole { return "The faces meet before the rim: make it thicker or smaller across." }
        return nil
    }

    /// Its two faces, along its own axis from its front vertex, for glass
    /// of index `n` standing in `outside`.
    public func surfaces(index n: Double, outside: Double = 1) -> [ParaxialSurface] {
        [
            ParaxialSurface(z: 0, curvature: front.curvature, indexAfter: n),
            ParaxialSurface(z: thickness, curvature: back.curvature, indexAfter: outside),
        ]
    }

    /// Its focal length in glass of index `n`, by the lensmaker's equation
    /// for a thick lens: 1/f = (n−1)[1/R₁ − 1/R₂ + (n−1)d/(n R₁ R₂)], for
    /// the lens in air. Nil for one with no power.
    public func focalLength(index n: Double, outside: Double = 1) -> Double? {
        Paraxial.focalLength(surfaces(index: n, outside: outside), outside: outside)
    }

    /// From its back vertex to the focus of light from far away.
    public func backFocalDistance(index n: Double, outside: Double = 1) -> Double? {
        Paraxial.image(of: nil, through: surfaces(index: n, outside: outside), outside: outside).map { $0.z - thickness }
    }

    /// Its solid: a cylinder as wide as it is, met with or cut by a sphere
    /// for each curved face. Each sphere is turned so that its poles and
    /// seam are well off the lens's face. With an aspheric face, its section
    /// turned about its axis instead.
    func build(name: String) throws -> KernelSolid {
        if let problem { throw KernelError(problem) }
        let axis = placement.zAxis, side = placement.xAxis
        let rim = diameter / 2
        guard front.isSpherical, back.isSpherical else { return try turn(name: name) }
        let low = min(0, front.sag(at: rim)), high = max(thickness, thickness + back.sag(at: rim))
        // A little longer each way, so that no sphere just touches an end.
        let margin = max(thickness, high - low) * 0.05
        var solid = try Kernel.run([
            "op": "cylinder",
            "frame": ["o": placement.place(SIMD3(0, 0, low - margin)).array, "z": axis.array, "x": side.array],
            "radius": rim, "height": high - low + 2 * margin, "name": name,
        ], inputs: [])
        for (vertex, radius, isFront) in [(0.0, front.radius, true), (thickness, back.radius, false)] where radius != 0 {
            let center = placement.place(SIMD3(0, 0, vertex + radius))
            let ball = try Kernel.run([
                "op": "sphere", "frame": ["o": center.array, "z": side.array, "x": (axis * (radius > 0 ? 1 : -1)).array],
                "radius": abs(radius), "name": name,
            ], inputs: [])
            // The glass is inside the sphere of a face that bulges out of
            // it, and outside the sphere of one that is hollowed in.
            let convex = isFront ? radius > 0 : radius < 0
            solid = try Kernel.run(["op": convex ? "intersection" : "difference"], inputs: [solid, ball])
        }
        return solid
    }

    /// Half its section turned about its axis. Its faces are named `front`,
    /// `back` and `rim`.
    private func turn(name: String) throws -> KernelSolid {
        let rim = diameter / 2, axis = placement.zAxis
        func line(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ name: String) -> [String: Any] {
            ["t": "line", "a": [a.x, a.y], "b": [b.x, b.y], "n": name]
        }
        func side(_ face: Feature.LensFace, vertex: Double, out: Bool, _ name: String) -> [String: Any] {
            if face.radius == 0, face.isSpherical { return line(SIMD2(vertex, out ? 0 : rim), SIMD2(vertex, out ? rim : 0), name) }
            return face.spline(from: out ? 0 : rim, to: out ? rim : 0, vertex: vertex, name: name)
        }
        let outline = [
            line(SIMD2(0, 0), SIMD2(thickness, 0), "axis"),
            side(back, vertex: thickness, out: true, "back"),
            line(SIMD2(thickness + back.sag(at: rim), rim), SIMD2(front.sag(at: rim), rim), "rim"),
            side(front, vertex: 0, out: false, "front"),
        ]
        return try Kernel.run([
            "op": "revolve", "segments": outline,
            "frame": ["o": placement.position.array, "z": simd_cross(axis, placement.xAxis).array, "x": axis.array],
            "origin": placement.position.array, "dir": axis.array, "angle": 2 * Double.pi, "name": name,
        ], inputs: [])
    }
}

extension Feature {
    /// The faces of the lens it is that light is bent by the equation of,
    /// where it stands in `frame`.
    func aspheres(in frame: Placement?) -> [[String: Any]] {
        func placed(_ own: Placement) -> Placement { frame.map { $0.then(own) } ?? own }
        switch kind {
        case let .lens(lens):
            let at = placed(lens.placement)
            return [lens.front.asked(at: at, z: 0), lens.back.asked(at: at, z: lens.thickness)].compactMap(\.self)
        case let .cylinderLens(lens):
            let at = placed(lens.placement), along = lens.along == .y ? at.yAxis : at.xAxis
            return [lens.front.asked(at: at, z: 0, along: along), lens.back.asked(at: at, z: lens.thickness, along: along)].compactMap(\.self)
        default: return []
        }
    }
}

extension Feature.CylinderLens {
    /// The round lens of the same section, which does across the curve what
    /// this one does: for first-order optics.
    public var section: Feature.Lens {
        var lens = Feature.Lens()
        (lens.front, lens.back, lens.thickness, lens.diameter) = (front, back, thickness, height)
        return lens
    }

    /// Why it cannot be made, if it cannot.
    public var problem: String? {
        if height <= 0 { return "A cylinder lens needs a height." }
        if length <= 0 { return "A cylinder lens needs a length." }
        if thickness <= 0 { return "A cylinder lens needs a thickness." }
        for (name, face) in [("front", front), ("back", back)] {
            if let problem = face.problem(name, rim: height / 2, isCylinder: true) { return problem }
        }
        if !section.isWhole { return "The faces meet before the edge: make it thicker or less high." }
        return nil
    }

    /// The way its cylinders run, and the way across them that it bends light.
    private var axes: (along: SIMD3<Double>, across: SIMD3<Double>) {
        along == .y ? (placement.yAxis, placement.xAxis) : (placement.xAxis, placement.yAxis)
    }

    /// Whether a line from `origin` toward `direction` goes through it.
    func isMet(from origin: SIMD3<Double>, toward direction: SIMD3<Double>) -> Bool {
        let lean = simd_dot(direction, placement.zAxis)
        guard abs(lean) > 1e-9 else { return false }
        let reach = simd_dot(placement.position + placement.zAxis * (thickness / 2) - origin, placement.zAxis) / lean
        guard reach > 0 else { return false }
        let at = origin + direction * reach - placement.position
        return abs(simd_dot(at, axes.across)) <= height / 2 && abs(simd_dot(at, axes.along)) <= length / 2
    }

    /// Its solid: its section, the two faces and the flats that join their
    /// edges, drawn as an outline and swept along the cylinders. Not a block
    /// met with a whole cylinder for each face, which in a lens thick for
    /// its radius would take the corners off the other face as well. Its
    /// faces are named `front`, `back`, and `low` and `high` for the flats.
    func build(name: String) throws -> KernelSolid {
        if let problem { throw KernelError(problem) }
        let axis = placement.zAxis, along = axes.along
        let edge = height / 2
        // Drawn with the lens's axis across and the way over the curve up.
        let frontEdge = front.sag(at: edge), backEdge = thickness + back.sag(at: edge)
        func line(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ name: String) -> [String: Any] {
            ["t": "line", "a": [a.x, a.y], "b": [b.x, b.y], "n": name]
        }
        /// A face from its low edge to its high one, or down again.
        func side(_ face: Feature.LensFace, vertex: Double, edgeAt z: Double, up: Bool, _ name: String) -> [String: Any] {
            guard face.isSpherical else { return face.spline(from: up ? -edge : edge, to: up ? edge : -edge, vertex: vertex, name: name) }
            let radius = face.radius
            guard radius != 0 else {
                return line(SIMD2(z, up ? -edge : edge), SIMD2(z, up ? edge : -edge), name)
            }
            // The side of its circle it is on: the near one where the center
            // is ahead of it, and the far one where it is behind.
            let half = asin(min(edge / abs(radius), 1))
            let (middle, turn) = radius > 0 ? (Double.pi, -1.0) : (0.0, 1.0)
            let sense = up ? turn : -turn
            return [
                "t": "arc", "c": [vertex + radius, 0.0], "r": abs(radius),
                "start": middle - sense * half, "sweep": 2 * sense * half, "n": name,
            ]
        }
        let outline = [
            line(SIMD2(frontEdge, -edge), SIMD2(backEdge, -edge), "low"),
            side(back, vertex: thickness, edgeAt: backEdge, up: true, "back"),
            line(SIMD2(backEdge, edge), SIMD2(frontEdge, edge), "high"),
            side(front, vertex: 0, edgeAt: frontEdge, up: false, "front"),
        ]
        let foot = placement.position - along * (length / 2)
        return try Kernel.run([
            "op": "extrude", "segments": outline, "frame": ["o": foot.array, "z": along.array, "x": axis.array],
            "from": 0.0, "to": length, "name": name,
        ], inputs: [])
    }
}

/// One solid as light meets it.
struct OpticalBody {
    var solid: KernelSolid
    var material: PartMaterial?
    var finishes: [Int: SurfaceFinish]

    /// The faces that turn light back, and how much of it each keeps.
    var mirrors: [(face: Int, reflectance: Double)] {
        finishes.compactMap { face, finish in
            switch finish.coating {
            case .mirror?: return (face, 0.97)
            case .highReflection?: return (face, 0.995)
            default: break
            }
            if finish.texture == .polished, material?.isMetal == true, material?.properties.refractiveIndex == nil {
                return (face, 0.9)
            }
            return nil
        }.sorted { $0.face < $1.face }
    }
}

enum Optics {
    private struct Traced: Decodable {
        var path: [[Double]]
        var end: OpticalAnalysis.End
        var weight: Double
        var at: [Double]?
        var dir: [Double]
        var length: Double
    }

    /// A lens where the model puts it, and the glass it is of.
    struct PlacedLens {
        var lens: Feature.Lens
        var material: PartMaterial
    }

    /// The optical axis `source` looks down, and the lenses on it.
    struct Axis {
        /// Where the source's foot is on the axis, and which way the light goes.
        var origin: SIMD3<Double>
        var direction: SIMD3<Double>
        /// How far off the axis the source is, and which way.
        var height: SIMD3<Double>
        /// The lenses' faces, along the axis from the source's foot.
        var surfaces: [ParaxialSurface]
        /// The first lens, how far ahead its first face is, whether it is
        /// turned against the light.
        var first: (lens: Feature.Lens, z: Double, turned: Bool)
        var count: Int
    }

    /// The axis of the nearest lens ahead of `source` that faces the way the
    /// source does, with every lens that shares it, as surfaces at
    /// `wavelength`. A lens turned against the light is met back face first.
    static func axis(of source: Feature.LightSource, lenses: [PlacedLens], wavelength: Double) -> Axis? {
        let origin = source.placement.position, look = source.placement.zAxis
        let outside = source.surroundingIndex
        let facing = lenses.filter { abs(abs(simd_dot($0.lens.placement.zAxis, look)) - 1) < 1e-9 }
        guard let nearest = facing
            .filter({ simd_dot($0.lens.placement.position - origin, look) > 0 })
            .min(by: { simd_dot($0.lens.placement.position - origin, look) < simd_dot($1.lens.placement.position - origin, look) })
        else { return nil }
        let through = nearest.lens.placement.position
        // The source's foot on that axis, and how far off it the source stands.
        let foot = through + look * simd_dot(origin - through, look)
        var met = [(z: Double, lens: Feature.Lens, turned: Bool, n: Double)]()
        for placed in facing {
            let lens = placed.lens
            let offset = lens.placement.position - foot
            let z = simd_dot(offset, look)
            guard simd_length(offset - look * z) < 1e-6 * max(1, abs(z)),
                  let n = placed.material.refractiveIndex(at: wavelength) else { continue }
            let turned = simd_dot(lens.placement.zAxis, look) < 0
            met.append((turned ? z - lens.thickness : z, lens, turned, n))
        }
        met = met.filter { $0.z > 0 }.sorted { $0.z < $1.z }
        guard let first = met.first else { return nil }
        var surfaces = [ParaxialSurface]()
        for item in met {
            var faces = item.lens.surfaces(index: item.n, outside: outside)
            if item.turned {
                // Back face first, its curvature as seen from the other side.
                faces = [
                    ParaxialSurface(z: 0, curvature: -faces[1].curvature, indexAfter: item.n),
                    ParaxialSurface(z: item.lens.thickness, curvature: -faces[0].curvature, indexAfter: outside),
                ]
            }
            surfaces += faces.map { ParaxialSurface(z: $0.z + item.z, curvature: $0.curvature, indexAfter: $0.indexAfter) }
        }
        return Axis(
            origin: foot, direction: look, height: origin - foot, surfaces: surfaces,
            first: (first.lens, first.z, first.turned), count: met.count
        )
    }

    /// What first-order optics says of one source and the lenses on its
    /// axis. Nothing when a cylinder lens is among them: with one there is
    /// a focus for each way across it, not the one that is worked out here.
    static func firstOrder(
        id: UUID, source: Feature.LightSource, lenses: [PlacedLens], cylinders: [Feature.CylinderLens] = []
    ) -> OpticalAnalysis.FirstOrder? {
        let at = source.wavelength
        guard let axis = axis(of: source, lenses: lenses, wavelength: at),
              !cylinders.contains(where: { $0.isMet(from: axis.origin, toward: axis.direction) }) else { return nil }
        let outside = source.surroundingIndex
        let object: Double? = source.shape == .beam ? nil : 0
        let image = Paraxial.image(of: object, through: axis.surfaces, outside: outside)
        let last = axis.surfaces.last!.z
        var order = OpticalAnalysis.FirstOrder(
            source: id, wavelength: at, lenses: axis.count,
            focalLength: Paraxial.focalLength(axis.surfaces, outside: outside),
            backFocalDistance: Paraxial.image(of: nil, through: axis.surfaces, outside: outside).map { $0.z - last },
            objectDistance: object == nil ? nil : axis.surfaces[0].z,
            imageDistance: image.map { $0.z - last },
            image: image.map { axis.origin + axis.direction * $0.z + axis.height * ($0.magnification ?? 0) },
            magnification: image?.magnification
        )
        for wavelength in source.wavelengths {
            guard let colored = Self.axis(of: source, lenses: lenses, wavelength: wavelength)?.surfaces else { continue }
            if let image = Paraxial.image(of: object, through: colored, outside: outside) {
                order.colors.append((wavelength, image.z - last))
            }
        }
        return order
    }

    /// The source as it is traced: a point that fills the first lens on its
    /// axis opened just wide enough to reach its far rim.
    static func aimed(_ source: Feature.LightSource, lenses: [PlacedLens]) -> Feature.LightSource {
        guard source.shape == .point, source.fillsLens,
              let axis = axis(of: source, lenses: lenses, wavelength: source.wavelength) else { return source }
        // A hair inside the rim, where the face is, so no ray grazes the edge.
        let rim = axis.first.lens.diameter / 2 * 0.98
        let face = axis.first.turned ? axis.first.lens.back.turned : axis.first.lens.front
        var aimed = source
        aimed.halfAngle = atan2(rim + simd_length(axis.height), axis.first.z + face.sag(at: rim)) * 180 / .pi
        return aimed
    }

    /// Follows the light, having worked out what first-order optics says
    /// of it, and moving a detector that follows focus to where the spot
    /// is smallest.
    static func analyze(
        sources: [(id: UUID, source: Feature.LightSource)], detector: (id: UUID, detector: Feature.Detector)?,
        bodies: [OpticalBody], lenses: [PlacedLens], cylinders: [Feature.CylinderLens] = [],
        aspheres: [[String: Any]] = [], reach: Double
    ) throws -> OpticalAnalysis {
        let firstOrder = sources.compactMap { firstOrder(id: $0.id, source: $0.source, lenses: lenses, cylinders: cylinders) }
        let aimed = sources.map { (id: $0.id, source: aimed($0.source, lenses: lenses)) }
        guard var detector, detector.detector.followsFocus else {
            var analysis = try trace(sources: aimed, detector: detector, bodies: bodies, aspheres: aspheres, reach: reach)
            analysis.firstOrder = firstOrder
            return analysis
        }
        let placed = detector.detector.placement
        let facing = placed.zAxis
        func move(by shift: Double) { detector.detector.placement.position += facing * shift }
        // First to the first-order image, when the detector faces along
        // the axis it is on.
        if let order = firstOrder.first, let image = order.image,
           let source = sources.first(where: { $0.id == order.source })?.source,
           abs(abs(simd_dot(source.placement.zAxis, facing)) - 1) < 1e-6 {
            move(by: simd_dot(image - detector.detector.placement.position, facing))
        }
        var analysis = try trace(sources: aimed, detector: detector, bodies: bodies, aspheres: aspheres, reach: reach)
        // Then to the least RMS radius of what was traced, again from there
        // until it stays put: a ray carried straight on may meet something
        // on the way that only tracing again finds.
        for _ in 0..<4 {
            guard let spot = analysis.spot, !spot.points.isEmpty else { break }
            let shift = spot.bestFocus.shift
            guard shift.isFinite, abs(shift) < reach * 4, abs(shift) > 1e-9 * max(1, reach) else { break }
            move(by: shift)
            analysis = try trace(sources: aimed, detector: detector, bodies: bodies, aspheres: aspheres, reach: reach)
        }
        analysis.firstOrder = firstOrder
        analysis.focusMove = simd_dot(detector.detector.placement.position - placed.position, facing)
        return analysis
    }

    /// Follows every source's rays, at each of its wavelengths, through
    /// `bodies`, onto `detector` if there is one.
    static func trace(
        sources: [(id: UUID, source: Feature.LightSource)], detector: (id: UUID, detector: Feature.Detector)?,
        bodies: [OpticalBody], aspheres: [[String: Any]] = [], reach: Double
    ) throws -> OpticalAnalysis {
        var analysis = OpticalAnalysis(detector: detector?.id)
        analysis.detectorPlacement = detector?.detector.placement
        var points = [SpotDiagram.Point]()
        for (id, source) in sources {
            let rays = source.emitted()
            for wavelength in source.wavelengths {
                var ask: [String: Any] = [
                    "bodies": bodies.map { body -> [String: Any] in
                        if let index = body.material?.refractiveIndex(at: wavelength) {
                            return ["kind": "glass", "n": index]
                        }
                        return ["kind": "stop"]
                    },
                    "mirrors": bodies.map { $0.mirrors.map { [Double($0.face), $0.reflectance] } },
                    "rays": rays.map { $0.origin.array + $0.direction.array },
                    "outside": source.surroundingIndex,
                    "aspheres": aspheres,
                    "reach": reach,
                ]
                if let plate = detector?.detector {
                    ask["detector"] = [
                        "o": plate.placement.position.array, "n": plate.placement.zAxis.array,
                        "x": plate.placement.xAxis.array, "half": [plate.width / 2, plate.height / 2],
                    ]
                }
                let data = try Kernel.traceLight(json: Kernel.encode(ask), solids: bodies.map(\.solid))
                let traced = try JSONDecoder().decode([Traced].self, from: data)
                for ray in traced {
                    let direction = SIMD3(ray.dir[0], ray.dir[1], ray.dir[2])
                    let at = ray.at.map { SIMD2($0[0], $0[1]) }
                    analysis.rays.append(OpticalAnalysis.Ray(
                        source: id, path: ray.path.map { SIMD3($0[0], $0[1], $0[2]) }, end: ray.end,
                        weight: ray.weight, at: at, direction: direction, opticalLength: ray.length,
                        wavelength: wavelength
                    ))
                    if let at, let plate = detector?.detector {
                        let along = simd_dot(direction, plate.placement.zAxis)
                        guard abs(along) > 1e-9 else { continue }
                        let slope = SIMD2(
                            simd_dot(direction, plate.placement.xAxis), simd_dot(direction, plate.placement.yAxis)
                        ) / along
                        points.append(SpotDiagram.Point(
                            position: at, slope: slope, weight: ray.weight, source: id, wavelength: wavelength
                        ))
                    }
                }
            }
        }
        if detector != nil { analysis.spot = SpotDiagram(points: points, launched: analysis.rays.count) }
        return analysis
    }

    /// The most rays of one color drawn of a source: more only cover one
    /// another.
    static let mostDrawn = 2000

    /// The rays of `source` as lines to draw, `mostDrawn` of them or so, with
    /// a small cross where it stands unless `mark` is nil.
    static func wire(_ rays: [OpticalAnalysis.Ray], at source: Feature.LightSource, mark: Double?) -> DimensionalMesh {
        var mesh = DimensionalMesh(vertices: [], indices: [])
        func line(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ id: Int) {
            mesh.edgeIndices += [UInt32(mesh.vertices.count), UInt32(mesh.vertices.count + 1)]
            mesh.vertices.append(DimensionalVertex(position: SIMD3<Float>(a), normal: .zero))
            mesh.vertices.append(DimensionalVertex(position: SIMD3<Float>(b), normal: .zero))
            mesh.edgeIDs.append(UInt32(id))
        }
        let middle = source.placement.position
        if let mark {
            for axis in [source.placement.xAxis, source.placement.yAxis] {
                line(middle - axis * mark, middle + axis * mark, 1)
            }
            line(middle, middle + source.placement.zAxis * mark * 2, 1)
        }
        for (index, ray) in rays.enumerated() where Feature.LightSource.isDrawn(index, of: rays.count, most: mostDrawn) {
            for (a, b) in zip(ray.path, ray.path.dropFirst()) { line(a, b, index + 2) }
        }
        return mesh
    }

    /// A detector as it is drawn: its outline, and a tick for the way it faces.
    static func wire(_ detector: Feature.Detector) -> DimensionalMesh {
        var mesh = DimensionalMesh(vertices: [], indices: [])
        let (w, h) = (detector.width / 2, detector.height / 2)
        let corners = [SIMD3(-w, -h, 0), SIMD3(w, -h, 0), SIMD3(w, h, 0), SIMD3(-w, h, 0)].map(detector.placement.place)
        func line(_ a: SIMD3<Double>, _ b: SIMD3<Double>) {
            mesh.edgeIndices += [UInt32(mesh.vertices.count), UInt32(mesh.vertices.count + 1)]
            mesh.vertices.append(DimensionalVertex(position: SIMD3<Float>(a), normal: .zero))
            mesh.vertices.append(DimensionalVertex(position: SIMD3<Float>(b), normal: .zero))
            mesh.edgeIDs.append(1)
        }
        for index in 0..<4 { line(corners[index], corners[(index + 1) % 4]) }
        line(corners[0], corners[2])
        line(corners[1], corners[3])
        return mesh
    }
}

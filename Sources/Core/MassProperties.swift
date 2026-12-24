// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// A unit of length: what a document's numbers are written and shown in
/// (`DocumentContents.lengthUnit`, `@settings(defaultLengthUnit = in)`),
/// and what a drawing says its sizes in. The model itself is kept in
/// millimeters whichever it is.
public enum LengthUnit: String, CaseIterable, Identifiable, Codable, Sendable {
    case millimeter = "mm", centimeter = "cm", meter = "m", inch = "in", foot = "ft", yard = "yd"

    public var id: String { rawValue }
    /// What it is written as after a number, and in the text.
    public var symbol: String { rawValue }
    public var title: String {
        switch self {
        case .millimeter: "Millimeters"
        case .centimeter: "Centimeters"
        case .meter: "Meters"
        case .inch: "Inches"
        case .foot: "Feet"
        case .yard: "Yards"
        }
    }
    /// Millimeters in one of it.
    public var millimeters: Double {
        switch self {
        case .millimeter: 1
        case .centimeter: 10
        case .meter: 1000
        case .inch: 25.4
        case .foot: 304.8
        case .yard: 914.4
        }
    }

    /// Whether it is an inch or made of inches, whose figures a drawing
    /// writes as ASME Y14.5 has them, and not as ISO 129.
    public var isImperial: Bool { self == .inch || self == .foot || self == .yard }

    /// A length in millimeters, in this unit.
    public func length(_ mm: Double) -> Double { mm / millimeters }
    /// A length in this unit, in millimeters.
    public func millimeters(_ length: Double) -> Double { length * millimeters }
    /// An area in square millimeters, in this unit squared.
    public func area(_ mm2: Double) -> Double { mm2 / (millimeters * millimeters) }
    /// A volume in cubic millimeters, in this unit cubed.
    public func volume(_ mm3: Double) -> Double { mm3 / pow(millimeters, 3) }

    /// "12.5 mm", to a sensible number of places for the unit.
    public func format(length mm: Double) -> String {
        Self.number(length(mm), digits: digits) + " " + symbol
    }

    public func format(area mm2: Double) -> String {
        Self.figure(area(mm2)) + " " + symbol + "²"
    }

    public func format(volume mm3: Double) -> String {
        Self.figure(volume(mm3)) + " " + symbol + "³"
    }

    /// Places after the point that show a thousandth of a millimeter or so.
    public var digits: Int {
        switch self {
        case .millimeter: 3
        case .centimeter: 4
        case .meter: 6
        case .inch: 4
        case .foot: 5
        case .yard: 6
        }
    }

    /// A number to `digits` places at most, without trailing zeros.
    public static func number(_ value: Double, digits: Int) -> String {
        let rounded = value.formatted(.number.precision(.fractionLength(0...digits)).grouping(.never))
        return rounded == "-0" ? "0" : rounded
    }

    /// A number to five significant figures, in powers of ten where it is
    /// very large or very small.
    public static func figure(_ value: Double) -> String {
        let size = abs(value)
        if size != 0, size >= 1e9 || size < 1e-4 {
            return value.formatted(.number.notation(.scientific).precision(.significantDigits(1...5)))
        }
        return value.formatted(.number.precision(.significantDigits(1...6)).grouping(.never))
    }
}

/// The mass, center of mass and inertia of one solid or of several
/// together, where they stand in the document.
///
/// Lengths are in millimeters, mass in kilograms and inertia in kg·mm²,
/// as CAD programs give them. The inertia tensor is `∭ ρ(|r|²·I − r rᵀ) dV`:
/// its diagonal holds the moments of inertia and its off-diagonal the
/// products of inertia, negated.
public struct MassProperties: Equatable, Sendable {
    public var volume: Double
    public var mass: Double
    public var center: SIMD3<Double>
    /// About the center of mass, along the document's axes.
    public var inertia: simd_double3x3

    public init(volume: Double, mass: Double, center: SIMD3<Double>, inertia: simd_double3x3) {
        self.volume = volume
        self.mass = mass
        self.center = center
        self.inertia = inertia
    }

    /// One solid, from what the kernel measured of it where it was built,
    /// of `density` kg/m³, standing where `placement` puts it. Nil where
    /// the kernel gave no inertia.
    public init?(_ info: SolidInfo, density: Double, placement: Placement? = nil) {
        guard let rows = info.inertia, rows.count == 3, rows.allSatisfy({ $0.count == 3 }) else { return nil }
        // kg per mm³.
        let rho = density * 1e-9
        let unit = simd_double3x3(rows: rows.map { SIMD3($0[0], $0[1], $0[2]) })
        var center = info.center
        var inertia = unit * rho
        if let placement, !placement.isIdentity {
            let r = simd_double3x3(placement.rotation)
            center = r * center + placement.position
            inertia = r * inertia * r.transpose
        }
        self.init(volume: info.volume, mass: info.volume * rho, center: center, inertia: inertia)
    }

    /// Several taken together, as one rigid body.
    public init?(combining parts: [MassProperties]) {
        let mass = parts.reduce(0) { $0 + $1.mass }
        guard !parts.isEmpty, mass > 0 else { return nil }
        let center = parts.reduce(SIMD3<Double>.zero) { $0 + $1.center * $1.mass } / mass
        var inertia = simd_double3x3()
        for part in parts {
            inertia += part.inertia + Self.shift(mass: part.mass, by: part.center - center)
        }
        self.init(volume: parts.reduce(0) { $0 + $1.volume }, mass: mass, center: center, inertia: inertia)
    }

    /// What the parallel axis theorem adds to a body's inertia about its
    /// center to give it about a point `offset` from the center.
    static func shift(mass: Double, by d: SIMD3<Double>) -> simd_double3x3 {
        let outer = simd_double3x3(columns: (d * d.x, d * d.y, d * d.z))
        return (simd_double3x3(diagonal: SIMD3(repeating: simd_length_squared(d))) - outer) * mass
    }

    /// The inertia about the document's origin, along its axes.
    public var inertiaAboutOrigin: simd_double3x3 { inertia + Self.shift(mass: mass, by: center) }

    /// The principal moments of inertia about the center, least first, and
    /// the axes they are about, each of unit length and together
    /// right-handed.
    public var principal: (moments: SIMD3<Double>, axes: [SIMD3<Double>]) {
        Self.eigen(inertia)
    }

    /// The eigenvalues of a symmetric matrix, least first, and its unit
    /// eigenvectors, by Jacobi's rotations: few, exact to rounding and
    /// never failing, which is all a 3 × 3 asks.
    static func eigen(_ matrix: simd_double3x3) -> (moments: SIMD3<Double>, axes: [SIMD3<Double>]) {
        var a = (0..<3).map { i in (0..<3).map { j in matrix[j][i] } }
        var v: [[Double]] = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
        let scale = max((0..<3).map { abs(a[$0][$0]) }.max() ?? 0, 1e-300)
        for _ in 0..<64 {
            var (p, q, largest) = (0, 1, 0.0)
            for i in 0..<3 {
                for j in (i + 1)..<3 where abs(a[i][j]) > largest {
                    (p, q, largest) = (i, j, abs(a[i][j]))
                }
            }
            if largest <= 1e-15 * scale { break }
            let theta = (a[q][q] - a[p][p]) / (2 * a[p][q])
            let t = (theta >= 0 ? 1 : -1) / (abs(theta) + sqrt(theta * theta + 1))
            let c = 1 / sqrt(t * t + 1), s = t * c
            for k in 0..<3 {
                let (akp, akq) = (a[k][p], a[k][q])
                a[k][p] = c * akp - s * akq
                a[k][q] = s * akp + c * akq
            }
            for k in 0..<3 {
                let (apk, aqk) = (a[p][k], a[q][k])
                a[p][k] = c * apk - s * aqk
                a[q][k] = s * apk + c * aqk
            }
            for k in 0..<3 {
                let (vkp, vkq) = (v[k][p], v[k][q])
                v[k][p] = c * vkp - s * vkq
                v[k][q] = s * vkp + c * vkq
            }
        }
        let order = [0, 1, 2].sorted { a[$0][$0] < a[$1][$1] }
        var axes = order.map { j in
            let axis = SIMD3(v[0][j], v[1][j], v[2][j])
            // Each the way it points most along a positive axis, so that it
            // is said the same way each time.
            let biggest = (0..<3).max { abs(axis[$0]) < abs(axis[$1]) } ?? 0
            return axis[biggest] < 0 ? -axis : axis
        }
        if simd_dot(simd_cross(axes[0], axes[1]), axes[2]) < 0 { axes[2] = -axes[2] }
        return (SIMD3(order.map { a[$0][$0] }), axes)
    }
}

extension MassProperties {
    /// "Ixx 1.2, Iyy …" style rows: the three moments and three products of
    /// a tensor, products as engineers give them (`Ixy = −∭ρxy dV`, the
    /// tensor's own off-diagonal).
    public static func components(_ tensor: simd_double3x3) -> [(name: String, value: Double)] {
        [
            ("Ixx", tensor[0][0]), ("Iyy", tensor[1][1]), ("Izz", tensor[2][2]),
            ("Ixy", tensor[1][0]), ("Iyz", tensor[2][1]), ("Ixz", tensor[2][0]),
        ]
    }

    /// Everything, as lines of text to copy, lengths in `unit`.
    public func text(unit: LengthUnit, title: String) -> String {
        let l = unit.symbol
        let k = unit.millimeters * unit.millimeters
        func vector(_ v: SIMD3<Double>, length: Bool = true) -> String {
            [v.x, v.y, v.z].map { LengthUnit.figure(length ? unit.length($0) : $0) }.joined(separator: ", ")
        }
        var lines = [
            title,
            "Mass: \(LengthUnit.figure(mass)) kg",
            "Volume: \(unit.format(volume: volume))",
            "Center of mass: (\(vector(center))) \(l)",
            "Inertia about the center of mass (kg·\(l)²):",
        ]
        lines += Self.components(inertia).map { "  \($0.name) = \(LengthUnit.figure($0.value / k))" }
        lines.append("Inertia about the origin (kg·\(l)²):")
        lines += Self.components(inertiaAboutOrigin).map { "  \($0.name) = \(LengthUnit.figure($0.value / k))" }
        let (moments, axes) = principal
        lines.append("Principal moments about the center of mass (kg·\(l)²):")
        for i in 0..<3 {
            lines.append("  I\(i + 1) = \(LengthUnit.figure(moments[i] / k)) about (\(vector(axes[i], length: false)))")
        }
        return lines.joined(separator: "\n")
    }
}

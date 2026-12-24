// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
// stands in for Apple's simd module on WebAssembly.

@inlinable @inline(__always) public func simd_dot<V: SIMD>(_ a: V, _ b: V) -> V.Scalar where V.Scalar: FloatingPoint { (a * b).sum() }
@inlinable @inline(__always) public func simd_length_squared<V: SIMD>(_ a: V) -> V.Scalar where V.Scalar: FloatingPoint { (a * a).sum() }
@inlinable @inline(__always) public func simd_length<V: SIMD>(_ a: V) -> V.Scalar where V.Scalar: FloatingPoint { (a * a).sum().squareRoot() }
@inlinable @inline(__always) public func simd_distance<V: SIMD>(_ a: V, _ b: V) -> V.Scalar where V.Scalar: FloatingPoint { simd_length(a - b) }
@inlinable @inline(__always) public func simd_distance_squared<V: SIMD>(_ a: V, _ b: V) -> V.Scalar where V.Scalar: FloatingPoint { simd_length_squared(a - b) }
@inlinable @inline(__always) public func simd_normalize<V: SIMD>(_ a: V) -> V where V.Scalar: FloatingPoint { a * (1 / simd_length(a)) }
@inlinable @inline(__always) public func simd_mix<V: SIMD>(_ a: V, _ b: V, _ t: V) -> V where V.Scalar: FloatingPoint { a + (b - a) * t }
@inlinable @inline(__always) public func simd_min<V: SIMD>(_ a: V, _ b: V) -> V where V.Scalar: Comparable { a.replacing(with: b, where: b .< a) }
@inlinable @inline(__always) public func simd_max<V: SIMD>(_ a: V, _ b: V) -> V where V.Scalar: Comparable { a.replacing(with: b, where: b .> a) }
@inlinable @inline(__always) public func simd_clamp<V: SIMD>(_ a: V, _ lo: V, _ hi: V) -> V where V.Scalar: Comparable { simd_min(simd_max(a, lo), hi) }
@inlinable @inline(__always) public func simd_clamp<T: FloatingPoint>(_ a: T, _ lo: T, _ hi: T) -> T { Swift.min(Swift.max(a, lo), hi) }
@inlinable @inline(__always) public func simd_mix<T: FloatingPoint>(_ a: T, _ b: T, _ t: T) -> T { a + (b - a) * t }
@inlinable @inline(__always) public func simd_reduce_max<V: SIMD>(_ a: V) -> V.Scalar where V.Scalar: Comparable { a.max() }
@inlinable @inline(__always) public func simd_reduce_min<V: SIMD>(_ a: V) -> V.Scalar where V.Scalar: Comparable { a.min() }
@inlinable @inline(__always) public func simd_abs<V: SIMD>(_ a: V) -> V where V.Scalar: FloatingPoint { a.replacing(with: -a, where: a .< 0) }
@inlinable @inline(__always) public func abs<V: SIMD>(_ a: V) -> V where V.Scalar: FloatingPoint { simd_abs(a) }
@inlinable @inline(__always) public func simd_cross<T>(_ a: SIMD3<T>, _ b: SIMD3<T>) -> SIMD3<T> where T: FloatingPoint { SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) }
@inlinable @inline(__always) public func simd_cross<T>(_ a: SIMD2<T>, _ b: SIMD2<T>) -> SIMD3<T> where T: FloatingPoint { SIMD3(0, 0, a.x * b.y - a.y * b.x) }
public let matrix_identity_float4x4 = simd_float4x4(diagonal: SIMD4(repeating: 1))
public let matrix_identity_double4x4 = simd_double4x4(diagonal: SIMD4(repeating: 1))
public let matrix_identity_double2x2 = simd_double2x2(diagonal: SIMD2(repeating: 1))
public let matrix_identity_double3x3 = simd_double3x3(diagonal: SIMD3(repeating: 1))
public typealias simd_float2 = SIMD2<Float>; public typealias simd_float3 = SIMD3<Float>; public typealias simd_float4 = SIMD4<Float>
public typealias simd_double2 = SIMD2<Double>; public typealias simd_double3 = SIMD3<Double>; public typealias simd_double4 = SIMD4<Double>

public struct simd_float2x2: Equatable, Sendable {
    public var columns: (SIMD2<Float>, SIMD2<Float>)
    @inlinable public init(columns c: (SIMD2<Float>, SIMD2<Float>)) { columns = c }
    @inlinable public init(_ c0: SIMD2<Float>, _ c1: SIMD2<Float>) { columns = (c0, c1) }
    @inlinable public init(_ c: [SIMD2<Float>]) { columns = (c[0], c[1]) }
    @inlinable public init(rows w: [SIMD2<Float>]) { self.init(SIMD2(w[0][0], w[1][0]), SIMD2(w[0][1], w[1][1])) }
    @inlinable public init(diagonal d: SIMD2<Float>) { self.init(SIMD2(d[0], 0), SIMD2(0, d[1])) }
    @inlinable public init(_ s: Float) { self.init(diagonal: SIMD2(repeating: s)) }
    @inlinable public init() { self.init(0) }
    @inlinable public subscript(i: Int) -> SIMD2<Float> {
        get { switch i { case 0: columns.0; default: columns.1 } }
        set { switch i { case 0: columns.0 = newValue; default: columns.1 = newValue } }
    }
    @inlinable public subscript(c: Int, w: Int) -> Float { get { self[c][w] } set { self[c][w] = newValue } }
    @inlinable public var transpose: simd_float2x2 { simd_float2x2(rows: [columns.0, columns.1]) }
    @inlinable public var determinant: Float { let c = columns; _ = c; return c.0.x * c.1.y - c.1.x * c.0.y }
    /// Gauss and Jordan, with the largest pivot.
    public func eliminated() -> (inverse: simd_float2x2, det: Float) {
        var a = self, b = simd_float2x2(1), det: Float = 1
        for k in 0..<2 {
            var p = k
            for j in k..<2 where Swift.abs(a[j][k]) > Swift.abs(a[p][k]) { p = j }
            if p != k { let u = a[k]; a[k] = a[p]; a[p] = u; let v = b[k]; b[k] = b[p]; b[p] = v; det = -det }
            let q = a[k][k]; det *= q
            a[k] = a[k] / q; b[k] = b[k] / q
            for j in 0..<2 where j != k { let f = a[j][k]; a[j] -= a[k] * f; b[j] -= b[k] * f }
        }
        return (b, det)
    }
    public var inverse: simd_float2x2 { eliminated().inverse }
    @inlinable public static func == (a: simd_float2x2, b: simd_float2x2) -> Bool { a.columns.0 == b.columns.0 && a.columns.1 == b.columns.1 }
    @inlinable public static func * (a: simd_float2x2, v: SIMD2<Float>) -> SIMD2<Float> { var s = a.columns.0 * v[0]; s += a.columns.1 * v[1]; return s }
    @inlinable public static func * (v: SIMD2<Float>, a: simd_float2x2) -> SIMD2<Float> { SIMD2(simd_dot(v, a.columns.0), simd_dot(v, a.columns.1)) }
    @inlinable public static func * (a: simd_float2x2, b: simd_float2x2) -> simd_float2x2 { simd_float2x2(a * b.columns.0, a * b.columns.1) }
    @inlinable public static func * (s: Float, a: simd_float2x2) -> simd_float2x2 { simd_float2x2(a.columns.0 * s, a.columns.1 * s) }
    @inlinable public static func * (a: simd_float2x2, s: Float) -> simd_float2x2 { s * a }
    @inlinable public static func + (a: simd_float2x2, b: simd_float2x2) -> simd_float2x2 { simd_float2x2(a.columns.0 + b.columns.0, a.columns.1 + b.columns.1) }
    @inlinable public static func - (a: simd_float2x2, b: simd_float2x2) -> simd_float2x2 { simd_float2x2(a.columns.0 - b.columns.0, a.columns.1 - b.columns.1) }
    @inlinable public static func += (a: inout simd_float2x2, b: simd_float2x2) { a = a + b }
    @inlinable public static func -= (a: inout simd_float2x2, b: simd_float2x2) { a = a - b }
}
@inlinable public func simd_determinant(_ m: simd_float2x2) -> Float { m.determinant }
@inlinable public func simd_inverse(_ m: simd_float2x2) -> simd_float2x2 { m.inverse }
@inlinable public func simd_transpose(_ m: simd_float2x2) -> simd_float2x2 { m.transpose }
public typealias float2x2 = simd_float2x2

public struct simd_float3x3: Equatable, Sendable {
    public var columns: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)
    @inlinable public init(columns c: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)) { columns = c }
    @inlinable public init(_ c0: SIMD3<Float>, _ c1: SIMD3<Float>, _ c2: SIMD3<Float>) { columns = (c0, c1, c2) }
    @inlinable public init(_ c: [SIMD3<Float>]) { columns = (c[0], c[1], c[2]) }
    @inlinable public init(rows w: [SIMD3<Float>]) { self.init(SIMD3(w[0][0], w[1][0], w[2][0]), SIMD3(w[0][1], w[1][1], w[2][1]), SIMD3(w[0][2], w[1][2], w[2][2])) }
    @inlinable public init(diagonal d: SIMD3<Float>) { self.init(SIMD3(d[0], 0, 0), SIMD3(0, d[1], 0), SIMD3(0, 0, d[2])) }
    @inlinable public init(_ s: Float) { self.init(diagonal: SIMD3(repeating: s)) }
    @inlinable public init() { self.init(0) }
    @inlinable public subscript(i: Int) -> SIMD3<Float> {
        get { switch i { case 0: columns.0; case 1: columns.1; default: columns.2 } }
        set { switch i { case 0: columns.0 = newValue; case 1: columns.1 = newValue; default: columns.2 = newValue } }
    }
    @inlinable public subscript(c: Int, w: Int) -> Float { get { self[c][w] } set { self[c][w] = newValue } }
    @inlinable public var transpose: simd_float3x3 { simd_float3x3(rows: [columns.0, columns.1, columns.2]) }
    @inlinable public var determinant: Float { let c = columns; _ = c; return simd_dot(c.0, simd_cross(c.1, c.2)) }
    /// Gauss and Jordan, with the largest pivot.
    public func eliminated() -> (inverse: simd_float3x3, det: Float) {
        var a = self, b = simd_float3x3(1), det: Float = 1
        for k in 0..<3 {
            var p = k
            for j in k..<3 where Swift.abs(a[j][k]) > Swift.abs(a[p][k]) { p = j }
            if p != k { let u = a[k]; a[k] = a[p]; a[p] = u; let v = b[k]; b[k] = b[p]; b[p] = v; det = -det }
            let q = a[k][k]; det *= q
            a[k] = a[k] / q; b[k] = b[k] / q
            for j in 0..<3 where j != k { let f = a[j][k]; a[j] -= a[k] * f; b[j] -= b[k] * f }
        }
        return (b, det)
    }
    public var inverse: simd_float3x3 { eliminated().inverse }
    @inlinable public static func == (a: simd_float3x3, b: simd_float3x3) -> Bool { a.columns.0 == b.columns.0 && a.columns.1 == b.columns.1 && a.columns.2 == b.columns.2 }
    @inlinable public static func * (a: simd_float3x3, v: SIMD3<Float>) -> SIMD3<Float> { var s = a.columns.0 * v[0]; s += a.columns.1 * v[1]; s += a.columns.2 * v[2]; return s }
    @inlinable public static func * (v: SIMD3<Float>, a: simd_float3x3) -> SIMD3<Float> { SIMD3(simd_dot(v, a.columns.0), simd_dot(v, a.columns.1), simd_dot(v, a.columns.2)) }
    @inlinable public static func * (a: simd_float3x3, b: simd_float3x3) -> simd_float3x3 { simd_float3x3(a * b.columns.0, a * b.columns.1, a * b.columns.2) }
    @inlinable public static func * (s: Float, a: simd_float3x3) -> simd_float3x3 { simd_float3x3(a.columns.0 * s, a.columns.1 * s, a.columns.2 * s) }
    @inlinable public static func * (a: simd_float3x3, s: Float) -> simd_float3x3 { s * a }
    @inlinable public static func + (a: simd_float3x3, b: simd_float3x3) -> simd_float3x3 { simd_float3x3(a.columns.0 + b.columns.0, a.columns.1 + b.columns.1, a.columns.2 + b.columns.2) }
    @inlinable public static func - (a: simd_float3x3, b: simd_float3x3) -> simd_float3x3 { simd_float3x3(a.columns.0 - b.columns.0, a.columns.1 - b.columns.1, a.columns.2 - b.columns.2) }
    @inlinable public static func += (a: inout simd_float3x3, b: simd_float3x3) { a = a + b }
    @inlinable public static func -= (a: inout simd_float3x3, b: simd_float3x3) { a = a - b }
}
@inlinable public func simd_determinant(_ m: simd_float3x3) -> Float { m.determinant }
@inlinable public func simd_inverse(_ m: simd_float3x3) -> simd_float3x3 { m.inverse }
@inlinable public func simd_transpose(_ m: simd_float3x3) -> simd_float3x3 { m.transpose }
public typealias float3x3 = simd_float3x3

public struct simd_float4x4: Equatable, Sendable {
    public var columns: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    @inlinable public init(columns c: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)) { columns = c }
    @inlinable public init(_ c0: SIMD4<Float>, _ c1: SIMD4<Float>, _ c2: SIMD4<Float>, _ c3: SIMD4<Float>) { columns = (c0, c1, c2, c3) }
    @inlinable public init(_ c: [SIMD4<Float>]) { columns = (c[0], c[1], c[2], c[3]) }
    @inlinable public init(rows w: [SIMD4<Float>]) { self.init(SIMD4(w[0][0], w[1][0], w[2][0], w[3][0]), SIMD4(w[0][1], w[1][1], w[2][1], w[3][1]), SIMD4(w[0][2], w[1][2], w[2][2], w[3][2]), SIMD4(w[0][3], w[1][3], w[2][3], w[3][3])) }
    @inlinable public init(diagonal d: SIMD4<Float>) { self.init(SIMD4(d[0], 0, 0, 0), SIMD4(0, d[1], 0, 0), SIMD4(0, 0, d[2], 0), SIMD4(0, 0, 0, d[3])) }
    @inlinable public init(_ s: Float) { self.init(diagonal: SIMD4(repeating: s)) }
    @inlinable public init() { self.init(0) }
    @inlinable public subscript(i: Int) -> SIMD4<Float> {
        get { switch i { case 0: columns.0; case 1: columns.1; case 2: columns.2; default: columns.3 } }
        set { switch i { case 0: columns.0 = newValue; case 1: columns.1 = newValue; case 2: columns.2 = newValue; default: columns.3 = newValue } }
    }
    @inlinable public subscript(c: Int, w: Int) -> Float { get { self[c][w] } set { self[c][w] = newValue } }
    @inlinable public var transpose: simd_float4x4 { simd_float4x4(rows: [columns.0, columns.1, columns.2, columns.3]) }
    @inlinable public var determinant: Float { let c = columns; _ = c; return eliminated().det }
    /// Gauss and Jordan, with the largest pivot.
    public func eliminated() -> (inverse: simd_float4x4, det: Float) {
        var a = self, b = simd_float4x4(1), det: Float = 1
        for k in 0..<4 {
            var p = k
            for j in k..<4 where Swift.abs(a[j][k]) > Swift.abs(a[p][k]) { p = j }
            if p != k { let u = a[k]; a[k] = a[p]; a[p] = u; let v = b[k]; b[k] = b[p]; b[p] = v; det = -det }
            let q = a[k][k]; det *= q
            a[k] = a[k] / q; b[k] = b[k] / q
            for j in 0..<4 where j != k { let f = a[j][k]; a[j] -= a[k] * f; b[j] -= b[k] * f }
        }
        return (b, det)
    }
    public var inverse: simd_float4x4 { eliminated().inverse }
    @inlinable public static func == (a: simd_float4x4, b: simd_float4x4) -> Bool { a.columns.0 == b.columns.0 && a.columns.1 == b.columns.1 && a.columns.2 == b.columns.2 && a.columns.3 == b.columns.3 }
    @inlinable public static func * (a: simd_float4x4, v: SIMD4<Float>) -> SIMD4<Float> { var s = a.columns.0 * v[0]; s += a.columns.1 * v[1]; s += a.columns.2 * v[2]; s += a.columns.3 * v[3]; return s }
    @inlinable public static func * (v: SIMD4<Float>, a: simd_float4x4) -> SIMD4<Float> { SIMD4(simd_dot(v, a.columns.0), simd_dot(v, a.columns.1), simd_dot(v, a.columns.2), simd_dot(v, a.columns.3)) }
    @inlinable public static func * (a: simd_float4x4, b: simd_float4x4) -> simd_float4x4 { simd_float4x4(a * b.columns.0, a * b.columns.1, a * b.columns.2, a * b.columns.3) }
    @inlinable public static func * (s: Float, a: simd_float4x4) -> simd_float4x4 { simd_float4x4(a.columns.0 * s, a.columns.1 * s, a.columns.2 * s, a.columns.3 * s) }
    @inlinable public static func * (a: simd_float4x4, s: Float) -> simd_float4x4 { s * a }
    @inlinable public static func + (a: simd_float4x4, b: simd_float4x4) -> simd_float4x4 { simd_float4x4(a.columns.0 + b.columns.0, a.columns.1 + b.columns.1, a.columns.2 + b.columns.2, a.columns.3 + b.columns.3) }
    @inlinable public static func - (a: simd_float4x4, b: simd_float4x4) -> simd_float4x4 { simd_float4x4(a.columns.0 - b.columns.0, a.columns.1 - b.columns.1, a.columns.2 - b.columns.2, a.columns.3 - b.columns.3) }
    @inlinable public static func += (a: inout simd_float4x4, b: simd_float4x4) { a = a + b }
    @inlinable public static func -= (a: inout simd_float4x4, b: simd_float4x4) { a = a - b }
}
@inlinable public func simd_determinant(_ m: simd_float4x4) -> Float { m.determinant }
@inlinable public func simd_inverse(_ m: simd_float4x4) -> simd_float4x4 { m.inverse }
@inlinable public func simd_transpose(_ m: simd_float4x4) -> simd_float4x4 { m.transpose }
public typealias float4x4 = simd_float4x4

public struct simd_quatf: Equatable, Sendable {
    public var vector: SIMD4<Float>
    @inlinable public init(vector: SIMD4<Float>) { self.vector = vector }
    @inlinable public init(ix: Float, iy: Float, iz: Float, r: Float) { vector = SIMD4(ix, iy, iz, r) }
    @inlinable public init(real: Float, imag: SIMD3<Float>) { vector = SIMD4(imag, real) }
    public init(angle: Float, axis: SIMD3<Float>) { vector = SIMD4(axis * sin(angle / 2), cos(angle / 2)) }
    /// The turn that takes one unit vector to another.
    public init(from a: SIMD3<Float>, to b: SIMD3<Float>) {
        let d = simd_dot(a, b)
        if d < -1 + 1e-6 {
            let side = simd_cross(Swift.abs(a.x) < 0.9 ? SIMD3<Float>(1, 0, 0) : SIMD3<Float>(0, 1, 0), a)
            self.init(angle: .pi, axis: simd_normalize(side)); return
        }
        self = simd_normalize(simd_quatf(real: 1 + d, imag: simd_cross(a, b)))
    }
    public init(_ m: simd_float3x3) {
        let a = m.columns.0, b = m.columns.1, c = m.columns.2, t = a.x + b.y + c.z
        if t >= 0 {
            let r = 2 * (1 + t).squareRoot(); vector = SIMD4((b.z - c.y) / r, (c.x - a.z) / r, (a.y - b.x) / r, r / 4)
        } else if a.x >= b.y, a.x >= c.z {
            let r = 2 * (1 - b.y - c.z + a.x).squareRoot(); vector = SIMD4(r / 4, (b.x + a.y) / r, (c.x + a.z) / r, (b.z - c.y) / r)
        } else if b.y >= c.z {
            let r = 2 * (1 - a.x - c.z + b.y).squareRoot(); vector = SIMD4((b.x + a.y) / r, r / 4, (c.y + b.z) / r, (c.x - a.z) / r)
        } else {
            let r = 2 * (1 - a.x - b.y + c.z).squareRoot(); vector = SIMD4((c.x + a.z) / r, (c.y + b.z) / r, r / 4, (a.y - b.x) / r)
        }
    }
    public init(_ m: simd_float4x4) {
        let c = m.columns
        self.init(simd_float3x3(SIMD3(c.0.x, c.0.y, c.0.z), SIMD3(c.1.x, c.1.y, c.1.z), SIMD3(c.2.x, c.2.y, c.2.z)))
    }
    @inlinable public var real: Float { get { vector.w } set { vector.w = newValue } }
    @inlinable public var imag: SIMD3<Float> { get { SIMD3(vector.x, vector.y, vector.z) } set { vector = SIMD4(newValue, vector.w) } }
    public var angle: Float { 2 * atan2(simd_length(imag), real) }
    public var axis: SIMD3<Float> { simd_normalize(imag) }
    @inlinable public var length: Float { simd_length(vector) }
    @inlinable public var conjugate: simd_quatf { simd_quatf(real: real, imag: -imag) }
    @inlinable public var inverse: simd_quatf { simd_quatf(vector: conjugate.vector / simd_length_squared(vector)) }
    @inlinable public var normalized: simd_quatf { simd_normalize(self) }
    @inlinable public func act(_ v: SIMD3<Float>) -> SIMD3<Float> { let t = simd_cross(imag, v) * 2; return v + t * real + simd_cross(imag, t) }
    @inlinable public static func * (p: simd_quatf, q: simd_quatf) -> simd_quatf {
        simd_quatf(real: p.real * q.real - simd_dot(p.imag, q.imag), imag: q.imag * p.real + p.imag * q.real + simd_cross(p.imag, q.imag))
    }
    @inlinable public static func *= (p: inout simd_quatf, q: simd_quatf) { p = p * q }
    @inlinable public static func * (p: simd_quatf, s: Float) -> simd_quatf { simd_quatf(vector: p.vector * s) }
    @inlinable public static func * (s: Float, p: simd_quatf) -> simd_quatf { p * s }
    @inlinable public static func + (p: simd_quatf, q: simd_quatf) -> simd_quatf { simd_quatf(vector: p.vector + q.vector) }
    @inlinable public static prefix func - (p: simd_quatf) -> simd_quatf { simd_quatf(vector: -p.vector) }
}
@inlinable public func simd_normalize(_ q: simd_quatf) -> simd_quatf { simd_quatf(vector: simd_normalize(q.vector)) }
@inlinable public func simd_inverse(_ q: simd_quatf) -> simd_quatf { q.inverse }
@inlinable public func simd_act(_ q: simd_quatf, _ v: SIMD3<Float>) -> SIMD3<Float> { q.act(v) }
@inlinable public func simd_dot(_ p: simd_quatf, _ q: simd_quatf) -> Float { simd_dot(p.vector, q.vector) }
@inlinable public func simd_length(_ q: simd_quatf) -> Float { q.length }
public func simd_slerp(_ a: simd_quatf, _ b: simd_quatf, _ t: Float) -> simd_quatf {
    var d = simd_dot(a, b), e = b
    if d < 0 { d = -d; e = -b }
    if d > 0.9995 { return simd_normalize(simd_quatf(vector: a.vector + (e.vector - a.vector) * t)) }
    let w = acos(d)
    return simd_quatf(vector: a.vector * (sin((1 - t) * w) / sin(w)) + e.vector * (sin(t * w) / sin(w)))
}
extension simd_float3x3 {
    public init(_ q: simd_quatf) { self.init(q.act(SIMD3(1, 0, 0)), q.act(SIMD3(0, 1, 0)), q.act(SIMD3(0, 0, 1))) }
}
extension simd_float4x4 {
    public init(_ q: simd_quatf) {
        let m = simd_float3x3(q)
        self.init(SIMD4(m[0], 0), SIMD4(m[1], 0), SIMD4(m[2], 0), SIMD4(0, 0, 0, 1))
    }
}

public struct simd_double2x2: Equatable, Sendable {
    public var columns: (SIMD2<Double>, SIMD2<Double>)
    @inlinable public init(columns c: (SIMD2<Double>, SIMD2<Double>)) { columns = c }
    @inlinable public init(_ c0: SIMD2<Double>, _ c1: SIMD2<Double>) { columns = (c0, c1) }
    @inlinable public init(_ c: [SIMD2<Double>]) { columns = (c[0], c[1]) }
    @inlinable public init(rows w: [SIMD2<Double>]) { self.init(SIMD2(w[0][0], w[1][0]), SIMD2(w[0][1], w[1][1])) }
    @inlinable public init(diagonal d: SIMD2<Double>) { self.init(SIMD2(d[0], 0), SIMD2(0, d[1])) }
    @inlinable public init(_ s: Double) { self.init(diagonal: SIMD2(repeating: s)) }
    @inlinable public init() { self.init(0) }
    @inlinable public subscript(i: Int) -> SIMD2<Double> {
        get { switch i { case 0: columns.0; default: columns.1 } }
        set { switch i { case 0: columns.0 = newValue; default: columns.1 = newValue } }
    }
    @inlinable public subscript(c: Int, w: Int) -> Double { get { self[c][w] } set { self[c][w] = newValue } }
    @inlinable public var transpose: simd_double2x2 { simd_double2x2(rows: [columns.0, columns.1]) }
    @inlinable public var determinant: Double { let c = columns; _ = c; return c.0.x * c.1.y - c.1.x * c.0.y }
    /// Gauss and Jordan, with the largest pivot.
    public func eliminated() -> (inverse: simd_double2x2, det: Double) {
        var a = self, b = simd_double2x2(1), det: Double = 1
        for k in 0..<2 {
            var p = k
            for j in k..<2 where Swift.abs(a[j][k]) > Swift.abs(a[p][k]) { p = j }
            if p != k { let u = a[k]; a[k] = a[p]; a[p] = u; let v = b[k]; b[k] = b[p]; b[p] = v; det = -det }
            let q = a[k][k]; det *= q
            a[k] = a[k] / q; b[k] = b[k] / q
            for j in 0..<2 where j != k { let f = a[j][k]; a[j] -= a[k] * f; b[j] -= b[k] * f }
        }
        return (b, det)
    }
    public var inverse: simd_double2x2 { eliminated().inverse }
    @inlinable public static func == (a: simd_double2x2, b: simd_double2x2) -> Bool { a.columns.0 == b.columns.0 && a.columns.1 == b.columns.1 }
    @inlinable public static func * (a: simd_double2x2, v: SIMD2<Double>) -> SIMD2<Double> { var s = a.columns.0 * v[0]; s += a.columns.1 * v[1]; return s }
    @inlinable public static func * (v: SIMD2<Double>, a: simd_double2x2) -> SIMD2<Double> { SIMD2(simd_dot(v, a.columns.0), simd_dot(v, a.columns.1)) }
    @inlinable public static func * (a: simd_double2x2, b: simd_double2x2) -> simd_double2x2 { simd_double2x2(a * b.columns.0, a * b.columns.1) }
    @inlinable public static func * (s: Double, a: simd_double2x2) -> simd_double2x2 { simd_double2x2(a.columns.0 * s, a.columns.1 * s) }
    @inlinable public static func * (a: simd_double2x2, s: Double) -> simd_double2x2 { s * a }
    @inlinable public static func + (a: simd_double2x2, b: simd_double2x2) -> simd_double2x2 { simd_double2x2(a.columns.0 + b.columns.0, a.columns.1 + b.columns.1) }
    @inlinable public static func - (a: simd_double2x2, b: simd_double2x2) -> simd_double2x2 { simd_double2x2(a.columns.0 - b.columns.0, a.columns.1 - b.columns.1) }
    @inlinable public static func += (a: inout simd_double2x2, b: simd_double2x2) { a = a + b }
    @inlinable public static func -= (a: inout simd_double2x2, b: simd_double2x2) { a = a - b }
}
@inlinable public func simd_determinant(_ m: simd_double2x2) -> Double { m.determinant }
@inlinable public func simd_inverse(_ m: simd_double2x2) -> simd_double2x2 { m.inverse }
@inlinable public func simd_transpose(_ m: simd_double2x2) -> simd_double2x2 { m.transpose }
public typealias double2x2 = simd_double2x2

public struct simd_double3x3: Equatable, Sendable {
    public var columns: (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>)
    @inlinable public init(columns c: (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>)) { columns = c }
    @inlinable public init(_ c0: SIMD3<Double>, _ c1: SIMD3<Double>, _ c2: SIMD3<Double>) { columns = (c0, c1, c2) }
    @inlinable public init(_ c: [SIMD3<Double>]) { columns = (c[0], c[1], c[2]) }
    @inlinable public init(rows w: [SIMD3<Double>]) { self.init(SIMD3(w[0][0], w[1][0], w[2][0]), SIMD3(w[0][1], w[1][1], w[2][1]), SIMD3(w[0][2], w[1][2], w[2][2])) }
    @inlinable public init(diagonal d: SIMD3<Double>) { self.init(SIMD3(d[0], 0, 0), SIMD3(0, d[1], 0), SIMD3(0, 0, d[2])) }
    @inlinable public init(_ s: Double) { self.init(diagonal: SIMD3(repeating: s)) }
    @inlinable public init() { self.init(0) }
    @inlinable public subscript(i: Int) -> SIMD3<Double> {
        get { switch i { case 0: columns.0; case 1: columns.1; default: columns.2 } }
        set { switch i { case 0: columns.0 = newValue; case 1: columns.1 = newValue; default: columns.2 = newValue } }
    }
    @inlinable public subscript(c: Int, w: Int) -> Double { get { self[c][w] } set { self[c][w] = newValue } }
    @inlinable public var transpose: simd_double3x3 { simd_double3x3(rows: [columns.0, columns.1, columns.2]) }
    @inlinable public var determinant: Double { let c = columns; _ = c; return simd_dot(c.0, simd_cross(c.1, c.2)) }
    /// Gauss and Jordan, with the largest pivot.
    public func eliminated() -> (inverse: simd_double3x3, det: Double) {
        var a = self, b = simd_double3x3(1), det: Double = 1
        for k in 0..<3 {
            var p = k
            for j in k..<3 where Swift.abs(a[j][k]) > Swift.abs(a[p][k]) { p = j }
            if p != k { let u = a[k]; a[k] = a[p]; a[p] = u; let v = b[k]; b[k] = b[p]; b[p] = v; det = -det }
            let q = a[k][k]; det *= q
            a[k] = a[k] / q; b[k] = b[k] / q
            for j in 0..<3 where j != k { let f = a[j][k]; a[j] -= a[k] * f; b[j] -= b[k] * f }
        }
        return (b, det)
    }
    public var inverse: simd_double3x3 { eliminated().inverse }
    @inlinable public static func == (a: simd_double3x3, b: simd_double3x3) -> Bool { a.columns.0 == b.columns.0 && a.columns.1 == b.columns.1 && a.columns.2 == b.columns.2 }
    @inlinable public static func * (a: simd_double3x3, v: SIMD3<Double>) -> SIMD3<Double> { var s = a.columns.0 * v[0]; s += a.columns.1 * v[1]; s += a.columns.2 * v[2]; return s }
    @inlinable public static func * (v: SIMD3<Double>, a: simd_double3x3) -> SIMD3<Double> { SIMD3(simd_dot(v, a.columns.0), simd_dot(v, a.columns.1), simd_dot(v, a.columns.2)) }
    @inlinable public static func * (a: simd_double3x3, b: simd_double3x3) -> simd_double3x3 { simd_double3x3(a * b.columns.0, a * b.columns.1, a * b.columns.2) }
    @inlinable public static func * (s: Double, a: simd_double3x3) -> simd_double3x3 { simd_double3x3(a.columns.0 * s, a.columns.1 * s, a.columns.2 * s) }
    @inlinable public static func * (a: simd_double3x3, s: Double) -> simd_double3x3 { s * a }
    @inlinable public static func + (a: simd_double3x3, b: simd_double3x3) -> simd_double3x3 { simd_double3x3(a.columns.0 + b.columns.0, a.columns.1 + b.columns.1, a.columns.2 + b.columns.2) }
    @inlinable public static func - (a: simd_double3x3, b: simd_double3x3) -> simd_double3x3 { simd_double3x3(a.columns.0 - b.columns.0, a.columns.1 - b.columns.1, a.columns.2 - b.columns.2) }
    @inlinable public static func += (a: inout simd_double3x3, b: simd_double3x3) { a = a + b }
    @inlinable public static func -= (a: inout simd_double3x3, b: simd_double3x3) { a = a - b }
}
@inlinable public func simd_determinant(_ m: simd_double3x3) -> Double { m.determinant }
@inlinable public func simd_inverse(_ m: simd_double3x3) -> simd_double3x3 { m.inverse }
@inlinable public func simd_transpose(_ m: simd_double3x3) -> simd_double3x3 { m.transpose }
public typealias double3x3 = simd_double3x3

public struct simd_double4x4: Equatable, Sendable {
    public var columns: (SIMD4<Double>, SIMD4<Double>, SIMD4<Double>, SIMD4<Double>)
    @inlinable public init(columns c: (SIMD4<Double>, SIMD4<Double>, SIMD4<Double>, SIMD4<Double>)) { columns = c }
    @inlinable public init(_ c0: SIMD4<Double>, _ c1: SIMD4<Double>, _ c2: SIMD4<Double>, _ c3: SIMD4<Double>) { columns = (c0, c1, c2, c3) }
    @inlinable public init(_ c: [SIMD4<Double>]) { columns = (c[0], c[1], c[2], c[3]) }
    @inlinable public init(rows w: [SIMD4<Double>]) { self.init(SIMD4(w[0][0], w[1][0], w[2][0], w[3][0]), SIMD4(w[0][1], w[1][1], w[2][1], w[3][1]), SIMD4(w[0][2], w[1][2], w[2][2], w[3][2]), SIMD4(w[0][3], w[1][3], w[2][3], w[3][3])) }
    @inlinable public init(diagonal d: SIMD4<Double>) { self.init(SIMD4(d[0], 0, 0, 0), SIMD4(0, d[1], 0, 0), SIMD4(0, 0, d[2], 0), SIMD4(0, 0, 0, d[3])) }
    @inlinable public init(_ s: Double) { self.init(diagonal: SIMD4(repeating: s)) }
    @inlinable public init() { self.init(0) }
    @inlinable public subscript(i: Int) -> SIMD4<Double> {
        get { switch i { case 0: columns.0; case 1: columns.1; case 2: columns.2; default: columns.3 } }
        set { switch i { case 0: columns.0 = newValue; case 1: columns.1 = newValue; case 2: columns.2 = newValue; default: columns.3 = newValue } }
    }
    @inlinable public subscript(c: Int, w: Int) -> Double { get { self[c][w] } set { self[c][w] = newValue } }
    @inlinable public var transpose: simd_double4x4 { simd_double4x4(rows: [columns.0, columns.1, columns.2, columns.3]) }
    @inlinable public var determinant: Double { let c = columns; _ = c; return eliminated().det }
    /// Gauss and Jordan, with the largest pivot.
    public func eliminated() -> (inverse: simd_double4x4, det: Double) {
        var a = self, b = simd_double4x4(1), det: Double = 1
        for k in 0..<4 {
            var p = k
            for j in k..<4 where Swift.abs(a[j][k]) > Swift.abs(a[p][k]) { p = j }
            if p != k { let u = a[k]; a[k] = a[p]; a[p] = u; let v = b[k]; b[k] = b[p]; b[p] = v; det = -det }
            let q = a[k][k]; det *= q
            a[k] = a[k] / q; b[k] = b[k] / q
            for j in 0..<4 where j != k { let f = a[j][k]; a[j] -= a[k] * f; b[j] -= b[k] * f }
        }
        return (b, det)
    }
    public var inverse: simd_double4x4 { eliminated().inverse }
    @inlinable public static func == (a: simd_double4x4, b: simd_double4x4) -> Bool { a.columns.0 == b.columns.0 && a.columns.1 == b.columns.1 && a.columns.2 == b.columns.2 && a.columns.3 == b.columns.3 }
    @inlinable public static func * (a: simd_double4x4, v: SIMD4<Double>) -> SIMD4<Double> { var s = a.columns.0 * v[0]; s += a.columns.1 * v[1]; s += a.columns.2 * v[2]; s += a.columns.3 * v[3]; return s }
    @inlinable public static func * (v: SIMD4<Double>, a: simd_double4x4) -> SIMD4<Double> { SIMD4(simd_dot(v, a.columns.0), simd_dot(v, a.columns.1), simd_dot(v, a.columns.2), simd_dot(v, a.columns.3)) }
    @inlinable public static func * (a: simd_double4x4, b: simd_double4x4) -> simd_double4x4 { simd_double4x4(a * b.columns.0, a * b.columns.1, a * b.columns.2, a * b.columns.3) }
    @inlinable public static func * (s: Double, a: simd_double4x4) -> simd_double4x4 { simd_double4x4(a.columns.0 * s, a.columns.1 * s, a.columns.2 * s, a.columns.3 * s) }
    @inlinable public static func * (a: simd_double4x4, s: Double) -> simd_double4x4 { s * a }
    @inlinable public static func + (a: simd_double4x4, b: simd_double4x4) -> simd_double4x4 { simd_double4x4(a.columns.0 + b.columns.0, a.columns.1 + b.columns.1, a.columns.2 + b.columns.2, a.columns.3 + b.columns.3) }
    @inlinable public static func - (a: simd_double4x4, b: simd_double4x4) -> simd_double4x4 { simd_double4x4(a.columns.0 - b.columns.0, a.columns.1 - b.columns.1, a.columns.2 - b.columns.2, a.columns.3 - b.columns.3) }
    @inlinable public static func += (a: inout simd_double4x4, b: simd_double4x4) { a = a + b }
    @inlinable public static func -= (a: inout simd_double4x4, b: simd_double4x4) { a = a - b }
}
@inlinable public func simd_determinant(_ m: simd_double4x4) -> Double { m.determinant }
@inlinable public func simd_inverse(_ m: simd_double4x4) -> simd_double4x4 { m.inverse }
@inlinable public func simd_transpose(_ m: simd_double4x4) -> simd_double4x4 { m.transpose }
public typealias double4x4 = simd_double4x4

public struct simd_quatd: Equatable, Sendable {
    public var vector: SIMD4<Double>
    @inlinable public init(vector: SIMD4<Double>) { self.vector = vector }
    @inlinable public init(ix: Double, iy: Double, iz: Double, r: Double) { vector = SIMD4(ix, iy, iz, r) }
    @inlinable public init(real: Double, imag: SIMD3<Double>) { vector = SIMD4(imag, real) }
    public init(angle: Double, axis: SIMD3<Double>) { vector = SIMD4(axis * sin(angle / 2), cos(angle / 2)) }
    /// The turn that takes one unit vector to another.
    public init(from a: SIMD3<Double>, to b: SIMD3<Double>) {
        let d = simd_dot(a, b)
        if d < -1 + 1e-6 {
            let side = simd_cross(Swift.abs(a.x) < 0.9 ? SIMD3<Double>(1, 0, 0) : SIMD3<Double>(0, 1, 0), a)
            self.init(angle: .pi, axis: simd_normalize(side)); return
        }
        self = simd_normalize(simd_quatd(real: 1 + d, imag: simd_cross(a, b)))
    }
    public init(_ m: simd_double3x3) {
        let a = m.columns.0, b = m.columns.1, c = m.columns.2, t = a.x + b.y + c.z
        if t >= 0 {
            let r = 2 * (1 + t).squareRoot(); vector = SIMD4((b.z - c.y) / r, (c.x - a.z) / r, (a.y - b.x) / r, r / 4)
        } else if a.x >= b.y, a.x >= c.z {
            let r = 2 * (1 - b.y - c.z + a.x).squareRoot(); vector = SIMD4(r / 4, (b.x + a.y) / r, (c.x + a.z) / r, (b.z - c.y) / r)
        } else if b.y >= c.z {
            let r = 2 * (1 - a.x - c.z + b.y).squareRoot(); vector = SIMD4((b.x + a.y) / r, r / 4, (c.y + b.z) / r, (c.x - a.z) / r)
        } else {
            let r = 2 * (1 - a.x - b.y + c.z).squareRoot(); vector = SIMD4((c.x + a.z) / r, (c.y + b.z) / r, r / 4, (a.y - b.x) / r)
        }
    }
    public init(_ m: simd_double4x4) {
        let c = m.columns
        self.init(simd_double3x3(SIMD3(c.0.x, c.0.y, c.0.z), SIMD3(c.1.x, c.1.y, c.1.z), SIMD3(c.2.x, c.2.y, c.2.z)))
    }
    @inlinable public var real: Double { get { vector.w } set { vector.w = newValue } }
    @inlinable public var imag: SIMD3<Double> { get { SIMD3(vector.x, vector.y, vector.z) } set { vector = SIMD4(newValue, vector.w) } }
    public var angle: Double { 2 * atan2(simd_length(imag), real) }
    public var axis: SIMD3<Double> { simd_normalize(imag) }
    @inlinable public var length: Double { simd_length(vector) }
    @inlinable public var conjugate: simd_quatd { simd_quatd(real: real, imag: -imag) }
    @inlinable public var inverse: simd_quatd { simd_quatd(vector: conjugate.vector / simd_length_squared(vector)) }
    @inlinable public var normalized: simd_quatd { simd_normalize(self) }
    @inlinable public func act(_ v: SIMD3<Double>) -> SIMD3<Double> { let t = simd_cross(imag, v) * 2; return v + t * real + simd_cross(imag, t) }
    @inlinable public static func * (p: simd_quatd, q: simd_quatd) -> simd_quatd {
        simd_quatd(real: p.real * q.real - simd_dot(p.imag, q.imag), imag: q.imag * p.real + p.imag * q.real + simd_cross(p.imag, q.imag))
    }
    @inlinable public static func *= (p: inout simd_quatd, q: simd_quatd) { p = p * q }
    @inlinable public static func * (p: simd_quatd, s: Double) -> simd_quatd { simd_quatd(vector: p.vector * s) }
    @inlinable public static func * (s: Double, p: simd_quatd) -> simd_quatd { p * s }
    @inlinable public static func + (p: simd_quatd, q: simd_quatd) -> simd_quatd { simd_quatd(vector: p.vector + q.vector) }
    @inlinable public static prefix func - (p: simd_quatd) -> simd_quatd { simd_quatd(vector: -p.vector) }
}
@inlinable public func simd_normalize(_ q: simd_quatd) -> simd_quatd { simd_quatd(vector: simd_normalize(q.vector)) }
@inlinable public func simd_inverse(_ q: simd_quatd) -> simd_quatd { q.inverse }
@inlinable public func simd_act(_ q: simd_quatd, _ v: SIMD3<Double>) -> SIMD3<Double> { q.act(v) }
@inlinable public func simd_dot(_ p: simd_quatd, _ q: simd_quatd) -> Double { simd_dot(p.vector, q.vector) }
@inlinable public func simd_length(_ q: simd_quatd) -> Double { q.length }
public func simd_slerp(_ a: simd_quatd, _ b: simd_quatd, _ t: Double) -> simd_quatd {
    var d = simd_dot(a, b), e = b
    if d < 0 { d = -d; e = -b }
    if d > 0.9995 { return simd_normalize(simd_quatd(vector: a.vector + (e.vector - a.vector) * t)) }
    let w = acos(d)
    return simd_quatd(vector: a.vector * (sin((1 - t) * w) / sin(w)) + e.vector * (sin(t * w) / sin(w)))
}
extension simd_double3x3 {
    public init(_ q: simd_quatd) { self.init(q.act(SIMD3(1, 0, 0)), q.act(SIMD3(0, 1, 0)), q.act(SIMD3(0, 0, 1))) }
}
extension simd_double4x4 {
    public init(_ q: simd_quatd) {
        let m = simd_double3x3(q)
        self.init(SIMD4(m[0], 0), SIMD4(m[1], 0), SIMD4(m[2], 0), SIMD4(0, 0, 0, 1))
    }
}

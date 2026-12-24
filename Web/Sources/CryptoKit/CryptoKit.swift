// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
/// SHA-256, as FIPS 180-4 has it.
public struct SHA256 {
    public struct Digest: Sequence, Sendable { let bytes: [UInt8]; public func makeIterator() -> IndexingIterator<[UInt8]> { bytes.makeIterator() } }
    private static let k: [UInt32] = {
        var out = [UInt32](), n = 2
        while out.count < 64 {
            if !(2..<n).contains(where: { n % $0 == 0 }) { let r = cbrt(Double(n)); out.append(UInt32((r - r.rounded(.down)) * 4294967296)) }
            n += 1
        }
        return out
    }()
    private var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
    private var held = [UInt8](), count: UInt64 = 0
    public init() {}
    public static func hash(data: Data) -> Digest { var s = SHA256(); s.update(data: data); return s.finalize() }
    public mutating func update(data: Data) { data.withUnsafeBytes { update(bufferPointer: $0) } }
    public mutating func update(bufferPointer b: UnsafeRawBufferPointer) {
        count += UInt64(b.count); held.append(contentsOf: b)
        var at = 0
        while held.count - at >= 64 { block(at); at += 64 }
        held.removeFirst(at)
    }
    public func finalize() -> Digest {
        var s = self
        s.held.append(0x80); while s.held.count % 64 != 56 { s.held.append(0) }
        for i in (0..<8).reversed() { s.held.append(UInt8(truncatingIfNeeded: (count * 8) >> UInt64(i * 8))) }
        for at in stride(from: 0, to: s.held.count, by: 64) { s.block(at) }
        return Digest(bytes: s.h.flatMap { w in [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: w >> UInt32($0)) } })
    }
    private mutating func block(_ at: Int) {
        func r(_ x: UInt32, _ n: UInt32) -> UInt32 { x >> n | x << (32 - n) }
        var w = [UInt32](repeating: 0, count: 64)
        for i in 0..<16 { let j = at + i * 4; w[i] = UInt32(held[j]) << 24 | UInt32(held[j + 1]) << 16 | UInt32(held[j + 2]) << 8 | UInt32(held[j + 3]) }
        for i in 16..<64 {
            let a = r(w[i - 15], 7) ^ r(w[i - 15], 18) ^ w[i - 15] >> 3, b = r(w[i - 2], 17) ^ r(w[i - 2], 19) ^ w[i - 2] >> 10
            w[i] = w[i - 16] &+ a &+ w[i - 7] &+ b
        }
        var v = h
        for i in 0..<64 {
            let s1 = r(v[4], 6) ^ r(v[4], 11) ^ r(v[4], 25), ch = v[4] & v[5] ^ ~v[4] & v[6]
            let t1 = v[7] &+ s1 &+ ch &+ Self.k[i] &+ w[i]
            let s0 = r(v[0], 2) ^ r(v[0], 13) ^ r(v[0], 22), mj = v[0] & v[1] ^ v[0] & v[2] ^ v[1] & v[2]
            v = [t1 &+ s0 &+ mj, v[0], v[1], v[2], v[3] &+ t1, v[4], v[5], v[6]]
        }
        for i in 0..<8 { h[i] = h[i] &+ v[i] }
    }
}

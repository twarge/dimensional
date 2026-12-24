// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

public typealias Bytef = UInt8
public typealias uInt = UInt32
public typealias uLong = UInt
private let table: [UInt32] = (0..<256).map { n in (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xedb8_8320 ^ c >> 1 : c >> 1 } }
public func crc32(_ crc: uLong, _ p: UnsafePointer<UInt8>?, _ n: uInt) -> uLong {
    guard let p else { return 0 }
    var c = ~UInt32(crc)
    for i in 0..<Int(n) { c = table[Int(UInt8(truncatingIfNeeded: c) ^ p[i])] ^ c >> 8 }
    return uLong(~c)
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

// nothing is packed or unpacked here. A document's text is not.
public struct compression_algorithm: Sendable { let raw: Int }
public let COMPRESSION_ZLIB = compression_algorithm(raw: 0), COMPRESSION_LZFSE = compression_algorithm(raw: 1), COMPRESSION_LZ4 = compression_algorithm(raw: 2)
public func compression_decode_buffer(_ o: UnsafeMutablePointer<UInt8>, _ n: Int, _ i: UnsafePointer<UInt8>, _ m: Int, _ s: UnsafeMutableRawPointer?, _ a: compression_algorithm) -> Int { 0 }
public func compression_encode_buffer(_ o: UnsafeMutablePointer<UInt8>, _ n: Int, _ i: UnsafePointer<UInt8>, _ m: Int, _ s: UnsafeMutableRawPointer?, _ a: compression_algorithm) -> Int { 0 }

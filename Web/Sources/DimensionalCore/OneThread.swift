// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

// What the core asks of the system that a web page has not got: threads, files' attributes, packed data. This file is
// the page's alone, and in no other build of the core.

import Foundation
/// What the core asks of Dispatch and of threads, where there is one thread.
func onDeepStack<T>(_ work: @escaping () -> T) -> T { work() }
func autoreleasepool<T>(_ work: () throws -> T) rethrows -> T { try work() }
final class DispatchQueue: Sendable {
    enum QoS { case utility, userInitiated }
    init(label: String, qos: QoS) {}
    static func concurrentPerform(iterations: Int, execute work: (Int) -> Void) { for index in 0..<iterations { work(index) } }
    func async(execute work: @escaping () -> Void) { work() }
    func sync<R>(execute work: () throws -> R) rethrows -> R { try work() }
}
/// A list in words, as English has it.
enum ListFormatter {
    static func localizedString(byJoining strings: [String]) -> String {
        switch strings.count {
        case 0: ""
        case 1: strings[0]
        case 2: strings[0] + " and " + strings[1]
        default: strings.dropLast().joined(separator: ", ") + ", and " + strings[strings.count - 1]
        }
    }
}
/// A file here has no attributes.
func getxattr(_ p: String, _ n: String, _ v: UnsafeMutableRawPointer?, _ s: Int, _ o: UInt32, _ f: Int32) -> Int { -1 }
@discardableResult func setxattr(_ p: String, _ n: String, _ v: UnsafeRawPointer?, _ s: Int, _ o: UInt32, _ f: Int32) -> Int32 { -1 }
/// One thread is as urgent as another.
typealias qos_class_t = UInt32
let QOS_CLASS_USER_INTERACTIVE: qos_class_t = 0x21, QOS_CLASS_USER_INITIATED: qos_class_t = 0x19, QOS_CLASS_UTILITY: qos_class_t = 0x11
let QOS_CLASS_BACKGROUND: qos_class_t = 0x09, QOS_CLASS_DEFAULT: qos_class_t = 0x15
func qos_class_self() -> qos_class_t { QOS_CLASS_DEFAULT }
@discardableResult func pthread_set_qos_class_self_np(_ q: qos_class_t, _ r: Int32) -> Int32 { 0 }
extension NSData {
    enum CompressionAlgorithm { case lzfse, lz4, zlib, lzma }
    func compressed(using: CompressionAlgorithm) throws -> NSData { throw CocoaError(.featureUnsupported) }
    func decompressed(using: CompressionAlgorithm) throws -> NSData { throw CocoaError(.featureUnsupported) }
}
extension URL { static var cachesDirectory: URL { URL(fileURLWithPath: "/caches") } }

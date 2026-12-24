// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

// one thread, so a lock is its value.
public final class OSAllocatedUnfairLock<State>: @unchecked Sendable {
    private var state: State
    public init(initialState: State) { state = initialState }
    public func withLock<R>(_ body: (inout State) throws -> R) rethrows -> R { try body(&state) }
    public func withLockUnchecked<R>(_ body: (inout State) throws -> R) rethrows -> R { try body(&state) }
}
public struct OSSignpostID: Sendable {}
public struct OSSignpostIntervalState: Sendable {}
public struct OSSignposter: Sendable {
    public enum Category: Sendable { case pointsOfInterest }
    public init(subsystem: String, category: Category) {}
    public func makeSignpostID() -> OSSignpostID { OSSignpostID() }
    public func beginInterval(_ name: StaticString, id: OSSignpostID) -> OSSignpostIntervalState { OSSignpostIntervalState() }
    public func endInterval(_ name: StaticString, _ state: OSSignpostIntervalState) {}
}
public struct OSLogPrivacy: Sendable { public static let `public` = OSLogPrivacy() }
public struct OSLogMessage: ExpressibleByStringInterpolation {
    public struct StringInterpolation: StringInterpolationProtocol {
        var text = ""
        public init(literalCapacity: Int, interpolationCount: Int) {}
        public mutating func appendLiteral(_ literal: String) { text += literal }
        public mutating func appendInterpolation<T>(_ value: @autoclosure () -> T, privacy: OSLogPrivacy = .public) { text += "\(value())" }
    }
    let text: String
    public init(stringLiteral value: String) { text = value }
    public init(stringInterpolation: StringInterpolation) { text = stringInterpolation.text }
}
public struct Logger: Sendable {
    public init(subsystem: String, category: String) {}
    public func info(_ m: OSLogMessage) { print(m.text) }
    public func error(_ m: OSLogMessage) { print(m.text) }
    public func debug(_ m: OSLogMessage) {}
}

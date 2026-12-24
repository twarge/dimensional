// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import os

/// Marks where the time goes, for Instruments.
///
/// Each stretch of work that can be slow — a history built, one kernel
/// operation, a solid tessellated, a heat study solved, a drawing's lines
/// worked out, a ray-traced pass — is an interval on the Points of Interest
/// track, under the name given here. Nothing is recorded unless Instruments
/// is watching, and then it costs next to nothing.
public enum Trace {
    public static let signposter = OSSignposter(subsystem: "com.twarge.app.dimensional", category: .pointsOfInterest)
    /// What is worth saying in the log: files that could not be read, a
    /// build that failed in a way the window does not show.
    public static let log = Logger(subsystem: "com.twarge.app.dimensional", category: "app")

    /// One stretch of work under way. It ends when `end()` is called.
    public struct Interval {
        let name: StaticString
        let state: OSSignpostIntervalState

        public func end() {
            Trace.signposter.endInterval(name, state)
        }
    }

    public static func begin(_ name: StaticString) -> Interval {
        Interval(name: name, state: signposter.beginInterval(name, id: signposter.makeSignpostID()))
    }
}

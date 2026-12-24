// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import os

/// Hands things over, off the thread they come from, to something that may
/// be slow to take them or never come back.
///
/// Whoever hands a thing in goes on at once. They are taken one at a time,
/// so that a hand-over that does not come back holds one thread and no
/// more, and while a thing waits its turn a newer one of the same key takes
/// its place, so that they do not pile up behind it: only the newest is
/// ever wanted.
public final class NewestHandOff<Key: Hashable & Sendable, Thing: Sendable>: Sendable {
    /// A thread of its own, not one of the few that Swift's tasks share,
    /// which are not to be held waiting.
    private let queue: DispatchQueue
    private let waiting = OSAllocatedUnfairLock<[Key: Thing]>(initialState: [:])
    private let take: @Sendable (Thing, Key) -> Void

    public init(label: String, take: @escaping @Sendable (Thing, Key) -> Void) {
        queue = DispatchQueue(label: label, qos: .utility)
        self.take = take
    }

    /// Hands in `thing`, in place of any of the same key not yet taken.
    public func hand(_ thing: Thing, for key: Key) {
        // One that waits has its turn coming, and what is taken then is
        // whatever is newest.
        let hasTurn = waiting.withLock { $0.updateValue(thing, forKey: key) != nil }
        guard !hasTurn else { return }
        queue.async { [self] in
            guard let newest = waiting.withLock({ $0.removeValue(forKey: key) }) else { return }
            take(newest, key)
        }
    }
}

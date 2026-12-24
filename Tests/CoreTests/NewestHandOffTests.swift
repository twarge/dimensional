// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import Testing
import os
@testable import DimensionalCore

/// What Spotlight is told goes through a `NewestHandOff`, since the system
/// may keep whoever tells it waiting, for good in some cases.
struct NewestHandOffTests {
    @Test func aHandOverThatDoesNotComeBackHoldsNobodyAndNothingPilesUpBehindIt() async {
        let taken = OSAllocatedUnfairLock<[String]>(initialState: [])
        let stuck = DispatchSemaphore(value: 0)
        let (steps, step) = AsyncStream.makeStream(of: Void.self)
        let handOff = NewestHandOff<String, Int>(label: "test") { thing, key in
            taken.withLock { $0.append("\(key)\(thing)") }
            step.yield()
            if thing == 0 { stuck.wait() }
        }
        var next = steps.makeAsyncIterator()
        handOff.hand(0, for: "a")
        await next.next()
        // Each of these comes back though the first has not, and none is
        // taken beside it.
        for thing in 1...50 { handOff.hand(thing, for: "a") }
        handOff.hand(1, for: "b")
        #expect(taken.withLock { $0 } == ["a0"])
        // Once it does come back, the newest of each is taken, once.
        stuck.signal()
        await next.next()
        await next.next()
        #expect(taken.withLock { $0 } == ["a0", "a50", "b1"])
        // And what comes after that has a turn of its own.
        handOff.hand(51, for: "a")
        await next.next()
        #expect(taken.withLock { $0.last } == "a51")
    }
}

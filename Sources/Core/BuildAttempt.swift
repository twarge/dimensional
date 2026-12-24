// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import os

/// One build under way, for whoever asked for it to wait on, stop, or give
/// up on.
///
/// A window builds one history at a time and shows each as it comes. A
/// change made while one is building makes that one's model unwanted: it
/// is stopped (`stop`), and what comes of it is nothing, which is what
/// `result()` then hands back however far it had got, so that a model
/// nobody wants is never shown over one they do. Where the build does not
/// stop, being in something of the kernel's that does not look, whoever
/// waits can give up on it (`giveUp`): they are handed nothing at once,
/// and whatever the build makes when it does come back goes nowhere.
public final class BuildAttempt: Sendable {
    /// What stops the build: handed to the work, and looked at by it.
    public let stop = BuildStop()

    private struct State {
        var isOver = false
        var made: Evaluation?
        var waiting: CheckedContinuation<Evaluation?, Never>?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Starts `work`, which builds and is to stop when what it is handed
    /// says to.
    public init(_ work: @escaping @Sendable (BuildStop) async -> Evaluation) {
        let stop = stop
        Task {
            let made = await work(stop)
            // Stopped, it is as far as the build got and not a model. One
            // told to stop as it finished is whole, and is one.
            settle(made.isStopped ? nil : made)
        }
    }

    /// What the build made: nil where it was stopped before it was done,
    /// or given up on. To be asked for once.
    public func result() async -> Evaluation? {
        await withCheckedContinuation { continuation in
            let made: Evaluation?? = state.withLock { state in
                guard state.isOver else {
                    state.waiting = continuation
                    return nil
                }
                return .some(state.made)
            }
            if let made { continuation.resume(returning: made) }
        }
    }

    /// Stops the build and stops waiting for it: `result()` hands back nil
    /// now, and nothing the build does after changes that.
    public func giveUp() {
        stop.stop()
        settle(nil)
    }

    /// The build is over, with `made` or with nothing: only the first to
    /// say so is heard.
    private func settle(_ made: Evaluation?) {
        let waiting: CheckedContinuation<Evaluation?, Never>? = state.withLock { state in
            guard !state.isOver else { return nil }
            state.isOver = true
            state.made = made
            defer { state.waiting = nil }
            return state.waiting
        }
        waiting?.resume(returning: made)
    }
}

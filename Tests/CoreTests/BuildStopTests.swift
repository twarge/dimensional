// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import Testing
import os
@testable import DimensionalCore

/// A build stopped partway (`BuildStop`), what the next build makes of
/// what it left, and whose model is handed to whoever waits for a build
/// that was stopped or given up on (`BuildAttempt`).
struct BuildStopTests {
    /// A plate with three holes cut through it one after another, so that
    /// a change to the plate builds it and each cut again, in that order.
    private let text = """
    Body = body() {
      plate = box(length = 60, width = 40, height = 8, position = [30, 20, 4])
      one = cylinder(radius = 3, height = 20, position = [15, 20, 4], union = false)
      first = cut(one)
      two = cylinder(radius = 3, height = 20, position = [30, 20, 4], union = false)
      second = cut(two)
      three = cylinder(radius = 3, height = 20, position = [45, 20, 4], union = false)
      third = cut(three)
    }
    """

    /// The document, and it with the plate made `height` thick.
    private func contents(height: Double? = nil) throws -> DocumentContents {
        try Self.thickened(DocumentContents(script: text, settling: false), to: height)
    }

    private static func thickened(_ contents: DocumentContents, to height: Double?) throws -> DocumentContents {
        guard let height else { return contents }
        var contents = contents
        let index = try #require(contents.features.firstIndex { $0.name == "plate" })
        guard case var .box(box) = contents.features[index].kind else {
            Issue.record("the plate is a box")
            return contents
        }
        box.height = height
        contents.features[index].kind = .box(box)
        return contents
    }

    /// What is left of a plate `height` thick with the three holes through it.
    private func volume(height: Double) -> Double { 60 * 40 * height - 3 * Double.pi * 9 * height }

    private func builtVolume(_ evaluation: Evaluation, of contents: DocumentContents) throws -> Double {
        let third = try #require(contents.features.first { $0.name == "third" })
        return try #require(evaluation.states[third.id]?.info?.volume)
    }

    /// Stops `stop` when a build has got to the feature it builds `nth`,
    /// counted from one: the build says how far it has got as it starts on
    /// each, so that feature is the one it is stopped in the middle of.
    private func stopping(_ stop: BuildStop, atFeature nth: Int) -> @Sendable (Double) -> Void {
        let told = OSAllocatedUnfairLock(initialState: 0)
        return { _ in
            let count = told.withLock { $0 += 1; return $0 }
            if count == nth { stop.stop() }
        }
    }

    @Test func aBuildStoppedBetweenFeaturesSaysItWasStoppedAndNothingFailed() async throws {
        let before = try contents()
        let evaluator = Evaluator()
        let whole = await evaluator.evaluate(before)
        #expect(!whole.isStopped && whole.failures == 0)

        // The plate and the first cut are built; it is stopped as it
        // starts on the second.
        let stop = BuildStop()
        let after = try Self.thickened(before, to: 10)
        let stopped = await evaluator.evaluate(after, progress: stopping(stop, atFeature: 3), stop: stop)
        #expect(stopped.isStopped)
        // Not the model, and no feature is said to have failed: there is
        // nothing in it to show.
        #expect(stopped.failures == 0)
        #expect(stopped.states.isEmpty)
        #expect(stopped.model.parts.isEmpty)
    }

    @Test func theBuildAfterAStoppedOneBuildsOnlyWhatThatOneHadNotGotTo() async throws {
        let before = try contents(), after = try Self.thickened(before, to: 10)

        // Built again whole, the change to the plate builds the plate and
        // the three cuts, and not the cylinders they are cut with.
        let reference = Evaluator()
        _ = await reference.evaluate(before)
        let again = await reference.evaluate(after)
        #expect(again.rebuilt == 4 && again.failures == 0)

        // Stopped as it starts on the second cut, and built again: the
        // plate and the first cut are taken as the stopped build left them.
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(before)
        let stop = BuildStop()
        let stopped = await evaluator.evaluate(after, progress: stopping(stop, atFeature: 3), stop: stop)
        #expect(stopped.isStopped)
        let restarted = await evaluator.evaluate(after)
        #expect(!restarted.isStopped)
        #expect(restarted.rebuilt == 2)
        // And what it comes to is what the whole build came to, with no
        // feature left saying it was stopped.
        #expect(restarted.failures == 0)
        #expect(restarted.states.values.allSatisfy { $0.error == nil })
        let left = try builtVolume(restarted, of: after), whole = try builtVolume(again, of: after)
        #expect(abs(left - volume(height: 10)) < 1e-3)
        #expect(abs(left - whole) < 1e-9)
        #expect(restarted.model.parts.count == again.model.parts.count)
    }

    @Test func aBuildStoppedForNewValuesIsBuiltWithThoseAndKeepsNothingOfTheOld() async throws {
        let before = try contents()
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(before)

        // Stopped in the middle of the first cut of a plate 10 thick, and
        // then asked for one 12 thick: nothing of the 10 is in it.
        let stop = BuildStop()
        let stopped = await evaluator.evaluate(
            try Self.thickened(before, to: 10), progress: stopping(stop, atFeature: 2), stop: stop
        )
        #expect(stopped.isStopped)
        let newest = try Self.thickened(before, to: 12)
        let built = await evaluator.evaluate(newest)
        #expect(built.rebuilt == 4 && built.failures == 0)
        let thick = try builtVolume(built, of: newest)
        #expect(abs(thick - volume(height: 12)) < 1e-3)

        // And back to what was built first, which the stopped build did
        // not get as far as replacing past the plate.
        let back = await evaluator.evaluate(before)
        #expect(back.failures == 0)
        let thin = try builtVolume(back, of: before)
        #expect(abs(thin - volume(height: 8)) < 1e-3)
    }

    @Test func aBuildStoppedBeforeItBeginsBuildsNothing() async throws {
        let contents = try contents()
        let evaluator = Evaluator()
        let stop = BuildStop()
        stop.stop()
        let stopped = await evaluator.evaluate(contents, stop: stop)
        #expect(stopped.isStopped && stopped.rebuilt == 0)
        // The same evaluator then builds it all, none the worse.
        let built = await evaluator.evaluate(contents)
        #expect(!built.isStopped && built.failures == 0)
        let left = try builtVolume(built, of: contents)
        #expect(abs(left - volume(height: 8)) < 1e-3)
    }

    @Test func aSupersededBuildHandsBackNothingAndTheNewerOneItsModel() async throws {
        let before = try contents()
        let older = try Self.thickened(before, to: 10), newer = try Self.thickened(before, to: 12)
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(before)

        // As a window builds: one at a time, each shown as it comes. The
        // older is stopped partway, as a change made meanwhile stops it.
        var shown = [Double]()
        let first = BuildAttempt { stop in
            await evaluator.evaluate(older, progress: stopping(stop, atFeature: 2), stop: stop)
        }
        if let made = await first.result() { shown.append(try builtVolume(made, of: older)) }
        let second = BuildAttempt { stop in await evaluator.evaluate(newer, stop: stop) }
        if let made = await second.result() { shown.append(try builtVolume(made, of: newer)) }

        #expect(shown.count == 1)
        #expect(abs((shown.first ?? 0) - volume(height: 12)) < 1e-3)
    }

    @Test func aBuildGivenUpOnHandsBackNothingWhateverItMakesAfter() async throws {
        let contents = try contents()
        let evaluator = Evaluator()
        // A build held where it cannot be stopped, as the kernel is in
        // something that does not look.
        let (held, release) = AsyncStream.makeStream(of: Void.self)
        let (finished, finish) = AsyncStream.makeStream(of: Bool.self)
        let attempt = BuildAttempt { _ in
            for await _ in held { break }
            // It comes back in the end, with a whole model, to nobody.
            let made = await evaluator.evaluate(contents)
            finish.yield(made.isStopped)
            return made
        }
        attempt.giveUp()
        #expect(attempt.stop.isStopped)
        let made = await attempt.result()
        #expect(made == nil)

        release.yield()
        var cameBackStopped: Bool?
        for await value in finished {
            cameBackStopped = value
            break
        }
        #expect(cameBackStopped == false)
    }

    @Test func aBuildToldToStopAsItFinishesIsStillAModel() async throws {
        let contents = try contents()
        let evaluator = Evaluator()
        let attempt = BuildAttempt { stop in
            let made = await evaluator.evaluate(contents, stop: stop)
            stop.stop()
            return made
        }
        let made = try #require(await attempt.result())
        #expect(!made.isStopped && made.failures == 0)
    }
}

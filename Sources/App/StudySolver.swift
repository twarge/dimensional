// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import Foundation

// A window's studies are solved apart from its builds (StudySolving.swift,
// in the Core). A build is over as soon as the model is built: it draws a
// study's results where they are of the parts as they are now, and the
// parts in their own colors where they are not, and leaves the solving
// here, and setting a stress study up too, which takes a while where its
// cells are fine. That waits for the builds to be quiet a moment, and is
// done one study at a time, on a thread of its own:
//
// - The study that is open is solved first, and as urgently as the user's
//   own work (User-initiated). One that is not is solved as the least
//   urgent work there is (Background), with what the machine has spare,
//   and is set aside, to be solved again after, as soon as the open one is
//   wanting (`StudyWork.setsAside`): it never waits behind another.
// - A build comes first. While one runs, the study being solved is worked
//   at Background, and none begins until the builds have stopped. A study
//   whose parts have moved on since it began is stopped where it is
//   (`StudyHandle`), and the parts as they are now are solved instead.
// - The Solve tile pauses it all (`solvesStudies`), and a window starts
//   paused. Paused, nothing is solved; but where answers are kept between
//   launches (`StudyCache`), the one for the parts as they are is still
//   looked for, quietly, and shown. The study that is open is still set
//   up, for its fixtures and loads to be drawn where they are.

/// A study being solved apart from the builds. Let go, it is stopped:
/// nothing goes on solving for what no build wants, or for a window that is
/// gone.
final class StudyUnderWay {
    let work: StudyWork
    let handle: StudyHandle
    /// Whether it is only looked for among the answers kept.
    let looksOnly: Bool
    /// Whether it is the study that is open, as the last build said: it may
    /// have been opened, or shut, since it began.
    var isOpen: Bool

    init(_ work: StudyWork, handle: StudyHandle, looksOnly: Bool) {
        self.work = work
        self.handle = handle
        self.looksOnly = looksOnly
        isOpen = work.isOpen
    }

    deinit { handle.stop() }
}

extension DocumentSession {
    /// Whether the environment asks for a run that wants a study's results
    /// with the model (`solvesStudiesInBuild`).
    static let environmentWantsStudiesInBuild: Bool = {
        let environment = ProcessInfo.processInfo.environment
        return ScreenshotMode.isOn
            || ["DIMENSIONAL_SCENARIO", "DIMENSIONAL_SNAPSHOT", "DIMENSIONAL_WINDOW_PROBE"].contains { environment[$0] != nil }
    }()

    /// How long the builds are to be quiet before a study is solved: the
    /// open one soon, one that is not after a while, for a run of edits to
    /// be over first.
    static func studyWait(isOpen: Bool) -> Duration { isOpen ? .milliseconds(300) : .seconds(2) }

    /// How urgently a study is worked while no build is.
    static func studyUrgency(isOpen: Bool) -> QualityOfService { isOpen ? .userInitiated : .background }

    /// Whether a study is wanting results it is not being given: left
    /// unsolved by the last build, and not being solved or looked for.
    var studiesWait: Bool { !studyWork.isEmpty && solvingStudy == nil }

    /// Whether `study` is left unsolved by the last build: its results are
    /// not of the parts as they are now.
    func isUnsolved(_ study: UUID) -> Bool { studyWork.contains { $0.study == study } }

    /// A build begins: it comes before any study. One being solved goes on
    /// as quietly as it can, and none begins until the builds are done.
    func buildsBeforeStudies() {
        studyWaiting?.cancel()
        studyWaiting = nil
        studySolve?.handle.urgency = .background
    }

    /// Looks at what the builds left to solve: goes on with what is under
    /// way if it is still wanted, stops it if not, and otherwise waits for
    /// a quiet moment to solve the next, or to look for it among the
    /// answers kept while solving is paused.
    func considerStudies() {
        studyWaiting?.cancel()
        studyWaiting = nil
        // Set up while a build was under way, which did not draw it: built
        // again, it is.
        if let key = studySetUp, !isBuilding {
            studySetUp = nil
            if studyWork.contains(where: { $0.key == key && $0.isOpen && $0.needsSetUp }) {
                buildAgainForStudies()
                return
            }
        }
        let wanted = solvesStudiesInBuild ? [] : studyWork
        if let running = studySolve {
            // Paused, nothing is solved; it is only looked for. And a study
            // that is not open gives way to the one that is.
            if let now = wanted.first(where: { $0.key == running.work.key }), running.looksOnly || solvesStudies,
               !StudyWork.setsAside(running.work.key, for: wanted, takes: { takesUp($0) && !studiesAnswered.contains($0.key) }) {
                running.isOpen = now.isOpen
                running.handle.urgency = Self.studyUrgency(isOpen: now.isOpen)
                return
            }
            letGoOfSolve()
        }
        for work in StudyWork.queue(wanted) {
            // Found apart and handed to the evaluator, by a build that had
            // already begun when it was: built again, it is drawn. Once:
            // if that build wants it still, it is solved again.
            if let index = studiesAnswered.firstIndex(of: work.key) {
                studiesAnswered.remove(at: index)
                buildAgainForStudies()
                return
            }
            guard takesUp(work) else { continue }
            let looksOnly = !solvesStudies
            let wait = Self.studyWait(isOpen: work.isOpen)
            studyWaiting = Task { [weak self] in
                try? await Task.sleep(for: wait)
                guard let self, !Task.isCancelled, !self.isBuilding else { return }
                self.studyWaiting = nil
                self.solve(work, looksOnly: looksOnly)
            }
            return
        }
    }

    /// Whether `work` can be taken up now: solved, or while solving is
    /// paused looked for where it may be kept, or set up where it is open.
    private func takesUp(_ work: StudyWork) -> Bool {
        solvesStudies || !(evaluator.keepsStudies == false || studiesNotKept.contains(work.key))
            || work.isOpen && work.needsSetUp
    }

    /// Solves `work` on a thread of its own, or only looks for it.
    private func solve(_ work: StudyWork, looksOnly: Bool) {
        let handle = StudyHandle(urgency: Self.studyUrgency(isOpen: work.isOpen))
        studySolve = StudyUnderWay(work, handle: handle, looksOnly: looksOnly)
        solvingStudy = work.study
        // Heat says nothing of how far it has got: its ring only turns.
        if !looksOnly, work.kind == .stress { studyProgress = 0 }
        let thread = Thread { [weak self] in
            let answer = work.solve(solvesAnew: !looksOnly, handle: handle, setUp: { setUp in
                Task { @MainActor [weak self] in self?.setUp(setUp, by: handle) }
            }) { share in
                Task { @MainActor [weak self] in
                    guard let self, self.studySolve?.handle === handle else { return }
                    self.studyProgress = max(self.studyProgress ?? 0, share)
                }
            }
            Task { @MainActor [weak self] in self?.solved(answer, by: handle) }
        }
        thread.name = "Study"
        thread.qualityOfService = handle.urgency
        // The kernel's own threads have 2 MB; this one has room to spare.
        thread.stackSize = 16 << 20
        thread.start()
    }

    /// What `handle`'s study was set up as, before it is solved: handed to
    /// the evaluator, and drawn where it is the study that is open.
    private func setUp(_ answer: StudyAnswer, by handle: StudyHandle) {
        guard let running = studySolve, running.handle === handle else { return }
        Task {
            await evaluator.take(answer)
            guard running.isOpen else { return }
            if isBuilding { studySetUp = answer.key } else { buildAgainForStudies() }
        }
    }

    /// What solving `handle`'s study found, or nil: handed to the
    /// evaluator, for the build that follows to draw.
    private func solved(_ answer: StudyAnswer?, by handle: StudyHandle) {
        // Stopped, and something else taken up since.
        guard let running = studySolve, running.handle === handle else { return }
        letGoOfSolve()
        guard let answer else {
            if running.looksOnly, !handle.isStopped {
                if studiesNotKept.count >= 64 { studiesNotKept.removeAll() }
                studiesNotKept.insert(running.work.key)
            }
            considerStudies()
            return
        }
        studiesAnswered.append(answer.key)
        if studiesAnswered.count > 8 { studiesAnswered.removeFirst() }
        Task {
            await evaluator.take(answer)
            buildAgainForStudies()
        }
    }

    /// Stops the study under way, if one is.
    private func letGoOfSolve() {
        studySolve = nil
        solvingStudy = nil
        if !solvesStudiesInBuild { studyProgress = nil }
    }
}

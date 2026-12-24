// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import os

// A study is solved apart from the build that finds it wanting, where
// whoever builds asks for that (`Evaluator.evaluate(…, solving: .apart)`):
// the build is over as soon as the model is, and draws what it has of the
// study, which is its results where they are of the parts as they are now
// and otherwise none; and it hands back what is left to solve
// (`Evaluation.studyWork`). That is set up and solved when, and as
// urgently as, whoever builds says (`StudyWork.solve`), can be stopped
// partway or have its urgency changed as it goes (`StudyHandle`), and what
// it is set up as and what it finds are given to the evaluator
// (`Evaluator.take`) for the next build to draw.
// A window solves so: a model is never kept waiting on a study.

/// How a build comes by the results of a study it has none for.
public enum StudySolving: Sendable {
    /// Solved in the build, which waits for them: for a command, a picture
    /// or a test, which want the results and nothing sooner.
    case inBuild
    /// Left for whoever builds to solve apart from the build
    /// (`Evaluation.studyWork`).
    case apart
}

/// Why a study handed back no answer. Not a failure of the study's own,
/// which is its analysis's `problem`.
public enum StudyUnsolved: Error, Sendable {
    /// Its handle was stopped.
    case stopped
    /// It was only to be looked for among the answers kept, and none was.
    case notKept
}

/// A study being solved, reached from any thread: stopped, or worked more
/// or less urgently, from the next point it tells how far it has got.
public final class StudyHandle: Sendable {
    private struct State {
        var isStopped = false
        var urgency: QualityOfService
    }

    private let state: OSAllocatedUnfairLock<State>

    public init(urgency: QualityOfService) {
        state = OSAllocatedUnfairLock(initialState: State(urgency: urgency))
    }

    /// Asks it to stop. It gives up at the next point it tells how far it
    /// has got, and hands back nothing.
    public func stop() { state.withLock { $0.isStopped = true } }

    public var isStopped: Bool { state.withLock { $0.isStopped } }

    /// How urgently it is worked: the thread solving it takes this at the
    /// next point it tells how far it has got, and every thread that thread
    /// starts after takes it from that one.
    public var urgency: QualityOfService {
        get { state.withLock { $0.urgency } }
        set { state.withLock { $0.urgency = newValue } }
    }

    /// Has the calling thread work as urgently as asked, and says whether to
    /// go on. Called on the thread solving the study, which must be one of
    /// its own and not one of the system's queues.
    func carriesOn() -> Bool {
        let (isStopped, urgency) = state.withLock { ($0.isStopped, $0.urgency) }
        guard !isStopped else { return false }
        let wanted = urgency.qosClass
        if qos_class_self() != wanted { pthread_set_qos_class_self_np(wanted, 0) }
        return true
    }
}

extension QualityOfService {
    /// The class a thread is given for it.
    var qosClass: qos_class_t {
        switch self {
        case .userInteractive: QOS_CLASS_USER_INTERACTIVE
        case .userInitiated: QOS_CLASS_USER_INITIATED
        case .utility: QOS_CLASS_UTILITY
        case .background: QOS_CLASS_BACKGROUND
        default: QOS_CLASS_DEFAULT
        }
    }
}

/// A study a build had no results for, to be solved apart from it: what it
/// is solved from, all of it as it was when the build found it.
///
/// Unchecked: what it holds is values, and solids the kernel made, which
/// never change and may be read from any thread (`KernelSolid`).
public struct StudyWork: @unchecked Sendable {
    public enum Kind: Sendable {
        case stress
        case heat
    }

    public let kind: Kind
    /// The study's feature.
    public let study: UUID
    /// What it is solved from, in a word: work with the same key finds the
    /// same, and a build that wants the same key has no work for it.
    public let key: String
    /// Whether it is the study that is open, whose results are drawn on the
    /// parts once found.
    public let isOpen: Bool
    /// Whether it is yet to be set up (`Structural.setUp`), which is done
    /// apart from the build too, and first: where it is open, its fixtures
    /// and loads are drawn from that until it is solved.
    public var needsSetUp: Bool {
        if case .stress(_, _, _, _, .none, _) = job { true } else { false }
    }

    private let job: Job
    private let cache: StudyCache?

    private enum Job {
        /// The study, its bodies and conditions, what it was last set up as
        /// where that was for the same, and what its conditions are on, in
        /// a word (`StudyAnswer.Found.setUp`).
        case stress(Feature.StructuralStudy, [StructuralBody], [StructuralCondition], StructuralWarmth?, StructuralSetUp?, placed: String)
        case heat(Feature.ThermalStudy, [ThermalBody])
    }

    init(
        stress study: Feature.StructuralStudy, id: UUID, key: String, isOpen: Bool, bodies: [StructuralBody],
        conditions: [StructuralCondition], warmth: StructuralWarmth? = nil, placed: String, setUp: StructuralSetUp?,
        cache: StudyCache?
    ) {
        kind = .stress
        self.study = id
        self.key = key
        self.isOpen = isOpen
        job = .stress(study, bodies, conditions, warmth, setUp, placed: placed)
        self.cache = cache
    }

    init(heat study: Feature.ThermalStudy, id: UUID, key: String, isOpen: Bool, bodies: [ThermalBody], cache: StudyCache?) {
        kind = .heat
        self.study = id
        self.key = key
        self.isOpen = isOpen
        job = .heat(study, bodies)
        self.cache = cache
    }

    /// Solves it, on the calling thread, which `handle` may stop and make
    /// more or less urgent as it goes; with `solvesAnew` false, only looks
    /// for what was found for it before, where answers are kept. Nil when it
    /// was stopped, or not found. `setUp` is told what it was set up as,
    /// where it needed setting up (`needsSetUp`), before it is solved or
    /// looked for; and `progress` how far the solving has got, from zero
    /// to one: both on the calling thread.
    public func solve(
        solvesAnew: Bool, handle: StudyHandle, setUp: ((StudyAnswer) -> Void)? = nil, progress: ((Double) -> Void)? = nil
    ) -> StudyAnswer? {
        // Taken up as urgently as asked, from the start.
        guard handle.carriesOn() else { return nil }
        switch job {
        case let .stress(study, bodies, conditions, warmth, kept, placed):
            let prepared: StructuralSetUp
            if let kept {
                prepared = kept
            } else {
                prepared = Structural.setUp(study: study, id: self.study, bodies: bodies, conditions: conditions, warmth: warmth)
                setUp?(StudyAnswer(study: self.study, key: key, found: .setUp(prepared, placed: placed)))
            }
            guard handle.carriesOn(),
                  let (analysis, glyphs) = try? Structural.solve(
                      prepared, study: study, bodies: bodies, cache: cache, solvesAnew: solvesAnew, handle: handle,
                      progress: progress
                  )
            else { return nil }
            // Readied to be shown as the study shows it, here too, which
            // takes a while where the cells are fine.
            var shown = analysis
            shown.present(study)
            return StudyAnswer(study: self.study, key: key, found: .stress(analysis, glyphs, shown: (study, shown)))
        case let .heat(study, bodies):
            guard let analysis = try? Thermal.solve(
                study: study, id: self.study, bodies: bodies, cache: cache, solvesAnew: solvesAnew, handle: handle
            ) else { return nil }
            return StudyAnswer(study: self.study, key: key, found: .heat(analysis))
        }
    }
}

extension StudyWork {
    /// The order the work the builds left is taken up in: the study that is
    /// open first, then the rest as the builds left them.
    public static func queue(_ wanted: [StudyWork]) -> [StudyWork] {
        wanted.filter(\.isOpen) + wanted.filter { !$0.isOpen }
    }

    /// Whether the study under way, solved from `running` (its key), is to
    /// be set aside: it is no longer wanted, or it is not the study that is
    /// open and that one is wanting and can be taken up now (`takes`). The
    /// open study is never kept waiting behind another, which is solved
    /// again after it, from the start.
    public static func setsAside(_ running: String, for wanted: [StudyWork], takes: (StudyWork) -> Bool) -> Bool {
        guard let now = wanted.first(where: { $0.key == running }) else { return true }
        return !now.isOpen && wanted.contains { $0.isOpen && $0.key != running && takes($0) }
    }
}

/// What solving a study apart from the build found, or what it was set up
/// as on the way, for the evaluator to take (`Evaluator.take`) and the next
/// build to draw.
public struct StudyAnswer: Sendable {
    enum Found: Sendable {
        /// What a stress study found, and that readied to be shown as the
        /// study it was solved for shows it (`StructuralAnalysis.present`).
        case stress(StructuralAnalysis, [StructuralGlyph], shown: (Feature.StructuralStudy, StructuralAnalysis))
        case heat(ThermalAnalysis)
        /// What a stress study was set up as, and what its conditions are
        /// on, in a word: its fixtures and loads are drawn from it until it
        /// is solved, while what they are on is as it was.
        case setUp(StructuralSetUp, placed: String)
    }

    /// The study's feature.
    public let study: UUID
    /// What it was solved from (`StudyWork.key`).
    public let key: String
    let found: Found
}

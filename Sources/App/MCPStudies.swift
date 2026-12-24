// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import Foundation
import simd

// A document's studies for `dimensional mcp`: `studies` says what each is
// and what it found, where that is known, and `solve` solves one. What they
// report is what the inspector reports of a study (ThermalReport,
// StructuralReport, DynamicReport), from the same analysis
// (`Evaluation.thermal`, `Evaluation.structural`), as numbers.
//
// A study is solved as a window solves it (StudySolver.swift): the build
// leaves it to be solved apart (`StudySolving.apart`), and it is solved on
// a thread of its own while the server goes on answering. That takes
// seconds or minutes, longer than a client waits for one call, so `solve`
// waits as long as it is told and then says how far it has got, and the
// solving goes on: asked again, it waits again, and gives the results once
// they are there. A client that sends a progress token is told how far it
// has got as it goes.
//
// What the kernel found is kept where the app keeps it (`StudyCache`), so a
// study solved in the app, or by an earlier server, is read without being
// solved again, and one solved here is there for the app.

/// A study being solved, or solved, for one revision of a document.
@MainActor
final class StudyJob {
    let revision: String
    let handle = StudyHandle(urgency: .userInitiated)
    let started = Date()
    /// How far it has got, from 0 to 1, where the study says: a heat study
    /// does not.
    var progress: Double?
    /// What it found, as `studies` gives it, once it is done.
    var report: [String: Any]?

    init(revision: String) { self.revision = revision }

    var isDone: Bool { report != nil }
}

extension MCPTools {
    static let studyTools: [[String: Any]] = [
        tool(
            "studies",
            title: "A document's studies and their results",
            """
            The document's thermal and structural studies (stress, modes, shock, random vibration, drop): each \
            one's kind, its fixtures, loads and heat, and what it found where that is known (solved by `solve`, \
            or by the app or an earlier server, whose answers are kept): for heat, each body's coolest, mean and \
            warmest temperature, the power each gives or takes, the heat flowing between bodies, the medium and \
            the room, heat in and out and whether it converged; for stress, each body's largest von Mises \
            stress, displacement and least factor of safety against its yield strength, the load and what the \
            fixtures push back with; for modes, each mode's frequency, Q and effective mass. A study not solved \
            for the document as it is now says `unsolved`; one being solved says how far it has got. Never \
            solves: use `solve`. Units: °C, W, MPa, mm, N, Hz, g, s.
            """,
            [
                "document": documentProperty,
                "study": string("One study, by its name; every study unless said."),
            ]
        ),
        tool(
            "solve",
            title: "Solve a study",
            """
            Solve one thermal or structural study of the document, as the app's Solve does, and give its \
            results as `studies` does. It can take minutes: this waits up to `wait` seconds and, if it is not \
            done by then, says how far it has got (`state` = `solving`) while the solving goes on; call `solve` \
            again (or `studies`) to wait for it and read the results. An answer found before, for the parts as \
            they are, is given at once. Changing the document stops the solving: solve again after.
            """,
            [
                "document": documentProperty,
                "study": string("The study, by its name. Needed when there is more than one."),
                "wait": integer("Seconds to wait for it before saying how far it has got: 45 unless said, at most 600."),
            ]
        ),
        tool(
            "documents",
            title: "The documents open in Dimensional",
            """
            The documents each running Dimensional has open, with the path to each (what every other tool \
            takes as `document`), whether it has changes not saved yet, and whether this server can read it, \
            and if not, why. A document not saved anywhere yet has no path.
            """,
            [:]
        ),
    ]

    // MARK: studies

    func studies(_ arguments: [String: Any]) async throws -> [String: Any] {
        let url = try documentURL(arguments)
        let (revision, opened) = try open(url)
        var document = opened
        let heads = document.contents.features.filter(\.isStudyHead)
        guard !heads.isEmpty else { throw Failure("\(url.lastPathComponent) has no study. A study is written `thermal(…)` or `stress(…)`: see `reference`.") }
        let wanted = try Self.pick(arguments["study"] as? String, among: heads, required: false)
        var listed = [[String: Any]]()
        for study in wanted.map({ [$0] }) ?? heads {
            if let job = studyJobs[Self.jobKey(url, study)], job.revision == revision {
                if let report = job.report {
                    listed.append(report)
                } else {
                    var entry = Self.describe(study, in: document.contents, evaluation: nil)
                    entry.merge(Self.underWay(job)) { _, new in new }
                    listed.append(entry)
                }
                continue
            }
            listed.append(await Self.lookUp(study, in: &document))
        }
        return ["document": url.path, "revision": revision, "studies": listed]
    }

    // MARK: solve

    func solve(_ arguments: [String: Any], progressToken: Any?) async throws -> [String: Any] {
        let url = try documentURL(arguments)
        let (revision, document) = try open(url)
        let heads = document.contents.features.filter(\.isStudyHead)
        guard !heads.isEmpty else { throw Failure("\(url.lastPathComponent) has no study. A study is written `thermal(…)` or `stress(…)`: see `reference`.") }
        guard let study = try Self.pick(arguments["study"] as? String, among: heads, required: true) else {
            throw Failure("Say which study, as `study`.")
        }
        guard !study.isSuppressed else { throw Failure("\(study.label) is suppressed: it is not solved until it is not.") }
        let wait = min(max(arguments["wait"] as? Int ?? 45, 0), 600)
        let key = Self.jobKey(url, study)
        if let job = studyJobs[key], job.revision != revision || job.report?["state"] as? String == "stopped" {
            job.handle.stop()
            studyJobs[key] = nil
        }
        let job: StudyJob
        if let found = studyJobs[key] {
            job = found
        } else {
            job = StudyJob(revision: revision)
            studyJobs[key] = job
            start(job, study: study, in: document)
        }
        // Waits, telling a client that asked how far it has got.
        let deadline = Date().addingTimeInterval(Double(wait))
        var told = -1.0
        var lastTold = Date.distantPast
        while !job.isDone, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(200))
            guard let progressToken, let notify else { continue }
            if let share = job.progress {
                guard share >= told + 0.01 else { continue }
                told = share
                notify(Self.progress(progressToken, share * 100, total: 100, "\(study.label): \(Int(share * 100))%"))
            } else if Date().timeIntervalSince(lastTold) >= 5 {
                // Heat says nothing of how far it has got: the seconds it
                // has taken, which only go up.
                lastTold = Date()
                let seconds = Date().timeIntervalSince(job.started)
                notify(Self.progress(progressToken, seconds.rounded(), total: nil, "\(study.label): solving, \(Int(seconds)) s"))
            }
        }
        var report: [String: Any] = ["document": url.path, "revision": revision]
        if let done = job.report {
            report.merge(done) { _, new in new }
        } else {
            report.merge(Self.describe(study, in: document.contents, evaluation: nil)) { _, new in new }
            report.merge(Self.underWay(job)) { _, new in new }
            report["next"] = "It goes on solving. Call solve again, with the same study, to wait for it and read its results."
        }
        return report
    }

    /// Solves `study` of `document` for `job`, apart: on a thread of its
    /// own, while the server goes on answering.
    private func start(_ job: StudyJob, study: Feature, in document: Headless) {
        let (contents, name) = (document.contents, document.name)
        Task { @MainActor in
            var document = Headless(contents: contents, name: name, kept: Self.kept)
            document.studies = .apart
            document.contents.openStudy(study.id)
            let evaluation = await document.built()
            guard let work = evaluation.studyWork.first(where: { $0.study == study.id }) else {
                // Nothing to solve: it failed before it could be, or has
                // nothing in it.
                job.report = Self.results(study, in: document.contents, evaluation)
                return
            }
            let (setUp, answer) = await Self.solveApart(work, anew: true, handle: job.handle) { share in
                Task { @MainActor in job.progress = max(job.progress ?? 0, share) }
            }
            if let setUp { await document.evaluator.take(setUp) }
            guard let answer else {
                var report = Self.describe(study, in: document.contents, evaluation: evaluation)
                report["state"] = "stopped"
                report["error"] = job.handle.isStopped
                    ? "It was stopped: the document changed while it was being solved. Solve it again."
                    : "The kernel gave no answer for it."
                job.report = report
                return
            }
            await document.evaluator.take(answer)
            document.forget()
            var report = Self.results(study, in: document.contents, await document.built())
            report["seconds"] = Self.figure(Date().timeIntervalSince(job.started))
            job.report = report
        }
    }

    /// What a study's answer is where one was kept for the parts as they
    /// are, and otherwise that it is unsolved.
    private static func lookUp(_ study: Feature, in document: inout Headless) async -> [String: Any] {
        document.studies = .apart
        document.contents.openStudy(study.id)
        document.forget()
        let evaluation = await document.built()
        guard let work = evaluation.studyWork.first(where: { $0.study == study.id }) else {
            return results(study, in: document.contents, evaluation)
        }
        let handle = StudyHandle(urgency: .userInitiated)
        let (setUp, answer) = await solveApart(work, anew: false, handle: handle, progress: nil)
        if let setUp { await document.evaluator.take(setUp) }
        guard let answer else {
            var entry = describe(study, in: document.contents, evaluation: evaluation)
            entry["state"] = "unsolved"
            entry["next"] = "Not solved for the document as it is now. `solve` solves it."
            return entry
        }
        await document.evaluator.take(answer)
        document.forget()
        return results(study, in: document.contents, await document.built())
    }

    /// Runs `work` on a thread of its own, as a window does: what it was
    /// set up as, where it needed setting up, and what it found, or nil
    /// where it was stopped or, only looked for, not found.
    nonisolated static func solveApart(
        _ work: StudyWork, anew: Bool, handle: StudyHandle, progress: (@Sendable (Double) -> Void)?
    ) async -> (setUp: StudyAnswer?, answer: StudyAnswer?) {
        await withCheckedContinuation { continuation in
            let thread = Thread {
                var setUp: StudyAnswer?
                let answer = work.solve(solvesAnew: anew, handle: handle, setUp: { setUp = $0 }, progress: progress)
                continuation.resume(returning: (setUp, answer))
            }
            thread.name = "Study"
            thread.qualityOfService = .userInitiated
            // As a window's: the kernel's own threads have 2 MB.
            thread.stackSize = 16 << 20
            thread.start()
        }
    }

    // MARK: What a study is

    /// Where the kernel's answers are kept: where the app keeps them, or
    /// the folder `DIMENSIONAL_STUDY_CACHE` names, or none for `none`.
    static let kept: StudyCache? = {
        if let asked = ProcessInfo.processInfo.environment["DIMENSIONAL_STUDY_CACHE"] {
            return asked.isEmpty || asked == "none" ? nil : StudyCache(directory: URL(fileURLWithPath: asked, isDirectory: true))
        }
        return StudyCache(directory: StudyCache.folder)
    }()

    private static func jobKey(_ url: URL, _ study: Feature) -> String { url.path + "\n" + study.name }

    /// The study `wanted` names, or the only one; nil for every study,
    /// where that will do.
    private static func pick(_ wanted: String?, among heads: [Feature], required: Bool) throws -> Feature? {
        let names = heads.map(\.shortName).joined(separator: ", ")
        if let wanted, !wanted.isEmpty {
            guard let found = heads.first(where: { $0.shortName == wanted }) else {
                throw Failure("There is no study called \(wanted). There \(heads.count == 1 ? "is" : "are"): \(names).")
            }
            return found
        }
        guard required else { return nil }
        guard heads.count == 1 else { throw Failure("The document has \(heads.count) studies; say which, as `study`: \(names).") }
        return heads[0]
    }

    static func kind(of study: Feature) -> String {
        if case let .structural(.study(structural)) = study.kind { return structural.analysis.rawValue }
        return "thermal"
    }

    /// What a study is, without what it found: its kind, and what it is
    /// solved with.
    private static func describe(_ study: Feature, in contents: DocumentContents, evaluation: Evaluation?) -> [String: Any] {
        var entry: [String: Any] = ["study": study.shortName, "kind": kind(of: study)]
        if contents.openStudy?.id == study.id { entry["open"] = true }
        if study.isSuppressed { entry["suppressed"] = true }
        // The parts it is of, where it is not of every part.
        if let parts = study.studiedParts, !parts.isEmpty { entry["of"] = parts.map { contents.partName(of: $0) } }
        var conditions = [[String: Any]]()
        for condition in contents.conditions(of: study.id) {
            var item: [String: Any] = ["name": condition.shortName]
            // What it is on: each part, with how many of its faces, or all of it.
            if let on = condition.loadedOn, !on.isEmpty {
                item["on"] = on.map { loaded -> [String: Any] in
                    var part: [String: Any] = ["part": contents.partName(of: loaded.part)]
                    if !loaded.isWhole { part["faces"] = loaded.faces.map(\.title) }
                    return part
                }
            }
            switch condition.kind {
            case .structural(.fixture): item["kind"] = "fixture"
            case .structural(.load): item["kind"] = "load"
            case let .heat(heat):
                item["kind"] = "heat"
                item["load"] = Self.load(heat.load)
            default: break
            }
            if condition.isSuppressed { item["suppressed"] = true }
            if let error = evaluation?.states[condition.id]?.error { item["error"] = error }
            conditions.append(item)
        }
        entry["conditions"] = conditions
        if let error = evaluation?.states[study.id]?.error { entry["error"] = error }
        return entry
    }

    private static func underWay(_ job: StudyJob) -> [String: Any] {
        var entry: [String: Any] = ["state": "solving", "seconds": figure(Date().timeIntervalSince(job.started))]
        if let share = job.progress { entry["progress"] = figure(share) }
        return entry
    }

    private static func progress(_ token: Any, _ progress: Double, total: Double?, _ message: String) -> [String: Any] {
        var params: [String: Any] = ["progressToken": token, "progress": progress, "message": message]
        if let total { params["total"] = total }
        return ["jsonrpc": "2.0", "method": "notifications/progress", "params": params]
    }

    // MARK: What a study found

    /// What `study` found, as the build that took its answer has it: the
    /// inspector's report, as numbers.
    static func results(_ study: Feature, in contents: DocumentContents, _ evaluation: Evaluation) -> [String: Any] {
        var entry = describe(study, in: contents, evaluation: evaluation)
        if study.isHeatStudy {
            guard let analysis = evaluation.thermal, analysis.study == study.id else {
                entry["state"] = entry["error"] == nil ? "unsolved" : "failed"
                return entry
            }
            guard analysis.isSolved else {
                entry["state"] = "unsolved"
                return entry
            }
            if let problem = analysis.problem {
                entry["state"] = "failed"
                entry["error"] = problem
                return entry
            }
            entry["state"] = "solved"
            entry.merge(heat(analysis)) { _, new in new }
        } else {
            guard let analysis = evaluation.structural, analysis.study == study.id else {
                entry["state"] = entry["error"] == nil ? "unsolved" : "failed"
                return entry
            }
            guard analysis.isSolved else {
                entry["state"] = "unsolved"
                return entry
            }
            if let problem = analysis.problem {
                entry["state"] = "failed"
                entry["error"] = problem
                return entry
            }
            entry["state"] = "solved"
            entry.merge(stress(analysis)) { _, new in new }
        }
        return entry
    }

    static func heat(_ analysis: ThermalAnalysis) -> [String: Any] {
        func name(_ end: ThermalAnalysis.Flow.End) -> String {
            switch end {
            case let .body(id): analysis.body(id)?.label ?? "a part"
            case .medium: analysis.convectsFromSurfaces ? "\(analysis.medium.title) inside" : analysis.medium.title
            case .surroundings: analysis.convectsFromSurfaces ? "room" : "surroundings"
            }
        }
        var report: [String: Any] = [
            "converged": analysis.converged,
            "balanced": analysis.isBalanced,
            "powerIn": figure(analysis.powerIn),
            "powerOut": figure(analysis.powerOut),
            "imbalance": figure(analysis.imbalance),
            "iterations": analysis.iterations,
            "residual": figure(analysis.residual),
            "ambient": figure(analysis.ambient),
            "medium": analysis.medium.rawValue,
            "radiates": analysis.radiates,
            "convectsFromSurfaces": analysis.convectsFromSurfaces,
            "grid": grid(analysis.grid),
        ]
        if analysis.radiates { report["passes"] = analysis.passes }
        if let range = analysis.range { report["range"] = [figure(range.lowerBound), figure(range.upperBound)] }
        report["bodies"] = analysis.bodies.map { body -> [String: Any] in
            var entry: [String: Any] = [
                "name": body.label,
                "power": figure(body.power),
                "conductivity": figure(body.conductivity),
                "cells": body.cells,
            ]
            entry["material"] = body.material?.name ?? "aluminum (assumed)"
            if let min = body.min, let mean = body.mean, let max = body.max {
                entry["min"] = figure(min)
                entry["mean"] = figure(mean)
                entry["max"] = figure(max)
            } else {
                entry["settled"] = false
            }
            if body.unsettled > 0 { entry["unsettledCells"] = body.unsettled }
            if let given = body.load { entry["load"] = Self.load(given) }
            if let film = body.film { entry["film"] = figure(film) }
            if analysis.radiates {
                entry["radiated"] = figure(body.radiated)
                entry["emissivity"] = figure(body.emissivity)
            }
            if body.isThin { entry["thin"] = true }
            return entry
        }
        if let medium = analysis.mediumRange {
            report["mediumTemperature"] = ["min": figure(medium.min), "mean": figure(medium.mean), "max": figure(medium.max)]
        }
        if !analysis.faces.isEmpty {
            report["faces"] = analysis.faces.map { face -> [String: Any] in
                var entry: [String: Any] = [
                    "feature": face.label, "body": analysis.body(face.body)?.label ?? "", "load": Self.load(face.load),
                    "watts": figure(face.watts), "area": figure(face.area),
                ]
                if face.sides == 0 { entry["found"] = false }
                if let mean = face.mean { entry["mean"] = figure(mean) }
                return entry
            }
        }
        report["flows"] = analysis.flows.map { ["from": name($0.from), "to": name($0.to), "watts": figure($0.watts)] }
        if !analysis.notes.isEmpty { report["notes"] = analysis.notes }
        return report
    }

    static func stress(_ analysis: StructuralAnalysis) -> [String: Any] {
        var report: [String: Any] = [
            "converged": analysis.converged,
            "iterations": analysis.iterations,
            "residual": figure(analysis.residual),
            "grid": grid(analysis.grid),
            "applied": vector(analysis.applied),
            "reaction": vector(analysis.reaction),
            "safetyFactorAsked": figure(analysis.safetyFactor),
            "overstressed": analysis.isOverstressed,
        ]
        if let max = analysis.maxStress { report["maxStress"] = figure(max) }
        if let at = analysis.maxStressAt { report["maxStressAt"] = vector(at) }
        if let max = analysis.maxDisplacement { report["maxDisplacement"] = figure(max) }
        if let at = analysis.maxDisplacementAt { report["maxDisplacementAt"] = vector(at) }
        if let safety = analysis.minSafety { report["minSafety"] = figure(safety) }
        report["bodies"] = analysis.bodies.map { body -> [String: Any] in
            var entry: [String: Any] = [
                "name": body.label, "yieldStrength": figure(body.yieldStrength), "held": body.isHeld, "elements": body.elements,
            ]
            entry["material"] = body.material?.name ?? "aluminum (assumed)"
            if let value = body.maxStress { entry["maxStress"] = figure(value) }
            if let value = body.maxDisplacement { entry["maxDisplacement"] = figure(value) }
            if let value = body.minSafety { entry["minSafety"] = figure(value) }
            if let value = body.maxAcceleration { entry["maxAcceleration"] = figure(value) }
            if let value = body.rmsStress { entry["rmsStress"] = figure(value) }
            return entry
        }
        if let found = analysis.dynamics {
            report["mass"] = figure(found.mass)
            report["movingMass"] = figure(found.movingMass)
            if found.rigid > 0 { report["rigidMotions"] = found.rigid }
            report["modes"] = found.modes.enumerated().map { index, mode -> [String: Any] in
                var entry: [String: Any] = [
                    "mode": index + 1, "frequency": figure(mode.frequency),
                    "massShare": vector(mode.share), "effectiveMass": vector(mode.effectiveMass),
                ]
                if let quality = mode.quality { entry["quality"] = figure(quality) }
                if let loss = mode.loss { entry["lossFactor"] = figure(loss) }
                return entry
            }
            switch found.analysis {
            case .shock:
                if let g = found.maxAcceleration { report["maxAcceleration"] = figure(g) }
                if let peak = found.peak, !found.isSpectrum { report["worstAt"] = figure(peak.time) }
                if found.isSpectrum { report["responseSpectrum"] = true }
            case .vibration:
                report["inputRMS"] = figure(found.inputRMS)
                if let g = found.maxAcceleration { report["maxAccelerationRMS"] = figure(g) }
                if let miles = found.miles, let index = found.milesMode {
                    report["miles"] = ["mode": index + 1, "g": figure(miles)] as [String: Any]
                }
                if let rms = analysis.bodies.compactMap(\.rmsStress).max() { report["maxStressRMS"] = figure(rms) }
            case .drop:
                report["speed"] = figure(found.speed)
                if let contact = found.contact { report["contactTime"] = figure(contact.upperBound - contact.lowerBound) }
                report["deceleration"] = figure(found.deceleration)
                report["peakForce"] = figure(found.peakForce)
                report["rebound"] = figure(max(found.rebound, 0))
                if let g = found.maxAcceleration { report["maxAcceleration"] = figure(g) }
            case .modes, .stress:
                break
            }
        }
        if !analysis.notes.isEmpty { report["notes"] = analysis.notes }
        return report
    }

    private static func load(_ load: Feature.Heat.Load) -> [String: Any] {
        switch load {
        case let .power(watts): ["power": figure(watts)]
        case let .temperature(celsius): ["temperature": figure(celsius)]
        case let .film(h): ["film": figure(h)]
        }
    }

    private static func grid(_ grid: ThermalAnalysis.Grid) -> [String: Any] {
        ["cells": [grid.cells.x, grid.cells.y, grid.cells.z], "spacing": figure(grid.spacing)]
    }

    private static func vector(_ value: SIMD3<Double>) -> [NSNumber] { [figure(value.x), figure(value.y), figure(value.z)] }

    /// To four significant figures: a study's numbers run from microwatts
    /// to gigapascals, where `number`'s ten-thousandth of a millimeter
    /// would lose the small ones.
    static func figure(_ value: Double) -> NSNumber {
        guard value.isFinite else { return NSNumber(value: 0) }
        guard value != 0 else { return 0 }
        let rounded = Double(String(format: "%.4g", value)) ?? value
        return NSDecimalNumber(string: "\(rounded)")
    }
}

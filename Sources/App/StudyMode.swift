// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

// A study, of heat or of stress, is worked in as a sketch, a drawing or a
// render is: it is opened, by its row in the sidebar or its tile on the
// right rail, the left rail then offers what belongs to it, and Done or
// Escape leaves it. Open, its results are on the parts and what it is
// solved with is drawn; shut, the model is as it is built. Which study is
// open is the document's to say: the one that is not hidden
// (`DocumentContents.openStudy`), so a document saved with a study open
// opens in it, and opening one or leaving it is a step Undo takes back.
//
// Light has no study to open: its sources and detectors are worked in
// from when one is picked until Done leaves them, which the window keeps
// (`DocumentSession.activeSection`), and is a mode all the same.
//
// One thing is worked in at a time. Opening a study shuts any other study
// (`DocumentContents.keepOneStudyOpen`, in every edit) and leaves a
// sketch, a tool in hand, a drawing, a bill of materials, a render and
// Light; taking any of those up shuts the study, and taking any of them
// but Light up leaves Light (`StudyModeKeeper`).

extension DocumentView {
    /// Opens a study: its results come up on the parts, and it is what the
    /// rail works in until it is left.
    func openStudy(_ id: UUID) {
        guard contents.openStudy?.id != id, let study = contents.feature(id), study.isStudyHead else { return }
        edit(study.isHeatStudy ? "Open Heat Study" : "Open \(study.analysisTitle) Study") { $0.openStudy(id) }
    }

    /// Shuts the study that is open: the parts are their own colors and
    /// shape again, and the model's tools are back.
    func closeStudy() {
        guard let study = contents.openStudy else { return }
        edit(study.isHeatStudy ? "Leave Heat Study" : "Leave \(study.analysisTitle) Study") { $0.openStudy(nil) }
    }

    /// Done with a study's section: back to the model, with nothing picked.
    func leaveStudy(_ section: StudyGroup) {
        if section != .light { closeStudy() }
        session.activeSection = nil
        session.selection = []
        session.subSelection = []
    }

    /// The study that what is picked is of, when everything picked is one
    /// study's: the study picked, or for a fixture, a load or heat the
    /// study it is solved in.
    var pickedStudy: UUID? {
        let picked = session.selection.compactMap { contents.feature($0) }
        guard !picked.isEmpty, picked.count == session.selection.count, picked.allSatisfy({ $0.isStudyHead || $0.isCondition }) else { return nil }
        let studies = Set(picked.compactMap { $0.isStudyHead ? ($0.isSuppressed ? nil : $0.id) : contents.study(of: $0)?.id })
        return studies.count == 1 ? studies.first : nil
    }

    /// The studies' features among what is picked.
    var pickedOfStudy: Set<UUID> {
        session.selection.filter { contents.feature($0).map { $0.isStudyHead || $0.isCondition } == true }
    }

    /// Those of them that are of a study that is not open.
    var pickedOfShutStudy: Set<UUID> {
        let open = contents.openStudy?.id
        return pickedOfStudy.filter { id in
            guard let feature = contents.feature(id) else { return false }
            return (feature.isStudyHead ? feature.id : contents.study(of: feature)?.id) != open
        }
    }
}

extension DocumentSession {
    /// Whether something that is neither a study nor Light is being
    /// worked in: a sketch or the plane for one, a tool in hand, a
    /// drawing, a bill of materials, or a render.
    var worksOutsideLight: Bool {
        editing != nil || planePick != nil || hasTool || openDrawing != nil || openBOM != nil || openRender != nil
    }

    /// Whether something other than a study is being worked in: any of
    /// those, or Light.
    var worksOutsideStudy: Bool { worksOutsideLight || activeSection == .light }

    /// Puts down whatever else was being worked in, for Light.
    func leaveForLight() {
        cancelAnyTool()
        exitSketch()
        if openDrawing != nil { openDrawing = nil }
        if openBOM != nil { openBOM = nil }
        if openRender != nil { openRender = nil }
    }

    /// Puts down whatever else was being worked in, for a study that has
    /// been opened.
    func leaveForStudy() {
        leaveForLight()
        if activeSection != nil { activeSection = nil }
    }
}

/// Keeps a study, Light and everything else that is worked in apart, by
/// whatever way any of them came up: a click, a key, a menu, Undo. Behind
/// the window, drawing nothing: not behind the canvas, which is not there
/// while a sheet or a table is up in its place.
struct StudyModeKeeper: View {
    let session: DocumentSession
    /// The study that is open.
    let open: UUID?
    /// The study that what is picked is of (`DocumentView.pickedStudy`),
    /// and the studies' features picked, asked when the selection changes.
    let pickedStudy: () -> UUID?
    let pickedOfStudy: () -> Set<UUID>
    let pickedOfShutStudy: () -> Set<UUID>
    let enter: (UUID) -> Void
    let leave: () -> Void

    var body: some View {
        Color.clear
            .onChange(of: open) { _, now in
                if now != nil {
                    // A study opened leaves the rest, and lets go of what
                    // was picked of the study it shut.
                    session.leaveForStudy()
                    let gone = pickedOfShutStudy()
                    if !gone.isEmpty { session.selection.subtract(gone) }
                } else {
                    // One shut lets go of what was picked of it: a click
                    // on its row is then a change, and opens it again.
                    let gone = pickedOfStudy()
                    if !gone.isEmpty { session.selection.subtract(gone) }
                }
            }
            .onChange(of: session.worksOutsideStudy) { _, outside in
                // Anything else taken up shuts the study.
                if outside, open != nil { leave() }
            }
            .onChange(of: session.activeSection) { _, section in
                // Light taken up puts down the rest.
                if section == .light { session.leaveForLight() }
            }
            .onChange(of: session.worksOutsideLight) { _, outside in
                // And anything else taken up leaves Light.
                if outside, session.activeSection == .light { session.activeSection = nil }
            }
            .onChange(of: session.selection) {
                // Whatever picks a study, or what one is solved with, a
                // click on its row or what was just added, opens the
                // study, as a click on a drawing's row opens the drawing.
                guard let study = pickedStudy(), study != open else { return }
                enter(study)
            }
    }
}

/// What the open study found, in figures, at the top of the Inspector
/// while it is open, whatever is picked: the study, what it is solved
/// with, a part, or nothing. Its largest stress, movement and least factor
/// of safety, or its lowest modes, or its coolest and hottest; or that it
/// is not solved for the parts as they are, or why it cannot be. The rest
/// of what it found is in its report, under its settings.
struct StudyResults: View {
    var study: Feature
    var session: DocumentSession

    var body: some View {
        Section("Results") {
            if study.isHeatStudy {
                heat(session.evaluation.thermal.flatMap { $0.study == study.id ? $0 : nil })
            } else {
                structural(session.evaluation.structural.flatMap { $0.study == study.id ? $0 : nil })
            }
        }
    }

    @ViewBuilder
    private func structural(_ analysis: StructuralAnalysis?) -> some View {
        if let analysis, analysis.isSolved {
            if let problem = analysis.problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            } else if analysis.kind != .stress {
                if let found = analysis.dynamics { DynamicResults(analysis: analysis, found: found) } else { unsolved }
            } else {
                LabeledContent("Largest von Mises Stress", value: analysis.maxStress.map(StructuralReport.stress) ?? "None")
                LabeledContent("Largest Displacement", value: analysis.maxDisplacement.map(StructuralReport.length) ?? "None")
                if let safety = analysis.minSafety {
                    LabeledContent("Least Factor of Safety") {
                        StructuralReport.safetyLabel(safety, asked: analysis.safetyFactor)
                    }
                    if analysis.safetyFactor > 1 {
                        LabeledContent("To Keep", value: StructuralReport.safety(analysis.safetyFactor))
                    }
                    if analysis.isOverstressed {
                        Label(analysis.shortfallWords, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                }
            }
        } else {
            unsolved
        }
    }

    @ViewBuilder
    private func heat(_ analysis: ThermalAnalysis?) -> some View {
        if let analysis, analysis.isSolved {
            if let problem = analysis.problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            } else if analysis.bodies.isEmpty {
                Text("There are no parts to study.").foregroundStyle(.secondary)
            } else if let low = analysis.bodies.compactMap(\.min).min(), let high = analysis.bodies.compactMap(\.max).max() {
                LabeledContent("Coolest", value: ThermalReport.degrees(low))
                LabeledContent("Hottest", value: ThermalReport.degrees(high))
                if analysis.bodies.count > 1,
                   let hottest = analysis.bodies.max(by: { ($0.max ?? -.infinity) < ($1.max ?? -.infinity) }) {
                    LabeledContent("Hottest Part", value: hottest.label)
                }
            } else {
                Text("Not settled yet.").foregroundStyle(.secondary)
            }
        } else {
            unsolved
        }
    }

    private var unsolved: some View {
        Text(StructuralAnalysis.unsolvedWords).foregroundStyle(.secondary)
    }
}

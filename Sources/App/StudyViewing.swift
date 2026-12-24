// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import simd
import SwiftUI

// A study has a view of its own: where its results are looked at from, and
// where the parts are cut open to show them (`StudyView`, in the Core). The
// canvas goes to it when the results come up and back to the model's own
// when they go, by one move of the camera that carries the cut with it
// (`DocumentSession.glide(to:section:)`); and while the results are up,
// wherever the canvas comes to rest is the study's view from then on, as a
// render's camera is wherever its canvas rests.

extension Feature {
    /// How a study's results are looked at, once they have been.
    var studyView: StudyView? {
        get {
            switch kind {
            case let .thermal(study): study.view
            case let .structural(.study(study)): study.view
            default: nil
            }
        }
        set {
            switch kind {
            case var .thermal(study):
                study.view = newValue
                kind = .thermal(study)
            case var .structural(.study(study)):
                study.view = newValue
                kind = .structural(.study(study))
            default:
                break
            }
        }
    }

    /// The same feature, with nothing said of how a study is looked at:
    /// what the model is built from.
    var withoutStudyView: Feature {
        guard studyView != nil else { return self }
        var bare = self
        bare.studyView = nil
        return bare
    }
}

extension DocumentContents {
    /// The study whose results are on the parts: the stress study that is
    /// open, whose colors are drawn over a heat study's, or else the
    /// first in the history that is neither suppressed nor hidden.
    var shownStudy: Feature? {
        openStudy
    }

    /// This history with each of its studies looked at as `other` has it,
    /// where `other` has the study: what Undo and Redo put back, a study's
    /// view being no step of theirs (`DocumentView.keepStudyView`).
    func lookedAt(as other: DocumentContents) -> DocumentContents {
        var kept = self
        for index in kept.features.indices where kept.features[index].isStudyHead {
            guard let now = other.feature(kept.features[index].id), now.isStudyHead else { continue }
            kept.features[index].studyView = now.studyView
        }
        return kept
    }

    /// This history with its studies open, shut and looked at as `other`
    /// has them: what differs from `other` once this is taken is what was
    /// edited, opening a study and looking at it being no edit of the
    /// history's.
    func studiesShown(as other: DocumentContents) -> DocumentContents {
        var kept = lookedAt(as: other)
        for index in kept.features.indices where kept.features[index].isStudyHead {
            guard let now = other.feature(kept.features[index].id), now.isStudyHead else { continue }
            kept.features[index].isHidden = now.isHidden
        }
        return kept
    }
}

extension StudyView {
    /// The canvas's camera and cut, as a study keeps them.
    init(_ viewpoint: Viewpoint, section: SectionPlane?) {
        self.init(azimuth: viewpoint.azimuth, elevation: viewpoint.elevation)
        roll = viewpoint.roll
        zoom = viewpoint.zoom
        target = viewpoint.target.map { [$0.x, $0.y, $0.z] }
        fitRadius = viewpoint.fitRadius
        projection = viewpoint.projection.rawValue
        self.section = section
    }

    /// `base` with its camera where the study's is: how the model is drawn
    /// is the canvas's own, and stays.
    func viewpoint(from base: Viewpoint) -> Viewpoint {
        var viewpoint = base
        viewpoint.azimuth = azimuth
        viewpoint.elevation = elevation
        viewpoint.roll = roll
        viewpoint.zoom = zoom
        viewpoint.target = target.flatMap { $0.count == 3 ? SIMD3($0[0], $0[1], $0[2]) : nil }
        viewpoint.fitRadius = fitRadius
        viewpoint.projection = Viewpoint.Projection(rawValue: projection) ?? base.projection
        return viewpoint
    }

    /// Whether a canvas at `viewpoint`, cut at `section`, shows what this
    /// does, to within what cannot be seen.
    func isSame(as viewpoint: Viewpoint, section: SectionPlane?, in model: DimensionalModel) -> Bool {
        guard self.viewpoint(from: viewpoint).isSameCamera(as: viewpoint, in: model) else { return false }
        switch (self.section, section) {
        case (nil, nil):
            return true
        case let (kept?, seen?):
            let size = Double(max(model.bounds.radius, .leastNormalMagnitude))
            return simd_dot(kept.normal, seen.normal) > 1 - 1e-9
                && abs(simd_dot(kept.origin - seen.origin, kept.normal)) <= size * 1e-6
        default:
            return false
        }
    }
}

extension Viewpoint {
    /// This view with its camera where `other`'s is, and drawn as it is.
    func withCamera(of other: Viewpoint) -> Viewpoint {
        StudyView(other, section: nil).viewpoint(from: self)
    }
}

/// Takes the canvas into a study's view and out of it, and keeps the view
/// for the study while its results are up. Behind the canvas, drawing
/// nothing: it is here to watch the study and the camera without the whole
/// window being worked out again at every turn of the view.
struct StudyFollower: View {
    let session: DocumentSession
    /// The study whose results are on the parts.
    let study: Feature?
    /// Whether the canvas is the model's just now: no sketch, sheet, table
    /// or render has it, whose views are their own.
    let isModels: Bool
    /// Writes a study's view into the document, as one step Undo takes back.
    let keep: (UUID, StudyView) -> Void

    /// How long the canvas is still before its view is the study's: a
    /// render's wait (`RenderFrameView.rest`).
    static let rest = Duration.milliseconds(350)

    var body: some View {
        Color.clear
            .onChange(of: study?.id, initial: true) { follow() }
            .onChange(of: study?.studyView) { follow() }
            .onChange(of: hasModel) { follow() }
            .onChange(of: isModels) { returned() }
            .onChange(of: Seen(session)) { moved() }
    }

    /// Whether there is a model to look at. Asked of the model and not only
    /// of whether anything has been built: a window builds the empty
    /// document it starts with before its file is read, and the study in
    /// the file is there before the parts it is of.
    private var hasModel: Bool { session.hasBuilt && !session.model.bounds.isEmpty }

    /// What of the canvas a study keeps, to be told when it changes.
    private struct Seen: Equatable {
        var camera: StudyView
        var isMoving: Bool

        @MainActor
        init(_ session: DocumentSession) {
            camera = StudyView(session.viewpoint, section: session.section)
            isMoving = session.sectionGoal != nil
        }
    }

    /// The study on the parts, or its view, is not what it was.
    private func follow() {
        guard hasModel else { return }
        let kept = study?.studyView
        guard session.followsStudy else {
            // A document that opens with a study's results up opens on the
            // study's view. What the model's own view was is not known, so
            // there is none to go back to. Once the window has put back
            // how it was last looked at, which is done as the model
            // arrives too, and is not the study's to overrule the study.
            session.followsStudy = true
            session.viewedStudy = study?.id
            session.studyBaseline = nil
            guard let id = study?.id else { return }
            Task { @MainActor in
                guard session.viewedStudy == id else { return }
                if let kept, isModels {
                    session.glide(to: kept.viewpoint(from: session.viewpoint), section: .some(kept.section), duration: 0)
                }
                // Where the canvas stands as the document opens is no
                // change of the view: a document is not edited by being
                // opened.
                session.studyBaseline = StudyView(session.viewGoal ?? session.viewpoint, section: session.sectionAtRest)
            }
            return
        }
        guard study?.id != session.viewedStudy else {
            // The same study, its view changed otherwise than by the
            // canvas — by Undo, or in the file: the canvas goes to it, or
            // with its view taken away again to where it stood when the
            // results came up.
            guard let kept = kept ?? session.studyBaseline, isModels,
                  !kept.isSame(as: session.viewGoal ?? session.viewpoint, section: session.sectionAtRest, in: session.model)
            else { return }
            session.glide(to: kept.viewpoint(from: session.viewpoint), section: .some(kept.section))
            return
        }
        let was = session.viewedStudy
        session.viewedStudy = study?.id
        guard study != nil else {
            // Out of the study: back to the model as it was left, the cut
            // going out the way it came. With no view of the model's to go
            // back to, the camera stays, and only the study's cut goes.
            // Nor is the canvas moved while something else has it.
            if !isModels {
                // A sketch's view, a render's: theirs to leave.
            } else if let model = session.modelView {
                session.glide(to: session.viewpoint.withCamera(of: model.view), section: .some(model.section))
            } else if session.sectionAtRest != nil {
                session.slideSection(to: nil)
            }
            session.modelView = nil
            session.studyBaseline = nil
            session.owesStudyView = false
            return
        }
        // Into a study from the model: where the model was looked at from
        // is kept, to come back to. From one study to another it is kept
        // already; and a sketch's view or a render's is not the model's.
        if was == nil {
            session.modelView = isModels ? (session.viewGoal ?? session.viewpoint, session.sectionAtRest) : nil
        }
        // A study not yet looked at any way of its own is seen as the model
        // was, until the view is changed from where it stands now.
        session.studyBaseline = StudyView(session.viewGoal ?? session.viewpoint, section: session.sectionAtRest)
        session.owesStudyView = kept != nil && !isModels
        guard let kept, isModels else { return }
        session.glide(to: kept.viewpoint(from: session.viewpoint), section: .some(kept.section))
    }

    /// The canvas is the model's again, or no longer: a sketch, a render
    /// or a sheet was opened or put away. A study whose results came up
    /// meanwhile — Undo's doing — has not had the canvas yet, and has it
    /// now; otherwise it is a move of the view like another.
    private func returned() {
        if isModels, session.owesStudyView, let kept = study?.studyView, study?.id == session.viewedStudy {
            session.owesStudyView = false
            session.glide(to: kept.viewpoint(from: session.viewpoint), section: .some(kept.section))
        }
        moved()
    }

    /// The canvas moved: its view is the study's once it has stopped.
    private func moved() {
        session.studyResting?.cancel()
        session.studyResting = nil
        guard session.viewedStudy != nil else { return }
        session.studyResting = Task { @MainActor in
            try? await Task.sleep(for: Self.rest)
            guard !Task.isCancelled else { return }
            guard let study else { return }
            session.keepStudyView(of: study, keep)
        }
    }
}

extension DocumentSession {
    /// Whether the canvas is the model's: nothing else's view is up.
    var canvasIsModels: Bool {
        editing == nil && openRender == nil && openDrawing == nil && openBOM == nil
    }

    /// Hands `keep` the canvas's view for `study`, if that is the study
    /// the canvas is in and it has come to rest somewhere the study does
    /// not have it.
    func keepStudyView(of study: Feature, _ keep: (UUID, StudyView) -> Void) {
        guard study.id == viewedStudy, canvasIsModels, viewGoal == nil, sectionGoal == nil, hasBuilt,
              !model.bounds.isEmpty else { return }
        // A study with no view of its own yet has the model's, until the
        // canvas is moved from where it stood when the results came up.
        let seen = StudyView(viewpoint, section: section)
        guard let reference = study.studyView ?? studyBaseline else {
            studyBaseline = seen
            return
        }
        if reference.isSame(as: viewpoint, section: section, in: model) { return }
        keep(study.id, seen)
    }
}

extension StudyCache {
    /// Where the windows' studies keep what the kernel found, between one
    /// launch and the next: a folder of the system's caches
    /// (`StudyCache.folder`), or the one `DIMENSIONAL_STUDY_CACHE` names,
    /// or none for `none`. A run the environment asks something of — a
    /// scenario, a probe, a picture — keeps none unless it is given a
    /// folder: it is to find what the document makes, not what an earlier
    /// run left, and it leaves the folder of whoever works at this Mac
    /// alone.
    static let forWindows: StudyCache? = {
        let environment = ProcessInfo.processInfo.environment
        if let asked = environment["DIMENSIONAL_STUDY_CACHE"] {
            return asked.isEmpty || asked == "none" ? nil : StudyCache(directory: URL(fileURLWithPath: asked, isDirectory: true))
        }
        guard !ScreenshotMode.isOn, !environment.keys.contains(where: { $0.hasPrefix("DIMENSIONAL_") }) else { return nil }
        return StudyCache(directory: StudyCache.folder)
    }()
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CoreGraphics
import DimensionalCore
import Foundation
import Observation
import SwiftUI

/// The small pictures of what the studies found, under their entries in the
/// sidebar: the parts in the colors of their stress or their temperature,
/// moved as a stress study moves them, seen from the corner a picture of
/// the model is taken from.
///
/// Each is made a moment after a build that changed what its study draws,
/// from the model the window built. The study that is open is already
/// drawn on its parts; one that is not is drawn here on a copy of them,
/// as the build would draw it. While another study is drawn on the parts
/// the picture is left as it was, for the parts are that study's then.
/// A build has the results of one stress study and one heat study; every
/// other keeps the picture of what it found when it last had them, under
/// its own row, until the study is gone.
@MainActor
@Observable
final class StudyPictures {
    /// By the study's feature.
    private(set) var pictures: [UUID: CGImage] = [:]
    /// The studies whose picture could not be made the last time it was
    /// tried, which have no space held for one.
    private(set) var failed: Set<UUID> = []
    /// What each was made from: see `key`.
    @ObservationIgnored private var made: [UUID: String] = [:]
    /// The parts each is of, as `parts(of:)` says them.
    @ObservationIgnored private var madeOf: [UUID: Int] = [:]

    /// Its shape: width over height.
    static let aspect: CGFloat = 1.5
    private static let size = CGSize(width: 360, height: 240)

    /// Whether a picture of `analysis` is wanted: it found something to
    /// draw.
    static func shows(_ analysis: StructuralAnalysis) -> Bool {
        analysis.problem == nil && (analysis.kind == .stress ? analysis.maxStress != nil : analysis.dynamics != nil)
    }

    static func shows(_ analysis: ThermalAnalysis) -> Bool {
        analysis.problem == nil && analysis.bodies.contains { $0.max != nil }
    }

    /// Whether the space of a picture of `study` is to be held: it has no
    /// picture yet, and has not failed to have one.
    func isMaking(_ study: UUID) -> Bool { pictures[study] == nil && !failed.contains(study) }

    /// The parts of `model` as they are built, in a word: not how a study
    /// colors or moves them, nor what is drawn only to be looked at.
    static func parts(of model: DimensionalModel) -> Int {
        var hasher = Hasher()
        for part in model.parts
        where !part.isStudyGlyph && !part.isThermalSlice && !part.isUnpicked && !part.isSectionCap && !part.isSketch {
            hasher.combine(part.id)
            hasher.combine(part.solidRevision)
            if let standing = part.standing {
                for column in 0..<4 { hasher.combine(standing[column]) }
            }
        }
        return hasher.finalize()
    }

    /// Whether the picture of `study` is of the parts as `model` has them:
    /// not, where they have changed since its study was last solved.
    func isOfParts(_ study: UUID, in model: DimensionalModel) -> Bool { madeOf[study] == Self.parts(of: model) }

    /// What a study's results are, to be drawn.
    private enum Found: Sendable {
        case stress(StructuralAnalysis)
        case heat(ThermalAnalysis)

        var study: UUID {
            switch self {
            case let .stress(analysis): analysis.study
            case let .heat(analysis): analysis.study
            }
        }

        var drawn: UInt64 {
            switch self {
            case let .stress(analysis): analysis.drawn
            case let .heat(analysis): analysis.drawn
            }
        }

        /// The parts of the model the study is not of.
        var leftOut: Set<Int> {
            switch self {
            case let .stress(analysis): analysis.leftOut
            case let .heat(analysis): analysis.leftOut
            }
        }
    }

    /// Makes again each picture whose study draws something new, a moment
    /// after the build; keeps those of the other studies of `kept`, and
    /// with no `kept`, of none.
    func refresh(_ evaluation: Evaluation, isLight: Bool, keeping kept: Set<UUID>? = nil) async {
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        var found = [Found]()
        if let analysis = evaluation.structural, Self.shows(analysis) { found.append(.stress(analysis)) }
        if let analysis = evaluation.thermal, Self.shows(analysis) { found.append(.heat(analysis)) }
        // One being solved again keeps the picture of what it found last,
        // which the sidebar shows until the new one comes; and one not
        // solved by this build, under its own row.
        let studies = Set([evaluation.structural?.study, evaluation.thermal?.study].compactMap { $0 }).union(kept ?? [])
        pictures = pictures.filter { studies.contains($0.key) }
        failed.formIntersection(studies)
        made = made.filter { studies.contains($0.key) }
        madeOf = madeOf.filter { studies.contains($0.key) }

        let model = evaluation.model
        // Which study's colors the parts have: the one open, as the build
        // found it.
        let isPainted = model.parts.contains { !$0.warmth.isEmpty }
        let stressIsPainted = evaluation.structural?.isShown == true
        var shape = Hasher()
        for part in model.parts where !part.isStudyGlyph { shape.combine(part.id) }
        let parts = shape.finalize()
        let built = Self.parts(of: model)
        for study in found {
            let isOpen: Bool
            switch study {
            case .stress: isOpen = stressIsPainted
            case .heat: isOpen = isPainted && !stressIsPainted
            }
            // Another study's colors on the parts: left until it is shut.
            if isPainted, !isOpen { continue }
            var key = "\(study.drawn)|\(isOpen)|\(isLight)|\(parts)"
            // Of the parts it is of, and no others.
            let leftOut = study.leftOut
            if !leftOut.isEmpty { key += "|" + leftOut.sorted().map(String.init).joined(separator: ",") }
            guard made[study.study] != key else { continue }
            var drawn = isOpen ? Self.unmarked(model) : await Task.detached(priority: .utility) { Self.painted(model, by: study) }.value
            // What the study leaves out is not in its picture, which is
            // of its parts alone and as large as they fill it.
            if !leftOut.isEmpty { drawn.parts.removeAll { leftOut.contains($0.id) } }
            guard !Task.isCancelled else { return }
            made[study.study] = key
            if let image = try? await Self.picture(of: drawn, isLight: isLight) {
                pictures[study.study] = image
                madeOf[study.study] = built
                failed.remove(study.study)
            } else {
                pictures[study.study] = nil
                failed.insert(study.study)
            }
        }
    }

    /// The model as the canvas draws it, without what marks the fixtures,
    /// the loads and the largest: too small to read in a picture this size.
    private nonisolated static func unmarked(_ model: DimensionalModel) -> DimensionalModel {
        var model = model
        model.parts.removeAll { $0.isStudyGlyph }
        return model
    }

    /// `model`, its parts drawn by `study` as the build draws the study
    /// that is open: in its colors, and a stress study's moved as it
    /// moves them, in triangles fine enough to show the colors between
    /// a flat face's corners.
    private nonisolated static func painted(_ model: DimensionalModel, by study: Found) -> DimensionalModel {
        var model = unmarked(model)
        model.parts.removeAll { $0.isThermalSlice || $0.isUnpicked }
        switch study {
        case let .stress(analysis):
            let fine = max(Float(analysis.grid.spacing * 2), model.bounds.radius / 40)
            for index in model.parts.indices {
                guard let body = analysis.partBodies[model.parts[index].id] else { continue }
                let mesh = model.parts[index].mesh.refined(toEdge: fine)
                model.parts[index].warmth = analysis.shades(of: mesh, body: body)
                model.parts[index].yielding = analysis.marksYield ? analysis.yielding(of: mesh, body: body) : []
                model.parts[index].highest = analysis.ringsHighest ? analysis.highest(ofShades: model.parts[index].warmth) : []
                model.parts[index].mesh = analysis.deformed(mesh)
            }
        case let .heat(analysis):
            for index in model.parts.indices {
                guard let body = analysis.partBodies[model.parts[index].id] else { continue }
                model.parts[index].warmth = analysis.shades(of: model.parts[index].mesh, body: body)
            }
        }
        return model
    }

    /// `model` drawn offscreen as the canvas draws it, from the corner,
    /// filling the picture.
    private static func picture(of model: DimensionalModel, isLight: Bool) async throws -> CGImage {
        var viewpoint = Viewpoint()
        viewpoint.apply(.isometric)
        viewpoint.fit(model.bounds)
        viewpoint.fitRadius = model.bounds.radius * 1.1
        var appearance = CanvasScene.Appearance()
        appearance.isLight = isLight
        return try await CanvasSnapshot.render(model, viewpoint: viewpoint, appearance: appearance, size: size)
    }
}

extension DocumentView {
    /// What keeps the studies' pictures up to date: a moment after each
    /// build, and when the window goes light or dark.
    var studyPictureKeeper: some View {
        let isLight = colorScheme == .light
        let session = session
        let studies = Set(contents.features.filter(\.isStudyHead).map(\.id))
        return Color.clear.task(id: StudyPicturesTrigger(model: session.model.id, isLight: isLight)) {
            await session.studyPictures.refresh(session.evaluation, isLight: isLight, keeping: studies)
        }
    }
}

private struct StudyPicturesTrigger: Equatable {
    var model: UUID
    var isLight: Bool
}

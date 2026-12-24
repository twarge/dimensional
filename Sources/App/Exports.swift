// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CoreGraphics
import DimensionalCore
import Foundation
import ImageIO
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

// MARK: What each export is made of

extension DocumentContents {
    /// Whether there is a solid at the end of the history for an export to
    /// write, as far as can be told before it is built.
    var hasSolidToExport: Bool {
        bodies.contains { body in
            guard let feature = feature(body.tip) else { return false }
            return feature.isExportedSolid && !feature.isSketch && !feature.isEmptyBody
        }
    }
}

private extension Feature {
    /// Not a light source, a detector, a study or the like, which have no solid.
    var isExportedSolid: Bool { !isOptical && !isStudy && !isDecal && !isNote }
}

extension Headless {
    /// The solids an export writes: those at the end of the history that
    /// are solids (`isExportedSolid`).
    mutating func exportedSolids() async -> [(label: String, feature: Feature)] {
        await solids().filter { $0.feature.isExportedSolid }
    }

    /// Every solid as one STEP file, each a product of its own.
    mutating func modelSTEP() async throws -> Data {
        let solids = await exportedSolids()
        guard !solids.isEmpty else { throw Failure("The document has no solid.") }
        var files = [String]()
        for (_, feature) in solids {
            guard let solid = await evaluator.solid(of: feature.id) else { continue }
            files.append(try Kernel.step(solid, name: feature.name))
        }
        guard !files.isEmpty else { throw Failure("There is no solid to export.") }
        return Data(StepMerge.merge(files).utf8)
    }

    /// The model as a FreeCAD document of features, as far as FreeCAD has
    /// the like of each: see `FCStdExport.featured`. The same solids as
    /// `modelSTEP`, the hidden ones included. What FreeCAD cannot be told
    /// is the solid it left, made into triangles by the kernel as the
    /// canvas has them made, and so is what each body ends as, for FreeCAD
    /// to show until it has worked the features out for itself.
    mutating func fcstd() async throws -> Data {
        let solids = await exportedSolids()
        guard !solids.isEmpty else { throw Failure("The document has no solid.") }
        let featured = FCStdExport.featured(contents, built: await built(), label: name)
        guard !featured.shapes.isEmpty else { throw Failure("There is no solid to export.") }
        var made = [String: String]()
        faceted = []
        for request in featured.shapes {
            // The solid as it was built, put where it stands; or, of an
            // instance, each solid it shows, where it shows it, as one
            // shape, whether or not the instance is drawn.
            let feature = contents.feature(request.feature)
            var pieces = [(solid: KernelSolid, placement: Placement)]()
            if feature?.showsAgain == true, let feature {
                let shown = await evaluator.occurrences(of: feature.id) ?? Instances(contents).occurrences(of: feature).shown
                for occurrence in shown {
                    guard let built = await evaluator.builtSolid(of: occurrence.solid) else { continue }
                    pieces.append((built, request.placement.then(occurrence.frame)))
                }
            } else if let built = await evaluator.builtSolid(of: request.feature) {
                pieces = [(built, request.placement.then(contents.frames[request.feature] ?? .identity))]
            }
            // A shape left out would be a hole in what FreeCAD builds on.
            let label = feature?.label ?? "A feature"
            guard !pieces.isEmpty else { throw Failure("\(label) has no solid to give FreeCAD.") }
            // Its surfaces and curves as they are, where OpenCascade has a
            // form for every one of them.
            do {
                made[request.file] = try Kernel.brep(pieces, at: request.location)
                continue
            } catch {
                faceted.append("\(label) is written as facets, having \(error.localizedDescription).")
            }
            // Or its triangles, their corners put where it stands: the
            // kernel is asked only to make triangles of it.
            var positions = [SIMD3<Double>](), triangles = [UInt32](), faces = [UInt32]()
            for piece in pieces {
                let mesh: DimensionalMesh
                do {
                    mesh = try Kernel.mesh(piece.solid).mesh
                } catch {
                    throw Failure("\(label) could not be made into a shape for FreeCAD: \(error.localizedDescription)")
                }
                // Each solid's faces numbered after the last one's.
                let first = UInt32(positions.count), face = faces.max() ?? 0
                positions += mesh.vertices.map { piece.placement.place(SIMD3<Double>($0.position)) }
                triangles += mesh.indices.map { $0 + first }
                faces += (0..<mesh.triangleCount).map { mesh.vertices[Int(mesh.indices[$0 * 3])].faceID + face }
            }
            made[request.file] = FCStdExport.brep(
                FCStdExport.Solid(name: request.file, label: "", positions: positions, triangles: triangles, faces: faces),
                at: request.location
            )
        }
        return featured.data(shapes: made)
    }

    /// One drawing's sheet as a file of `format`, the drawing of that name.
    mutating func drawingFile(named name: String, as format: DrawingFormat) async throws -> Data {
        guard let drawing = contents.drawings.first(where: { $0.name == name }) else { throw Failure("The drawing is no longer in the document.") }
        let evaluation = await built()
        let sources = await evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents)
        let geometry = DrawingGeometry.build(
            drawing, sources: sources, values: contents.sheetValues(for: drawing, measuring: evaluation)
        )
        guard let data = drawing.rendered(geometry).data(as: format) else {
            throw Failure("\(drawing.title) could not be made into \(format.title).")
        }
        return data
    }

    /// A render's picture, at its size times `scale`. The whole of it is
    /// ray traced where the render asks and this machine can; a small one,
    /// for a row, is drawn, which is quick and near enough.
    @MainActor
    mutating func image(_ render: ExportRender, scale: Double = 1) async throws -> CGImage {
        let model = await renderedModel()
        guard !model.bounds.isEmpty else { throw Failure("There is nothing to draw.") }
        if scale == 1 { return try await RenderPicture.finished(render, of: model) }
        return try await RenderPicture.drawn(render, of: model, scale: scale)
    }

    /// The model a render is of: as built, with no study open. A study
    /// open in the document colors its parts, moves them and marks its
    /// loads; a render shows none of that, as opening one in the window
    /// shuts the study. Built with the study shut, and without solving
    /// one, which a render has no use for.
    @MainActor
    mutating func renderedModel() async -> DimensionalModel {
        guard contents.openStudy != nil else { return await built().model }
        var shut = contents
        shut.openStudy(nil)
        return await evaluator.evaluate(settling: shut, fileName: name, solving: .apart).evaluation.model
    }

    /// The model from a render's view, as a JPEG.
    @MainActor
    mutating func jpeg(_ render: ExportRender) async throws -> Data {
        try Self.jpeg(await image(render))
    }

    static func jpeg(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Failure("The picture could not be written.") }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure("The picture could not be written.") }
        return data as Data
    }
}

extension ExportRender {
    /// A render of the view the canvas has now, in a window of `size`.
    init(name: String, viewpoint: Viewpoint, isLight: Bool, size: CGSize) {
        self.init(name: name, azimuth: viewpoint.azimuth, elevation: viewpoint.elevation)
        take(viewpoint, isLight: isLight, size: size)
    }

    /// Takes the view the canvas has now, and the shape of its window,
    /// keeping the picture's width.
    mutating func take(_ viewpoint: Viewpoint, isLight: Bool, size: CGSize) {
        azimuth = viewpoint.azimuth
        elevation = viewpoint.elevation
        roll = viewpoint.roll
        zoom = viewpoint.zoom
        target = viewpoint.target.map { [$0.x, $0.y, $0.z] }
        fitRadius = viewpoint.fitRadius
        projection = viewpoint.projection.rawValue
        style = viewpoint.drawStyle.rawValue
        self.isLight = isLight
        fieldOfView = viewpoint.projection == .perspective ? viewpoint.fieldOfView : Self.standardFieldOfView
        if size.width > 0, size.height > 0 {
            height = max(16, min(8192, Int((Double(width) * size.height / size.width).rounded())))
        }
    }

    /// Takes where a view is seen from and through what lens, and nothing
    /// of how it is drawn or how big the picture is.
    mutating func take(camera viewpoint: Viewpoint) {
        azimuth = viewpoint.azimuth
        elevation = viewpoint.elevation
        roll = viewpoint.roll
        zoom = viewpoint.zoom
        target = viewpoint.target.map { [$0.x, $0.y, $0.z] }
        fitRadius = viewpoint.fitRadius
        projection = viewpoint.projection.rawValue
        fieldOfView = viewpoint.projection == .perspective ? viewpoint.fieldOfView : Self.standardFieldOfView
    }

    var viewpoint: Viewpoint {
        var viewpoint = Viewpoint()
        viewpoint.azimuth = azimuth
        viewpoint.elevation = elevation
        viewpoint.roll = roll
        viewpoint.zoom = zoom
        if let target, target.count == 3 { viewpoint.target = SIMD3(target[0], target[1], target[2]) }
        viewpoint.fitRadius = fitRadius
        viewpoint.projection = Viewpoint.Projection(rawValue: projection) ?? .perspective
        if viewpoint.projection == .perspective { viewpoint.fieldOfView = fieldOfView }
        viewpoint.drawStyle = Viewpoint.DrawStyle(rawValue: style) ?? .shaded
        return viewpoint
    }
}

// MARK: Writing them

/// What one run of an export did.
struct ExportResult: Sendable {
    var outputs: [URL] = []
    /// A line for each file that could not be made, and why.
    var failures: [String] = []
    /// A line for each thing a file says less exactly than the document
    /// has it, and why.
    var notes: [String] = []
    var folder: URL?
    var date = Date()

    var succeeded: Bool { failures.isEmpty && !outputs.isEmpty }
}

/// Writes what a plan says, where it says, for the app and the command line
/// alike: one file beside the document, more in a folder beside it. Each
/// file is written whole or not at all, and marked with what it was made
/// from (`ExportFingerprint`).
@MainActor
enum ExportWriter {
    static func write(
        _ plan: ExportPlan, contents: DocumentContents, besides document: URL, from source: Headless,
        progress: (Int, ExportJob) -> Void = { _, _ in }
    ) async -> ExportResult {
        var source = source
        var result = ExportResult(folder: plan.folder(besides: document))
        let design = await Task.detached { ExportFingerprint.design(contents) }.value
        if let folder = result.folder, plan.jobs.count > 1 {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            } catch {
                result.failures.append("\(folder.lastPathComponent): \(error.localizedDescription)")
                return result
            }
        }
        for (index, (job, url)) in plan.destinations(besides: document).enumerated() {
            progress(index, job)
            do {
                let data = try await data(of: job, settings: plan.settings, contents: contents, from: &source)
                if job.kind == .fcstd { result.notes += source.faceted.map { "\(job.fileName): \($0)" } }
                try data.write(to: url, options: .atomic)
                ExportFingerprint.write(ExportFingerprint.of(job, design: design, settings: plan.settings), to: url)
                result.outputs.append(url)
            } catch {
                result.failures.append("\(job.fileName): \(error.localizedDescription)")
            }
        }
        result.date = Date()
        return result
    }

    /// What one job's file holds.
    static func data(
        of job: ExportJob, settings: ExportSettings, contents: DocumentContents, from source: inout Headless
    ) async throws -> Data {
        switch job.kind {
        case .step: return try await source.modelSTEP()
        case .fcstd: return try await source.fcstd()
        case .threeMF: return try await source.threeMF()
        case let .drawing(name): return try await source.drawingFile(named: name, as: job.format)
        case let .render(id):
            guard let render = settings.renders.first(where: { $0.id == id }) else {
                throw Headless.Failure("The render is no longer in the document.")
            }
            return try await source.jpeg(render)
        case let .bom(name):
            guard let text = contents.bomCSV(named: name) else {
                throw Headless.Failure("There is no bill of materials named \(name).")
            }
            return Data(text.utf8)
        }
    }
}

// MARK: In the app

/// A window's exports: running them in the background, what came of the
/// last, and the small pictures the Export sidebar shows of each drawing
/// and render, kept up to date as the design changes while it is up.
@MainActor
@Observable
final class Exporter {
    enum Phase {
        case idle
        case running(done: Int, total: Int, current: String)
        case finished(ExportResult)
    }

    private(set) var phase = Phase.idle
    /// By `previewKey`.
    private(set) var previews: [String: CGImage] = [:]
    /// A drawing's small picture as its sheet is in the dark, a blueprint
    /// (`CanvasPalette.sheet`), by the same key: what the sidebar shows of
    /// it there. `previews` has it on paper, as it is exported.
    private(set) var blueprints: [String: CGImage] = [:]
    /// The keys of the pictures that could not be made the last time they
    /// were tried, which have no space held for them.
    private var tried: Set<String> = []
    private(set) var isPreviewing = false
    /// Counts the times a picture no row showed came to be shown, for the
    /// window to make it then.
    private(set) var newlyShown = 0

    /// The document built for exporting, by the design it was built from,
    /// so that two exports of the same design build it once.
    @ObservationIgnored private var source: (contents: DocumentContents, headless: Headless)?
    @ObservationIgnored private var pending: (contents: DocumentContents, document: URL)?
    /// The document whose folder the window is asking the user for, to
    /// write its exports in (`ExportAccess`); nil when it asks for none.
    private(set) var asksAccessFor: URL?
    /// Whether the panel that asks for it is up.
    var showsAccessPanel = false
    @ObservationIgnored private var accessAnswer: CheckedContinuation<URL?, Never>?
    /// How many rows on screen show the picture by each key: only those
    /// are made.
    @ObservationIgnored private var showing: [String: Int] = [:]
    /// What each picture was made from, so that it is made again only when
    /// that has changed.
    @ObservationIgnored private var madeFrom: [String: Int] = [:]
    @ObservationIgnored private weak var previewSession: DocumentSession?
    @ObservationIgnored private var previewsAsked = ContinuousClock.now
    @ObservationIgnored private var previewWorker: Task<Void, Never>?

    var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    /// What the inspector's status says: nothing once an export that worked
    /// has been said for a while.
    var hasNews: Bool {
        switch phase {
        case .idle: false
        case .running: true
        case let .finished(result): !result.succeeded || Date().timeIntervalSince(result.date) < 8
        }
    }

    /// The files made to be copied or shared, by what each is of, so that a
    /// share sheet that asks for one several times has it made once.
    @ObservationIgnored private var files: [ExportJob.Kind: (job: ExportJob, contents: DocumentContents, file: Task<URL, any Error>)] = [:]
    /// What the Copy and Share buttons of each line of the sidebar are at.
    private var handing: [ExportJob.Kind: Handing] = [:]

    /// How many times something was copied, to tell the last from the rest.
    @ObservationIgnored private var copies = 0

    /// Where a line's Copy or Share has got to.
    enum Handing {
        case copying, copied, sharing
        /// Why it could not be made, of the document as it then was.
        case failed(String, DocumentContents)
    }

    /// What a line's buttons show: a failure only until the document changes.
    func handing(_ kind: ExportJob.Kind, in contents: DocumentContents) -> Handing? {
        if case let .failed(_, of)? = handing[kind], of != contents { return nil }
        return handing[kind]
    }

    /// Puts one export of `contents` on the clipboard, made now.
    func copy(_ job: ExportJob, of contents: DocumentContents, name: String) {
        handing[job.kind] = .copying
        copies += 1
        let turn = copies, before = ExportClipboard.changes
        Task {
            do {
                let url = try await file(job, of: contents, name: name)
                // What was copied since, here or in another application,
                // stays: one that was slow to make does not take its place.
                guard turn == copies, ExportClipboard.changes == before else {
                    handing[job.kind] = nil
                    return
                }
                try await ExportClipboard.put(url, as: job)
                handing[job.kind] = .copied
                AccessibilityNotification.Announcement("Copied \(job.fileName)").post()
                try? await Task.sleep(for: .seconds(1.5))
                if case .copied = handing[job.kind] { handing[job.kind] = nil }
            } catch {
                handing[job.kind] = .failed(error.localizedDescription, contents)
            }
        }
    }

    /// The file of one export of `contents`, for the share sheet, made as
    /// it is asked for.
    func share(_ job: ExportJob, of contents: DocumentContents, name: String) async throws -> URL {
        handing[job.kind] = .sharing
        do {
            let url = try await file(job, of: contents, name: name)
            if case .sharing = handing[job.kind] { handing[job.kind] = nil }
            return url
        } catch {
            handing[job.kind] = .failed(error.localizedDescription, contents)
            throw error
        }
    }

    /// One export as a file under its own name, in a temporary folder of
    /// its own: made as the exports beside the document are, from
    /// `contents` and not from any file written before.
    private func file(_ job: ExportJob, of contents: DocumentContents, name: String) async throws -> URL {
        if let kept = files[job.kind], kept.job == job, kept.contents == contents,
           let url = try? await kept.file.value, FileManager.default.fileExists(atPath: url.path) { return url }
        let making = Task {
            var source = headless(for: contents, name: name)
            _ = await source.built()
            self.source = (contents, source)
            let data = try await ExportWriter.data(of: job, settings: contents.exports, contents: contents, from: &source)
            return try await Task.detached { try HandedExports.write(data, named: job.fileName) }.value
        }
        // Those of the document as it was before are not asked for again.
        files = files.filter { $0.value.contents == contents }
        files[job.kind] = (job, contents, making)
        return try await making.value
    }

    private func headless(for contents: DocumentContents, name: String) -> Headless {
        if let source, source.contents == contents { return source.headless }
        var made = Headless(contents: contents, name: name)
        // Nothing exported or pictured here has a study's results in it.
        made.studies = .apart
        source = (contents, made)
        return made
    }

    /// Exports `contents`, the document at `document`, as its settings say.
    /// An export asked for while one is running follows it. True when every
    /// file was written.
    ///
    /// Where the folder the document is in may not be written to
    /// (`ExportAccess`), an export someone chose is `asking`, and has the
    /// window ask for the folder first; one that follows a change is not,
    /// and says what it needs instead.
    @discardableResult
    func export(_ contents: DocumentContents, besides document: URL, asking: Bool = false) async -> Bool {
        if isRunning {
            pending = (contents, document)
            return false
        }
        let name = document.deletingPathExtension().lastPathComponent
        let plan = ExportPlan(contents.exports, contents: contents, name: name)
        guard !plan.jobs.isEmpty else { return true }
        phase = .running(done: 0, total: plan.jobs.count, current: plan.jobs[0].fileName)
        let result: ExportResult
        if await reaches(document, asking: asking) {
            var source = headless(for: contents, name: name)
            _ = await source.built()
            self.source = (contents, source)
            result = await ExportWriter.write(plan, contents: contents, besides: document, from: source) { index, job in
                self.phase = .running(done: index, total: plan.jobs.count, current: job.fileName)
            }
        } else {
            result = ExportResult(failures: [ExportAccess.refusal(for: document, asked: asking)])
        }
        phase = .finished(result)
        if let next = pending {
            pending = nil
            return await export(next.contents, besides: next.document)
        }
        return result.succeeded
    }

    /// Whether the folder `document` is in can be written to: as things
    /// stand, or once the user has given it, where the export is `asking`.
    private func reaches(_ document: URL, asking: Bool) async -> Bool {
        if ExportAccess.reaches(document) { return true }
        guard asking, accessAnswer == nil else { return false }
        let given = await withCheckedContinuation { answer in
            accessAnswer = answer
            asksAccessFor = document
            showsAccessPanel = true
        }
        return given.map { ExportAccess.take($0, for: document) } ?? false
    }

    /// The panel that asked for a document's folder has its answer: the
    /// folder chosen, or none.
    func answerAccess(_ folder: URL?) {
        showsAccessPanel = false
        asksAccessFor = nil
        accessAnswer?.resume(returning: folder)
        accessAnswer = nil
    }

    /// Whether the files the settings say are missing or out of date.
    func isStale(_ contents: DocumentContents, besides document: URL) -> Bool {
        // Read where the user has allowed it, as they are written.
        _ = ExportAccess.reaches(document)
        let name = document.deletingPathExtension().lastPathComponent
        let plan = ExportPlan(contents.exports, contents: contents, name: name)
        return !ExportFingerprint.stale(plan, contents: contents, besides: document).isEmpty
    }

    // MARK: The small pictures

    /// By the drawing or render, not by how it is set: one changed keeps
    /// its picture until the new one comes.
    static func previewKey(drawing id: UUID) -> String { "drawing \(id.uuidString)" }
    static func previewKey(_ render: ExportRender) -> String { "render \(render.id.uuidString)" }

    /// Whether the picture by `key` is still to come: not made, and not
    /// yet found to be one that cannot be.
    func isMaking(_ key: String) -> Bool { previews[key] == nil && !tried.contains(key) }

    /// The small picture by `key` for a window that is light or `dark`: a
    /// drawing's as its sheet looks there, and a render's the same in both.
    func preview(_ key: String, dark: Bool) -> CGImage? {
        dark ? blueprints[key] ?? previews[key] : previews[key]
    }

    /// A row on screen shows the picture by `key`; `hide` when it no
    /// longer does. A picture no row shows is not made.
    func show(_ key: String) {
        showing[key, default: 0] += 1
        if showing[key] == 1 { newlyShown += 1 }
    }

    func hide(_ key: String) {
        guard let count = showing[key] else { return }
        showing[key] = count > 1 ? count - 1 : nil
    }

    /// Makes again the small pictures that rows show of drawings and
    /// renders whose look has changed: a moment after the design last
    /// changed, once `session` has built it whole, from what it built.
    /// They are made one at a time, at low priority, and each is put up
    /// as it is made; the old one stands until then. Every drawing's sheet
    /// is worked out with them, a row showing its picture or not, and kept
    /// for when it is opened (`DocumentSession.keptSheets`).
    func refreshPreviews(of session: DocumentSession) {
        previewSession = session
        previewsAsked = .now
        guard previewWorker == nil else { return }
        previewWorker = Task { [weak self] in
            await self?.makePreviews()
            self?.previewWorker = nil
        }
    }

    private func makePreviews() async {
        while true {
            // A moment after it was last asked for: a number typed or
            // dragged is not drawn at every step.
            var asked: ContinuousClock.Instant
            repeat {
                asked = previewsAsked
                try? await Task.sleep(until: asked + .milliseconds(600), clock: .continuous)
            } while previewsAsked != asked
            // Building, or rolled back: asked for again once it is built.
            guard let session = previewSession, session.hasBuilt, !session.isBuilding, !session.isBuiltRolledBack else { return }
            isPreviewing = true
            let done = await makePreviews(of: session, asked: asked)
            isPreviewing = false
            if done { return }
        }
    }

    /// One pass over the pictures rows show; false when it was asked for
    /// again before it was through, to be begun again a moment later.
    private func makePreviews(of session: DocumentSession, asked: ContinuousClock.Instant) async -> Bool {
        let contents = session.built
        let evaluation = session.evaluation
        // What the document no longer has goes.
        let keys = Set(contents.drawings.map { Self.previewKey(drawing: $0.id) } + contents.exports.renders.map(Self.previewKey))
        if previews.keys.contains(where: { !keys.contains($0) }) { previews = previews.filter { keys.contains($0.key) } }
        if blueprints.keys.contains(where: { !keys.contains($0) }) { blueprints = blueprints.filter { keys.contains($0.key) } }
        if tried.contains(where: { !keys.contains($0) }) { tried.formIntersection(keys) }
        madeFrom = madeFrom.filter { keys.contains($0.key) }
        let drawings = Set(contents.drawings.map(\.id))
        if session.keptSheets.keys.contains(where: { !drawings.contains($0) }) {
            session.keptSheets = session.keptSheets.filter { drawings.contains($0.key) }
        }

        // The sheet's colors in the dark, for the picture a dark sidebar shows.
        let dark = CanvasPalette.dark
        let paper = dark.sheet.resolve(in: EnvironmentValues()).cgColor, ink = dark.sheetInk, shade = dark.sheetShade
        // Each drawing's sheet is worked out, at low priority, so that it is
        // ready when it is opened (`DocumentSession.keptSheets`): those a
        // row shows a picture of first, and then the rest.
        let shown = contents.drawings.filter { showing[Self.previewKey(drawing: $0.id)] != nil }
        let unshown = contents.drawings.filter { showing[Self.previewKey(drawing: $0.id)] == nil }
        for drawing in shown + unshown {
            let key = Self.previewKey(drawing: drawing.id)
            let sources = await session.evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents)
            guard previewsAsked == asked else { return false }
            let values = contents.sheetValues(for: drawing, measuring: evaluation)
            let made = DocumentSession.sheetMadeFrom(drawing, sources: sources, values: values)
            if session.keptSheets[drawing.id]?.madeFrom != made {
                // The open sheet is the session's to work out, which asks
                // for its picture again once it has.
                guard session.openDrawing != drawing.id else { continue }
                let old = session.keptSheets[drawing.id]?.geometry
                let (geometry, laid) = await Task.detached(priority: .utility) {
                    let geometry = DrawingGeometry.build(drawing, sources: sources, values: values, reusing: old)
                    return (geometry, DrawingLaidOut(drawing, in: geometry))
                }.value
                // Opened meanwhile, the session has worked it out itself.
                if session.openDrawing != drawing.id {
                    session.keptSheets[drawing.id] = KeptSheet(geometry: geometry, laid: laid, madeFrom: made)
                }
                guard previewsAsked == asked else { return false }
            }
            guard showing[key] != nil, madeFrom[key] != made, let kept = session.keptSheets[drawing.id],
                  kept.madeFrom == made else { continue }
            // As the sheet is when it is open, its dimensions and all.
            let sheet = kept.laid.sheet
            let (image, blueprint) = await Task.detached(priority: .utility) {
                (sheet.pdf().flatMap { Self.firstPage(of: $0) }, Self.picture(of: sheet, paper: paper, ink: ink, shade: shade))
            }.value
            madeFrom[key] = made
            put(image, by: key)
            blueprints[key] = image == nil ? nil : blueprint
        }

        for render in contents.exports.renders {
            let key = Self.previewKey(render)
            guard showing[key] != nil else { continue }
            // Of the model as built, which a section cuts and an open study
            // colors, moves and marks: a render is of neither, and opening
            // one shuts the study. The picture stands as it was until the
            // model is as a render shows it again; a row with none yet stops
            // waiting for one meanwhile.
            guard !session.isBuiltCut, contents.openStudy == nil else {
                if previews[key] == nil { tried.insert(key) }
                continue
            }
            var from = Hasher()
            from.combine(render.key)
            from.combine(evaluation.model.id)
            let made = from.finalize()
            guard madeFrom[key] != made else { continue }
            guard previewsAsked == asked else { return false }
            // Small, and of the shape the picture will be.
            let scale = 360 / Double(max(render.width, render.height))
            let image = try? await RenderPicture.drawn(render, of: evaluation.model, scale: scale)
            madeFrom[key] = made
            put(image, by: key)
        }
        return previewsAsked == asked
    }

    private func put(_ image: CGImage?, by key: String) {
        if let image {
            previews[key] = image
            tried.remove(key)
        } else {
            previews[key] = nil
            tried.insert(key)
        }
    }

    /// A sheet drawn as many points across as `firstPage` draws it, in
    /// the colors a window shows it in: `paper` under `ink`, a shaded
    /// view's part as solid as `shade` (see `SheetDrawing.draw`).
    nonisolated static func picture(
        of sheet: SheetDrawing, paper: CGColor, ink: CGColor, shade: Double, width: CGFloat = 360
    ) -> CGImage? {
        guard sheet.size.x > 0, sheet.size.y > 0 else { return nil }
        let scale = width / sheet.size.x
        let size = CGSize(width: width.rounded(), height: (sheet.size.y * scale).rounded())
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(paper)
        context.fill(CGRect(origin: .zero, size: size))
        // Millimeters from the bottom left, up being up, as the sheet is drawn.
        context.scaleBy(x: scale, y: scale)
        sheet.draw(in: context, ink: ink, shade: shade)
        return context.makeImage()
    }

    /// The first page of a PDF, drawn a few hundred points across.
    nonisolated static func firstPage(of data: Data, width: CGFloat = 360) -> CGImage? {
        guard let provider = CGDataProvider(data: data as CFData), let pdf = CGPDFDocument(provider),
              let page = pdf.page(at: 1) else { return nil }
        let box = page.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let scale = width / box.width
        let size = CGSize(width: (box.width * scale).rounded(), height: (box.height * scale).rounded())
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(page)
        return context.makeImage()
    }
}

/// How the last export went, for the inspector's document status: a
/// spinner while it runs, then what it wrote or why it could not.
struct ExportStatusLine: View {
    var exporter: Exporter

    var body: some View {
        switch exporter.phase {
        case .idle:
            EmptyView()
        case let .running(done, total, current):
            HStack(spacing: 8) {
                ProgressView(value: Double(done), total: Double(max(total, 1))).frame(maxWidth: 80)
                Text("Exporting \(current)…").foregroundStyle(.secondary).lineLimit(1)
            }
        case let .finished(result):
            if result.succeeded {
                if exporter.hasNews {
                    Label(
                        result.outputs.count == 1 ? "Exported \(result.outputs[0].lastPathComponent)" : "Exported \(result.outputs.count) files",
                        systemImage: "checkmark.circle"
                    )
                    .foregroundStyle(.secondary)
                }
            } else {
                Label(result.failures.first ?? "Nothing was exported.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .lineLimit(3)
            }
        }
    }
}

#if os(macOS)
/// Updates a document's exports as its window closes, when its settings say
/// to and they are out of date. The window closes once they are written,
/// and stays open on an export that failed.
///
/// SwiftUI's document window has no hook for a close that may be put off,
/// so this stands in front of the window's delegate for `windowShouldClose`
/// alone and passes everything else on to it. Horizontal does the same.
struct ExportCloseGuard: NSViewRepresentable {
    var needsUpdate: () -> Bool
    var update: () async -> Bool

    func makeNSView(context: Context) -> GuardView {
        let view = GuardView()
        view.interceptor.needsUpdate = needsUpdate
        view.interceptor.update = update
        return view
    }

    func updateNSView(_ nsView: GuardView, context: Context) {
        nsView.interceptor.needsUpdate = needsUpdate
        nsView.interceptor.update = update
    }

    final class GuardView: NSView {
        let interceptor = ExportCloseInterceptor()

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // After SwiftUI has given the window its own delegate.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                self.interceptor.install(on: window)
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil { interceptor.uninstall() }
            super.viewWillMove(toWindow: newWindow)
        }
    }
}

/// The window delegate in front of SwiftUI's: every message but
/// `windowShouldClose` goes on to the delegate the window had.
@MainActor
final class ExportCloseInterceptor: NSObject, NSWindowDelegate {
    var needsUpdate: () -> Bool = { false }
    var update: () async -> Bool = { false }

    private weak var window: NSWindow?
    private weak var original: NSWindowDelegate? {
        didSet { forwarded = original }
    }
    /// `original` again, for the overrides the Objective-C runtime calls
    /// outside the actor. AppKit messages a window's delegate on the main
    /// thread only, where it is also set.
    private nonisolated(unsafe) weak var forwarded: NSWindowDelegate?
    private var isUpdated = false
    private var isUpdating = false

    func install(on window: NSWindow) {
        guard self.window !== window, !(window.delegate is ExportCloseInterceptor) else { return }
        uninstall()
        self.window = window
        original = window.delegate
        window.delegate = self
    }

    func uninstall() {
        if let window, window.delegate === self { window.delegate = original }
        window = nil
        original = nil
    }

    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || forwarded?.responds(to: selector) ?? false
    }

    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
        forwarded?.responds(to: selector) == true ? forwarded : nil
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        let originalAllows = { self.original?.windowShouldClose?(sender) ?? true }
        if isUpdated {
            isUpdated = false
            return originalAllows()
        }
        guard !isUpdating else { return false }
        guard needsUpdate() else { return originalAllows() }
        isUpdating = true
        Task { @MainActor [weak self, weak sender] in
            guard let self else { return }
            let updated = await self.update()
            self.isUpdating = false
            if updated {
                self.isUpdated = true
                sender?.performClose(nil)
            }
        }
        return false
    }
}
#endif

// MARK: In the window

extension DocumentView {
    /// The Export sidebar, for the inspector's place.
    var exportPanel: some View {
        ExportPanel(
            contents: contents, session: session, fileURL: document.isLoaded ? fileURL : nil,
            change: { action, change in edit(action) { change(&$0.exports) } },
            exportNow: { exportNow() },
            copyDrawing: { copyDrawing($0.id, as: $1) }
        )
    }

    /// The panels the inspector's place holds, a toolbar button to each.
    enum InspectorPanel {
        case exports, materials, details
    }

    /// Which panel the inspector's place has up. A tool in hand that has
    /// the inspector shows its settings there, which are its details.
    var inspectorPanel: InspectorPanel {
        let toolInHand = session.hasTool
        if toolInHand, toolIsInInspector { return .details }
        return showsExports ? .exports : showsMaterials ? .materials : .details
    }

    /// A panel's toolbar button: on while the inspector is open on it.
    /// Turned on, it puts the panel up, opening the inspector if it was
    /// shut; turned off, it shuts the inspector.
    func showsInInspector(_ panel: InspectorPanel) -> Binding<Bool> {
        // As the window shows it: distraction-free may have it put away.
        let shown = panels.inspector($showsInspector)
        let isOn = shown.wrappedValue && inspectorPanel == panel
        return Binding(
            get: { isOn },
            set: { on in
                if on {
                    showsExports = panel == .exports
                    showsMaterials = panel == .materials
                }
                shown.wrappedValue = on
            }
        )
    }

    /// The Materials sidebar, for the inspector's place.
    var materialsPanel: some View {
        MaterialsPanel(
            contents: contents, session: session, apply: { applyMaterial($0, to: $1) },
            setMaterials: { setMaterials($1, as: $0) }
        )
    }

    /// Makes the design's own materials these, as one step: some added,
    /// changed, renamed or taken away. Where that is refused, as taking
    /// away one a solid is made of is, nothing is changed and why is given.
    func setMaterials(_ materials: [DocumentMaterial], as action: String) -> String? {
        var tried = contents
        do {
            try tried.setMaterials(materials)
        } catch {
            return error.localizedDescription
        }
        guard tried.materials != contents.materials else { return nil }
        edit(action) { contents in try? contents.setMaterials(materials) }
        return nil
    }

    /// Makes all of each body that one of `ids` is in of a material, or of
    /// none, as one step. What is no solid (a sketch, a decal) is passed by.
    func applyMaterial(_ material: PartMaterial?, to ids: [UUID]) {
        let solids = ids.filter { id in
            guard let feature = contents.feature(id) else { return false }
            return !feature.isSketch && !feature.isDecal && !feature.isNote && !feature.isDatum && !feature.isPart
        }
        guard !solids.isEmpty else { return }
        edit("Change Material") { contents in
            for id in solids { contents.setMaterial(material, ofBodyContaining: id) }
        }
    }

    /// A material from the Materials sidebar let go of over the canvas, at
    /// a point of it: the solid there is made of it.
    func dropMaterial(_ dropped: [String], at point: CGPoint, in size: CGSize) -> Bool {
        guard let material = MaterialDrag.material(in: dropped, of: contents), size.width > 0 else { return false }
        let ray = session.viewpoint.ray(through: point, in: size, model: session.model)
        guard let part = session.model.firstPart(hitBy: ray)?.id, let feature = session.feature(ofPart: part) else { return false }
        applyMaterial(material, to: [feature])
        return true
    }

    /// Puts a drawing's sheet on the pasteboard as a file of `format`: the
    /// sheet as it is when it is open, its dimensions and all, which for
    /// one that is not open is the sheet kept for when it is
    /// (`DocumentSession.keptSheets`), or worked out now.
    func copyDrawing(_ id: UUID, as format: DrawingFormat) {
        let session = session
        let contents = session.hasBuilt ? session.built : contents
        guard let drawing = contents.drawing(id) else { return }
        Task {
            let sheet: SheetDrawing
            if session.openDrawing == id {
                sheet = session.sheet(of: drawing)
            } else {
                let sources = await session.evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents)
                let values = contents.sheetValues(for: drawing, measuring: session.evaluation)
                let made = DocumentSession.sheetMadeFrom(drawing, sources: sources, values: values)
                if let kept = session.keptSheets[id], kept.madeFrom == made {
                    sheet = kept.laid.sheet
                } else {
                    sheet = await Task.detached {
                        DrawingLaidOut(drawing, in: DrawingGeometry.build(drawing, sources: sources, values: values)).sheet
                    }.value
                }
            }
            guard let data = await Task.detached(operation: { sheet.data(as: format) }).value else {
                problem = "\(drawing.title) could not be made into \(format.title)."
                return
            }
            DrawingClipboard.put(data, as: format)
        }
    }

    func exportNow() {
        guard let fileURL, document.isLoaded else { return }
        let contents = contents
        let exporter = session.exporter
        Task { await exporter.export(contents, besides: fileURL, asking: true) }
    }

    /// What keeps the exports up to date: a moment after each change, when
    /// the document says to, and as the window closes, when it says that.
    var exportKeeper: some View {
        let url = document.isLoaded ? fileURL : nil
        // Kept up to date by the document's own window, not by another
        // opened beside it as well (`ExtraWindow`).
        let keepsExports = extra == nil
        let contents = contents
        let exporter = session.exporter
        return Color.clear
            #if DEBUG
            // DIMENSIONAL_SHOW_EXPORTS=1 opens each window with the Export
            // sidebar up, for a picture of it.
            .onAppear {
                if ProcessInfo.processInfo.environment["DIMENSIONAL_SHOW_EXPORTS"] != nil { showsExports = true }
            }
            #endif
            // The small pictures of the drawings and renders, in both
            // sidebars, follow the design a moment after it last changed
            // and was built, and are made when a row comes to show one.
            .onChange(
                of: PreviewTrigger(
                    contents: contents, model: session.model.id, isBuilding: session.isBuilding, shown: exporter.newlyShown
                ),
                initial: true
            ) {
                guard document.isLoaded, !contents.drawings.isEmpty || !contents.exports.renders.isEmpty else { return }
                exporter.refreshPreviews(of: session)
            }
            .task(id: ExportKeepKey(url: url, contents: contents)) {
                guard keepsExports, let url, contents.exports.keepsUpdated, contents.exports.hasExports(in: contents) else { return }
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, exporter.isStale(contents, besides: url) else { return }
                await exporter.export(contents, besides: url)
            }
            #if os(macOS)
            .background {
                ExportCloseGuard(
                    needsUpdate: {
                        guard keepsExports, let url, contents.exports.updatesOnClose, contents.exports.hasExports(in: contents) else {
                            return false
                        }
                        return exporter.isRunning || exporter.isStale(contents, besides: url)
                    },
                    update: {
                        guard let url else { return true }
                        while exporter.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
                        guard exporter.isStale(contents, besides: url) else { return true }
                        return await exporter.export(contents, besides: url, asking: true)
                    }
                )
                .frame(width: 0, height: 0)
            }
            #endif
            // The folder the document is in, asked for where the sandbox
            // keeps its exports out of it (`ExportAccess`): the panel opens
            // there, and its button gives the folder it shows.
            .fileImporter(
                isPresented: Binding(get: { exporter.showsAccessPanel }, set: { exporter.showsAccessPanel = $0 }),
                allowedContentTypes: [.folder], allowsMultipleSelection: false,
                onCompletion: { exporter.answerAccess((try? $0.get())?.first) },
                onCancellation: { exporter.answerAccess(nil) }
            )
            .fileDialogDefaultDirectory(exporter.asksAccessFor.map(ExportAccess.folder))
            .fileDialogMessage(exporter.asksAccessFor.map(ExportAccess.question) ?? "")
            .fileDialogConfirmationLabel("Allow")
    }
}

private struct ExportKeepKey: Equatable {
    var url: URL?
    var contents: DocumentContents
}

private struct PreviewTrigger: Equatable {
    var contents: DocumentContents
    var model: UUID
    var isBuilding: Bool
    var shown: Int
}

extension View {
    /// Asks for the small picture by `key` while this is on screen.
    func showsPreview(_ key: String, of exporter: Exporter) -> some View {
        onAppear { exporter.show(key) }.onDisappear { exporter.hide(key) }
    }
}

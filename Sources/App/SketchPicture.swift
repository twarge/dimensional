// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CoreGraphics
import DimensionalCore
import Foundation
import SwiftUI
import simd

/// A sketch as its editor shows it, drawn with no window: for the command
/// line's `render --sketch` and the MCP server's `render` with `sketch`.
///
/// Nothing here draws a sketch. The picture is the editor's own overlay
/// (`SketchOverlay`) and grid (`SketchGridOverlay`), on a session opened as
/// the editor opens one (`SketchSession.show`), framed by the editor's Fit
/// (`Viewpoint.frame(_:in:of:model:)`), over the model as the canvas draws
/// it behind a sketch. So what the editor comes to draw, this draws.
extension Headless {
    struct SketchPicture {
        /// The sketch, as the text names it: `Plate.Outline`.
        var sketch: String
        var width = 1600
        var height = 1200
        var isLight = true
        /// How many times larger than filling the picture it is drawn.
        var magnification = 1.0
        /// The model drawn behind the sketch, faded back as the editor has
        /// it, and cut at the sketch's plane where some of it stands in
        /// front; without, the sketch on the bare canvas.
        var showsModel = false
    }

    struct DrawnSketch {
        var image: CGImage
        /// The sketch drawn, as the text names it.
        var name: String
        /// What the solver makes of it: "Fully constrained", "2 degrees of
        /// freedom".
        var status: String
    }

    /// The sketch a picture asks for, or why there is none to draw.
    private func sketch(named wanted: String) throws -> (name: String, feature: Feature, sketch: Feature.Sketch) {
        let names = contents.sketchNames
        guard let feature = contents.sketch(named: wanted), case let .sketch(sketch) = feature.kind,
              let name = names.first(where: { $0.id == feature.id })?.name else {
            guard !names.isEmpty else { throw Failure("There is no sketch called \(wanted): the document has no sketch.") }
            throw Failure(
                "There is no sketch called \(wanted). There \(names.count == 1 ? "is" : "are"): \(names.map(\.name).joined(separator: ", "))."
            )
        }
        return (name, feature, sketch)
    }

    /// The sketch as its editor would show it, as a PNG.
    @MainActor
    mutating func render(_ picture: SketchPicture) async throws -> (png: Data, drawn: DrawnSketch) {
        let drawn = try await image(picture)
        return (try Self.png(drawn.image), drawn)
    }

    @MainActor
    mutating func image(_ picture: SketchPicture) async throws -> DrawnSketch {
        guard picture.magnification.isFinite, picture.magnification > 0.01, picture.magnification < 1000 else {
            throw Failure("zoom is how many times larger: more than 0.01 and less than 1000.")
        }
        // Looked for before anything is built: a name that is not there
        // is refused at once.
        _ = try sketch(named: picture.sketch)
        let evaluation = await built()
        // And again in the document as built, which is what is drawn.
        let (name, feature, written) = try sketch(named: picture.sketch)
        let plane = contents.frame(of: feature.id).then(evaluation.plane(of: written, id: feature.id)).drawnPlane
        var session = SketchSession(featureID: feature.id, label: feature.label, plane: plane)
        session.lengthUnit = contents.lengthUnit
        session.show(written.caughtUp(with: evaluation.states[feature.id]?.sketch))

        let canvas = CGSize(width: picture.width, height: picture.height)
        var model = evaluation.model
        var viewpoint = Viewpoint()
        viewpoint.align(to: plane)
        viewpoint.aspect = Float(canvas.width / max(canvas.height, 1))
        // Round the sketch itself to begin with, as opening one is, and
        // then all that is drawn of it, with a little room.
        var bounds = DimensionalBounds()
        for piece in session.geometry {
            for point in piece.polyline(segmentsPerTurn: 12) { bounds.expand(to: plane.place(point)) }
        }
        guard !bounds.isEmpty else { throw Failure("\(name) has nothing drawn in it.") }
        viewpoint.fit(bounds)
        let room = CGRect(origin: .zero, size: canvas).insetBy(dx: canvas.width * 0.06, dy: canvas.height * 0.06)
        guard viewpoint.frame(session, in: room, of: canvas, model: model) else {
            throw Failure("\(name) has nothing drawn in it.")
        }
        viewpoint.zoom = Float(1 / picture.magnification)

        let palette = CanvasPalette.of(light: picture.isLight)
        guard let context = CGContext(
            data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw Failure("The picture could not be made.") }
        let whole = CGRect(origin: .zero, size: canvas)
        if picture.showsModel {
            // Cut where the editor cuts it, so that what stands in front
            // of the plane does not hide what is on it.
            if let section = SectionPlane.shown(chosen: nil, sketch: plane, cutsAtSketch: true, model: model.bounds) {
                model = await evaluator.evaluate(contents, fileName: self.name, section: section, solving: studies).model
            }
            var appearance = CanvasScene.Appearance()
            appearance.isLight = picture.isLight
            // The overlay draws the sketch itself.
            appearance.hiddenPart = evaluation.partID(of: feature.id)
            appearance.faintCuts = true
            appearance.fade = 1
            appearance.showsGrid = false
            context.draw(
                try await CanvasSnapshot.render(model, viewpoint: viewpoint, appearance: appearance, size: canvas), in: whole
            )
        } else {
            context.setFillColor(palette.canvasCGColor)
            context.fill(whole)
        }
        // A point of the canvas to a pixel of the picture.
        let renderer = ImageRenderer(content: ZStack {
            SketchGridOverlay(plane: plane, viewpoint: viewpoint, model: model)
            SketchOverlay(session: session, pointer: SketchPointer(), viewpoint: viewpoint, model: model)
        }
        .frame(width: canvas.width, height: canvas.height)
        .environment(\.colorScheme, picture.isLight ? .light : .dark))
        renderer.scale = 1
        guard let overlay = renderer.cgImage else { throw Failure("\(name) could not be drawn.") }
        context.draw(overlay, in: whole)
        guard let image = context.makeImage() else { throw Failure("The picture could not be made.") }
        let status = session.solver.map { SolverStatus.describe($0).0 } ?? "Could not be solved"
        return DrawnSketch(image: image, name: name, status: status)
    }
}

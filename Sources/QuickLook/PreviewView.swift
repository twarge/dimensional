// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import PDFKit
import RealityKit
import SwiftUI

/// A document as its preview shows it: the model once it is built, and the
/// drawings as their lines are worked out.
@MainActor @Observable
final class Preview {
    struct Sheet: Identifiable {
        var id: UUID
        var title: String
        /// The sheet as PDF, once its lines are worked out.
        var pdf: PDFDocument?
    }

    var model: DimensionalModel?
    var sheets: [Sheet] = []
    var viewpoint = Viewpoint()
    /// What is shown: a drawing, or the model.
    var shown: UUID?
    /// Why there is no model, said in place of one.
    var problem: String?

    func open(_ url: URL) async throws {
        var document: Headless
        do {
            document = try Headless(opening: url)
        } catch let newer as NewerCadmium {
            // Said in place of a model: nothing of it is shown, as
            // nothing of it is read.
            problem = newer.localizedDescription
            return
        }
        let built = await document.built().model
        model = built
        if built.bounds.isEmpty {
            let errors = await document.errors()
            problem = errors.first ?? "There is nothing in this document yet."
        }
        fit()
        sheets = document.contents.drawings.map { Sheet(id: $0.id, title: $0.title) }
        // A document that is only drawings of something opens on the first.
        if built.bounds.isEmpty, let first = sheets.first { shown = first.id }
        let titles = sheets.map(\.title)
        Task {
            for (index, title) in titles.enumerated() {
                guard let data = try? await document.drawingPDF(titled: title) else { continue }
                sheets[index].pdf = PDFDocument(data: data)
            }
        }
    }

    /// The model whole, from the corner a new window looks from.
    func fit() {
        guard let model, !model.bounds.isEmpty else { return }
        let aspect = viewpoint.aspect
        viewpoint = Viewpoint()
        viewpoint.aspect = aspect
        viewpoint.fit(model.bounds)
        // A little room round it: the near corner of a box stands
        // forward of the sphere a fit goes by.
        viewpoint.fitRadius = model.bounds.radius * 1.25
    }
}

struct PreviewView: View {
    @Bindable var preview: Preview

    var body: some View {
        VStack(spacing: 0) {
            if !preview.sheets.isEmpty {
                Picker("Showing", selection: $preview.shown) {
                    Text("Model").tag(UUID?.none)
                    ForEach(preview.sheets) { Text($0.title).tag(UUID?.some($0.id)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .padding(8)
            }
            if let sheet = preview.sheets.first(where: { $0.id == preview.shown }) {
                if let pdf = sheet.pdf {
                    SheetView(document: pdf)
                } else {
                    ProgressView("Drawing \(sheet.title)…").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if let model = preview.model, !model.bounds.isEmpty {
                ModelView(model: model, viewpoint: $preview.viewpoint) { preview.fit() }
            } else if let problem = preview.problem {
                ContentUnavailableView("Nothing to Show", systemImage: "cube.transparent", description: Text(problem))
            } else {
                Color.clear
            }
        }
    }
}

/// The model in the canvas's own scene, turned, slid and zoomed with the
/// gestures the canvas takes; nothing in it can be picked or changed.
private struct ModelView: View {
    var model: DimensionalModel
    @Binding var viewpoint: Viewpoint
    var fit: () -> Void

    @State private var scene = CanvasScene()
    @State private var size = CGSize.zero
    @State private var orbitDrag: OrbitDrag?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        ZStack {
            RealityView { content in
                content.camera = .virtual
                content.add(scene.root)
                let camera = Entity()
                camera.name = "camera"
                content.add(camera)
                CanvasScene.applyCamera(to: camera, viewpoint: viewpoint, model: model)
                scene.sync(model, appearance)
            } update: { content in
                if let camera = content.entities.first(where: { $0.name == "camera" }) {
                    CanvasScene.applyCamera(to: camera, viewpoint: viewpoint, model: model)
                }
                scene.sync(model, appearance)
            }
            CanvasInputLayer { handle($0) }
        }
        .background(Color(cgColor: CanvasPalette.of(light: colorScheme == .light).canvasCGColor))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { new in
            size = new
            if new.height > 0 { viewpoint.aspect = Float(new.width / new.height) }
        }
    }

    private var appearance: CanvasScene.Appearance {
        var appearance = CanvasScene.Appearance()
        appearance.isLight = colorScheme == .light
        appearance.sight = viewpoint.sight(in: model)
        if size.width > 0 {
            appearance.viewport = SIMD2(Float(size.width * displayScale), Float(size.height * displayScale))
        }
        return appearance
    }

    /// About a point of the screen, which stays where it is.
    private func zoom(by amount: Double, about anchor: CGPoint) {
        let old = viewpoint.zoom
        let new = max(0.02, min(40, old * Float(1 - amount)))
        guard new != old else { return }
        if size.width > 0 {
            let offset = viewpoint.offsetOnTargetPlane(at: anchor, in: size, model: model)
            viewpoint.target = viewpoint.lookAt(in: model) + offset * (1 - new / old)
        }
        viewpoint.zoom = new
    }

    private func handle(_ gesture: CanvasGesture) {
        switch gesture {
        case let .orbit(translation, ended, _), let .drag(translation, _, ended):
            // As the canvas turns: the model follows the hand, about the
            // screen's own axes, like a trackball.
            var drag = orbitDrag ?? OrbitDrag()
            viewpoint.orbit(&drag, to: translation)
            orbitDrag = ended ? nil : drag
        case let .pan(delta):
            let target = viewpoint.lookAt(in: model)
            let (eye, up) = viewpoint.camera(in: model)
            let forward = simd_normalize(target - eye)
            let right = simd_normalize(simd_cross(forward, up))
            let scale = viewpoint.distance(forRadius: viewpoint.radius(in: model)) * 0.002
            viewpoint.target = target - right * Float(delta.width) * scale
                + simd_cross(right, forward) * Float(delta.height) * scale
        case let .zoom(amount, anchor):
            zoom(by: amount, about: anchor)
        case let .carry(from, to, scale):
            guard size.width > 0, scale > 0 else { return }
            zoom(by: 1 - 1 / scale, about: from)
            viewpoint.target = viewpoint.lookAt(in: model)
                + viewpoint.offsetOnTargetPlane(at: from, in: size, model: model)
                - viewpoint.offsetOnTargetPlane(at: to, in: size, model: model)
        case let .tap(_, _, count):
            if count == 2 { fit() }
        case .fit:
            fit()
        case .press, .putBack, .hover, .roll, .pencil, .secondaryTap:
            break
        }
    }
}

/// A drawing's sheet, whole, to scroll about and zoom into.
@MainActor
private struct SheetView {
    var document: PDFDocument

    private func make() -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePage
        view.displaysPageBreaks = false
        view.backgroundColor = .clear
        view.document = document
        return view
    }

    private func update(_ view: PDFView) {
        guard view.document !== document else { return }
        view.document = document
        view.autoScales = true
    }
}

#if os(macOS)
extension SheetView: NSViewRepresentable {
    func makeNSView(context: Context) -> PDFView { make() }
    func updateNSView(_ view: PDFView, context: Context) { update(view) }
}
#else
extension SheetView: UIViewRepresentable {
    func makeUIView(context: Context) -> PDFView { make() }
    func updateUIView(_ view: PDFView, context: Context) { update(view) }
}
#endif

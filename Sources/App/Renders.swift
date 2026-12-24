// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

// A render is a picture of the model the document keeps: where it is looked
// at from, how it is drawn or ray traced, and the size of the picture. Like
// a drawing it is listed in the sidebar, under Renders, added from the
// sidebar's +, and opened by a click. Open, it is framed on the model's own
// canvas (RenderFrame.swift): the view is turned to it, a frame lies on the
// view, and its settings are in the inspector. It is the document's
// (`ExportSettings.renders`), saved with it and undone like any other
// change, and an export writes it as a JPEG while it is ticked to.
//
// Of the view it keeps the camera only. The model in it is the model as it
// stands: a render has no pose of the parts of its own, and hides nothing
// the model shows. Decided, not left out.
//
// What was the Render tile of the right rail, a ray-traced still of the
// view in a sheet over the window, is one of the ways a render is made.

extension DocumentContents {
    /// The render of an id, while the document has it.
    func render(_ id: UUID?) -> ExportRender? {
        id.flatMap { id in exports.renders.first { $0.id == id } }
    }
}

/// How a render's picture is made: drawn one of the ways the canvas draws,
/// or ray traced.
enum RenderLook: Hashable, Identifiable, CaseIterable {
    case drawn(Viewpoint.DrawStyle)
    case rayTraced

    static var allCases: [RenderLook] { Viewpoint.DrawStyle.allCases.map(RenderLook.drawn) + [.rayTraced] }

    var id: String {
        switch self {
        case let .drawn(style): style.rawValue
        case .rayTraced: "rayTraced"
        }
    }

    var title: String {
        switch self {
        case let .drawn(style): style.title
        case .rayTraced: "Ray Traced"
        }
    }
}

extension ExportRender {
    /// Its name as a row and a tile show it.
    var title: String { name.isEmpty ? "Render" : name }

    var look: RenderLook {
        get { isRayTraced ? .rayTraced : .drawn(Viewpoint.DrawStyle(rawValue: style) ?? .shaded) }
        set {
            switch newValue {
            case let .drawn(drawn):
                isRayTraced = false
                style = drawn.rawValue
            case .rayTraced:
                // Its small picture, and the picture itself where there is
                // nothing to ray trace with, are drawn the nearest way the
                // canvas has: the same studio.
                isRayTraced = true
                style = Viewpoint.DrawStyle.visualized.rawValue
            }
        }
    }

    /// "1920 × 1080 · Ray Traced".
    var summary: String { "\(width) × \(height) · \(look.title)" }

    var aspect: CGFloat { CGFloat(width) / CGFloat(max(height, 1)) }

    /// How the canvas draws the model while this is framed on it: the
    /// nearest it has to what the picture will be.
    var canvasStyle: Viewpoint.DrawStyle {
        isRayTraced ? .visualized : Viewpoint.DrawStyle(rawValue: style) ?? .shaded
    }
}

/// Makes a render's picture, for its frame, for a file and for an export.
@MainActor
enum RenderPicture {
    /// Passes past which a ray-traced picture's grain is gone, in its
    /// frame; what an export, which nobody is watching, settles for; and
    /// how many make a picture fit to put up over the model, to sharpen
    /// from there where it is. The first is fewer in the renders scenario,
    /// which waits for pictures to be finished.
    static var settled = 3072
    static let exported = 1024
    static let presentable = 64

    /// What a picture is lit by and stands on, which is the application's
    /// and not the render's: a picture made under other settings is not
    /// the one that would be made now.
    static var setting: String {
        "\(CanvasLighting.current.rawValue) \(CanvasLighting.turnsModel) \(CanvasGrid.showsInVisualized) \(CanvasGrid.showsFloor)"
    }

    struct NothingToDraw: LocalizedError {
        var errorDescription: String? { "There is nothing to draw." }
    }

    /// The picture's size in pixels, at `scale` of the render's own.
    static func size(of render: ExportRender, scale: Double = 1) -> (width: Int, height: Int) {
        (max(16, Int((Double(render.width) * scale).rounded())), max(16, Int((Double(render.height) * scale).rounded())))
    }

    /// The render's view, framed for the shape of its picture.
    static func viewpoint(of render: ExportRender) -> Viewpoint {
        var viewpoint = render.viewpoint
        viewpoint.aspect = Float(render.aspect)
        return viewpoint
    }

    /// Drawn as the canvas draws, in the render's style.
    static func drawn(_ render: ExportRender, of model: DimensionalModel, scale: Double = 1) async throws -> CGImage {
        guard !model.bounds.isEmpty else { throw NothingToDraw() }
        let viewpoint = viewpoint(of: render)
        var appearance = CanvasScene.Appearance()
        appearance.drawStyle = viewpoint.drawStyle
        // A ray-traced picture is of a dark studio, whatever the render
        // says of a background it does not have; what stands in for it,
        // small in a row or while it is traced, is drawn the same.
        appearance.isLight = render.isLight && !render.isRayTraced
        let size = size(of: render, scale: scale)
        return try await CanvasSnapshot.render(
            model, viewpoint: viewpoint, appearance: appearance, size: CGSize(width: size.width, height: size.height)
        )
    }

    /// Ray traced, `passes` passes; `each` is told the picture as it
    /// sharpens, and how many passes it is of.
    static func traced(
        _ render: ExportRender, of model: DimensionalModel, scale: Double = 1, passes: Int,
        each: ((CGImage, Int) -> Void)? = nil
    ) async throws -> CGImage {
        try await traced(by: tracer(for: render, of: model, scale: scale), passes: passes, each: each)
    }

    /// What ray traces a render, with no passes made yet.
    static func tracer(for render: ExportRender, of model: DimensionalModel, scale: Double = 1) throws -> RayTracer {
        let size = size(of: render, scale: scale)
        return try RayTracer(model: model, viewpoint: viewpoint(of: render), width: size.width, height: size.height)
    }

    /// The same by a tracer there is already, which goes on from the passes
    /// it has made.
    static func traced(
        by tracer: RayTracer, passes: Int, each: ((CGImage, Int) -> Void)? = nil
    ) async throws -> CGImage {
        var image: CGImage?
        while tracer.samples < passes {
            try Task.checkCancellation()
            // Few at a time: a view that moves stops the picture between
            // one lot and the next, and should not wait long for that.
            await tracer.accumulate(passes: min(passes - tracer.samples, tracer.samples < 64 ? 8 : 32))
            if each != nil || tracer.samples >= passes {
                image = tracer.image()
                if let image { each?(image, tracer.samples) }
            }
        }
        if image == nil, tracer.samples > 0 {
            // It had made them all before.
            image = tracer.image()
            if let image { each?(image, tracer.samples) }
        }
        guard let image else { throw RayTracer.Failure.nothingToDraw }
        return image
    }

    /// The picture as an export or a file has it: ray traced where the
    /// render asks and this Mac can, and drawn otherwise.
    static func finished(_ render: ExportRender, of model: DimensionalModel) async throws -> CGImage {
        if render.isRayTraced {
            do {
                return try await traced(render, of: model, passes: exported)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // No ray tracing on this machine: drawn, in the same studio.
            }
        }
        return try await drawn(render, of: model)
    }
}

/// The picture a render's frame last showed, kept for when the render is
/// opened again, and for Save Picture: saved as it is where it is the
/// whole of the picture, which on most screens it is not.
struct RenderShown {
    var key: String
    var model: UUID
    var setting: String
    var image: CGImage
    /// How many passes it is of, ray traced.
    var passes = 0
    /// Whether making it for longer would change nothing.
    var isFinished = true

    /// Whether it is the picture `render` has of `model` as things stand.
    @MainActor
    func isOf(_ render: ExportRender, _ model: DimensionalModel) -> Bool {
        key == render.key && self.model == model.id && setting == RenderPicture.setting
    }
}

/// A ray-traced picture on its way, kept when its render is put away or its
/// view is moved and put back, to go on from where it had got to.
struct RenderTracing {
    var key: String
    var model: UUID
    var setting: String
    var tracer: RayTracer

    /// Whether it is making the picture `render` has of `model`, `width`
    /// pixels across.
    @MainActor
    func isOf(_ render: ExportRender, _ model: DimensionalModel, width: Int) -> Bool {
        key == render.key && self.model == model.id && setting == RenderPicture.setting && tracer.width == width
    }
}

// MARK: The inspector

/// An open render's settings, in the inspector: its name, how it is made,
/// its view, the shape and size of its picture, and what is done with it.
struct RenderInspector: View {
    var render: ExportRender
    var session: DocumentSession
    /// Changes the render as one step that Undo takes back.
    var change: (String, (inout ExportRender) -> Void) -> Void
    var rename: (String) -> Void
    var save: () -> Void
    var delete: () -> Void

    var body: some View {
        let sizing = RenderSizing(render: render, session: session, change: change)
        Section("Render") {
            NameField(name: render.name, rename: rename)
                .id(render.id)
            Picker("Style", selection: Binding(
                get: { render.look },
                set: { look in change("Change Render Style") { $0.look = look } }
            )) {
                ForEach(RenderLook.allCases) { Text($0.title).tag($0) }
            }
            .help("Drawn as the canvas draws, or ray traced: true reflections, shadows and glass, which takes a few seconds to settle")
            if !render.isRayTraced {
                Toggle("Light Background", isOn: binding(\.isLight, "Change Render Background"))
            }
        }
        Section {
            Picker("Projection", selection: binding(\.projection, "Change Render Projection")) {
                Text("Perspective").tag(Viewpoint.Projection.perspective.rawValue)
                Text("Orthographic").tag(Viewpoint.Projection.orthographic.rawValue)
            }
            .disabled(render.isLocked)
            Toggle("Lock the View", isOn: binding(\.isLocked, render.isLocked ? "Unlock Render View" : "Lock Render View"))
                .help("Keep the view as it is: nothing turns, slides or zooms it, or moves the frame")
        } header: {
            Text("View")
        } footer: {
            Text(render.isLocked
                ? "The view is locked."
                : "Turn, slide and zoom the model as usual: what is in the frame is the picture.")
        }
        Section("Frame") {
            Picker("Aspect Ratio", selection: sizing.ratio) {
                Text("Free").tag(RenderRatio?.none)
                ForEach(RenderRatio.allCases) { Text($0.title).tag(RenderRatio?.some($0)) }
            }
            .help("Held to a ratio, or free to be whatever the frame is dragged to")
            Picker("Which Way Up", selection: sizing.isUpright) {
                Text("Landscape").tag(false)
                Text("Portrait").tag(true)
            }
            .pickerStyle(.segmented)
            .disabled(render.width == render.height)
            LabeledContent("Pixels") { RenderPixelFields(sizing: sizing) }
        }
        Section("Export") {
            Toggle("Export with the Document", isOn: binding(\.isEnabled, "Export Render"))
                .help("Written as a JPEG whenever the document's exports are")
            Button("Save Picture…", action: save)
            Button("Delete Render", role: .destructive, action: delete)
        }
    }

    private func binding<Value: Equatable>(
        _ path: WritableKeyPath<ExportRender, Value>, _ action: String
    ) -> Binding<Value> {
        Binding(
            get: { render[keyPath: path] },
            set: { value in
                guard render[keyPath: path] != value else { return }
                change(action) { $0[keyPath: path] = value }
            }
        )
    }
}

// MARK: The sidebar

/// The renders, in the sidebar under the drawings: each with its small
/// picture. A click on any of a row opens it; on what is open, a click on
/// its name types over the name, and one elsewhere goes back to the model.
struct RenderRows: View {
    var renders: [ExportRender]
    var session: DocumentSession
    var open: (UUID) -> Void
    var rename: (UUID, String) -> Void
    var duplicate: (UUID) -> Void
    var delete: (UUID) -> Void

    var body: some View {
        SidebarSection("Renders", session: session) {
            ForEach(renders) { render in
                let isOpen = session.openRender == render.id
                let toggle = { if isOpen { session.openRender = nil } else { open(render.id) } }
                let key = Exporter.previewKey(render)
                SidebarOpenRow(
                    id: render.id, session: session, title: render.title, symbol: "photo", isOpen: isOpen,
                    preview: session.exporter.previews[key],
                    coming: session.exporter.isMaking(key) ? render.aspect : nil,
                    foldsPicture: true,
                    openHelp: "Open this render: its frame, on the model", placeholder: "Render",
                    toggle: toggle,
                    rename: { rename(render.id, $0) }
                )
                .showsPreview(key, of: session.exporter)
                .contextMenu {
                    Button(isOpen ? "Back to the Model" : "Open", action: toggle)
                    Button("Rename") { session.renamingRow = render.id }
                    Button("Duplicate") { duplicate(render.id) }
                    Divider()
                    Button("Delete Render", role: .destructive) { delete(render.id) }
                }
            }
        }
    }
}

/// What the + at the top of the sidebar adds: a part, or a body, in the
/// model; and what is made from the model and listed here beside it, and
/// not part of it, a sheet, a list, a picture, and the studies.
struct SidebarAddMenu: View {
    /// An empty part, in the active one, made the active one itself.
    var newPart: () -> Void = {}
    /// A body with nothing made in it yet, in the active part and made the
    /// active body, as the rail's New Body makes one.
    var newBody: (() -> Void)?
    /// Absent while there is no solid to make it of.
    var newDrawing: (() -> Void)?
    var newBOM: (() -> Void)?
    var newRender: (() -> Void)?
    var addStudy: (StudyGroup) -> Void
    /// A mechanical study of one kind.
    var addMechanical: (Feature.StructuralStudy.Analysis) -> Void = { _ in }

    var body: some View {
        Menu("Add", systemImage: "plus") {
            Button { newPart() } label: { Label("Part", symbol: .part) }
            Button { newBody?() } label: { Label("Body", symbol: .body) }
                .disabled(newBody == nil)
                .help("A body with nothing in it yet, to draw in")
            Divider()
            Button("Drawing", systemImage: "doc.richtext") { newDrawing?() }
                .disabled(newDrawing == nil)
            Button("Bill of Materials", systemImage: "list.bullet.rectangle") { newBOM?() }
                .disabled(newBOM == nil)
            Button("Render", systemImage: "photo") { newRender?() }
                .disabled(newRender == nil)
            Divider()
            ForEach(StudyGroup.allCases, id: \.self) { group in
                if group == .stress {
                    // Stress, and how the parts ring, take a shock, are
                    // shaken and are dropped: each a study of its own.
                    Menu {
                        ForEach(Feature.StructuralStudy.Analysis.allCases) { analysis in
                            Button(analysis.title, systemImage: analysis.symbol) { addMechanical(analysis) }
                        }
                    } label: {
                        Label(group.studyTitle, symbol: group.studySymbol)
                    }
                } else {
                    Button { addStudy(group) } label: { Label(group.studyTitle, symbol: group.studySymbol) }
                }
            }
        }
        .help("Add a part, a body, a drawing, a bill of materials, a render or a study")
    }
}

extension StudyGroup: CaseIterable {
    /// In the order the + offers them.
    static var allCases: [StudyGroup] { [.heat, .stress, .light] }

    /// What adding one is called.
    var studyTitle: String {
        switch self {
        case .light: "Optical Study"
        case .heat: "Thermal Study"
        case .stress: "Mechanical Study"
        }
    }

    var studySymbol: Symbol {
        switch self {
        case .light: ModelCommands.Primitive.lightSource.symbol
        case .heat: ModelCommands.Primitive.thermalStudy.symbol
        case .stress: ModelCommands.Primitive.structuralStudy.symbol
        }
    }
}

// MARK: In the window

extension DocumentView {
    /// Changes a render, as one undoable step.
    func changeRender(_ id: UUID, _ action: String, _ change: (inout ExportRender) -> Void) {
        edit(action) { contents in
            guard let index = contents.exports.renders.firstIndex(where: { $0.id == id }) else { return }
            change(&contents.exports.renders[index])
        }
    }

    /// A name nothing beside a render has yet: "Render", "Render 2".
    private func renderName(from base: String = "Render") -> String {
        contents.freeNameOutside(base, else: "Render")
    }

    /// Adds a render and opens it: a frame on the view as it is, in the
    /// room there is for one, ray traced. Nothing of the view moves; what
    /// is in the frame is the picture.
    func newRender() {
        var made = ExportRender(name: renderName(), viewpoint: session.viewpoint, isLight: colorScheme == .light, size: .zero)
        made.hold(to: .threeTwo)
        made.look = .rayTraced
        let canvas = session.clearCanvas
        if canvas.height > 0, !session.model.bounds.isEmpty {
            let fraction = RenderFrame.fit(aspect: made.aspect, in: canvas, clearance: session.renderClearance)
            made.take(camera: session.viewpoint.framed(
                fraction: Float(fraction), aspect: Float(made.aspect), in: session.model
            ))
        }
        edit("Add Render") { $0.exports.renders.append(made) }
        openRender(made.id)
    }

    /// Opens a render: its frame, on the model.
    func openRender(_ id: UUID) {
        session.cancelAnyTool()
        session.planePick = nil
        session.exitSketch()
        session.openRender = id
    }

    func duplicateRender(_ id: UUID) {
        guard var made = contents.render(id) else { return }
        made.id = UUID()
        made.name = renderName(from: made.title)
        edit("Duplicate Render") { $0.exports.renders.append(made) }
        openRender(made.id)
    }

    func deleteRender(_ id: UUID) {
        if session.openRender == id { session.openRender = nil }
        session.renderPictures[id] = nil
        edit("Delete Render") { $0.exports.renders.removeAll { $0.id == id } }
    }

    /// A render's picture as a JPEG, to where the person says: the one its
    /// frame is showing where that is the whole of it, and made otherwise.
    func saveRender(_ id: UUID) {
        guard let render = contents.render(id) else { return }
        let model = session.model
        let shown = session.renderPictures[id]
        Task {
            do {
                let image: CGImage
                if let shown, shown.key == render.key, shown.model == model.id,
                   shown.image.width == render.width, shown.image.height == render.height {
                    image = shown.image
                } else {
                    session.status = "Making \(render.title)…"
                    image = try await RenderPicture.finished(render, of: model)
                    session.status = nil
                }
                exportName = render.title
                exported = ExportedFile(data: try Headless.jpeg(image), type: .jpeg)
            } catch {
                session.status = nil
                problem = error.localizedDescription
            }
        }
    }

    /// Begins a mechanical study of `analysis`, open and selected, held
    /// as the stress study that is solved holds the parts, if there is one.
    func addMechanicalStudy(_ analysis: Feature.StructuralStudy.Analysis, from study: UUID? = nil) {
        session.openRender = nil
        session.openDrawing = nil
        session.openBOM = nil
        edit("Add \(analysis.title) Study") { contents in
            // Of the bodies, parts and instances selected, where any is.
            let made = contents.addMechanicalStudy(
                analysis, from: study ?? contents.stressStudy?.id, of: session.partsSelected(in: contents)
            )
            session.selection = [made.id]
        }
    }

    /// Begins a study: what the model's Add once offered among the solids.
    func addStudy(_ group: StudyGroup) {
        session.openRender = nil
        session.openDrawing = nil
        session.openBOM = nil
        switch group {
        case .heat: modelCommands.insert(.thermalStudy)
        case .stress: modelCommands.insert(.structuralStudy)
        case .light:
            // Light needs somewhere to come from and somewhere to land: a
            // source, and a detector where the document has none.
            let hasDetector = contents.features.contains { if case .detector = $0.kind { true } else { false } }
            modelCommands.insert(.lightSource)
            if !hasDetector { modelCommands.insert(.detector) }
        }
    }

    /// What floats over the canvas with a render's frame: the rails, and
    /// the view cube while the view can be turned.
    var renderChrome: some View {
        ZStack {
            if showsViewCube, contents.render(session.openRender)?.isLocked == false {
                FollowingView(session: session) { viewpoint in
                    ViewCube(viewpoint: viewpoint) { toward in
                        session.turnView(toLookFrom: toward)
                    }
                }
                .padding(.top, 8)
                .clearsChrome()
                .padding(.trailing, RailMetrics.width + 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            ToolRail(items: railItems, footer: railFooter)
                .padding(.bottom, 30)
                .clearsChrome()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            ToolRail(items: viewItems, isTrailing: true)
                .padding(.bottom, 30)
                .clearsChrome()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
    }

    /// The left rail while a render is open.
    var renderItems: [RailItem] {
        guard let render = contents.render(session.openRender) else { return [] }
        let id = render.id
        return [
            RailItem(
                id: "done", title: "Close Render", symbol: "xmark", shownKeys: ["Esc"], subtitle: "Return to model",
                help: "Close the render and go back to the model, looked at as it was"
            ) {
                session.openRender = nil
            },
            RailItem(id: "name", title: render.title, symbol: "photo", subtitle: render.summary, isEnabled: false),
            RailItem(
                id: "render.lock", title: render.isLocked ? "Unlock View" : "Lock View",
                symbol: render.isLocked ? "lock.fill" : "lock.open", isOn: render.isLocked,
                help: render.isLocked
                    ? "The view is locked: unlock it to turn, slide or zoom it"
                    : "Keep the view as it is, so that nothing turns it by accident"
            ) { changeRender(id, render.isLocked ? "Unlock Render View" : "Lock Render View") { $0.isLocked.toggle() } },
            RailItem(
                id: "render.save", title: "Save Picture", symbol: "square.and.arrow.down", help: "The picture as a JPEG"
            ) { saveRender(id) },
        ]
    }
}

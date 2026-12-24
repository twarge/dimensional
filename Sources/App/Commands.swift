// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

/// What the menus can do to the document in front.
///
/// Published through focus rather than held by the app: the menu bar is one,
/// the documents are many, and a command has to reach whichever window the
/// user is looking at.
struct ViewCommands {
    var viewpoint: ViewpointReference
    /// How the view is drawn now, which is what the menus show ticked.
    var look: ViewLook
    /// Turns the view to a standard one.
    var turn: (ViewPreset) -> Void
    var fitAll: () -> Void
    /// Absent when nothing drawn is selected, which grays the menu item out.
    var fitSelection: (() -> Void)?
    /// Draws the bodies and parts of what is picked alone (Isolation.swift);
    /// absent when nothing is picked, or something picked is in no body.
    var isolate: (() -> Void)?
    /// Leaves isolation, back to the view there was; absent when nothing
    /// is isolated.
    var endIsolation: (() -> Void)?
    var isSectioned = false
    /// Cuts the model open or closes it; absent while a render is open,
    /// which is of the model whole.
    var toggleSection: (() -> Void)?
    /// Opens the ray-traced still of what the canvas shows.
    var render: () -> Void = {}
    /// Brings the model nearer, by more than 1, or takes it further off;
    /// absent while a sheet is up or a render's view is held.
    var zoom: ((Float) -> Void)?
}

/// The viewpoint of a window, read when asked for and not before. A
/// `Binding` reads what it is bound to as it is made, and made in the
/// window's body that had the window follow every turn of the view.
struct ViewpointReference {
    var get: () -> Viewpoint
    var set: (Viewpoint) -> Void

    var wrappedValue: Viewpoint {
        get { get() }
        nonmutating set { set(newValue) }
    }
}

/// What can be added to a solid. Each is absent while it cannot be done, so
/// the menu item and the toolbar button gray out together.
struct ModelCommands {
    enum Primitive: String, CaseIterable, Identifiable {
        case box, cylinder, sphere, cone, torus, wedge, ellipsoid
        /// The regular solids a box is not.
        case tetrahedron, octahedron, dodecahedron, icosahedron
        /// A standard screw, nut or washer, seated on the round edge picked.
        case fastener
        /// A glass lens with spherical faces, one with cylindrical faces,
        /// and, not solids, where light comes from and where it is caught.
        case lens, cylinderLens, lightSource, detector
        /// Nor these: a study of where heat goes, and what heats a part.
        case thermalStudy, heat
        /// And a study of how far parts bend and how hard they are stressed.
        case structuralStudy

        var id: String { rawValue }
        /// Whether it begins a study, which the sidebar's + adds and not
        /// the model's Add.
        var beginsStudy: Bool {
            switch self {
            case .lightSource, .thermalStudy, .structuralStudy: true
            default: false
            }
        }

        /// The study whose section adds it, for what only goes into a study
        /// already begun; nil for what the model's Add offers.
        var section: StudyGroup? {
            switch self {
            case .detector: .light
            case .heat: .heat
            default: nil
            }
        }
        var title: String {
            switch self {
            case .cylinderLens: "Cylinder Lens"
            case .lightSource: "Light Source"
            case .thermalStudy: "Thermal Study"
            case .heat: "Heat Load"
            case .structuralStudy: "Structural Study"
            default: rawValue.capitalized
            }
        }
        var symbol: Symbol {
            switch self {
            case .box: "cube"
            case .cylinder: "cylinder"
            case .sphere: .sphere
            case .cone: "cone"
            case .torus: "torus"
            case .wedge: .wedge
            case .ellipsoid: .ellipsoid
            case .tetrahedron: .tetrahedron
            case .octahedron: .octahedron
            case .dodecahedron: .dodecahedron
            case .icosahedron: .icosahedron
            case .fastener: "screwdriver"
            case .lens: .lens
            case .cylinderLens: .cylinderLens
            case .lightSource: "rays"
            case .detector: "viewfinder"
            case .thermalStudy: "thermometer.medium"
            case .heat: "flame"
            case .structuralStudy: "square.stack.3d.down.forward"
            }
        }
    }

    var insert: (Primitive) -> Void
    /// Two or more solids selected.
    var boolean: ((BooleanOperation) -> Void)?
    /// One boolean selected: its tools, any of which can change places with
    /// its base.
    struct Base: Identifiable {
        var id: UUID
        var title: String
        /// Why it cannot be the base, when it cannot.
        var refusal: String?
        var take: () -> Void
    }
    var bases: [Base] = []
    /// Edges of one solid selected.
    var fillet: (() -> Void)?
    var chamfer: (() -> Void)?
    /// Faces of one solid selected: the faces a shell opens, or a draft tilts.
    var shell: (() -> Void)?
    var draft: (() -> Void)?
    /// One face of one solid selected: a thread on it, where it is a
    /// cylinder.
    var thread: (() -> Void)?
    /// One solid selected: grown or shrunk all round.
    var offset: (() -> Void)?
    /// Faces of one solid selected: the slab they sweep, or the faces
    /// pushed or pulled.
    var thicken: (() -> Void)?
    var moveFaces: (() -> Void)?
    /// Three faces of one solid selected: the middle one made a round
    /// tangent to all three.
    var fullRound: (() -> Void)?
    /// Faces of one solid selected, or one whole solid: what a surface
    /// finish is given to.
    var surfaceFinish: (() -> Void)?
    /// One face of one solid selected: where a picture is put.
    var decal: (() -> Void)?
    /// Text about the one thing selected, or about the document.
    var note: (() -> Void)?
    /// Faces of one solid selected: faces held still, or loaded, for a
    /// structural study.
    var fixture: (() -> Void)?
    var load: (() -> Void)?
    /// Two sketches selected: the earlier is the profile, the later the path.
    var sweepAlongPath: (() -> Void)?
    /// Two or more sketches selected, lofted in the order they were made.
    var loft: (() -> Void)?
    /// One sketch selected that nothing has used yet: a sheet of it.
    var sheet: (() -> Void)?
    /// Edges of a sheet picked: a wall bent up along each.
    var bend: (() -> Void)?
    /// One flat face of a sheet picked: the sheet laid flat from it.
    var unfold: (() -> Void)?
    var delete: (() -> Void)?
    var toggleSuppressed: (() -> Void)?
    var newSketch: (PrincipalPlane) -> Void
    /// One flat face selected.
    var sketchOnFace: (() -> Void)?
    /// One sketch selected.
    var editSketch: (() -> Void)?
    /// One sketch selected; a pocket or a groove also needs a body to cut.
    var sweep: ((SweptShape) -> Bool)?
    var canSweep: (SweptShape) -> Bool = { _ in false }
    /// Adds a body with nothing made in it yet, and makes it the active one.
    var newBody: (() -> Void)?
    var importFile: () -> Void
    var exportStep: (() -> Void)?
    var exportText: () -> Void = {}
    /// Adds a datum plane, axis or point, its kind inferred from the picks.
    var addDatum: ((Feature.Datum.Kind) -> Void)?
    /// Makes a drawing of what is selected, or of everything. Absent while
    /// there is no solid to draw.
    var newDrawing: (() -> Void)?
    /// Adds a bill of materials of the whole document.
    var newBOM: (() -> Void)?
    /// Adds a render of the model as the canvas is looking at it.
    var newRender: (() -> Void)?
    /// A drawing's sheet is up.
    var exportDrawing: ((DrawingFormat) -> Void)?
    /// Writes the solids as triangles: USDZ to look at, STL or 3MF to print.
    /// Absent while there is no solid.
    var exportMesh: ((MeshFormat) -> Void)?
    /// Writes the one sketch selected as a flat drawing: DXF or SVG.
    var exportSketch: ((SketchExportFormat) -> Void)?
    /// Prints the sheet that is up, or else the model as the window shows it.
    var printDocument: (() -> Void)?
    /// Shows or puts away the document's named values.
    var toggleValues: (() -> Void)?
    var showsValues = false
}

extension FocusedValues {
    @Entry var viewCommands: ViewCommands?
    @Entry var modelCommands: ModelCommands?
}

/// The View menu, carrying FreeCAD's own key equivalents so the muscle memory
/// survives the move.
struct ViewMenuCommands: Commands {
    @FocusedValue(\.viewCommands) private var commands

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            ViewMenuContent(commands: commands)
            Divider()
            WindowChromeMenuContent()
        }
    }
}

struct ViewMenuContent: View {
    /// What a drag on the canvas draws to select with.
    @AppStorage(Preference.selectsWithLasso) private var selectsWithLasso = false
    @AppStorage(Preference.tracesRays) private var tracesRays = true
    @AppStorage(CanvasLighting.preference) private var lighting = CanvasLighting.studio
    @AppStorage(CanvasLighting.turnsModelPreference) private var lightingTurnsModel = false
    @AppStorage(CanvasGrid.visualizedPreference) private var gridInVisualized = true
    @AppStorage(CanvasGrid.otherPreference) private var gridElsewhere = false
    @AppStorage(CanvasGrid.floorPreference) private var showsFloor = true
    @AppStorage(Preference.showsCrumb) private var showsCrumb = true
    var commands: ViewCommands?
    var keyboardShortcuts = true

    var body: some View {
        Group {
            Menu("Standard Views") {
                ForEach(ViewPreset.allCases) { preset in
                    Button(preset.title) {
                        commands?.turn(preset)
                    }
                    .keyboardShortcut(keyboardShortcuts ? preset.shortcut.map { KeyboardShortcut($0, modifiers: []) } : nil)
                    .disabled(commands == nil)
                }
            }

            Divider()

            Button("Fit All") {
                Motion.eased { commands?.fitAll() }
            }
            .keyboardShortcut(keyboardShortcuts ? KeyboardShortcut("f", modifiers: [.command, .shift]) : nil)
            .disabled(commands == nil)

            Button("Fit Selection") {
                Motion.eased { commands?.fitSelection?() }
            }
            .keyboardShortcut(keyboardShortcuts ? KeyboardShortcut("f", modifiers: [.command, .option]) : nil)
            .disabled(commands?.fitSelection == nil)

            if let end = commands?.endIsolation {
                Button("Exit Isolation") { end() }
                    .keyboardShortcut(keyboardShortcuts ? KeyboardShortcut("i", modifiers: [.command, .option]) : nil)
            } else {
                Button("Isolate") { commands?.isolate?() }
                    .keyboardShortcut(keyboardShortcuts ? KeyboardShortcut("i", modifiers: [.command, .option]) : nil)
                    .disabled(commands?.isolate == nil)
            }

            Button("Zoom In") { commands?.zoom?(1.25) }
                .keyboardShortcut(keyboardShortcuts ? KeyboardShortcut("=", modifiers: [.command]) : nil)
                .disabled(commands?.zoom == nil)
            Button("Zoom Out") { commands?.zoom?(1 / 1.25) }
                .keyboardShortcut(keyboardShortcuts ? KeyboardShortcut("-", modifiers: [.command]) : nil)
                .disabled(commands?.zoom == nil)

            Divider()

            Picker("Draw Style", selection: drawStyle) {
                ForEach(Viewpoint.DrawStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            }
            .pickerStyle(.inline)
            .disabled(commands == nil)

            if let look = commands?.look {
                if look.drawStyle.choosesEdges {
                    Toggle("Edges", isOn: lines(\.edges))
                }
                if look.drawStyle.choosesHiddenEdges {
                    Toggle("Hidden Edges", isOn: lines(\.hiddenEdges))
                        .disabled(!look.lines.edges)
                }
                if look.drawStyle.choosesSketches {
                    Toggle("Sketches", isOn: lines(\.sketches))
                }
                if look.drawStyle == .visualized, LiveRayTracer.isAvailable {
                    Toggle("Ray Tracing", isOn: $tracesRays)
                }
                if look.drawStyle.choosesDecals {
                    Toggle("Decals", isOn: lines(\.decals))
                }
                if look.drawStyle == .visualized {
                    Toggle("Floor", isOn: $showsFloor)
                }
                Toggle("Grid", isOn: look.drawStyle == .visualized ? $gridInVisualized : $gridElsewhere)
                if look.drawStyle == .visualized {
                    Picker("Lighting", selection: $lighting) {
                        ForEach(CanvasLighting.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    Toggle("Turn Model in Fixed Lighting", isOn: $lightingTurnsModel)
                }
            }

            Divider()

            Button("Ray-Traced Render…") { commands?.render() }
                .keyboardShortcut(keyboardShortcuts ? KeyboardShortcut("r", modifiers: [.command, .shift]) : nil)
                .disabled(commands == nil)

            Toggle("Color by Surface Finish", isOn: Binding(
                get: { commands?.look.showsFinishes ?? false },
                set: { commands?.viewpoint.wrappedValue.showsFinishes = $0 }
            ))
            .disabled(commands == nil)

            Toggle("Section View", isOn: Binding(
                get: { commands?.isSectioned ?? false },
                set: { _ in commands?.toggleSection?() }
            ))
            .keyboardShortcut(keyboardShortcuts ? KeyboardShortcut("x", modifiers: [.command, .shift]) : nil)
            .disabled(commands?.toggleSection == nil)

            Divider()

            Picker("Projection", selection: projection) {
                Text("Perspective").tag(Viewpoint.Projection.perspective)
                Text("Orthographic").tag(Viewpoint.Projection.orthographic)
            }
            .pickerStyle(.inline)
            .disabled(commands == nil)

            Divider()

            Picker("Drag to Select", selection: $selectsWithLasso) {
                Label("Rectangle", systemImage: "rectangle.dashed").tag(false)
                Label("Lasso", systemImage: "lasso").tag(true)
            }
            .pickerStyle(.inline)
            .disabled(commands == nil)

            Divider()

            // The crumb that says where the work is; the isolation bar is
            // drawn whatever this says, being the way out of isolating.
            Toggle("Breadcrumbs", isOn: $showsCrumb)
        }
    }

    private var projection: Binding<Viewpoint.Projection> {
        Binding(
            get: { commands?.look.projection ?? .perspective },
            set: { commands?.viewpoint.wrappedValue.projection = $0 }
        )
    }

    /// One of the switches for what the style in use draws over its surfaces.
    private func lines(_ path: WritableKeyPath<Viewpoint.Lines, Bool>) -> Binding<Bool> {
        Binding(
            get: { commands?.look.lines[keyPath: path] ?? false },
            set: { commands?.viewpoint.wrappedValue.lines[keyPath: path] = $0 }
        )
    }

    private var drawStyle: Binding<Viewpoint.DrawStyle> {
        Binding(
            get: { commands?.look.drawStyle ?? .shaded },
            set: { commands?.viewpoint.wrappedValue.drawStyle = $0 }
        )
    }
}

/// The Model menu, and Import and Export under File.
struct ModelMenuCommands: Commands {
    @FocusedValue(\.modelCommands) private var commands
    /// What the sidebar's menus do to what is picked, here for the keys
    /// (`KeyboardReach.swift`).
    @FocusedValue(\.pickedCommands) private var picked

    var body: some Commands {
        CommandGroup(replacing: .importExport) {
            Button("Import…") { commands?.importFile() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(commands == nil)
            Button("Export STEP…") { commands?.exportStep?() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(commands?.exportStep == nil)
            ForEach(MeshFormat.allCases) { format in
                Button("Export \(format.title)…") { commands?.exportMesh?(format) }
                    .disabled(commands?.exportMesh == nil)
            }
            ForEach(SketchExportFormat.allCases) { format in
                Button("Export Sketch as \(format.title)…") { commands?.exportSketch?(format) }
                    .disabled(commands?.exportSketch == nil)
            }
            Button("Export as One File…") { commands?.exportText() }
                .disabled(commands == nil)
            Divider()
            ForEach(DrawingFormat.allCases) { format in
                Button("Export Drawing as \(format.title)…") { commands?.exportDrawing?(format) }
                    .disabled(commands?.exportDrawing == nil)
            }
        }
        CommandGroup(replacing: .printItem) {
            Button("Print…") { commands?.printDocument?() }
                .keyboardShortcut("p", modifiers: [.command])
                .disabled(commands?.printDocument == nil)
        }
        CommandMenu("Model") {
            ModelMenuContent(commands: commands)
            Divider()
            PickedMenuContent(commands: picked)
        }
    }
}

/// The Model menu's items, shared by the menu bar and the toolbar.
struct ModelMenuContent: View {
    var commands: ModelCommands?
    /// The menu bar's has the keys; the toolbar's copy of it would only
    /// declare them a second time.
    var keyboardShortcuts = true

    var body: some View {
        ForEach(ModelCommands.Primitive.allCases) { primitive in
            Button { commands?.insert(primitive) } label: { Label(primitive.title, symbol: primitive.symbol) }
                .disabled(commands == nil)
        }
        Divider()
        Menu {
            ForEach(PrincipalPlane.allCases) { plane in
                Button("On the \(plane.title)") { commands?.newSketch(plane) }
            }
            Divider()
            Button("On the Selected Face") { commands?.sketchOnFace?() }
                .disabled(commands?.sketchOnFace == nil)
        } label: {
            Label("New Sketch", symbol: .sketch)
        }
        .disabled(commands == nil)
        Button("Edit Sketch") { commands?.editSketch?() }
            .disabled(commands?.editSketch == nil)
        ForEach(SweptShape.allCases) { shape in
            Button { _ = commands?.sweep?(shape) } label: { Label(shape.title, symbol: shape.symbolName) }
                .disabled(commands?.sweep == nil || commands?.canSweep(shape) != true)
        }
        Button("New Body") { commands?.newBody?() }
            .disabled(commands?.newBody == nil)
        Menu("Reference Geometry") {
            ForEach(Feature.Datum.Kind.allCases, id: \.self) { kind in
                Button { commands?.addDatum?(kind) } label: {
                    Label(kind.title, symbol: Feature.Datum(kind: kind, references: []).symbolName)
                }
            }
        }
        .disabled(commands?.addDatum == nil)
        Divider()
        ForEach(BooleanOperation.allCases) { operation in
            Button(operation.title) { commands?.boolean?(operation) }
                .disabled(commands?.boolean == nil)
        }
        // With the first tool that can be the base; the rail and the
        // inspector have each of several.
        Button("Swap Base and Tool") { commands?.bases.first { $0.refusal == nil }?.take() }
            .disabled(commands?.bases.contains { $0.refusal == nil } != true)
        Divider()
        Button("Fillet Edges") { commands?.fillet?() }
            .disabled(commands?.fillet == nil)
        Button("Chamfer Edges") { commands?.chamfer?() }
            .disabled(commands?.chamfer == nil)
        Button("Shell") { commands?.shell?() }
            .disabled(commands?.shell == nil)
        Button("Draft Faces") { commands?.draft?() }
            .disabled(commands?.draft == nil)
        Button("Thread") { commands?.thread?() }
            .disabled(commands?.thread == nil)
        Button("Move Faces") { commands?.moveFaces?() }
            .disabled(commands?.moveFaces == nil)
        Button("Full Round") { commands?.fullRound?() }
            .disabled(commands?.fullRound == nil)
        Button("Thicken Faces") { commands?.thicken?() }
            .disabled(commands?.thicken == nil)
        Button("Offset Solid") { commands?.offset?() }
            .disabled(commands?.offset == nil)
        Button("Surface Finish") { commands?.surfaceFinish?() }
            .disabled(commands?.surfaceFinish == nil)
        Button("Decal…") { commands?.decal?() }
            .disabled(commands?.decal == nil)
        Button("Note") { commands?.note?() }
            .disabled(commands?.note == nil)
        Button("Fixture") { commands?.fixture?() }
            .disabled(commands?.fixture == nil)
        Button("Load") { commands?.load?() }
            .disabled(commands?.load == nil)
        Divider()
        Button("Sweep Along Path") { commands?.sweepAlongPath?() }
            .disabled(commands?.sweepAlongPath == nil)
        Button("Loft") { commands?.loft?() }
            .disabled(commands?.loft == nil)
        Divider()
        Button("Sheet from Sketch") { commands?.sheet?() }
            .disabled(commands?.sheet == nil)
        Button("Bend Walls") { commands?.bend?() }
            .disabled(commands?.bend == nil)
        Button("Unfold Sheet") { commands?.unfold?() }
            .disabled(commands?.unfold == nil)
        Divider()
        Button("New Drawing", systemImage: "doc.richtext") { commands?.newDrawing?() }
            .disabled(commands?.newDrawing == nil)
        Button("New Bill of Materials", systemImage: "list.bullet.rectangle") { commands?.newBOM?() }
            .disabled(commands?.newBOM == nil)
        Button("New Render", systemImage: "photo") { commands?.newRender?() }
            .disabled(commands?.newRender == nil)
        Button(commands?.showsValues == true ? "Hide Values" : "Show Values", systemImage: "function") {
            commands?.toggleValues?()
        }
        .keyboardShortcut(keyboardShortcuts ? KeyboardShortcut("v", modifiers: [.command, .option]) : nil)
        .disabled(commands?.toggleValues == nil)
        Divider()
        Button("Suppress or Resume") { commands?.toggleSuppressed?() }
            .disabled(commands?.toggleSuppressed == nil)
        Button("Delete Feature", role: .destructive) { commands?.delete?() }
            .keyboardShortcut(keyboardShortcuts ? KeyboardShortcut(.delete, modifiers: [.command]) : nil)
            .disabled(commands?.delete == nil)
    }
}

private extension Button {
    /// `keyboardShortcut` has no optional form, and a preset without a binding
    /// should simply have none.
    @ViewBuilder
    func keyboardShortcut(_ shortcut: KeyboardShortcut?) -> some View {
        if let shortcut {
            self.keyboardShortcut(shortcut)
        } else {
            self
        }
    }
}

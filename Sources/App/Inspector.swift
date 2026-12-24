// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

/// The selected feature's numbers, and what the kernel measures of its solid.
///
/// Every field writes straight into the document's history; the window
/// rebuilds from there. Nothing here talks to the kernel.
struct InspectorView: View {
    var contents: DocumentContents
    var session: DocumentSession
    /// Replaces a feature in the history, as one undoable step.
    var update: (Feature, String) -> Void
    /// Changes more of the document than one feature, as one change.
    var editContents: (String, (inout DocumentContents) -> Void) -> Void = { _, _ in }
    /// Opens a sketch for drawing.
    var editSketch: (UUID) -> Void = { _ in }
    /// Changes the drawing that is open, as one undoable step.
    var changeDrawing: (String, (inout Drawing) -> Void) -> Void = { _, _ in }
    var exportDrawing: (DrawingFormat) -> Void = { _ in }
    /// Writes a bill of materials as CSV, to where the person says.
    var exportBOM: (UUID) -> Void = { _ in }
    /// Changes the render that is open, saves its picture and takes it out.
    var changeRender: (UUID, String, (inout ExportRender) -> Void) -> Void = { _, _, _ in }
    var saveRender: (UUID) -> Void = { _ in }
    var deleteRender: (UUID) -> Void = { _ in }
    /// Whether the document came from a file whose import has a report,
    /// and how to put the report up.
    var hasImportReport = false
    var showImportReport: () -> Void = {}

    var body: some View {
        let drawing = contents.drawing(session.openDrawing)
        let render = contents.render(session.openRender)
        let isDocument = drawing == nil && render == nil && contents.bom(session.openBOM) == nil
            && session.selection.isEmpty && session.pickedOrigins.isEmpty && session.pickedOriginRows.isEmpty
        let isFeature = session.selection.count == 1 && contents.feature(session.selection.first) != nil
        Form {
            // What the tool in hand expects — a sketch's with what the
            // solver says — before anything else, while it is here.
            InspectorHint()
            // What the window has to say, where the document's own section,
            // which says it, is not up.
            if !isDocument, DocumentStatus.hasNews(session) {
                Section { DocumentStatus(session: session, drawing: drawing, contents: contents) }
            }
            // What the open study found, first, whatever is picked. Taking
            // up a sheet, a list or a render shuts it.
            if drawing == nil, render == nil, contents.bom(session.openBOM) == nil, let study = contents.openStudy {
                StudyResults(study: study, session: session)
            }
            // A sheet or a list that is up is what there is to inspect.
            if let bom = contents.bom(session.openBOM) {
                BOMInspector(bom: bom, contents: contents, session: session, edit: editContents) { exportBOM(bom.id) }
            } else if let drawing {
                DrawingInspector(
                    drawing: drawing, contents: contents, session: session,
                    change: changeDrawing, export: exportDrawing
                )
            } else if let render {
                RenderInspector(
                    render: render, session: session,
                    change: { action, change in changeRender(render.id, action, change) },
                    rename: { name in editContents("Rename Render") { $0.renameRender(render.id, to: name) } },
                    save: { saveRender(render.id) }, delete: { deleteRender(render.id) }
                )
            } else if session.selection.count == 1, let feature = contents.feature(session.selection.first) {
                // Taken up by a double-click, with no tool of its own to
                // change it with: changed here, the view rolled back to it.
                if session.featureEdit?.feature == feature.id {
                    Section {
                        HStack(spacing: 8) {
                            Label("Edit \(feature.label)", systemImage: "clock.arrow.circlepath")
                                .font(.headline)
                            Spacer(minLength: 8)
                            Button("Done") { session.endFeatureEdit() }
                                .buttonStyle(.borderedProminent)
                                .help("Show what was built on it again")
                        }
                        Text(session.shownUpTo.contains(feature.id)
                             ? "Shown as it was here in the history. Each change goes into the history as you make it."
                             : "Each change goes into the history as you make it.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                FeatureInspector(
                    feature: feature, contents: contents, state: session.state(of: feature.id),
                    session: session, editSketch: editSketch, update: update, editContents: editContents
                )
                // What the bills of materials say of the part it is in.
                if !contents.boms.lists.isEmpty, let item = contents.bomItem(of: feature.id) {
                    BOMItemSection(
                        key: item.key, keys: [item.key], title: "Bill of Materials: \(item.label)",
                        automatic: item.automaticCategory, contents: contents, edit: editContents
                    )
                }
            } else if session.selection.isEmpty, !session.pickedOrigins.isEmpty {
                OriginSection(picks: session.pickedOrigins, contents: contents)
            } else if session.selection.isEmpty, !session.pickedOriginRows.isEmpty {
                OriginRowSection(owners: session.pickedOriginRows, contents: contents)
            } else if session.selection.count > 1 {
                Section("Selection") {
                    Text("\(session.selection.count) features")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section("Document") {
                    if DocumentStatus.hasNews(session) { DocumentStatus(session: session, drawing: nil, contents: contents) }
                    // The document's own, saved in it: what its lengths are
                    // written and shown in. Nothing moves when it changes.
                    Picker("Units", selection: Binding(
                        get: { contents.lengthUnit },
                        set: { unit in editContents("Change Units") { $0.setLengthUnit(unit) } }
                    )) {
                        ForEach(LengthUnit.allCases) { Text($0.title).tag($0) }
                    }
                    .help("What the document's lengths are shown, typed and written in. The model stays as it is: its numbers are written in the new unit, and every calculation and value keeps what it says")
                    if hasImportReport {
                        Button("Import Report…", action: showImportReport).linkButtonStyle()
                    }
                    LabeledContent("Features", value: "\(contents.features.count)")
                    LabeledContent("Solids drawn", value: "\(session.model.parts.count)")
                    LabeledContent(
                        "Triangles",
                        value: session.model.parts.reduce(0) { $0 + $1.localMesh.triangleCount }.formatted()
                    )
                    LabeledContent("Kernel", value: Kernel.version)
                }
            }

            // How the document's exports are going, whatever is selected.
            if session.exporter.hasNews {
                Section { ExportStatusLine(exporter: session.exporter) }
            }
            let picked = drawing == nil && render == nil ? session.subSelectionNames : []
            if !picked.isEmpty {
                Section("Picked") {
                    ForEach(Array(picked.enumerated()), id: \.offset) { _, name in
                        Text(name).font(.callout.monospaced())
                    }
                    // What has no name to be referred to by, and so is
                    // left out of whatever is made from the pick.
                    ForEach(Array(session.unusablePicks.enumerated()), id: \.offset) { _, pick in
                        Label(pick.why, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            // What the picks measure, and what the selection, or the whole
            // model, weighs: see MeasureInspector.swift. One feature's own
            // settings are not weighed.
            if drawing == nil, render == nil, contents.bom(session.openBOM) == nil {
                MeasureSection(session: session)
                if !isFeature { MassSection(session: session) }
            }
        }
        .formStyle(.grouped)
        .scrollsUnderToolbar()
        // A build under way, in the corner: said as a section, it came and
        // went at the top of everything and moved the rest down and up.
        .overlay(alignment: .topTrailing) { BuildSpinner(session: session) }
    }
}

/// A small spinner while the model is being built, once the build has gone
/// on long enough to be worth saying: a quick one shows nothing. Not where
/// the build solves the stress study that is open, which the Solve tile on
/// the right rail says instead, with how far the solving has got
/// (`Workbench.solveItem`).
///
/// It is up while the session says so and at no other time. It once kept
/// that itself, set by a task begun again at each change of what it
/// followed; a change that came as the last task ended was now and then
/// not begun for, and the spinner stayed up over a model that was built.
struct BuildSpinner: View {
    var session: DocumentSession
    #if DEBUG
    /// Up whatever the build, for a picture of where it sits.
    static var isAlwaysShown = false
    #endif

    private var isShown: Bool {
        #if DEBUG
        if Self.isAlwaysShown { return true }
        #endif
        return session.isBuildingAwhile && !session.solveTileSaysBuilding
    }

    var body: some View {
        let isShown = isShown
        ZStack {
            if isShown {
                ProgressView()
                    .controlSize(.small)
                    .help(session.hasBuilt ? "Rebuilding the model" : "Building the model")
                    .accessibilityLabel(session.hasBuilt ? "Rebuilding the model" : "Building the model")
                    .transition(.opacity)
            }
        }
        .padding(.top, 10)
        .padding(.trailing, 14)
        .allowsHitTesting(isShown)
        .animation(.easeInOut(duration: 0.15), value: isShown)
    }
}

/// What the window has to say of the document as it stands: a build that
/// failed, and the last thing an action had to say. A build under way is
/// the spinner's (`BuildSpinner`). What
/// the status bar under the canvas once said. How drawing a sheet's views
/// is going is said on the sheet (`SheetStatus`): said here, each step of
/// it had the whole inspector laid out again, which on a big drawing kept
/// the main thread for a good part of a second.
struct DocumentStatus: View {
    var session: DocumentSession
    var drawing: Drawing?
    /// The document, to name what did not build.
    var contents: DocumentContents?

    /// What did not build, for something other than bodies that need each
    /// other, in the order of the history, with why.
    private var failed: [(id: UUID, name: String, error: String)] {
        guard let contents else { return [] }
        let states = session.evaluation.states
        return contents.features.compactMap { feature in
            guard let error = states[feature.id]?.error, !error.hasPrefix(BuildOrder.circularLead) else { return nil }
            let owner = contents.body(containing: feature.id).flatMap { $0.isShown ? $0.label : nil }
            let name = owner.map { "\($0) ▸ \(feature.label)" } ?? feature.label
            return (feature.id, name, error)
        }
    }

    /// Whether there is anything of it to say.
    static func hasNews(_ session: DocumentSession) -> Bool {
        session.evaluation.failures > 0 || session.status != nil
    }

    var body: some View {
        // Bodies that each need another are said as that, once for all
        // the features of them, which none of can be built.
        ForEach(session.evaluation.circular, id: \.self) { problem in
            Label(problem, systemImage: "exclamationmark.octagon.fill")
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
        let failures = session.evaluation.otherFailures
        if failures > 0 {
            Label(failures == 1 ? "1 feature did not build" : "\(failures) features did not build",
                  systemImage: "exclamationmark.octagon.fill")
                .foregroundStyle(.red)
            // Each by name, with why, in the order of the history: the
            // first is usually what the rest follow from. A click picks it,
            // which opens the rows down to it in the list.
            ForEach(failed, id: \.id) { item in
                Button {
                    session.letGoOfOrigins()
                    session.subSelection = []
                    session.bodySelection = []
                    session.selection = [item.id]
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).font(.callout.weight(.medium))
                        Text(item.error).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Pick \(item.name)")
            }
        }
        if let status = session.status {
            Text(status).foregroundStyle(.secondary)
        }
    }
}

struct FeatureInspector: View {
    var feature: Feature
    var contents: DocumentContents
    var state: Evaluation.State?
    var session: DocumentSession
    var editSketch: (UUID) -> Void
    var update: (Feature, String) -> Void
    var editContents: (String, (inout DocumentContents) -> Void) -> Void = { _, _ in }

    /// What its lengths are shown and typed in.
    private var lengthUnit: LengthUnit { contents.lengthUnit }

    /// Whether a thermal study has the parts' surfaces convect, which is
    /// when a part's own film coefficient means anything.
    private var convectsFromSurfaces: Bool {
        contents.features.contains { feature in
            if case let .thermal(study) = feature.kind { !feature.isSuppressed && study.boundary == .surfaces } else { false }
        }
    }

    var body: some View {
        if let whole = pickedBody {
            bodyView(whole)
        } else {
            featureView
        }
    }

    /// The body this feature ends, when it was picked whole, by its row in
    /// the list or an Option-click: the body is what is looked at then, not
    /// its last feature.
    private var pickedBody: FeatureBody? {
        guard session.bodySelection.contains(feature.id), let body = contents.body(containing: feature.id),
              body.isShown, body.tip == feature.id else { return nil }
        return body
    }

    /// A body picked whole: its name, what it is made of, where it stands,
    /// and the material's figures and the body's mass.
    @ViewBuilder
    private func bodyView(_ whole: FeatureBody) -> some View {
        Section("Body") {
            NameField(name: whole.label) { name in
                editContents("Rename Body") { $0.renameBody(whole.base, to: name) }
            }
            .id(whole.base)
            LabeledContent("Features", value: "\(whole.features.count)")
            bodyRows(whole)
        }
        // Where the body stands in its part, and with it everything in it:
        // its features and the sketches they are made from. The gizmo on
        // the canvas moves the same.
        placement(contents.feature(whole.base)?.bodyPlacement ?? .identity, title: "Placement") { p in
            editContents("Move Body") { contents in
                guard let index = contents.features.firstIndex(where: { $0.id == whole.base }) else { return }
                contents.features[index].bodyPlacement = p.isIdentity ? nil : p
            }
        }
        heldSection
        if let material = madeOf {
            materialSection(material, volume: state?.info?.volume)
        }
    }

    @ViewBuilder
    private var featureView: some View {
        Section(feature.kindTitle) {
            // What it is called where nobody has called it anything, a
            // fastener's "M4×12 ISO 4762 ×4", is the field's prompt:
            // emptied, the field is that again.
            NameField(name: feature.isNamed ? feature.shortName : "", prompt: feature.automaticLabel) { [id = feature.id] name in
                editContents("Rename") { $0.rename(id, to: name) }
            }
            .id(feature.id)
            // What a body is made of and how it looks are the body's, in
            // its own Inspector; a solid that is a body alone, with no row
            // of its own to pick, shows them here.
            if let alone = loneBody { bodyRows(alone) }
            Toggle("Suppressed", isOn: Binding(
                get: { feature.isSuppressed },
                set: { value in change(value ? "Suppress" : "Resume") { $0.isSuppressed = value } }
            ))
        }

        if let error = state?.error {
            Section {
                Label(error, systemImage: "exclamationmark.octagon.fill")
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
        if let warning = state?.warning {
            Section {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
                    .help("It was made to mean one. Pick the one meant again, or leave it to mean them all.")
            }
        }
        // What the import said of the solid it read.
        let readNotes = state?.info?.notes ?? []
        if !readNotes.isEmpty {
            Section("From the import") {
                ForEach(readNotes, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
            }
        }

        parameters

        // A part, an instance or a body of one feature that mates hold:
        // what holds it.
        if feature.isPart || feature.isInstance
            || !feature.placesCopies && contents.body(containing: feature.id)?.features == [feature.id] {
            heldSection
        }

        if let body = placedBody {
            // Where the body stands in its part, and with it everything in
            // it: its features and the sketches they are made from.
            placement(body.placement, title: "Body Placement") { p in
                editContents("Move Body") { contents in
                    guard let index = contents.features.firstIndex(where: { $0.id == body.base }) else { return }
                    contents.features[index].bodyPlacement = p.isIdentity ? nil : p
                }
            }
        }

        if !feature.isSketch, let material = madeOf {
            materialSection(material, volume: state?.info?.volume)
        }
    }

    /// The body this feature is in, where it is one to place: one that
    /// stands somewhere of its own already, or one picked whole by its row.
    private var placedBody: (base: UUID, placement: Placement)? {
        guard !feature.isSketch, !feature.isPart, !feature.showsAgain, !feature.isDecal, !feature.isNote,
              let body = contents.body(containing: feature.id), body.isShown,
              let base = contents.feature(body.base) else { return nil }
        let placement = base.bodyPlacement ?? .identity
        guard !placement.isIdentity || session.bodySelection.contains(feature.id) else { return nil }
        return (body.base, placement)
    }

    /// What its solid is made of: what this feature says, or what the
    /// solid it was built onto was.
    private var madeOf: PartMaterial? {
        feature.material ?? state?.material
    }

    /// The material's own numbers, and what the solid weighs for them.
    private func materialSection(_ material: PartMaterial, volume: Double?) -> some View {
        MaterialFiguresSection(material: material, volume: volume)
    }

    /// A number to a few significant figures, in powers of ten where it is
    /// very large or very small.
    nonisolated static func figure(_ value: Double, digits: Int = 3) -> String {
        let size = abs(value)
        if size != 0, size >= 1e6 || size < 1e-3 {
            let exponent = Int(floor(log10(size)))
            let mantissa = value / pow(10, Double(exponent))
            let superscripts: [Character: Character] = [
                "-": "⁻", "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
            ]
            let power = String(String(exponent).map { superscripts[$0] ?? $0 })
            let lead = mantissa.formatted(.number.precision(.significantDigits(1...3)))
            return lead == "1" ? "10\(power)" : "\(lead) × 10\(power)"
        }
        return value.formatted(.number.precision(.significantDigits(1...max(digits, 1))).grouping(.never))
    }

    static func mass(_ grams: Double) -> String {
        grams >= 1000 ? "\(figure(grams / 1000)) kg" : grams >= 1 ? "\(figure(grams)) g" : "\(figure(grams * 1000)) mg"
    }

    /// What there is to set, by the kind of feature.
    ///
    /// Each kind's is made in a function of its own (`apart`). Written out
    /// here they would all have room on the stack at once, whichever one
    /// is shown: it came to 0.8 MB in a debug build, and an iPhone or an
    /// iPad gives the main thread 1 MB.
    @ViewBuilder
    private var parameters: some View {
        switch feature.kind {
        case let .box(box):
            apart {
                Section("Size") {
                    number("Length", box.length) { v in set { var b = box; b.length = v; $0.kind = .box(b) } }
                    number("Width", box.width) { v in set { var b = box; b.width = v; $0.kind = .box(b) } }
                    number("Height", box.height) { v in set { var b = box; b.height = v; $0.kind = .box(b) } }
                }
                placement(box.placement) { p in set { var b = box; b.placement = p; $0.kind = .box(b) } }
            }
        case let .cylinder(cylinder):
            apart {
                Section("Size") {
                    number("Radius", cylinder.radius) { v in set { var c = cylinder; c.radius = v; $0.kind = .cylinder(c) } }
                    number("Height", cylinder.height) { v in set { var c = cylinder; c.height = v; $0.kind = .cylinder(c) } }
                }
                placement(cylinder.placement) { p in set { var c = cylinder; c.placement = p; $0.kind = .cylinder(c) } }
            }
        case let .sphere(sphere):
            apart {
                Section("Size") {
                    number("Radius", sphere.radius) { v in set { var s = sphere; s.radius = v; $0.kind = .sphere(s) } }
                }
                placement(sphere.placement) { p in set { var s = sphere; s.placement = p; $0.kind = .sphere(s) } }
            }
        case let .cone(cone):
            apart {
                Section("Size") {
                    number("Bottom Radius", cone.bottomRadius) { v in set { var c = cone; c.bottomRadius = v; $0.kind = .cone(c) } }
                    number("Top Radius", cone.topRadius) { v in set { var c = cone; c.topRadius = v; $0.kind = .cone(c) } }
                    number("Height", cone.height) { v in set { var c = cone; c.height = v; $0.kind = .cone(c) } }
                }
                placement(cone.placement) { p in set { var c = cone; c.placement = p; $0.kind = .cone(c) } }
            }
        case let .torus(torus):
            apart {
                Section("Size") {
                    number("Ring Radius", named: "Major Radius", torus.majorRadius) { v in set { var t = torus; t.majorRadius = v; $0.kind = .torus(t) } }
                    number("Tube Radius", named: "Minor Radius", torus.minorRadius) { v in set { var t = torus; t.minorRadius = v; $0.kind = .torus(t) } }
                }
                placement(torus.placement) { p in set { var t = torus; t.placement = p; $0.kind = .torus(t) } }
            }
        case let .wedge(wedge):
            apart {
                Section("Base") {
                    number("X Min", wedge.xMin) { v in set { var w = wedge; w.xMin = v; $0.kind = .wedge(w) } }
                    number("X Max", wedge.xMax) { v in set { var w = wedge; w.xMax = v; $0.kind = .wedge(w) } }
                    number("Z Min", wedge.zMin) { v in set { var w = wedge; w.zMin = v; $0.kind = .wedge(w) } }
                    number("Z Max", wedge.zMax) { v in set { var w = wedge; w.zMax = v; $0.kind = .wedge(w) } }
                    number("Y Min", wedge.yMin) { v in set { var w = wedge; w.yMin = v; $0.kind = .wedge(w) } }
                        .help("Where the base is, along Y")
                }
                Section("Top") {
                    number("X2 Min", wedge.x2Min) { v in set { var w = wedge; w.x2Min = v; $0.kind = .wedge(w) } }
                    number("X2 Max", wedge.x2Max) { v in set { var w = wedge; w.x2Max = v; $0.kind = .wedge(w) } }
                    number("Z2 Min", wedge.z2Min) { v in set { var w = wedge; w.z2Min = v; $0.kind = .wedge(w) } }
                    number("Z2 Max", wedge.z2Max) { v in set { var w = wedge; w.z2Max = v; $0.kind = .wedge(w) } }
                    number("Y Max", wedge.yMax) { v in set { var w = wedge; w.yMax = v; $0.kind = .wedge(w) } }
                        .help("Where the top is, along Y")
                }
                placement(wedge.placement) { p in set { var w = wedge; w.placement = p; $0.kind = .wedge(w) } }
            }
        case let .ellipsoid(ellipsoid):
            apart {
                Section("Size") {
                    number("X Radius", ellipsoid.xRadius) { v in set { var e = ellipsoid; e.xRadius = v; $0.kind = .ellipsoid(e) } }
                    number("Y Radius", ellipsoid.yRadius) { v in set { var e = ellipsoid; e.yRadius = v; $0.kind = .ellipsoid(e) } }
                    number("Z Radius", ellipsoid.zRadius) { v in set { var e = ellipsoid; e.zRadius = v; $0.kind = .ellipsoid(e) } }
                }
                placement(ellipsoid.placement) { p in set { var e = ellipsoid; e.placement = p; $0.kind = .ellipsoid(e) } }
            }
        case let .polyhedron(solid):
            apart {
                Section("Size") {
                    number("Edge", solid.edge) { v in set { var p = solid; p.edge = v; $0.kind = .polyhedron(p) } }
                        .help("How long each of its edges is")
                }
                placement(solid.placement) { p in set { var s = solid; s.placement = p; $0.kind = .polyhedron(s) } }
            }

        case let .fastener(fastener) where fastener.holes != nil:
            apart {
                // In a Hole feature's holes, which size and place it: which
                // holes, what is in each, and what the Fasten tool sets, each
                // change made at once. A double-click takes the tool up, to
                // move them to the holes of another Hole feature.
                Section("In Holes") {
                    if let (drilled, hole) = contents.holeFeature(of: fastener) {
                        LabeledContent("Holes") {
                            HStack(spacing: 4) {
                                Text("\(contents.holeCount(of: hole)) of")
                                Button(drilled.label) { session.selection = [drilled.id] }
                                    .linkButtonStyle()
                                    .help("Select \(drilled.label), the Hole feature they are in")
                            }
                        }
                    } else {
                        Label("There is no Hole feature named \(fastener.holes?.hole ?? "") for it to go in.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                    ForEach(Array(contents.fastenerItems(of: fastener).enumerated()), id: \.offset) { _, item in
                        LabeledContent(item.fastener.title, value: "× \(item.count)")
                    }
                }
                if let controls = fastenerControls(), let holes = controls.tool.fastener.holes,
                   let (drilled, hole) = controls.tool.holeFeature {
                    Section("Fastener") {
                        controls.screwRows(hole)
                    }
                    Section("Under the Head") {
                        controls.headRows(holes)
                    }
                    if controls.comesThrough {
                        Section("Far Side") {
                            controls.nutRows(holes, drilled: drilled, hole: hole)
                        }
                    }
                }
            }
        case let .fastener(fastener):
            apart {
                fastenerSection(fastener)
                if let seat = fastener.seat {
                    seatSection(seat)
                } else {
                    placement(fastener.placement) { p in set { var f = fastener; f.placement = p; $0.kind = .fastener(f) } }
                }
            }

        case .emptyBody:
            apart {
                Section("Body") {
                    Text("Nothing is made in it yet. Draw a sketch in it, then extrude or revolve the sketch.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

        case let .part(part):
            apart {
                // Where it stands, and with it everything in it.
                placement(part.placement) { p in set { var moved = part; moved.placement = p; $0.kind = .part(moved) } }
            }

        case let .instance(instance):
            apart {
                Section("Shows") {
                    // What it shows again: picked, it is the thing itself.
                    if let source = contents.feature(instance.of) {
                        LabeledContent(source.kindTitle == "Part" ? "Part" : "Body") {
                            Button(source.bodyName ?? source.label) { session.selection = [source.id] }
                                .linkButtonStyle()
                        }
                    } else {
                        Text("What it shows is missing.").foregroundStyle(.secondary)
                    }
                }
                // The values of what it shows that this one showing changes.
                let seen = contents.valuesSeen(by: instance.of, in: session.values)
                if !seen.isEmpty || !instance.overrides.isEmpty {
                    Section("Values Here") {
                        ForEach(seen, id: \.name) { value in
                            LabeledContent(value.name) {
                                OverrideField(said: instance.overrides[value.name] ?? "", otherwise: value.value) { text in
                                    set {
                                        var changed = instance
                                        changed.overrides[value.name] = text.isEmpty ? nil : text
                                        $0.kind = .instance(changed)
                                    }
                                }
                            }
                        }
                        // Said of a name that is no longer there.
                        ForEach(instance.overrides.keys.filter { name in !seen.contains { $0.name == name } }.sorted(), id: \.self) { name in
                            LabeledContent(name) {
                                OverrideField(said: instance.overrides[name] ?? "", otherwise: "") { text in
                                    set {
                                        var changed = instance
                                        changed.overrides[name] = text.isEmpty ? nil : text
                                        $0.kind = .instance(changed)
                                    }
                                }
                                .foregroundStyle(.red)
                            }
                        }
                        Text("A value written here is that value for what this instance shows, and for nothing else. Empty, it is as the \(contents.feature(instance.of)?.isPart == true ? "part" : "body") has it.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                // In place of where the thing shown stands itself, or for a
                // relative one a move from there.
                placement(instance.placement) { p in
                    set { var moved = instance; moved.placement = p; $0.kind = .instance(moved) }
                }
                if instance.canBeRelative({ contents.feature($0) }) {
                    Section {
                        Toggle("Relative to Original", isOn: Binding(
                            get: { instance.isRelative },
                            set: { relative in
                                set {
                                    // It stays where it stands: what changes is
                                    // what its placement is counted from.
                                    var changed = instance
                                    let own = Feature.Instance.own(instance.of) { contents.feature($0) }
                                    changed.placement = instance.placement.then(relative ? own.inverse : own)
                                    changed.isRelative = relative
                                    $0.kind = .instance(changed)
                                }
                            }
                        ))
                        .help(instance.isRelative
                            ? "Its position and angle are a move from where the original stands, and it follows the original when that is moved. Off, they are where it is in what holds it, whatever becomes of the original."
                            : "Its position and angle are where it is in what holds it, whatever becomes of the original. On, they are a move from where the original stands, and it follows the original when that is moved.")
                    }
                }
            }

        case let .source(source):
            apart {
                Section("Light") {
                    Picker("Shape", selection: Binding(
                        get: { source.shape },
                        set: { shape in set { var s = source; s.shape = shape; $0.kind = .source(s) } }
                    )) {
                        ForEach(Feature.LightSource.Shape.allCases) { Text($0.title).tag($0) }
                    }
                    switch source.shape {
                    case .point:
                        Toggle("Fill the First Lens", isOn: Binding(
                            get: { source.fillsLens },
                            set: { on in set { var s = source; s.fillsLens = on; $0.kind = .source(s) } }
                        ))
                        if !source.fillsLens {
                            number("Half Angle", source.halfAngle, unit: "°") { v in
                                set { var s = source; s.halfAngle = min(max(v, 0), 89); $0.kind = .source(s) }
                            }
                        }
                    case .beam:
                        number("Radius", source.radius) { v in set { var s = source; s.radius = max(v, 0); $0.kind = .source(s) } }
                    case .bar:
                        // The fast axis is the source's own X, and the slow axis,
                        // with the stripe along it, its Y.
                        number("Fast Angle", source.fastAngle, unit: "°") { v in
                            set { var s = source; s.fastAngle = Feature.LightSource.farField(v); $0.kind = .source(s) }
                        }
                        .help("How wide its light is across its fast axis, its own X: the full width at half the maximum, as a datasheet gives the far field.")
                        number("Slow Angle", source.slowAngle, unit: "°") { v in
                            set { var s = source; s.slowAngle = Feature.LightSource.farField(v); $0.kind = .source(s) }
                        }
                        .help("How wide its light is across its slow axis, its own Y: the full width at half the maximum, as a datasheet gives the far field.")
                        let isMultimode = source.slowOrder > Feature.LightSource.singleMode
                        Picker("Slow Axis", selection: Binding(
                            get: { isMultimode },
                            set: { many in
                                set {
                                    var s = source
                                    s.slowOrder = many ? Feature.LightSource.multimode : Feature.LightSource.singleMode
                                    $0.kind = .source(s)
                                }
                            }
                        )) {
                            Text("Single Mode").tag(false)
                            Text("Multimode").tag(true)
                        }
                        .help("A single mode is a Gaussian across the slow axis. A wide stripe shines in many modes at once: even across the middle, and steep at the sides.")
                        if isMultimode {
                            number("Flatness", named: "Slow Order", source.slowOrder, unit: "") { v in
                                set { var s = source; s.slowOrder = Feature.LightSource.slowOrder(v); $0.kind = .source(s) }
                            }
                            .help("The order of the super-Gaussian its slow axis is: 2 is a Gaussian, 4 is usual of a wide stripe, and 20 is nearly a top hat.")
                        }
                        number("Stripe Width", named: "Stripe", source.stripe) { v in
                            set { var s = source; s.stripe = max(v, 0); $0.kind = .source(s) }
                        }
                        .help("How wide the stripe its light leaves is, along its slow axis. 0 is a point.")
                        number("Emitters", Double(source.emitters), unit: "") { v in
                            set { var s = source; s.emitters = Feature.LightSource.emitters(v); $0.kind = .source(s) }
                        }
                        .help("How many stripes the bar has, in a row along its slow axis. The rays are shared among them.")
                        if source.emitters > 1 {
                            number("Pitch", source.pitch) { v in set { var s = source; s.pitch = max(v, 0); $0.kind = .source(s) } }
                                .help("From the middle of one stripe to the middle of the next.")
                        }
                        LabeledContent("Half Angles at 1/e²") {
                            Text([
                                Feature.LightSource.halfAngle(ofWidth: source.fastAngle),
                                Feature.LightSource.halfAngle(ofWidth: source.slowAngle, order: source.slowOrder),
                            ].map { $0.formatted(.number.precision(.fractionLength(1))) + "°" }.joined(separator: " × "))
                        }
                    }
                    number("Wavelength", source.wavelength, unit: "nm") { v in
                        set { var s = source; s.wavelength = max(v, 1); $0.kind = .source(s) }
                    }
                    // The blue and red hydrogen lines as well: what shows a
                    // lens's color.
                    Toggle("Blue and Red Too", isOn: Binding(
                        get: { source.wavelengths.count > 1 },
                        set: { on in
                            set {
                                var s = source
                                s.wavelengths = on ? [s.wavelength, 486.1, 656.3] : [s.wavelength]
                                $0.kind = .source(s)
                            }
                        }
                    ))
                    if source.wavelengths.count > 1 {
                        // Those after the first, which figures are quoted at.
                        LabeledContent("Also At") {
                            HStack(spacing: 4) {
                                NumberListField(title: "Also At", values: Array(source.wavelengths.dropFirst()), prompt: "None") { more in
                                    set {
                                        var s = source
                                        s.wavelengths = [s.wavelength] + more.map { max($0, 1) }
                                        $0.kind = .source(s)
                                    }
                                }
                                Text("nm").foregroundStyle(.secondary)
                            }
                        }
                        .help("The other wavelengths rays are sent at, with commas between: 486.1, 656.3 are the blue and red hydrogen lines. Empty sends only the first.")
                    }
                    number("Rays", Double(source.rays), unit: "") { v in
                        set { var s = source; s.rays = min(max(Int(v.rounded()), 1), Feature.LightSource.mostRays); $0.kind = .source(s) }
                    }
                    .help("How many rays are sent at each wavelength, at least: a regular pattern sends as many as fill it. More make the intensity finer.")
                    Picker("Pattern", selection: Binding(
                        get: { source.pattern },
                        set: { pattern in set { var s = source; s.pattern = pattern; $0.kind = .source(s) } }
                    )) {
                        ForEach(Feature.LightSource.Pattern.allCases) { Text($0.title).tag($0) }
                    }
                    .help(source.shape == .bar
                        ? "Regular is a grid, closer where there is more light. Even scatters the rays with neither gaps nor clumps, which shows the intensity best. Random sends each by chance, as light itself falls."
                        : "Regular is rings about the middle. Even winds the rays out from the middle with neither gaps nor clumps, which shows the intensity best. Random sends each by chance, as light itself falls.")
                    if source.pattern == .random {
                        number("Seed", Double(source.seed), unit: "") { v in
                            set { var s = source; s.seed = Feature.LightSource.seed(v); $0.kind = .source(s) }
                        }
                        .help("Which random pattern it is: the same number always gives the same rays, and another shows how much is down to chance.")
                    }
                    number("Index Around", named: "surroundingIndex", source.surroundingIndex, unit: "") { v in
                        set { var s = source; s.surroundingIndex = max(v, 1); $0.kind = .source(s) }
                    }
                }
                placement(source.placement) { p in set { var s = source; s.placement = p; $0.kind = .source(s) } }
                OpticsReport(analysis: session.evaluation.optics, source: feature.id)
            }
        case let .lens(lens):
            apart {
                Section("Lens") {
                    CatalogLensRow(feature: feature, contents: contents, swap: swapLens)
                    number("Front Radius", named: "Front", lens.front.radius) { v in set { var l = lens; l.front.radius = v; $0.kind = .lens(l) } }
                    number("Back Radius", named: "Back", lens.back.radius) { v in set { var l = lens; l.back.radius = v; $0.kind = .lens(l) } }
                    number("Thickness", lens.thickness) { v in set { var l = lens; l.thickness = max(v, 0); $0.kind = .lens(l) } }
                    number("Diameter", lens.diameter) { v in set { var l = lens; l.diameter = max(v, 0); $0.kind = .lens(l) } }
                }
                asphere("Front", lens.front) { face in set { var l = lens; l.front = face; $0.kind = .lens(l) } }
                asphere("Back", lens.back) { face in set { var l = lens; l.back = face; $0.kind = .lens(l) } }
                LensFigures(lens: lens, problem: lens.problem, material: feature.material ?? .glass, light: contents.lensLight(for: feature.material ?? .glass))
                placement(lens.placement) { p in set { var l = lens; l.placement = p; $0.kind = .lens(l) } }
            }
        case let .cylinderLens(lens):
            apart {
                Section("Cylinder Lens") {
                    CatalogLensRow(feature: feature, contents: contents, swap: swapLens)
                    number("Front Radius", named: "Front", lens.front.radius) { v in set { var l = lens; l.front.radius = v; $0.kind = .cylinderLens(l) } }
                    number("Back Radius", named: "Back", lens.back.radius) { v in set { var l = lens; l.back.radius = v; $0.kind = .cylinderLens(l) } }
                    number("Thickness", lens.thickness) { v in set { var l = lens; l.thickness = max(v, 0); $0.kind = .cylinderLens(l) } }
                    number("Height", lens.height) { v in set { var l = lens; l.height = max(v, 0); $0.kind = .cylinderLens(l) } }
                        .help("How far it reaches across the curve")
                    number("Length", lens.length) { v in set { var l = lens; l.length = max(v, 0); $0.kind = .cylinderLens(l) } }
                        .help("How far it reaches along the cylinder")
                    Picker("Along", selection: Binding(
                        get: { lens.along },
                        set: { along in set { var l = lens; l.along = along; $0.kind = .cylinderLens(l) } }
                    )) {
                        ForEach(Feature.CylinderLens.Along.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .help("Which of its own axes the cylinder runs along. It bends light across the other: along Y, a bar's fast axis; along X, its slow axis.")
                }
                asphere("Front", lens.front) { face in set { var l = lens; l.front = face; $0.kind = .cylinderLens(l) } }
                asphere("Back", lens.back) { face in set { var l = lens; l.back = face; $0.kind = .cylinderLens(l) } }
                LensFigures(lens: lens.section, problem: lens.problem, material: feature.material ?? .glass, light: contents.lensLight(for: feature.material ?? .glass))
                placement(lens.placement) { p in set { var l = lens; l.placement = p; $0.kind = .cylinderLens(l) } }
            }
        case let .detector(detector):
            apart {
                Section("Size") {
                    number("Width", detector.width) { v in set { var d = detector; d.width = max(v, 0); $0.kind = .detector(d) } }
                    number("Height", detector.height) { v in set { var d = detector; d.height = max(v, 0); $0.kind = .detector(d) } }
                    // Moves itself along the way it faces to where the spot is smallest.
                    Toggle("Follow Focus", isOn: Binding(
                        get: { detector.followsFocus },
                        set: { on in set { var d = detector; d.followsFocus = on; $0.kind = .detector(d) } }
                    ))
                }
                placement(detector.placement) { p in set { var d = detector; d.placement = p; $0.kind = .detector(d) } }
                OpticsReport(analysis: session.evaluation.optics, source: nil)
            }

        case let .thermal(study):
            apart {
                studiedSection(study.parts)
                Section("Surroundings") {
                    Picker("Medium", selection: Binding(
                        get: { study.medium },
                        set: { medium in set { var s = study; s.medium = medium; $0.kind = .thermal(s) } }
                    )) {
                        ForEach(Medium.allCases) { Text($0.title).tag($0) }
                    }
                    if study.boundary != .surfaces {
                        LabeledContent("Conducts", value: "\(Self.figure(study.medium.thermalConductivity)) W/(m·K)")
                    }
                    number("Ambient", study.ambient, unit: "°C") { v in set { var s = study; s.ambient = v; $0.kind = .thermal(s) } }
                    Picker("Boundary", selection: Binding(
                        get: { study.boundary },
                        set: { boundary in set { var s = study; s.boundary = boundary; $0.kind = .thermal(s) } }
                    )) {
                        ForEach(Feature.ThermalStudy.Boundary.allCases) { Text($0.title).tag($0) }
                    }
                    if study.boundary.convects {
                        number("Film Coefficient", named: "h", study.h, unit: "W/(m²·K)") { v in
                            set { var s = study; s.h = max(v, 0); $0.kind = .thermal(s) }
                        }
                        .help(study.boundary == .surfaces
                            ? "What every part's surface loses to the air, per kelvin and square meter, unless the part says otherwise: about 5–10 in still air."
                            : "What the edge of the studied space loses to the surroundings, per kelvin and square meter.")
                    }
                    if study.boundary != .surfaces {
                        number("Margin", study.margin) { v in set { var s = study; s.margin = max(v, 0); $0.kind = .thermal(s) } }
                    }
                }
                Section("Cells") {
                    number("Along the Longest Side", named: "resolution", Double(study.resolution), unit: "") { v in
                        set {
                            var s = study
                            let allowed = Feature.ThermalStudy.resolutions
                            s.resolution = min(max(Int(v.rounded()), allowed.lowerBound), allowed.upperBound)
                            $0.kind = .thermal(s)
                        }
                    }
                    number("Contact Resistance", named: "contact", study.contact * 1e6, unit: "mm²·K/W") { v in
                        set { var s = study; s.contact = max(v, 0) * 1e-6; $0.kind = .thermal(s) }
                    }
                    Toggle("Radiation", isOn: Binding(
                        get: { study.radiation },
                        set: { on in set { var s = study; s.radiation = on; $0.kind = .thermal(s) } }
                    ))
                    .help("Parts radiate to the surroundings, and to whatever part is straight across from them.")
                }
                Section("Shown") {
                    // The temperatures are on the parts while the study is
                    // open, and off them once it is left (StudyMode.swift).
                    Picker("Slice", selection: Binding(
                        get: { study.slice },
                        set: { axis in set { var s = study; s.slice = axis; $0.kind = .thermal(s) } }
                    )) {
                        Text("None").tag(SectionPlane.Axis?.none)
                        ForEach(SectionPlane.Axis.allCases) { Text("Across \($0.title)").tag(SectionPlane.Axis?.some($0)) }
                    }
                    if study.slice != nil {
                        number("At", named: "slice", study.slicePosition) { v in
                            set { var s = study; s.slicePosition = v; $0.kind = .thermal(s) }
                        }
                    }
                }
                ThermalReport(analysis: session.evaluation.thermal, part: nil)
            }

        case let .heat(heat):
            apart {
                // What it is done to first, then what is done.
                loadedSection("On", heat.on, whole: "all of it is heated, held or given the film")
                Section("Load") {
                    Picker("Kind", selection: Binding(
                        get: {
                            switch heat.load {
                            case .power: 0
                            case .temperature: 1
                            case .film: 2
                            }
                        },
                        set: { kind in
                            set {
                                var h = heat
                                switch kind {
                                case 1: h.load = .temperature(session.evaluation.thermal?.ambient ?? 25)
                                case 2: h.load = .film(25)
                                default: h.load = .power(1)
                                }
                                $0.kind = .heat(h)
                            }
                        }
                    )) {
                        Text("Power").tag(0)
                        Text("Temperature").tag(1)
                        Text("Film").tag(2)
                    }
                    switch heat.load {
                    case let .power(watts):
                        number("Power", watts, unit: "W") { v in set { var h = heat; h.load = .power(v); $0.kind = .heat(h) } }
                    case let .temperature(held):
                        number("Temperature", held, unit: "°C") { v in
                            set { var h = heat; h.load = .temperature(v); $0.kind = .heat(h) }
                        }
                    case let .film(film):
                        number("Film Coefficient", named: "film", film, unit: "W/(m²·K)") { v in
                            set { var h = heat; h.load = .film(max(v, 0)); $0.kind = .heat(h) }
                        }
                        .help("What these surfaces lose to the air beside them, per kelvin and square meter: 0 for none, 25–100 with a fan.")
                    }
                }
                if session.evaluation.thermal == nil {
                    Section {
                        Text("Add a thermal study to see what this does.").foregroundStyle(.secondary)
                    }
                } else {
                    if let face = session.evaluation.thermal?.face(feature.id) { ThermalFaceReport(face: face) }
                    ForEach(heatedParts(heat), id: \.self) { ThermalReport(analysis: session.evaluation.thermal, part: $0) }
                }
            }

        case let .structural(structural):
            apart {
                structuralSections(structural)
            }

        case let .note(note):
            apart {
                Section("Text") {
                    NoteField(said: note.text) { [id = feature.id] text in
                        editContents("Change Note") { contents in
                            guard let index = contents.features.firstIndex(where: { $0.id == id }), var note = contents.features[index].note else { return }
                            note.text = text
                            contents.features[index].kind = .note(note)
                        }
                    }
                    .id(feature.id)
                    Toggle("Caveat", isOn: Binding(
                        get: { note.isCaveat },
                        set: { value in set { $0.kind = .note(Feature.Note(note.text, isCaveat: value)) } }
                    ))
                    .help("Marked as a warning, as what an import could not carry over is")
                }
            }

        case let .decal(decal):
            apart {
                // What it is on first, then the picture and where it sits.
                Section("On") {
                    LabeledContent("Solid", value: label(decal.on))
                    LabeledContent("Face") {
                        HStack(spacing: 6) {
                            referenceLabel(decal.face.title)
                            pickButton("face", .face, prompt: "Click the face the decal goes on.") { changed, hit in
                                guard case var .decal(d) = changed.kind, let face = hit.face else { return "That is not a face." }
                                d.on = hit.solid
                                d.face = face
                                changed.kind = .decal(d)
                                return nil
                            }
                        }
                    }
                    // One face picked on the canvas is one to move it to.
                    if let picked = session.pickedFaces, picked.faces.count == 1,
                       picked.faces[0] != decal.face || picked.target != decal.on {
                        Button("Move to \(picked.faces[0].title)") {
                            set { var d = decal; d.on = picked.target; d.face = picked.faces[0]; $0.kind = .decal(d) }
                        }
                    }
                }
                Section("Picture") {
                    LabeledContent(
                        "Size", value: "\(decal.image.width) × \(decal.image.height) px, \(decal.image.isPNG ? "PNG" : "JPEG")"
                    )
                    Button("Replace Picture…") {
                        guard let image = DecalPicker.choose(problem: { session.status = $0 })?.image else { return }
                        change("Replace Picture") { var d = decal; d.image = image; $0.kind = .decal(d) }
                    }
                    .help("The decal keeps its width; its height follows the new picture's shape")
                }
                Section("Placement") {
                    // From the middle of the face: across it and up it, and on
                    // a cylinder round it and along it.
                    number("Across", named: "offsetX", decal.offset.x) { v in
                        set { var d = decal; d.offset.x = v; $0.kind = .decal(d) }
                    }
                    number("Up", named: "offsetY", decal.offset.y) { v in
                        set { var d = decal; d.offset.y = v; $0.kind = .decal(d) }
                    }
                    number("Width", decal.width) { v in set { var d = decal; d.width = max(v, 0.001); $0.kind = .decal(d) } }
                    LabeledContent("Height", value: "\(short(decal.height)) mm")
                    number("Rotation", decal.rotation, unit: "°") { v in set { var d = decal; d.rotation = v; $0.kind = .decal(d) } }
                    number("Opacity", decal.opacity * 100, unit: "%") { v in
                        set { var d = decal; d.opacity = min(max(v, 0), 100) / 100; $0.kind = .decal(d) }
                    }
                }
            }

        case let .datum(datum):
            apart {
                datumSection(datum)
            }

        case let .mate(mate):
            apart {
                mateSection(mate)
            }

        case let .sketch(sketch):
            apart {
                SketchInspector(feature: feature, sketch: sketch, session: session, editSketch: editSketch) { changed, action in
                    change(action) { $0.kind = .sketch(changed) }
                }
                if let attachment = sketch.attachment {
                    Section("Plane") {
                        LabeledContent("On Face") {
                            HStack(spacing: 6) {
                                referenceLabel(attachment.face.title)
                                sketchPlanePickButton
                            }
                        }
                        number("Offset", named: "Offset from Face", attachment.offset) { v in
                            set { var s = sketch; s.attachment?.offset = v; $0.kind = .sketch(s) }
                        }
                        // Where its origin is on the face, and how it is turned
                        // there, in the face's own frame.
                        number("Across", named: "Across the Face", attachment.placement.position.x) { v in
                            set { var s = sketch; s.attachment?.placement.position.x = v; $0.kind = .sketch(s) }
                        }
                        .help("How far the sketch's origin is along the face's own X")
                        number("Up", named: "Up the Face", attachment.placement.position.y) { v in
                            set { var s = sketch; s.attachment?.placement.position.y = v; $0.kind = .sketch(s) }
                        }
                        .help("How far the sketch's origin is along the face's own Y")
                        let axis = attachment.placement.axis
                        if abs(axis.x) < 1e-9, abs(axis.y) < 1e-9 {
                            number("Turned", named: "Turned on the Face", axis.z < 0 ? -attachment.placement.angle : attachment.placement.angle, unit: "°") { v in
                                set {
                                    var s = sketch
                                    s.attachment?.placement.axis = SIMD3(0, 0, 1)
                                    s.attachment?.placement.angle = v
                                    $0.kind = .sketch(s)
                                }
                            }
                            .help("Degrees the sketch is turned about the face's normal")
                        } else {
                            LabeledContent("Turned", value: "Tilted off the face")
                                .help("The sketch was placed at a slant to the face, as an imported one may be")
                        }
                        flipSidesToggle(sketch, feature.id)
                        Button("Detach from Face") { session.detachSketch(feature.id) }
                            .help("Leaves the sketch on the plane it is on now. It no longer follows the face.")
                    }
                } else if let on = sketch.datum {
                    Section("Plane") {
                        LabeledContent("On Datum") {
                            HStack(spacing: 6) {
                                Text(label(on.datum))
                                sketchPlanePickButton
                            }
                        }
                        number("Offset", named: "Offset from Datum", on.offset) { v in
                            set { var s = sketch; s.datum?.offset = v; $0.kind = .sketch(s) }
                        }
                        flipSidesToggle(sketch, feature.id)
                        Button("Detach from Datum") { session.detachSketch(feature.id) }
                            .help("Leaves the sketch on the plane it is on now. It no longer follows the datum.")
                    }
                } else {
                    Section {
                        // On a plane of its own, until it is put on a face or
                        // a plane that it then follows.
                        LabeledContent("Move to Face or Plane") { sketchPlanePickButton }
                        if session.pickedFaceName != nil, session.pickedPlane != nil {
                            Button("Attach to Selected Face") { session.attachSketch(feature.id) }
                                .help("Puts the sketch on the face selected, which it then follows as the solid changes.")
                        }
                        flipSidesToggle(sketch, feature.id)
                    }
                    placement(sketch.plane, title: "Plane") { p in set { var s = sketch; s.plane = p; $0.kind = .sketch(s) } }
                }
            }

        case let .extrude(extrude):
            apart {
                Section("Extent") {
                    sketchRow("Sketch", extrude.sketch) { changed, sketch in
                        guard case var .extrude(e) = changed.kind else { return }
                        e.sketch = sketch
                        e.regions = []
                        changed.kind = .extrude(e)
                    }
                    regionsRow(extrude.regions, of: extrude.sketch) { set { var e = extrude; e.regions = []; $0.kind = .extrude(e) } }
                    // How far: a length, or through or up to the solid it works
                    // on. A face of its own to stop at is picked on the canvas.
                    Picker("Extent", selection: Binding(
                        get: { ExtentChoice(extrude.extent) },
                        set: { choice in
                            guard choice != ExtentChoice(extrude.extent) else { return }
                            set {
                                var e = extrude
                                e.extent = choice.extent
                                e.endDatum = nil
                                e.endPlane = nil
                                $0.kind = .extrude(e)
                            }
                        }
                    )) {
                        ForEach(ExtentChoice.allCases.filter {
                            ($0 != .face || isUpToFace(extrude)) && ($0 != .plane || extrude.extent == .toPlane)
                        }) { Text($0.title).tag($0) }
                    }
                    .disabled(extrude.operation == .new && !isUpToFace(extrude) && extrude.extent != .toPlane)
                    if case let .length(length) = extrude.extent {
                        number("Length", length) { v in set { var e = extrude; e.extent = .length(v); $0.kind = .extrude(e) } }
                    }
                    if case let .toFace(face) = extrude.extent {
                        LabeledContent("Up to Face") {
                            if face.isPlain {
                                // A name alone can be typed over.
                                TextField("Up to Face", text: Binding(
                                    get: { face.name },
                                    set: { name in
                                        set { var e = extrude; e.extent = .toFace(FaceReference(name)); $0.kind = .extrude(e) }
                                    }
                                ))
                                .labelsHidden()
                                .multilineTextAlignment(.trailing)
                                .font(.callout.monospaced())
                                .foregroundStyle(state?.references[face.title] == .lost ? .red : .primary)
                            } else {
                                referenceLabel(face.title)
                            }
                        }
                        Button("Use a Length Instead") {
                            set { var e = extrude; e.extent = .length(10); $0.kind = .extrude(e) }
                        }
                    }
                    LabeledContent(extrude.extent.isUpTo ? "Stop at Another Face" : "Stop at a Face") {
                        pickButton("upTo", .face, prompt: "Click the face the extrusion stops at.") { changed, hit in
                            guard case var .extrude(e) = changed.kind, let face = hit.face else { return "That is not a face." }
                            e.extent = .toFace(face)
                            changed.kind = .extrude(e)
                            return nil
                        }
                    }
                    // Or a datum plane, which need be no face of anything.
                    datumChoice("Stop at Plane", [.plane], extrude.endDatum, none: extrude.endPlane != nil ? "A Plane of Its Own" : "None") { id in
                        set {
                            var e = extrude
                            e.endDatum = id
                            e.endPlane = nil
                            if id != nil { e.extent = .toPlane } else if e.extent == .toPlane { e.extent = .length(10) }
                            $0.kind = .extrude(e)
                        }
                    }
                    .help("A datum plane it goes up to, whichever side of where it starts the plane lies")
                    // A flat face picked on the canvas is one to stop at.
                    if let picked = session.pickedFaces, picked.faces.count == 1, extrude.extent != .toFace(picked.faces[0]) {
                        Button("Up to \(picked.faces[0].title)") {
                            set { var e = extrude; e.extent = .toFace(picked.faces[0]); $0.kind = .extrude(e) }
                        }
                    }
                    if extrude.extent.takesOffset {
                        number("Offset", extrude.offset) { v in set { var e = extrude; e.offset = v; $0.kind = .extrude(e) } }
                            .help("How far beneath the face it ends, into the solid the face bounds, or on past a plane; negative stops short of it")
                    }
                    // Which sides of where it starts it goes to: one, the same
                    // each way, or a second side the other way with an extent of
                    // its own. Symmetric is half a length each way, through the
                    // solid both ways, or up to a face and as far the other way.
                    Picker("Sides", selection: Binding(
                        get: { extrude.isSymmetric ? ExtrudeSides.symmetric : extrude.isTwoSided ? .twoSided : .oneSided },
                        set: { sides in
                            // One-sided, the second side goes, and with it what
                            // its numbers followed and might be out by.
                            if sides == .oneSided {
                                for title in ["Length Behind", "Offset Behind"] {
                                    pending.formulas[Feature.formulaKey(title)] = .some(nil)
                                    pending.tolerances[Feature.formulaKey(title)] = .some(nil)
                                }
                            }
                            set {
                                var e = extrude
                                e.isSymmetric = sides == .symmetric
                                if sides == .oneSided {
                                    e.lengthBehind = 0
                                    e.extentBehind = nil
                                    e.offsetBehind = 0
                                }
                                // A second side newly asked for is as long as the first.
                                if sides == .twoSided, e.lengthBehind == 0, e.extentBehind == nil {
                                    e.lengthBehind = if case let .length(length) = e.extent { length } else { 10 }
                                }
                                $0.kind = .extrude(e)
                            }
                        }
                    )) {
                        ForEach(ExtrudeSides.allCases) { Text($0.title).tag($0) }
                    }
                    .help("One way from where it starts, the same each way, or a second side the other way with an extent of its own")
                    if extrude.isTwoSided {
                        // How far the second side goes: as the first side may,
                        // a length, or through or up to the solid it works on.
                        Picker("Second Extent", selection: Binding(
                            get: { ExtentChoice(extrude.secondExtent) },
                            set: { choice in
                                guard choice != ExtentChoice(extrude.secondExtent) else { return }
                                if choice != .length {
                                    pending.formulas[Feature.formulaKey("Length Behind")] = .some(nil)
                                    pending.tolerances[Feature.formulaKey("Length Behind")] = .some(nil)
                                }
                                set {
                                    var e = extrude
                                    if choice == .length {
                                        e.extentBehind = nil
                                        e.offsetBehind = 0
                                        e.lengthBehind = if case let .length(length) = e.extent { length } else { 10 }
                                    } else {
                                        e.extentBehind = choice.extent
                                        e.lengthBehind = 0
                                    }
                                    e.behindDatum = nil
                                    if choice != .face { e.behindPlane = nil }
                                    $0.kind = .extrude(e)
                                }
                            }
                        )) {
                            ForEach(ExtentChoice.allCases.filter {
                                $0 != .shape && ($0 != .face || isSecondUpToFace(extrude))
                                    && ($0 != .plane || extrude.extentBehind == .toPlane)
                            }) {
                                Text($0.title).tag($0)
                            }
                        }
                        .disabled(
                            (extrude.operation == .new && !isSecondUpToFace(extrude) && extrude.extentBehind != .toPlane)
                                || extrude.extent == .toShape
                        )
                        .help("How far it goes the other way from where it starts; Reversed swaps the two sides. Up to the shape, the second side is a length.")
                        if extrude.extentBehind == nil {
                            // Kept under the name it had as Behind the Plane, which
                            // is what a calculation or a tolerance of it is filed by.
                            number("Second Length", named: "Length Behind", extrude.lengthBehind) { v in
                                set { var e = extrude; e.lengthBehind = v; $0.kind = .extrude(e) }
                            }
                            .help("How far it also runs the other way from where it starts; Reversed swaps the two")
                        }
                        if case let .toFace(face)? = extrude.extentBehind {
                            LabeledContent("Second Side up to Face") { referenceLabel(face.title) }
                        }
                        LabeledContent(isSecondUpToFace(extrude) ? "Second Side to Another Face" : "Second Side to a Face") {
                            pickButton("secondUpTo", .face, prompt: "Click the face the second side stops at.") { changed, hit in
                                guard case var .extrude(e) = changed.kind, let face = hit.face else { return "That is not a face." }
                                e.extentBehind = .toFace(face)
                                e.lengthBehind = 0
                                changed.kind = .extrude(e)
                                changed.formulas[Feature.formulaKey("Length Behind")] = nil
                                changed.tolerances[Feature.formulaKey("Length Behind")] = nil
                                return nil
                            }
                        }
                        datumChoice(
                            "Second Side to Plane", [.plane], extrude.behindDatum,
                            none: extrude.extentBehind == .toPlane && extrude.behindPlane != nil ? "A Plane of Its Own" : "None"
                        ) { id in
                            if id != nil {
                                pending.formulas[Feature.formulaKey("Length Behind")] = .some(nil)
                                pending.tolerances[Feature.formulaKey("Length Behind")] = .some(nil)
                            }
                            set {
                                var e = extrude
                                e.behindDatum = id
                                e.behindPlane = nil
                                if id != nil {
                                    e.extentBehind = .toPlane
                                    e.lengthBehind = 0
                                } else if e.extentBehind == .toPlane {
                                    e.extentBehind = nil
                                    e.offsetBehind = 0
                                    e.lengthBehind = if case let .length(length) = e.extent { length } else { 10 }
                                }
                                $0.kind = .extrude(e)
                            }
                        }
                        .disabled(extrude.extent == .toShape)
                        if extrude.extentBehind?.isUpTo == true {
                            number("Second Offset", named: "Offset Behind", extrude.offsetBehind) { v in
                                set { var e = extrude; e.offsetBehind = v; $0.kind = .extrude(e) }
                            }
                            .help("How far beneath its face the second side ends, into the solid the face bounds; negative stops short of it")
                        }
                    }
                    Toggle("Reversed", isOn: Binding(
                        get: { extrude.isReversed },
                        set: { v in set { var e = extrude; e.isReversed = v; $0.kind = .extrude(e) } }
                    ))
                    .disabled(isUpToFace(extrude) || extrude.extent == .toPlane)
                }
                Section("Start") {
                    // Where it starts in place of its sketch's plane: a flat
                    // face picked on the canvas, or a datum plane.
                    if let face = extrude.startFace {
                        LabeledContent("Starts at Face") { referenceLabel(face.title) }
                    }
                    datumChoice(
                        "Starts at Plane", [.plane], extrude.startDatum, none: extrude.startFace == nil ? "Sketch's Plane" : "None"
                    ) { id in
                        set {
                            var e = extrude
                            e.startDatum = id
                            if id != nil { e.startFace = nil }
                            e.startPlane = nil
                            $0.kind = .extrude(e)
                        }
                    }
                    LabeledContent(extrude.startFace == nil ? "Start at a Face" : "Start at Another Face") {
                        pickButton("startAt", .face, prompt: "Click the face the extrusion starts at.") { changed, hit in
                            guard case var .extrude(e) = changed.kind, let face = hit.face else { return "That is not a face." }
                            e.startAtSketch()
                            e.startFace = face
                            changed.kind = .extrude(e)
                            return nil
                        }
                    }
                    if extrude.startFace != nil || extrude.startPlane != nil {
                        Button("Start at the Sketch's Plane") {
                            set { var e = extrude; e.startAtSketch(); $0.kind = .extrude(e) }
                        }
                    }
                    number("Start Offset", extrude.startOffset) { v in set { var e = extrude; e.startOffset = v; $0.kind = .extrude(e) } }
                        .help("How far on from where it starts the sweep begins, the way it runs; negative begins behind there")
                }
                Section("Sides") {
                    // Tapered sides go with a length, not a face; a direction of
                    // its own goes with either.
                    number("Taper", extrude.taper, unit: "°") { v in set { var e = extrude; e.taper = v; $0.kind = .extrude(e) } }
                        .help("How far the sides lean out as they leave the sketch; negative leans them in. Along a direction of its own, it is measured along that.")
                        .disabled(extrude.extent.isUpTo)
                    number("Taper Behind", extrude.taperBehind, unit: "°") { v in
                        set { var e = extrude; e.taperBehind = v; $0.kind = .extrude(e) }
                    }
                    .disabled(extrude.extent.isUpTo || extrude.isSymmetric || extrude.lengthBehind == 0)
                    datumChoice("Along Datum", [.axis, .plane], extrude.directionDatum) { id in
                        set { var e = extrude; e.directionDatum = id; if id != nil { e.direction = e.direction ?? SIMD3(0, 0, 1) }; $0.kind = .extrude(e) }
                    }
                    Toggle("Own Direction", isOn: Binding(
                        get: { extrude.direction != nil },
                        set: { on in
                            set { var e = extrude; e.direction = on ? SIMD3(0, 0, 1) : nil; e.isLengthAlongDirection = false; $0.kind = .extrude(e) }
                        }
                    ))
                    if let direction = extrude.direction {
                        vector("Direction", direction, unit: "") { v in set { var e = extrude; e.direction = v; $0.kind = .extrude(e) } }
                        Toggle("Length Along Direction", isOn: Binding(
                            get: { extrude.isLengthAlongDirection },
                            set: { v in set { var e = extrude; e.isLengthAlongDirection = v; $0.kind = .extrude(e) } }
                        ))
                        .help("Measures the length along the direction rather than square to the sketch")
                    }
                }
                if let target = extrude.target {
                    applied(extrude.operation, to: target) { v in set { var e = extrude; e.operation = v; $0.kind = .extrude(e) } }
                }
            }

        case let .sweep(sweep):
            apart {
                Section("Sweep") {
                    sketchRow("Profile", sweep.profile) { changed, id in
                        guard case var .sweep(s) = changed.kind else { return }
                        s.profile = id
                        s.regions = []
                        changed.kind = .sweep(s)
                    }
                    regionsRow(sweep.regions, of: sweep.profile) { set { var s = sweep; s.regions = []; $0.kind = .sweep(s) } }
                    sketchRow("Path", sweep.path) { changed, id in
                        guard case var .sweep(s) = changed.kind else { return }
                        s.path = id
                        changed.kind = .sweep(s)
                    }
                    number("Twist", sweep.twist, unit: "°") { v in set { var s = sweep; s.twist = v; $0.kind = .sweep(s) } }
                        .help("Degrees the profile turns about the path by its end, evenly along it. A twisted sweep's path runs smoothly, without corners.")
                    Button("Swap Profile and Path") {
                        set { var s = sweep; (s.profile, s.path) = (sweep.path, sweep.profile); $0.kind = .sweep(s) }
                    }
                }
                if let target = sweep.target {
                    applied(sweep.operation, to: target) { v in set { var s = sweep; s.operation = v; $0.kind = .sweep(s) } }
                }
            }

        case let .loft(loft):
            apart {
                // The sketches it runs through first, then how.
                Section {
                    PickedRows(
                        items: loft.sections, replace: { loftSectionReplaceButton($0) },
                        remove: { index in set { var l = loft; l.sections.remove(at: index); $0.kind = .loft(l) } },
                        canRemove: { _ in loft.sections.count > 2 }, removeHelp: "A loft runs through two sections at least"
                    ) { _, section in
                        Text(label(section))
                    } accessory: { index, _ in
                        Button("Earlier", systemImage: "arrow.up") {
                            set { var l = loft; l.sections.swapAt(index, index - 1); $0.kind = .loft(l) }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .disabled(index == 0)
                    }
                } header: {
                    PickedHeader(title: "Sections", add: loftSectionsPickButton)
                }
                Section("Loft") {
                    Toggle("Ruled", isOn: Binding(
                        get: { loft.isRuled },
                        set: { v in set { var l = loft; l.isRuled = v; $0.kind = .loft(l) } }
                    ))
                    .disabled(loft.isDevelopable)
                    Toggle("Developable", isOn: Binding(
                        get: { loft.isDevelopable },
                        set: { v in set { var l = loft; l.isDevelopable = v; if v { l.apex = nil }; $0.kind = .loft(l) } }
                    ))
                    .disabled(loft.sections.count != 2 && !loft.isDevelopable)
                    .help("Joins two convex sketches on parallel planes by straight lines, into the hull of the two, so that every side unrolls flat: for sheet that is bent into shape, or a duct")
                    Toggle("On to a Point", isOn: Binding(
                        get: { loft.apex != nil },
                        set: { v in set { var l = loft; l.apex = v ? apexGuess(loft) : nil; if v { l.isDevelopable = false }; $0.kind = .loft(l) } }
                    ))
                    .help("Runs on past the last sketch to a point, where every side meets: a cone's or a pyramid's tip")
                    if let apex = loft.apex {
                        vector("Point", named: "Apex", apex) { v in set { var l = loft; l.apex = v; $0.kind = .loft(l) } }
                    }
                }
                if let target = loft.target {
                    applied(loft.operation, to: target) { v in set { var l = loft; l.operation = v; $0.kind = .loft(l) } }
                }
            }

        case let .defeature(defeature):
            apart {
                // What is picked first, then how it is done.
                facesSection("Faces Taken Off", defeature.faces) { f in set { var d = defeature; d.faces = f; $0.kind = .defeature(d) } }
                Section("Defeature") {
                    targetRow("From", defeature.target)
                        .help("The faces are taken off, and the gap they leave closed by the faces round it, each run on until they meet.")
                }
            }

        case let .offset(offset):
            apart {
                Section("Offset") {
                    number("Distance", offset.distance) { v in set { var o = offset; o.distance = v; $0.kind = .offset(o) } }
                        .help("How far the whole solid grows all round, its convex edges rounded as it grows; negative shrinks it, rounding its concave edges")
                    targetRow("Of", offset.target)
                }
            }

        case let .thicken(thicken):
            apart {
                // What is picked first, then how it is done.
                facesSection("Thickened Faces", thicken.faces) { f in set { var t = thicken; t.faces = f; $0.kind = .thicken(t) } }
                Section("Thicken") {
                    number("Thickness", thicken.thickness) { v in set { var t = thicken; t.thickness = v; $0.kind = .thicken(t) } }
                        .help("How far the faces sweep out along their normals; negative sweeps them in. The slab is a solid of its own, beside the solid, which stays as it is.")
                    targetRow("Faces Of", thicken.target)
                }
            }

        case let .moveFaces(moveFaces):
            apart {
                // What is picked first, then how it is done.
                facesSection("Moved Faces", moveFaces.faces) { f in set { var m = moveFaces; m.faces = f; $0.kind = .moveFaces(m) } }
                Section("Move Faces") {
                    number("Distance", moveFaces.distance) { v in set { var m = moveFaces; m.distance = v; $0.kind = .moveFaces(m) } }
                        .help("How far the faces move out along their normals, the faces round them following; negative moves them in")
                }
            }

        case let .fullRound(fullRound):
            apart {
                // What is picked first, then how it is done.
                facesSection("Faces", fullRound.faces) { f in set { var r = fullRound; r.faces = f; $0.kind = .fullRound(r) } }
                if fullRound.faces.count != 3 {
                    Section("Full Round") {
                        Text("A full round takes three faces: the middle one, which the round replaces, and one either side of it.")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
            }

        case let .shell(shell):
            apart {
                // What is picked first, then how it is done.
                facesSection("Opened Faces", shell.faces) { f in set { var s = shell; s.faces = f; $0.kind = .shell(s) } }
                Section("Wall") {
                    number("Thickness", shell.thickness) { v in set { var s = shell; s.thickness = v; $0.kind = .shell(s) } }
                    Toggle("Outward", isOn: Binding(
                        get: { shell.isOutward },
                        set: { v in set { var s = shell; s.isOutward = v; $0.kind = .shell(s) } }
                    ))
                    Toggle("Rounded", isOn: Binding(
                        get: { shell.isRounded },
                        set: { v in set { var s = shell; s.isRounded = v; $0.kind = .shell(s) } }
                    ))
                    .help(shell.isOutward
                        ? "The wall is the same thickness all round: round outside each convex edge and corner, rather than mitered"
                        : "The wall is the same thickness all round: round inside each concave edge, rather than mitered")
                }
            }

        case let .surface(surface):
            apart {
                let finish = surface.finish
                let write: ((inout SurfaceFinish) -> Void) -> Void = { change in
                    set { var s = surface; change(&s.finish); $0.kind = .surface(s) }
                }
                // What is picked first, then how it is done.
                facesSection(surface.faces.isEmpty ? "Faces: All of Them" : "Finished Faces", surface.faces) { f in
                    set { var s = surface; s.faces = f; $0.kind = .surface(s) }
                }
                Section("Surface") {
                    Picker("Texture", selection: Binding(
                        get: { finish.texture }, set: { v in write { $0.texture = v } }
                    )) {
                        Text("Unspecified").tag(SurfaceFinish.Texture?.none)
                        ForEach(SurfaceFinish.Texture.allCases) { Text($0.title).tag(SurfaceFinish.Texture?.some($0)) }
                    }
                    optionalNumber("Roughness Ra", finish.roughness, unit: "µm") { v in write { $0.roughness = v } }
                    text("Scratch-Dig", finish.scratchDig, prompt: "60-40") { v in write { $0.scratchDig = v } }
                    text("Flatness", finish.flatness, prompt: "λ/10 at 633 nm") { v in write { $0.flatness = v } }
                }
                Section("Coating") {
                    Picker("Kind", selection: Binding(
                        get: { finish.coating }, set: { v in write { $0.coating = v } }
                    )) {
                        Text("None").tag(SurfaceFinish.Coating?.none)
                        ForEach(SurfaceFinish.Coating.allCases) { Text($0.title).tag(SurfaceFinish.Coating?.some($0)) }
                    }
                    if finish.coating != nil {
                        text("Wavelength", finish.wavelength, prompt: "1064 nm") { v in write { $0.wavelength = v } }
                        optionalNumber("Angle of Incidence", finish.angle, unit: "°") { v in write { $0.angle = v } }
                        text("Reflectance", finish.reflectance, prompt: "R < 0.25 %") { v in write { $0.reflectance = v } }
                    }
                    text("Specification", finish.spec, prompt: "Vendor code or standard") { v in write { $0.spec = v } }
                    text("Note", finish.note, prompt: "") { v in write { $0.note = v } }
                }
            }

        case let .thread(thread):
            apart {
                threadSections(thread)
            }

        case let .draft(draft):
            apart {
                // What is picked first, then how it is done.
                facesSection("Tilted Faces", draft.faces) { f in set { var d = draft; d.faces = f; $0.kind = .draft(d) } }
                Section("Draft") {
                    number("Angle", draft.angle, unit: "°") { v in set { var d = draft; d.angle = v; $0.kind = .draft(d) } }
                    vector("Neutral Plane Through", named: "Origin", draft.origin) { v in set { var d = draft; d.origin = v; $0.kind = .draft(d) } }
                    vector("Pull Direction", named: "Pull", draft.pull, unit: "") { v in set { var d = draft; d.pull = v; $0.kind = .draft(d) } }
                    Toggle("Parting Line", isOn: Binding(
                        get: { draft.isParted },
                        set: { v in set { var d = draft; d.isParted = v; $0.kind = .draft(d) } }
                    ))
                    .help("The neutral plane is where a two-piece mold parts: each face is split there and each piece tilted away from it, so the part narrows both ways")
                }
            }

        case let .revolve(revolve):
            apart {
                Section("Turn") {
                    sketchRow("Sketch", revolve.sketch) { changed, sketch in
                        guard case var .revolve(r) = changed.kind else { return }
                        r.sketch = sketch
                        r.regions = []
                        changed.kind = .revolve(r)
                    }
                    regionsRow(revolve.regions, of: revolve.sketch) { set { var r = revolve; r.regions = []; $0.kind = .revolve(r) } }
                    // How far: an angle, or up to the solid it works on. A face
                    // of its own to stop at is picked on the canvas.
                    Picker("Extent", selection: Binding(
                        get: { TurnChoice(revolve.upTo) },
                        set: { choice in
                            guard choice != TurnChoice(revolve.upTo) else { return }
                            set { var r = revolve; r.upTo = choice.upTo; $0.kind = .revolve(r) }
                        }
                    )) {
                        ForEach(TurnChoice.allCases.filter { $0 != .face || TurnChoice(revolve.upTo) == .face }) { Text($0.title).tag($0) }
                    }
                    .disabled(revolve.operation == .new && TurnChoice(revolve.upTo) != .face)
                    if revolve.upTo == nil {
                        number("Angle", revolve.angle, unit: "°") { v in set { var r = revolve; r.angle = v; $0.kind = .revolve(r) } }
                        number("Angle Behind", revolve.angleBehind, unit: "°") { v in set { var r = revolve; r.angleBehind = v; $0.kind = .revolve(r) } }
                            .disabled(revolve.isSymmetric)
                            .help("How far it also turns the other way, back from the sketch")
                    }
                    if case let .face(face) = revolve.upTo {
                        LabeledContent("Up to Face") {
                            if face.isPlain {
                                TextField("Up to Face", text: Binding(
                                    get: { face.name },
                                    set: { name in set { var r = revolve; r.upTo = .face(FaceReference(name)); $0.kind = .revolve(r) } }
                                ))
                                .labelsHidden()
                                .multilineTextAlignment(.trailing)
                                .font(.callout.monospaced())
                                .foregroundStyle(state?.references[face.title] == .lost ? .red : .primary)
                            } else {
                                referenceLabel(face.title)
                            }
                        }
                        Button("Use an Angle Instead") {
                            set { var r = revolve; r.upTo = nil; $0.kind = .revolve(r) }
                        }
                    }
                    // A flat face through the axis, picked on the canvas, is one
                    // to stop at.
                    if let picked = session.pickedFaces, picked.faces.count == 1, revolve.upTo != .face(picked.faces[0]) {
                        Button("Up to \(picked.faces[0].title)") {
                            set { var r = revolve; r.upTo = .face(picked.faces[0]); $0.kind = .revolve(r) }
                        }
                    }
                    Toggle("Symmetric", isOn: Binding(
                        get: { revolve.isSymmetric },
                        set: { v in set { var r = revolve; r.isSymmetric = v; $0.kind = .revolve(r) } }
                    ))
                    .disabled(revolve.upTo != nil)
                    Toggle("Reversed", isOn: Binding(
                        get: { revolve.isReversed },
                        set: { v in set { var r = revolve; r.isReversed = v; $0.kind = .revolve(r) } }
                    ))
                }
                Section("Axis") {
                    axisRows(revolve.axis) { axis in set { var r = revolve; r.axis = axis; $0.kind = .revolve(r) } }
                }
                if let target = revolve.target {
                    applied(revolve.operation, to: target) { v in set { var r = revolve; r.operation = v; $0.kind = .revolve(r) } }
                }
            }

        case let .helix(helix):
            apart {
                Section("Helix") {
                    sketchRow("Sketch", helix.sketch) { changed, sketch in
                        guard case var .helix(h) = changed.kind else { return }
                        h.sketch = sketch
                        h.regions = []
                        changed.kind = .helix(h)
                    }
                    regionsRow(helix.regions, of: helix.sketch) { set { var h = helix; h.regions = []; $0.kind = .helix(h) } }
                    number("Pitch", helix.pitch) { v in set { var h = helix; h.pitch = v; $0.kind = .helix(h) } }
                    number("Turns", helix.turns, unit: "") { v in set { var h = helix; h.turns = v; $0.kind = .helix(h) } }
                    // Its height is so many turns of the pitch: typed, it sets
                    // the turns.
                    number("Height", helix.height) { v in
                        guard helix.pitch > 0 else { return }
                        set { var h = helix; h.turns = v / helix.pitch; $0.kind = .helix(h) }
                    }
                    .help("How far it rises in all: so many turns of the pitch")
                    number("Growth per Turn", helix.growth) { v in set { var h = helix; h.growth = v; $0.kind = .helix(h) } }
                        .help("How far the profile moves out from the axis each turn, in where negative: a conical spring's coil, or with no pitch a flat spiral")
                    Toggle("Left-Handed", isOn: Binding(
                        get: { helix.isLeftHanded },
                        set: { v in set { var h = helix; h.isLeftHanded = v; $0.kind = .helix(h) } }
                    ))
                    Toggle("Reversed", isOn: Binding(
                        get: { helix.isReversed },
                        set: { v in set { var h = helix; h.isReversed = v; $0.kind = .helix(h) } }
                    ))
                }
                Section("Axis") {
                    axisRows(helix.axis) { axis in set { var h = helix; h.axis = axis; $0.kind = .helix(h) } }
                }
                if let target = helix.target {
                    applied(helix.operation, to: target) { v in set { var h = helix; h.operation = v; $0.kind = .helix(h) } }
                }
            }

        case let .hole(hole):
            apart {
                let recipe = HoleRecipe(hole: hole)
                // The hole made again from its recipe changed, and the hole
                // changed.
                let remade: (@escaping (inout HoleRecipe) -> Void) -> Void = { change in
                    set { var h = hole; recipe.changed(change).apply(to: &h); $0.kind = .hole(h) }
                }
                let changed: (@escaping (inout Feature.Hole) -> Void) -> Void = { change in
                    set { var h = hole; change(&h); $0.kind = .hole(h) }
                }
                // The sketch whose points it is drilled at first, as what any
                // feature is picked from is. Then grouped as FreeCAD's Hole
                // panel is: what it is for and how deep, what is at its mouth,
                // its point, and the rest.
                Section("At") {
                    sketchRow("Sketch", hole.sketch) { changed, sketch in
                        guard case var .hole(h) = changed.kind else { return }
                        h.sketch = sketch
                        changed.kind = .hole(h)
                    }
                    Picker("Starts", selection: Binding(
                        get: { hole.startsAtEntry }, set: { v in changed { $0.startsAtEntry = v } }
                    )) {
                        Text("At Sketch").tag(false)
                        Text("At Body").tag(true)
                    }
                    .help("Where its depth and its counterbore or countersink are measured from: its sketch, or where it goes into this body")
                }
                holeSeriesSection(hole)
                Section("Threading and Size") {
                    Picker("For", selection: Binding(get: { recipe.use }, set: { v in remade { $0.make(for: v) } })) {
                        ForEach(HoleUse.allCases) { Text($0.title).tag($0) }
                    }
                    .help("A screw's hole is sized by its thread; a pin's, an insert's, a shoulder's or a ring's by what goes into it")
                    if let takes = hole.takes, let (standard, row) = takes.resolved {
                        Picker("Standard", selection: Binding(get: { standard.id }, set: { v in remade { $0.take(standard: v) } })) {
                            ForEach(recipe.use.standards, id: \.id) { Text("\($0.code) \($0.title)").tag($0.id) }
                            Divider()
                            Text(HoleStandard.custom.title).tag(HoleStandard.custom.id)
                        }
                        Picker("Size", selection: Binding(get: { row.name }, set: { v in remade { $0.takes?.size = v } })) {
                            ForEach(standard.sizes) { Text($0.name).tag($0.name) }
                        }
                    } else {
                        Picker("Standard", selection: Binding(get: { recipe.standard }, set: { v in remade { $0.standard = v } })) {
                            HoleStandardChoices()
                        }
                        .help("Whose sizes it is cut to; Custom keeps it as it is, without a thread, and lets every size be typed")
                    }
                    if recipe.takes == nil, !recipe.isCustom {
                        Picker("Fit", selection: Binding(get: { recipe.fit }, set: { v in remade { $0.fit = v } })) {
                            ForEach(HoleFit.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        if recipe.fit == .tapped {
                            Toggle("Threaded", isOn: Binding(get: { hole.thread != nil }, set: { v in remade { $0.cosmeticThread = v } }))
                                .help("Say the thread, which a drawing calls out and draws with thin lines; off, it is a custom hole at its tap drill")
                        }
                    }
                    if let thread = hole.thread {
                        Toggle("Modeled Thread", isOn: Binding(
                            get: { thread.isModeled }, set: { v in changed { $0.thread?.isModeled = v } }
                        ))
                        .disabled(!thread.isModeled && (hole.taper != 0 || thread.standard == nil))
                        .help(hole.taper != 0
                            ? "A tapered hole's thread is not cut: take off its taper first"
                            : "Cuts the thread's groove into the bore, out to its major diameter; slower to build than a cosmetic one. A drawing still shows it with thin lines.")
                        if thread.isModeled, hole.taper != 0 {
                            Label("Not cut: a tapered hole's thread is only said", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                                .font(.callout)
                        }
                        Picker("Direction", selection: Binding(
                            get: { thread.isLeftHanded }, set: { v in changed { $0.thread?.isLeftHanded = v } }
                        )) {
                            Text("Right Hand").tag(false)
                            Text("Left Hand").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                    if recipe.takes == nil, !recipe.isCustom {
                        Picker("Size", selection: Binding(get: { recipe.size }, set: { v in remade { $0.size = v } })) {
                            ForEach(recipe.standard.sizes, id: \.name) { size in
                                Text(size.name.replacingOccurrences(of: "x", with: "×")).tag(size.name)
                            }
                        }
                        // ISO 273's three series, ASME B18.2.8's three fits.
                        if recipe.fit == .clearance {
                            Picker("Clearance", selection: Binding(get: { recipe.clearanceClass }, set: { v in remade { $0.clearanceClass = v } })) {
                                ForEach(ClearanceClass.allCases) { Text($0.title(inch: recipe.standard.isInch)).tag($0) }
                            }
                            .help(recipe.standard.isInch
                                ? "How much room the hole leaves its screw: ASME B18.2.8's close, normal and loose fits"
                                : "How much room the hole leaves its screw: ISO 273's fine, medium and coarse series")
                        }
                    }
                    if let thread = hole.thread {
                        text("Class", thread.tolerance.isEmpty ? nil : thread.tolerance, prompt: thread.standard?.nutClass ?? "6H") { v in
                            changed { $0.thread?.tolerance = v ?? "" }
                        }
                        .help("The thread's tolerance class, which the drawing's callout ends with: 6H for an ISO metric nut thread, 2B for a Unified one. Empty says none.")
                        LabeledContent("Thread", value: thread.designation)
                    }
                    if let drill = recipe.drillName {
                        LabeledContent("Drill", value: "\(drill) (⌀\(Inches.decimal(recipe.diameter, places: 4)) in)")
                    }
                    number("Diameter", hole.diameter) { v in
                        // A depth said to the tip keeps its tip where it was.
                        changed { h in
                            let said = h.saidDepth
                            h.diameter = v
                            if h.isDepthToTip, let said { h.depth = said - h.pointLength }
                        }
                    }
                    Picker("Depth", selection: Binding(
                        get: { hole.depth == nil },
                        set: { through in
                            guard through != (hole.depth == nil) else { return }
                            changed { h in
                                h.depth = through ? nil : recipe.usualDepth
                                // A thread right through a hole that is: the
                                // usual choice there, which Thread Depth can
                                // still shorten.
                                if through, h.thread != nil {
                                    h.thread?.depth = nil
                                    h.thread?.isTapped = false
                                }
                            }
                        }
                    )) {
                        Text("Dimension").tag(false)
                        Text("Through All").tag(true)
                    }
                    if let said = hole.saidDepth {
                        number("Length", named: "Depth", said) { v in
                            changed { h in h.depth = h.isDepthToTip ? v - h.pointLength : v }
                        }
                        .help(hole.isDepthToTip && hole.point != nil
                            ? "How deep it goes, to the tip of its drill's point"
                            : "How deep its side goes, to where its drill's point begins")
                    }
                    if let thread = hole.thread {
                        threadDepthRows(hole, thread, changed)
                    }
                }
                Section("Hole Cut") {
                    Picker("Type", selection: Binding(
                        get: { HoleMouthKind(hole.mouth) },
                        set: { kind in
                            guard kind != HoleMouthKind(hole.mouth) else { return }
                            // The standard's sizes for its screw, or in
                            // proportion to a drill.
                            var made = hole
                            recipe.changed { $0.mouth = kind }.apply(to: &made)
                            changed { $0.mouth = made.mouth }
                        }
                    )) {
                        ForEach(HoleMouthKind.allCases) { Text($0 == .plain ? "None" : $0.title).tag($0) }
                    }
                    // A custom hole has no standard to go back to.
                    if hole.mouth != .plain, !recipe.isCustom {
                        let isCustom = recipe.mouthDiameter != nil || recipe.mouthDepth != nil || recipe.mouthAngle != nil
                        LabeledContent("Sizes") {
                            if isCustom {
                                Button("Make Standard") {
                                    var standard = recipe
                                    (standard.mouthDiameter, standard.mouthDepth, standard.mouthAngle) = (nil, nil, nil)
                                    var made = hole
                                    standard.apply(to: &made)
                                    changed { $0.mouth = made.mouth }
                                }
                                .help("Put back the sizes the standard gives its screw")
                            } else {
                                Text("Standard")
                                    .foregroundStyle(.secondary)
                                    .help("The sizes its screw's standard gives it, until one is changed here")
                            }
                        }
                    }
                    switch hole.mouth {
                    case .plain:
                        EmptyView()
                    case let .counterbore(diameter, depth):
                        number("Diameter", named: "Counterbore Diameter", diameter) { v in changed { $0.mouth = .counterbore(diameter: v, depth: depth) } }
                        number("Depth", named: "Counterbore Depth", depth) { v in changed { $0.mouth = .counterbore(diameter: diameter, depth: v) } }
                    case let .countersink(diameter, angle):
                        number("Diameter", named: "Countersink Diameter", diameter) { v in changed { $0.mouth = .countersink(diameter: v, angle: angle) } }
                        number("Countersink Angle", angle, unit: "°") { v in changed { $0.mouth = .countersink(diameter: diameter, angle: v) } }
                    case let .counterdrill(diameter, depth, angle):
                        number("Diameter", named: "Counterbore Diameter", diameter) { v in
                            changed { $0.mouth = .counterdrill(diameter: v, depth: depth, angle: angle) }
                        }
                        number("Depth", named: "Counterbore Depth", depth) { v in
                            changed { $0.mouth = .counterdrill(diameter: diameter, depth: v, angle: angle) }
                        }
                        number("Countersink Angle", angle, unit: "°") { v in
                            changed { $0.mouth = .counterdrill(diameter: diameter, depth: depth, angle: v) }
                        }
                    }
                }
                // Right through, it has no point.
                if hole.depth != nil {
                    Section("Drill Point") {
                        Picker("Type", selection: Binding(
                            get: { hole.point != nil },
                            set: { angled in
                                guard angled != (hole.point != nil) else { return }
                                changed { h in
                                    // Its depth as said stays as it was.
                                    let said = h.saidDepth
                                    h.point = angled ? 118 : nil
                                    if !angled, h.isDepthToTip { h.depth = said; h.isDepthToTip = false }
                                }
                            }
                        )) {
                            Text("Flat").tag(false)
                            Text("Angled").tag(true)
                        }
                        .pickerStyle(.segmented)
                        if let point = hole.point {
                            number("Angle", named: "Point", point, unit: "°") { v in
                                changed { h in
                                    let said = h.saidDepth
                                    h.point = v
                                    if h.isDepthToTip, let said { h.depth = said - h.pointLength }
                                }
                            }
                            Toggle("Depth to Tip", isOn: Binding(
                                get: { hole.isDepthToTip },
                                set: { v in
                                    // The depth as said stays the number it
                                    // was, as FreeCAD's does: the hole moves.
                                    changed { h in
                                        guard let said = h.saidDepth else { return }
                                        h.isDepthToTip = v
                                        h.depth = v ? said - h.pointLength : said
                                    }
                                }
                            ))
                            .disabled(!hole.isDepthToTip && (hole.depth ?? 0) <= hole.pointLength)
                            .help("Say its depth to the tip of the drill's point rather than to where the point begins, as FreeCAD's \"Take into account for depth\" does")
                        }
                    }
                }
                Section("Misc") {
                    Toggle("Tapered", isOn: Binding(
                        get: { hole.taper != 0 }, set: { v in changed { $0.taper = v ? 1 : 0 } }
                    ))
                    .help("Its side leans in as it goes deeper")
                    if hole.taper != 0 {
                        number("Angle", named: "Taper", hole.taper, unit: "°") { v in changed { $0.taper = v } }
                            .help("How far its side leans in from square as it goes deeper")
                    }
                    Toggle("Reversed", isOn: Binding(get: { hole.isReversed }, set: { v in changed { $0.isReversed = v } }))
                        .help("Drilled out of the sketch's face rather than into it")
                }
                fastenersSection
            }

        case let .boolean(boolean):
            apart {
                // The solids picked first, then what is done with them.
                Section("Solids") {
                    targetRow("Base", boolean.target)
                    LabeledContent("Tools") { toolsPickButton }
                    ForEach(Array(boolean.tools.enumerated()), id: \.element) { index, tool in
                        HStack(spacing: 6) {
                            solidRow("Tool", tool, slot: "tool.\(index)") { changed, solid in
                                guard case var .boolean(b) = changed.kind, index < b.tools.count else { return }
                                b.tools[index] = solid
                                changed.kind = .boolean(b)
                            }
                            if boolean.tools.count > 1 {
                                Button("Make Base", systemImage: "arrow.up.arrow.down") { swapBase(with: tool) }
                                    .labelStyle(.iconOnly)
                                    .buttonStyle(.borderless)
                                    .disabled(contents.feature(tool)?.whyNotBase != nil)
                                    .help(contents.feature(tool)?.whyNotBase ?? "Make it the base, and the base a tool in its place")
                            }
                            Button("Remove", systemImage: "minus.circle") {
                                set { var b = boolean; b.tools.remove(at: index); $0.kind = .boolean(b) }
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .disabled(boolean.tools.count <= 1)
                            .help("Take it off the tools; a boolean keeps one at least")
                        }
                    }
                    if boolean.tools.count == 1, let tool = boolean.tools.first {
                        let refusal = contents.feature(tool)?.whyNotBase
                        Button("Swap Base and Tool", systemImage: "arrow.up.arrow.down") { swapBase(with: tool) }
                            .disabled(refusal != nil)
                            .help(refusal ?? "Work on \(label(tool)), with \(label(boolean.target)) as the tool")
                        if let refusal {
                            Text(refusal).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
                Section("Boolean") {
                    Picker("Operation", selection: Binding(
                        get: { boolean.operation },
                        set: { v in set { var b = boolean; b.operation = v; $0.kind = .boolean(b) } }
                    )) {
                        ForEach(BooleanOperation.allCases) { Text($0.title).tag($0) }
                    }
                }
            }

        case let .fillet(blend):
            apart {
                blendSection(blend, size: "Radius") { b in set { $0.kind = .fillet(b) } }
            }
        case let .chamfer(blend):
            apart {
                blendSection(blend, size: "Distance") { b in set { $0.kind = .chamfer(b) } }
                Section("Bevel") {
                    Picker("Bevel", selection: Binding(
                        get: { BevelChoice(blend) },
                        set: { choice in
                            guard choice != BevelChoice(blend) else { return }
                            var b = blend
                            b.secondSize = choice == .distances ? blend.size : nil
                            b.angle = choice == .angle ? 45 : nil
                            set { $0.kind = .chamfer(b) }
                        }
                    )) {
                        ForEach(BevelChoice.allCases) { Text($0.title).tag($0) }
                    }
                    if let angle = blend.angle {
                        number("Angle", angle, unit: "°") { v in var b = blend; b.angle = v; set { $0.kind = .chamfer(b) } }
                    } else if let second = blend.secondSize {
                        number("Second Distance", named: "Second Length", second) { v in var b = blend; b.secondSize = v; set { $0.kind = .chamfer(b) } }
                    }
                }
            }

        case let .move(move):
            apart {
                Section("Solid") { targetRow("Moves", move.target) }
                motion(move.motion) { motion in set { var m = move; m.motion = motion; $0.kind = .move(m) } }
            }

        case let .binder(binder):
            apart {
                Section("Binder") {
                    solidRow("Refers To", binder.source) { changed, solid in
                        guard case var .binder(b) = changed.kind else { return }
                        b.source = solid
                        changed.kind = .binder(b)
                    }
                        .help("What another feature made, brought here and placed. It follows that feature and uses none of it up.")
                }
                motion(binder.motion) { motion in set { var b = binder; b.motion = motion; $0.kind = .binder(b) } }
            }

        case let .mirror(mirror):
            apart {
                Section("Mirror Plane") {
                    targetRow("Mirrors", mirror.target)
                    datumChoice("Plane", [.plane], mirror.planeDatum) { id in set { var m = mirror; m.planeDatum = id; $0.kind = .mirror(m) } }
                    vector("Through", named: "Origin", mirror.origin) { v in set { var m = mirror; m.origin = v; $0.kind = .mirror(m) } }
                    vector("Normal", mirror.normal, unit: "") { v in set { var m = mirror; m.normal = v; $0.kind = .mirror(m) } }
                }
            }

        case let .mirrored(mirrored):
            apart {
                Section("Mirror Plane") {
                    repeatsRow(mirrored.sources, whole: mirrored.isWholeSolid) {
                        set { var m = mirrored; m.sources = []; m.isWholeSolid = true; $0.kind = .mirrored(m) }
                    }
                    datumChoice("Plane", [.plane], mirrored.planeDatum) { id in set { var m = mirrored; m.planeDatum = id; $0.kind = .mirrored(m) } }
                    vector("Through", named: "Origin", mirrored.origin) { v in set { var m = mirrored; m.origin = v; $0.kind = .mirrored(m) } }
                    vector("Normal", mirrored.normal, unit: "") { v in set { var m = mirrored; m.normal = v; $0.kind = .mirrored(m) } }
                }
            }

        case let .linearPattern(pattern):
            apart {
                Section("Linear Pattern") {
                    repeatsRow(pattern.sources, whole: pattern.isWholeSolid) {
                        set { var p = pattern; p.sources = []; p.isWholeSolid = true; $0.kind = .linearPattern(p) }
                    }
                    number("Count", named: "Instances", Double(pattern.first.count), unit: "") { v in
                        set { var p = pattern; p.first.count = max(Int(v.rounded()), 1); $0.kind = .linearPattern(p) }
                    }
                    datumChoice("Along Datum", [.axis, .plane], pattern.first.directionDatum) { id in
                        set { var p = pattern; p.first.directionDatum = id; $0.kind = .linearPattern(p) }
                    }
                    vector("Direction", named: "Axis", pattern.first.direction, unit: "") { v in
                        set { var p = pattern; p.first.direction = v; $0.kind = .linearPattern(p) }
                    }
                    number("Spacing", named: "Spacing", pattern.first.spacing) { v in
                        set { var p = pattern; p.first.spacing = v; $0.kind = .linearPattern(p) }
                    }
                    .help(pattern.first.spacings == nil ? "How far each copy is from the one before" : "The gap after those Uneven Spacings gives")
                    spacingsRow("Uneven Spacings", pattern.first.spacings, unit: "mm") { v in
                        set { var p = pattern; p.first.spacings = v; $0.kind = .linearPattern(p) }
                    }
                }
                Section("Second Direction") {
                    Toggle("Second Direction", isOn: Binding(
                        get: { pattern.second != nil },
                        set: { on in
                            set {
                                var p = pattern
                                p.second = on ? Self.secondRun(after: pattern.first) : nil
                                $0.kind = .linearPattern(p)
                            }
                        }
                    ))
                    .help("Repeats each row again along another direction, into a grid")
                    if let second = pattern.second {
                        number("Count", named: "Instances 2", Double(second.count), unit: "") { v in
                            set { var p = pattern; p.second?.count = max(Int(v.rounded()), 1); $0.kind = .linearPattern(p) }
                        }
                        datumChoice("Along Datum", [.axis, .plane], second.directionDatum) { id in
                            set { var p = pattern; p.second?.directionDatum = id; $0.kind = .linearPattern(p) }
                        }
                        vector("Direction", named: "Axis 2", second.direction, unit: "") { v in
                            set { var p = pattern; p.second?.direction = v; $0.kind = .linearPattern(p) }
                        }
                        number("Spacing", named: "Spacing 2", second.spacing) { v in
                            set { var p = pattern; p.second?.spacing = v; $0.kind = .linearPattern(p) }
                        }
                        spacingsRow("Uneven Spacings", second.spacings, unit: "mm") { v in
                            set { var p = pattern; p.second?.spacings = v; $0.kind = .linearPattern(p) }
                        }
                    }
                }
            }

        case let .polarPattern(pattern):
            apart {
                Section("Circular Pattern") {
                    repeatsRow(pattern.sources, whole: pattern.isWholeSolid) {
                        set { var p = pattern; p.sources = []; p.isWholeSolid = true; $0.kind = .polarPattern(p) }
                    }
                    number("Count", named: "Instances", Double(pattern.count), unit: "") { v in
                        set { var p = pattern; p.count = max(Int(v.rounded()), 1); $0.kind = .polarPattern(p) }
                    }
                    number("Angle", pattern.angle, unit: "°") { v in
                        set { var p = pattern; p.angle = v; $0.kind = .polarPattern(p) }
                    }
                    .help(pattern.angles == nil
                        ? "Degrees the copies are spread over: a whole turn is shared out among them, less has a copy at each end"
                        : "Degrees the copies are spread over, for any that Uneven Angles does not reach")
                    spacingsRow("Uneven Angles", pattern.angles, unit: "°") { v in
                        set { var p = pattern; p.angles = v; $0.kind = .polarPattern(p) }
                    }
                    polarAxisRows(pattern)
                }
            }

        case let .scaledPattern(pattern):
            apart {
                Section("Scaled Pattern") {
                    repeatsRow(pattern.sources, whole: pattern.isWholeSolid) {
                        set { var p = pattern; p.sources = []; p.isWholeSolid = true; $0.kind = .scaledPattern(p) }
                    }
                    .help("Each copy is larger than the last, about its own center of mass. Of a pattern, its copies are made larger in runs, one size to a run.")
                    number("Count", named: "Instances", Double(pattern.count), unit: "") { v in
                        set { var p = pattern; p.count = max(Int(v.rounded()), 1); $0.kind = .scaledPattern(p) }
                    }
                    number("Factor", pattern.factor, unit: "×") { v in
                        set { var p = pattern; p.factor = max(v, 0.001); $0.kind = .scaledPattern(p) }
                    }
                }
            }

        case let .sheet(sheet):
            apart {
                Section("Sheet") {
                    number("Thickness", sheet.thickness) { v in set { var s = sheet; s.thickness = v; $0.kind = .sheet(s) } }
                    Toggle("Symmetric", isOn: Binding(
                        get: { sheet.isSymmetric },
                        set: { v in set { var s = sheet; s.isSymmetric = v; $0.kind = .sheet(s) } }
                    ))
                    Toggle("Reversed", isOn: Binding(
                        get: { sheet.isReversed },
                        set: { v in set { var s = sheet; s.isReversed = v; $0.kind = .sheet(s) } }
                    ))
                    sketchRow("Outline", sheet.sketch) { changed, sketch in
                        guard case var .sheet(made) = changed.kind else { return }
                        made.sketch = sketch
                        changed.kind = .sheet(made)
                    }
                }
            }

        case let .bend(bend):
            apart {
                let write: (@escaping (inout Feature.Bend) -> Void) -> Void = { change in
                    set { var b = bend; change(&b); $0.kind = .bend(b) }
                }
                Section("Bend") {
                    number("Angle", bend.angle, unit: "°") { v in write { $0.angle = v } }
                    number("Radius", bend.radius) { v in write { $0.radius = v } }
                    number("Length", bend.length) { v in write { $0.length = v } }
                    Picker("Length To", selection: Binding(
                        get: { bend.lengthTo }, set: { v in write { $0.lengthTo = v } }
                    )) {
                        ForEach(Feature.Bend.LengthTo.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Position", selection: Binding(
                        get: { bend.position }, set: { v in write { $0.position = v } }
                    )) {
                        ForEach(Feature.Bend.Position.allCases) { Text($0.title).tag($0) }
                    }
                    if bend.position == .offset {
                        number("Offset", bend.offset) { v in write { $0.offset = v } }
                    }
                    LabeledContent("Along") {
                        HStack(spacing: 6) {
                            referenceLabel(bend.edge.title)
                            pickButton("edge", .edge, prompt: "Click the edge of the sheet to bend along.") { changed, hit in
                                guard case var .bend(b) = changed.kind, let edge = hit.edge else { return "That is not an edge." }
                                guard isOnSolid(b.target, hit.solid) else { return "That edge is on another solid." }
                                if (edge.a.names + edge.b.names).contains(where: { $0.hasPrefix(changed.name + ".") }) {
                                    return "That edge is one the bend itself makes."
                                }
                                b.edge = edge
                                changed.kind = .bend(b)
                                return nil
                            }
                        }
                    }
                    if let picked = session.pickedEdges, picked.target == bend.target || picked.target == feature.id,
                       picked.edges.count == 1, picked.edges[0] != bend.edge,
                       !(picked.edges[0].a.names + picked.edges[0].b.names).contains(where: { $0.hasPrefix(feature.name + ".") }) {
                        Button("Bend Along the Picked Edge") { write { $0.edge = picked.edges[0] } }
                            .help("Bends the sheet along the edge picked on the canvas in place of this one")
                    }
                }
                Section("Width") {
                    number("Gap at Start", bend.gapStart) { v in write { $0.gapStart = v } }
                    number("Gap at End", bend.gapEnd) { v in write { $0.gapEnd = v } }
                    number("Extend at Start", bend.extendStart) { v in write { $0.extendStart = v } }
                    number("Extend at End", bend.extendEnd) { v in write { $0.extendEnd = v } }
                    number("Miter at Start", bend.miterStart, unit: "°") { v in write { $0.miterStart = min(max(v, -80), 80) } }
                    number("Miter at End", bend.miterEnd, unit: "°") { v in write { $0.miterEnd = min(max(v, -80), 80) } }
                }
                Section("Relief") {
                    Picker("Shape", selection: Binding(
                        get: { bend.reliefShape }, set: { v in write { $0.reliefShape = v } }
                    )) {
                        ForEach(Feature.Bend.ReliefShape.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("By Thickness", isOn: Binding(
                        get: { bend.reliefFactor != nil },
                        set: { v in write { $0.reliefFactor = v ? 0.7 : nil } }
                    ))
                    if let factor = bend.reliefFactor {
                        number("Relief Factor", factor, unit: "") { v in write { $0.reliefFactor = max(v, 0) } }
                    } else {
                        number("Relief Width", bend.reliefWidth) { v in write { $0.reliefWidth = max(v, 0) } }
                        number("Relief Depth", bend.reliefDepth) { v in write { $0.reliefDepth = max(v, 0) } }
                    }
                    number("Least Gap for Relief", named: "Relief Least Gap", bend.reliefLeastGap) { v in write { $0.reliefLeastGap = v } }
                }
            }

        case let .unfold(unfold):
            apart {
                Section("Unfold") {
                    number("K-Factor", unfold.kFactor, unit: "") { v in
                        set { var u = unfold; u.kFactor = min(max(v, 0), 1); $0.kind = .unfold(u) }
                    }
                    LabeledContent("From") {
                        HStack(spacing: 6) {
                            referenceLabel(unfold.face.title)
                            pickButton("face", .face, prompt: "Click the face of the sheet that stays where it is.") { changed, hit in
                                guard case var .unfold(u) = changed.kind, let face = hit.face else { return "That is not a face." }
                                if face.names.contains(where: { $0.hasPrefix(changed.name + ".") }) {
                                    return "That face is one the unfolding itself makes."
                                }
                                u.face = face
                                changed.kind = .unfold(u)
                                return nil
                            }
                        }
                    }
                    if let picked = session.pickedFaces, picked.faces.count == 1, picked.faces[0] != unfold.face,
                       !picked.faces[0].names.contains(where: { $0.hasPrefix(feature.name + ".") }) {
                        Button("Unfold From the Picked Face") {
                            set { var u = unfold; u.face = picked.faces[0]; $0.kind = .unfold(u) }
                        }
                        .help("Keeps the face picked on the canvas where it is, and lays the rest of its sheet flat from it")
                    }
                }
            }

        case let .step(step):
            apart {
                Section("Source") {
                    LabeledContent("STEP", value: ByteCountFormatter.string(fromByteCount: Int64(step.text.utf8.count), countStyle: .file))
                    if let piece = step.piece {
                        LabeledContent("Piece", value: piece)
                    }
                }
            }

        case let .mesh(mesh):
            apart {
                Section("Source") {
                    LabeledContent(mesh.format.title, value: ByteCountFormatter.string(fromByteCount: Int64(mesh.data.count), countStyle: .file))
                    // What one of the file's numbers is: a file of triangles
                    // seldom says, and the document's unit is only a guess.
                    Picker("Unit", selection: Binding(
                        get: { mesh.unit },
                        set: { v in set { var m = mesh; m.unit = v; $0.kind = .mesh(m) } }
                    )) {
                        Text(mesh.format == .threeMF ? "The File's Own" : "Millimeters").tag(LengthUnit?.none)
                        ForEach(LengthUnit.allCases.filter { mesh.format == .threeMF || $0 != .millimeter }) { unit in
                            Text(unit.title).tag(LengthUnit?.some(unit))
                        }
                    }
                    .help("How long one of the file's units is. An STL or an OBJ does not say.")
                }
            }
        }
    }

    /// What a Mirrored or a pattern repeats, said.
    private func repeats(_ sources: [UUID], whole: Bool) -> String {
        whole ? "The whole solid" : sources.map(label).joined(separator: ", ")
    }

    /// Where a loft's point goes first: past its last sketch by as far as
    /// that is from the one before, along the line between their middles.
    private func apexGuess(_ loft: Feature.Loft) -> SIMD3<Double> {
        func middle(_ id: UUID) -> SIMD3<Double>? {
            guard let found = contents.feature(id), case let .sketch(sketch) = found.kind else { return nil }
            let plane = session.state(of: id)?.plane ?? sketch.plane
            let points = sketch.geometry.filter { !$0.isConstruction }.flatMap { $0.kind == .circle ? [$0.center] : [$0.start, $0.end] }
            guard !points.isEmpty else { return plane.position }
            let sum = points.reduce(SIMD2<Double>.zero, +) / Double(points.count)
            return plane.place(SIMD3(sum.x, sum.y, 0))
        }
        guard let last = loft.sections.last.flatMap(middle) else { return .zero }
        guard loft.sections.count >= 2, let before = middle(loft.sections[loft.sections.count - 2]) else {
            return last + SIMD3(0, 0, 10)
        }
        let step = last - before
        return simd_length(step) > 1e-9 ? last + step : last + SIMD3(0, 0, 10)
    }

    /// `content`, made in a function of its own, with nothing of its type
    /// or its size left for whoever shows it to make room for.
    private func apart(@ViewBuilder _ content: () -> some View) -> AnyView { AnyView(content()) }

    /// What a mirror or a pattern repeats, and a button to repeat the
    /// whole solid in place of its features. Back from the whole solid to
    /// features is a new pattern of them: there is nothing to go back to.
    @ViewBuilder
    private func repeatsRow(_ sources: [UUID], whole: Bool, makeWhole: @escaping () -> Void) -> some View {
        // A pattern of bodies repeats what it names: a body, an instance,
        // a part or another pattern of bodies.
        if let body = feature.repeatedBody {
            LabeledContent("Repeats", value: contents.body(containing: body)?.label ?? label(body))
        } else {
            LabeledContent("Repeats", value: repeats(sources, whole: whole))
        }
        if !whole {
            Button("Repeat the Whole Solid", action: makeWhole)
                .help("Repeats all of the solid it is on, as it stands here, rather than only these features. FreeCAD's Whole Shape.")
        }
    }

    /// A pattern's gaps, each in turn, where they are not all the same; the
    /// single spacing is the one after the last. Empty is all the same.
    private func spacingsRow(
        _ title: String, _ values: [Double]?, unit: String, _ write: @escaping ([Double]?) -> Void
    ) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                NumberListField(title: title, values: values ?? [], scale: unit == "mm" ? lengthUnit.millimeters : 1, isMeasure: true, commit: { write($0.isEmpty ? nil : $0) })
                UnitText(unit).foregroundStyle(.secondary)
            }
        }
        .help("The gap from each copy to the next, in turn, with commas between: 5, 20, 10. Copies past the end of the list take the single spacing. Empty spaces them all evenly.")
    }

    /// A second run for a linear pattern: square to the first, as far apart
    /// and of two.
    static func secondRun(after first: Feature.LinearPattern.Run) -> Feature.LinearPattern.Run {
        let along = simd_length(first.direction) > 1e-12 ? simd_normalize(first.direction) : SIMD3<Double>(1, 0, 0)
        // The world axis least along the first, made square to it.
        let axes = [SIMD3<Double>(1, 0, 0), SIMD3<Double>(0, 1, 0), SIMD3<Double>(0, 0, 1)]
        let pick = axes.min { abs(simd_dot($0, along)) < abs(simd_dot($1, along)) } ?? SIMD3(0, 1, 0)
        let square = simd_normalize(pick - simd_dot(pick, along) * along)
        return Feature.LinearPattern.Run(direction: square, spacing: first.spacing, count: 2)
    }

    @ViewBuilder
    private func blendSection(
        _ blend: Feature.Blend, size: String, _ write: @escaping (Feature.Blend) -> Void
    ) -> some View {
        let isFillet = size == "Radius"
        // What its numbers are named: a chamfer's distances are `length`,
        // `endLength`, as its statement writes them.
        let word = isFillet ? "Radius" : "Length"
        let form = BlendForm(blend)
        // The edges picked first, then how they are rounded or beveled.
        Section {
            // A face taken whole: every edge round it, as it then stands.
            PickedRows(
                items: blend.faces, replace: { blendFaceReplaceButton($0) },
                remove: { index in
                    var b = blend
                    b.faces.remove(at: index)
                    write(b)
                }
            ) { _, face in
                HStack {
                    referenceLabel(face.title)
                    Text("every edge").font(.callout).foregroundStyle(.secondary)
                }
                .help("Every edge round \(face.title), however many it has when this is built")
            }
            PickedRows(
                items: blend.edges, replace: { blendEdgeReplaceButton($0) },
                remove: { index in
                    var b = blend
                    b.edges.remove(at: index)
                    if b.sizes != nil, index < b.sizes!.count { b.sizes!.remove(at: index) }
                    if b.edges.count != 1 { b.endSize = nil; b.endSecondSize = nil }
                    write(b)
                }
            ) { _, edge in
                referenceLabel(edge.title)
            } accessory: { index, _ in
                if let sizes = blend.sizes, index < sizes.count {
                    field(size, named: "\(word) \(index + 1)", sizes[index], unit: "mm", width: 70) { v in
                        guard let v else { return }
                        var b = blend; b.sizes?[index] = v; write(b)
                    }
                }
            }
            let added = pickedEdges(for: blend).filter { !blend.edges.contains($0) }
            if !added.isEmpty {
                Button(added.count == 1 ? "Add the Picked Edge" : "Add the \(added.count) Picked Edges") {
                    var b = blend
                    b.edges += added
                    b.sizes = b.sizes.map { $0 + Array(repeating: blend.size, count: added.count) }
                    // A size that runs along an edge is of one edge only.
                    b.endSize = nil
                    b.endSecondSize = nil
                    write(b)
                }
                .help("Rounds or bevels the edges picked on the canvas as well, with the same size")
            }
            let whole = pickedFaces(for: blend).filter { !blend.faces.contains($0) }
            if !whole.isEmpty, !form.countsEdges {
                Button(whole.count == 1 ? "Add Every Edge of the Picked Face" : "Add Every Edge of the \(whole.count) Picked Faces") {
                    var b = blend
                    for face in whole { b.take(whole: face) }
                    write(b)
                }
                .help("Rounds or bevels every edge round the faces picked on the canvas as well, however many they come to have. The edges listed that are round them are then the faces' and leave the list")
            }
        } header: {
            PickedHeader(title: blend.edges.count == 1 && blend.faces.isEmpty ? "Edge" : "Edges", add: edgesPickButton)
        }
        Section(isFillet ? "Fillet" : "Chamfer") {
            Picker(isFillet ? "Rounded" : "Beveled", selection: Binding(
                get: { form },
                set: { choice in
                    guard choice != form else { return }
                    write(choice.applied(to: blend))
                }
            )) {
                // What is of edges counted out is not offered of whole
                // faces, whose edges are as many as the face then has.
                ForEach(BlendForm.allCases.filter {
                    (isFillet || !$0.isFilletOnly) && (blend.faces.isEmpty || !$0.countsEdges || $0 == form)
                }) { choice in
                    Text(choice.title(isFillet: isFillet)).tag(choice)
                }
            }
            .help(isFillet
                ? "One radius on every edge; each edge its own; a radius that runs from one end of an edge to the other; or a section that is a conic, or that bends smoothly into each face, rather than a circle"
                : "One distance on every edge; each edge its own; or a distance that runs from one end of an edge to the other")
            if form != .perEdge {
                number(form == .varying ? "\(size) at Start" : form == .conic || form == .smooth ? "Setback" : size, named: word, blend.size) { v in
                    var b = blend; b.size = v; write(b)
                }
            }
            if form == .varying {
                number("\(size) at End", named: "End \(word)", blend.endSize ?? blend.size) { v in
                    var b = blend; b.endSize = v; write(b)
                }
                .help("The \(size.lowercased()) at the far end of the edge, from its start's evenly along it")
                if !isFillet, let second = blend.secondSize {
                    number("Second at End", named: "End Second Length", blend.endSecondSize ?? second) { v in
                        var b = blend; b.endSecondSize = v; write(b)
                    }
                }
            }
            if let rho = blend.rho {
                number("Rho", rho, unit: "") { v in var b = blend; b.rho = min(max(v, 0.01), 0.99); write(b) }
                    .help("The conic's fullness: 0.5 a parabola, less an ellipse flatter than a circle's arc, more a hyperbola that keeps closer to the corner")
            }
            if let middle = blend.middleRadius {
                number("Middle Radius", middle) { v in var b = blend; b.middleRadius = v; write(b) }
                    .help("How tightly the section bends at its middle; it bends not at all where it meets each face")
            }
            if let setback = blend.setback {
                number("Setback", setback) { v in var b = blend; b.setback = v; write(b) }
                    .help("How far from the corner each of the three rounds stays whole; it is more than the radius")
                if blend.edges.count != 3 {
                    Text("A set-back corner is of the three edges that meet at one corner.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }

    /// The forms a fillet or chamfer takes, as the inspector offers them:
    /// one size on every edge, each edge its own, a size that runs along
    /// its one edge, and for a fillet a conic or a smooth section.
    private enum BlendForm: String, CaseIterable, Identifiable {
        case even, perEdge, varying, conic, smooth, setback

        var id: String { rawValue }

        init(_ blend: Feature.Blend) {
            self = blend.sizes != nil ? .perEdge
                : blend.endSize != nil ? .varying
                : blend.rho != nil ? .conic
                : blend.middleRadius != nil ? .smooth
                : blend.setback != nil ? .setback
                : .even
        }

        var isFilletOnly: Bool { self == .conic || self == .smooth || self == .setback }
        /// Of edges listed one by one, each with its place or its ends:
        /// not of a face taken whole.
        var countsEdges: Bool { self == .perEdge || self == .varying || self == .setback }

        func title(isFillet: Bool) -> String {
            switch self {
            case .even: isFillet ? "One Radius" : "One Distance"
            case .perEdge: "Each Edge Its Own"
            case .varying: "Varying Along the Edge"
            case .conic: "Conic"
            case .smooth: "Curvature-Continuous"
            case .setback: "Set-Back Corner"
            }
        }

        /// `blend` in this form, starting from its single size.
        func applied(to blend: Feature.Blend) -> Feature.Blend {
            var b = blend
            b.sizes = nil
            b.endSize = nil
            b.endSecondSize = nil
            b.rho = nil
            b.middleRadius = nil
            b.setback = nil
            switch self {
            case .even: break
            case .perEdge: b.sizes = Array(repeating: blend.size, count: blend.edges.count)
            case .varying: b.endSize = blend.size
            case .conic: b.rho = 0.5
            case .smooth: b.middleRadius = (blend.size * 0.7 * 100).rounded() / 100
            case .setback: b.setback = blend.size * 2
            }
            return b
        }
    }

    /// The edges picked on the canvas that a fillet or chamfer can take: on
    /// the solid it is built on or on its own, and between faces named by
    /// what came before it, not by its own faces.
    private func pickedEdges(for blend: Feature.Blend) -> [EdgeReference] {
        guard let picked = session.pickedEdges, picked.target == blend.target || picked.target == feature.id
        else { return [] }
        let own = feature.name + "."
        return picked.edges.filter { edge in
            !(edge.a.names + edge.b.names).contains { $0.hasPrefix(own) }
        }
    }

    /// The faces picked on the canvas, with no edge picked, that a fillet
    /// or chamfer can take whole: on the solid it is built on or on its
    /// own, and named by what came before it, not one of its own.
    private func pickedFaces(for blend: Feature.Blend) -> [FaceReference] {
        guard session.pickedEdges == nil, let picked = session.pickedFaces,
              picked.target == blend.target || picked.target == feature.id
        else { return [] }
        let own = feature.name + "."
        return picked.faces.filter { face in !face.names.contains { $0.hasPrefix(own) } }
    }

    /// How far a revolution turns, as the inspector offers it. Up to a face
    /// of its own is shown only where it already has one, picked on the
    /// canvas.
    private enum TurnChoice: String, CaseIterable, Identifiable {
        case angle, first, last, face

        var id: String { rawValue }

        init(_ upTo: Feature.Revolve.UpTo?) {
            switch upTo {
            case nil: self = .angle
            case .first: self = .first
            case .last: self = .last
            case .face: self = .face
            }
        }

        var title: String {
            switch self {
            case .angle: "Angle"
            case .first: "Up to First Face"
            case .last: "Up to Last Face"
            case .face: "Up to Face"
            }
        }

        /// What it turns up to, where that is not a face, which this cannot
        /// say.
        var upTo: Feature.Revolve.UpTo? {
            switch self {
            case .angle, .face: nil
            case .first: .first
            case .last: .last
            }
        }
    }

    /// What a hole can have at its mouth, as the inspector offers it.
    /// How a chamfer is set back on each edge's second face, as the
    /// inspector offers it: as far as on the first, by a distance of its
    /// own, or by the bevel's angle to the first.
    private enum BevelChoice: String, CaseIterable, Identifiable {
        case even, distances, angle

        var id: String { rawValue }

        init(_ blend: Feature.Blend) {
            self = blend.angle != nil ? .angle : blend.secondSize != nil ? .distances : .even
        }

        var title: String {
            switch self {
            case .even: "One Distance"
            case .distances: "Two Distances"
            case .angle: "Distance and Angle"
            }
        }
    }

    /// How deep a hole's thread goes, as FreeCAD's Thread Depth says it.
    private enum ThreadDepthChoice: Hashable {
        /// As deep as the hole, or right through where it goes through.
        case hole
        case dimension
        /// As deep as a tap reaches in a blind hole: DIN 76's runout short.
        case tapped

        init(_ thread: HoleThread) {
            self = thread.depth != nil ? .dimension : thread.isTapped ? .tapped : .hole
        }
    }

    /// A Thread's, grouped as the Hole's are: what thread on which face,
    /// then how long and from where.
    @ViewBuilder
    private func threadSections(_ thread: Feature.Thread) -> some View {
        let found = session.state(of: feature.id)?.threadFace
        let isInner = found?.isInner ?? false
        let changed: (@escaping (inout Feature.Thread) -> Void) -> Void = { change in
            set { var t = thread; change(&t); $0.kind = .thread(t) }
        }
        let size = thread.thread.standard
        let standard = size.map(HoleStandard.of) ?? .isoMetric
        let named: (ThreadSize) -> String = { $0.name.replacingOccurrences(of: "x", with: "×") }
        let mm: (Double) -> String = { $0.formatted(.number.precision(.fractionLength(0...3))) }
        Section("Threading and Size") {
            LabeledContent("Face") {
                HStack(spacing: 6) {
                    referenceLabel(thread.face.title)
                    pickButton("face", .face, prompt: "Click the cylindrical face the thread goes on: a shaft's side or a bore's wall.") { changed, hit in
                        guard case var .thread(t) = changed.kind, let face = hit.face else { return "That is not a face." }
                        t.face = face
                        changed.kind = .thread(t)
                        return nil
                    }
                }
            }
            if let found {
                LabeledContent("Diameter", value: "⌀\(mm(found.diameter)) " + (found.isInner ? "bore" : "shaft"))
                    .help(found.isInner
                        ? "A bore: the thread is inside it, and its size is matched to the tap drill"
                        : "A shaft: the thread is on it, and its size is matched to its major diameter")
            }
            Picker("Profile", selection: Binding(
                get: { standard },
                set: { new in
                    guard new != standard else { return }
                    // The size of it that fits the face, or the nearest.
                    let pick = found.flatMap { ThreadSize.nearest(diameter: $0.diameter, isInner: $0.isInner, among: new.sizes) }
                        ?? new.sizes.first
                    guard let pick else { return }
                    changed { t in
                        t.thread.size = pick.name
                        t.thread.tolerance = ""
                    }
                }
            )) {
                ForEach(HoleStandard.allCases.filter { $0 != .custom }) { Text($0.title).tag($0) }
            }
            .help("The thread standard its size is from")
            let fitting = found.map { ThreadSize.matching(diameter: $0.diameter, isInner: $0.isInner, among: standard.sizes) } ?? []
            Picker("Size", selection: Binding(get: { thread.thread.size }, set: { v in changed { $0.thread.size = v } })) {
                if size == nil { Text(thread.thread.size).tag(thread.thread.size) }
                if !fitting.isEmpty {
                    Section("Fits the Face") {
                        ForEach(fitting, id: \.name) { Text(named($0)).tag($0.name) }
                    }
                }
                Section(fitting.isEmpty ? "Sizes" : "Other Sizes") {
                    ForEach(standard.sizes.filter { !fitting.contains($0) }, id: \.name) { Text(named($0)).tag($0.name) }
                }
            }
            .help("The sizes whose \(isInner ? "tap drill" : "major diameter") is the face's come first")
            if let found, let note = thread.note(on: found) {
                Label(note, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.callout)
            }
            text("Class", thread.thread.tolerance.isEmpty ? nil : thread.thread.tolerance, prompt: size?.usualClass(isInner: isInner) ?? "6g") { v in
                changed { $0.thread.tolerance = v ?? "" }
            }
            .help("The thread's tolerance class, which the drawing's callout ends with: 6g or 6H for ISO metric, 2A or 2B for Unified. Left empty, the usual one for a \(isInner ? "bore" : "shaft").")
            Picker("Direction", selection: Binding(
                get: { thread.thread.isLeftHanded }, set: { v in changed { $0.thread.isLeftHanded = v } }
            )) {
                Text("Right Hand").tag(false)
                Text("Left Hand").tag(true)
            }
            .pickerStyle(.segmented)
            Toggle("Modeled Thread", isOn: Binding(
                get: { thread.thread.isModeled }, set: { v in changed { $0.thread.isModeled = v } }
            ))
            .disabled(!thread.thread.isModeled && size == nil)
            .help(size == nil
                ? "Only a size from the table can be modeled"
                : "Cuts the thread's helical form into the face, adding its ridges where the face is well short of them; slower to build than a cosmetic one. A drawing still shows it with thin lines.")
            LabeledContent("Thread", value: thread.designation(isInner: isInner))
        }
        Section("Length") {
            Picker("Length", selection: Binding(
                get: { thread.length == nil },
                set: { full in
                    guard full != (thread.length == nil) else { return }
                    changed { t in
                        // A diameter and a half, as much as the face has.
                        let usual = ((size?.diameter ?? 10) * 15).rounded() / 10
                        let room = found.map { $0.length - t.offset } ?? usual
                        t.length = full ? nil : Swift.max(0.1, Swift.min(usual, room))
                    }
                }
            )) {
                Text("Full Length").tag(true)
                Text("Dimension").tag(false)
            }
            .pickerStyle(.segmented)
            if let long = thread.length {
                number("Length", named: "Thread Length", long) { v in changed { $0.length = v } }
            }
            number("Offset", thread.offset) { v in changed { $0.offset = Swift.max(0, v) } }
                .help("How far along the face from the end it starts at the thread begins")
            Toggle("From the Other End", isOn: Binding(
                get: { thread.isReversed }, set: { v in changed { $0.isReversed = v } }
            ))
            .help(found.map { $0.isInner ? "It starts at the bore's mouth unless this is on" : "It starts at the shaft's free end unless this is on" }
                ?? "It starts at the face's open end unless this is on")
        }
    }

    /// The Thread Depth of a hole's thread and the length it comes to: as
    /// deep as the hole, offered as Through All where the hole goes
    /// through; a length of its own; or, in a blind hole, tapped.
    @ViewBuilder
    private func threadDepthRows(
        _ hole: Feature.Hole, _ thread: HoleThread, _ change: @escaping (@escaping (inout Feature.Hole) -> Void) -> Void
    ) -> some View {
        let choice = ThreadDepthChoice(thread)
        Picker("Thread Depth", selection: Binding(
            get: { choice },
            set: { new in
                guard new != choice else { return }
                change { h in
                    guard let was = h.thread else { return }
                    h.thread?.depth = nil
                    h.thread?.isTapped = new == .tapped
                    if new == .dimension {
                        // What it reached, or the usual engagement of a
                        // diameter and a half, no deeper than the hole.
                        let usual = was.standard.map { ($0.diameter * 1.5 * 10).rounded() / 10 } ?? 10
                        let length = was.length(inHoleOf: h.saidDepth) ?? h.depth.map { Swift.min($0, usual) } ?? usual
                        h.thread?.depth = length
                    }
                }
            }
        )) {
            Text(hole.depth == nil ? "Through All" : "Hole Depth").tag(ThreadDepthChoice.hole)
            Text("Dimension").tag(ThreadDepthChoice.dimension)
            if hole.depth != nil || choice == .tapped { Text("Tapped (DIN 76)").tag(ThreadDepthChoice.tapped) }
        }
        .help(hole.depth == nil
            ? "How far the thread goes: right through, as the hole does, or a length from its mouth"
            : "How far the thread goes: as deep as the hole, a length from its mouth, or as deep as a tap reaches, DIN 76's runout short of the hole's depth")
        switch choice {
        case .hole:
            EmptyView()
        case .dimension:
            number("Thread Length", named: "Thread Depth", thread.depth ?? 0) { v in change { $0.thread?.depth = v } }
        case .tapped:
            LabeledContent("Thread Length") {
                Text(hole.threadAsCut?.depth.map { lengthUnit.said($0) } ?? "As Deep as the Hole")
                    .foregroundStyle(.secondary)
            }
            .help(thread.standard.map { "The hole's depth less DIN 76's runout of \($0.pitch.formatted()) mm pitch, \(HoleThread.runout(pitch: $0.pitch).formatted()) mm" } ?? "")
        }
    }

    private func isUpToFace(_ extrude: Feature.Extrude) -> Bool {
        if case .toFace = extrude.extent { true } else { false }
    }

    private func isSecondUpToFace(_ extrude: Feature.Extrude) -> Bool {
        if case .toFace? = extrude.extentBehind { true } else { false }
    }

    /// The kinds of extent the inspector offers. Up to a face of its own is
    /// shown only where the extrusion already has one, which is picked on
    /// the canvas.
    private enum ExtentChoice: String, CaseIterable, Identifiable {
        case length, throughAll, first, last, shape, face, plane

        var id: String { rawValue }

        init(_ extent: Feature.Extrude.Extent) {
            switch extent {
            case .length: self = .length
            case .throughAll: self = .throughAll
            case .toFirst: self = .first
            case .toLast: self = .last
            case .toShape: self = .shape
            case .toFace: self = .face
            case .toPlane: self = .plane
            }
        }

        var title: String {
            switch self {
            case .length: "Length"
            case .throughAll: "Through All"
            case .first: "Up to First Face"
            case .last: "Up to Last Face"
            case .shape: "Up to Shape"
            case .face: "Up to Face"
            case .plane: "Up to Plane"
            }
        }

        /// The extent chosen, where it is not a face or a plane, which this
        /// cannot say.
        var extent: Feature.Extrude.Extent {
            switch self {
            case .length, .face, .plane: .length(10)
            case .throughAll: .throughAll
            case .first: .toFirst
            case .last: .toLast
            case .shape: .toShape
            }
        }
    }

    /// What a swept or lofted sketch does to the solid it is built on.
    private func applied(
        _ operation: SolidOperation, to target: UUID, _ write: @escaping (SolidOperation) -> Void
    ) -> some View {
        Section("Applied To") {
            Picker("Operation", selection: Binding(get: { operation }, set: { write($0) })) {
                ForEach(SolidOperation.allCases) { Text($0 == .new ? "New Body" : $0.title).tag($0) }
            }
            .help("Joined to the solid, cut from it, what the two share, or a body of its own beside it, which leaves the solid as it is")
            targetRow(operation == .new ? "Beside" : "Solid", target)
        }
    }

    /// The faces a shell opens or a draft tilts, by name, with a way to
    /// take each off the list and to add the ones picked on the canvas.
    func facesSection(
        _ title: String, _ faces: [FaceReference], _ write: @escaping ([FaceReference]) -> Void
    ) -> some View {
        Section {
            PickedRows(
                items: faces, replace: { faceReplaceButton($0) },
                remove: { index in write(faces.enumerated().filter { $0.offset != index }.map(\.element)) }
            ) { _, face in
                referenceLabel(face.title)
            }
            let added = (session.pickedFaces?.faces ?? []).filter { !faces.contains($0) }
            if !added.isEmpty {
                Button("Add the Picked Faces") { write(faces + added) }
            }
            if session.isPicking("faces", of: feature.id) {
                Text("Click a face on the model to add it, or one of these to take it off.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } header: {
            PickedHeader(title: title, add: facesPickButton)
        }
    }

    /// The button that has a click on the model say what one end of a mate
    /// is: a face or an edge of a solid of this document. Which way round
    /// it then goes is settled afresh, by where the thing stands.
    func matePickButton(held: Bool) -> ReferencePickButton {
        pickButton(
            held ? "held" : "target", .any,
            prompt: held ? "Click the face or the edge of the thing that is held." : "Click the face or the edge it is held to."
        ) { changed, hit in
            guard case var .mate(mate) = changed.kind else { return "That is not a mate." }
            let what: Feature.Datum.Reference
            if let face = hit.face {
                what = .face(face)
            } else if let edge = hit.edge {
                what = .edge(edge)
            } else {
                return "Click a face or an edge of a solid made in this document. One an instance shows cannot be picked here yet."
            }
            let end = Feature.Mate.Reference(what)
            guard end != (held ? mate.held : mate.target) else { return nil }
            guard end != (held ? mate.target : mate.held) else { return "That is what the other end is already." }
            if held { mate.held = end } else { mate.target = end }
            mate.isFlipped = nil
            changed.kind = .mate(mate)
            return nil
        }
    }

    /// The button that has clicks on the model add to the edges a fillet or
    /// a chamfer is of, or take them off: an edge by a click on it, and
    /// every edge round a face by a click on the face.
    var edgesPickButton: ReferencePickButton {
        pickButton("edges", .edgeOrFace, many: true, prompt: "Click the edges for \(feature.label), or a face for every edge round it: a click adds one, or takes it off again.") { changed, hit in
            var b: Feature.Blend
            switch changed.kind {
            case let .fillet(blend), let .chamfer(blend): b = blend
            default: return "That is not a fillet or a chamfer."
            }
            let own = changed.name + "."
            if let edge = hit.edge {
                guard isOnSolid(b.target, hit.solid) else { return "That edge is on another solid." }
                if (edge.a.names + edge.b.names).contains(where: { $0.hasPrefix(own) }) {
                    return "That edge is one \(changed.label) itself makes."
                }
                if let at = b.edges.firstIndex(of: edge) {
                    guard b.edges.count + b.faces.count > 1 else { return "It has to have an edge: pick another before taking this one off." }
                    b.edges.remove(at: at)
                    if let sizes = b.sizes, at < sizes.count { b.sizes?.remove(at: at) }
                } else {
                    b.edges.append(edge)
                    b.sizes = b.sizes.map { $0 + [b.size] }
                }
                // A size that runs along an edge is of one edge only.
                if b.edges.count != 1 { b.endSize = nil; b.endSecondSize = nil }
            } else if let face = hit.face {
                guard isOnSolid(b.target, hit.solid) else { return "That face is on another solid." }
                if face.names.contains(where: { $0.hasPrefix(own) }) {
                    return "That face is one \(changed.label) itself makes."
                }
                if let at = b.faces.firstIndex(of: face) {
                    guard b.edges.count + b.faces.count > 1 else { return "It has to have an edge: pick another before taking this one off." }
                    b.faces.remove(at: at)
                } else {
                    // Its edges are as many as the face then has, which
                    // nothing counted out by edge can be of.
                    guard b.sizes == nil, b.endSize == nil, b.setback == nil else {
                        return "Its edges are listed one by one, each with its own size or place: click the edges themselves."
                    }
                    // The edges listed that are round it are the face's
                    // now, so one click makes a blend of a face's edges
                    // a blend of the face.
                    b.take(whole: face)
                }
            } else {
                return "That is not an edge or a face."
            }
            if case .fillet = changed.kind { changed.kind = .fillet(b) } else { changed.kind = .chamfer(b) }
            return nil
        }
    }

    /// The button that has clicks on the model say what a datum is made
    /// from, in place of what it was made from.
    var datumPickButton: ReferencePickButton {
        pickButton("references", .any, many: true, prompt: "Click the faces and edges to make \(feature.label) from instead: a click adds one, or takes it off again.") { [session] changed, hit in
            guard case var .datum(d) = changed.kind, let element = hit.element else { return "Click a face or an edge." }
            session.subSelection.formSymmetricDifference([element])
            let picked = session.pickedDatumReferences(excluding: changed.id)
            guard !picked.isEmpty else { return nil }
            guard !Feature.Datum.methods(d.kind, for: session.datumPicks(excluding: changed.id).map(\.stand)).isEmpty else {
                return "A \(d.kind.rawValue) is not made from just those: pick more."
            }
            d.references = picked
            d.method = nil
            changed.kind = .datum(d)
            return nil
        }
    }

    /// The button that has clicks on the model add to the faces this
    /// feature lists, or take them off: for any feature that lists faces
    /// of the solid it works on.
    var facesPickButton: ReferencePickButton {
        pickButton("faces", .face, many: true, prompt: "Click the faces for \(feature.label): a click adds one, or takes it off again.") { changed, hit in
            guard let face = hit.face, var faces = changed.listedFaces else { return "That is not a face." }
            if let target = changed.target, !isOnSolid(target, hit.solid) { return "That face is on another solid." }
            if face.names.contains(where: { $0.hasPrefix(changed.name + ".") }) {
                return "That face is one \(changed.label) itself makes."
            }
            if let at = faces.firstIndex(of: face) { faces.remove(at: at) } else { faces.append(face) }
            changed.listedFaces = faces
            return nil
        }
    }

    /// The parts a load ended up on: those in the study whose history
    /// the features it names are in.
    private func heatedParts(_ heat: Feature.Heat) -> [UUID] {
        var found = [UUID]()
        for part in heat.parts {
            var tip = part
            for later in contents.features where !later.isSuppressed && later.inputs.contains(tip) { tip = later.id }
            if let id = session.evaluation.thermal?.body(tip)?.id, !found.contains(id) { found.append(id) }
        }
        return found
    }

    // MARK: Datums

    /// A datum's settings: how its references make it, the numbers that
    /// way takes, and the references, which the selection can replace.
    @ViewBuilder
    private func datumSection(_ datum: Feature.Datum) -> some View {
        let methods = state?.datumMethods ?? []
        let method = datum.method.flatMap { methods.contains($0) ? $0 : nil } ?? methods.first
        // What it is made from first, then how.
        Section {
            ForEach(Array(datum.references.enumerated()), id: \.offset) { index, reference in
                HStack {
                    referenceLabel(datum.title(of: reference, label: label))
                    Spacer()
                    Button {
                        set { var d = datum; d.references.remove(at: index); $0.kind = .datum(d) }
                    } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .help("Take this reference away")
                }
            }
            let picked = session.pickedDatumReferences(excluding: feature.id)
            Button(picked.isEmpty ? "Use Selection" : "Use Selection (\(picked.count))") {
                set { var d = datum; d.references = picked; d.method = nil; $0.kind = .datum(d) }
            }
            .disabled(picked.isEmpty)
            .help("Make it from the faces, edges, corners and datums selected instead")
        } header: {
            HStack {
                Text("References")
                Spacer()
                datumPickButton
            }
        }
        Section(datum.kind.title) {
            if methods.count > 1 {
                Picker("Made", selection: Binding(
                    get: { method ?? methods[0] },
                    set: { chosen in set { var d = datum; d.method = chosen == methods.first ? nil : chosen; $0.kind = .datum(d) } }
                )) {
                    ForEach(methods, id: \.self) { Text($0.title).tag($0) }
                }
            } else {
                LabeledContent("Made", value: method?.title ?? "—")
            }
            if datum.kind == .plane, method?.takesOffset ?? true {
                number("Offset", datum.offset) { v in set { var d = datum; d.offset = v; $0.kind = .datum(d) } }
            }
            if datum.kind == .plane, method?.takesAngle == true {
                number("Angle", datum.angle, unit: "°") { v in set { var d = datum; d.angle = v; $0.kind = .datum(d) } }
            }
            if datum.kind != .point {
                Toggle("Flipped", isOn: Binding(
                    get: { datum.isFlipped },
                    set: { v in set { var d = datum; d.isFlipped = v; $0.kind = .datum(d) } }
                ))
            }
            if datum.kind != .point {
                optionalNumber("Size", datum.size, unit: "mm") { v in set { var d = datum; d.size = v.map { max($0, 0.01) }; $0.kind = .datum(d) } }
                    .help("How large it is drawn. Empty is as large as what it refers to.")
            }
        }
    }

    // MARK: Mates

    /// A mate's settings: what it holds to what, its distance and which
    /// way round it goes where its kind has them, and how it stands.
    @ViewBuilder
    private func mateSection(_ mate: Feature.Mate) -> some View {
        let ends = session.evaluation.mates[feature.id]
        let known = contents.things
        if mate.kind == .anchored {
            // It is between nothing: the one thing it keeps.
            Section("Anchored") {
                LabeledContent("Keeps", value: ends.map { known.label(of: $0.held) } ?? mate.held.of.map(label) ?? "—")
                LabeledContent("Stands", value: Self.standing(state))
                Text("It stays where it stands: no mate moves it, it is not dragged, and what is mated to it goes to it. Delete this to let it move.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } else if mate.kind == .locked {
            // It is of two things whole, as they stood when it was made.
            Section("Locked") {
                LabeledContent("Keeps", value: ends.map { known.label(of: $0.held) } ?? mate.held.of.map(label) ?? "—")
                LabeledContent("To", value: ends?.target.map(known.label(of:)) ?? mate.target.of.map(label) ?? "—")
                Button("Reverse") { set { $0.kind = .mate(mate.reversed) } }
                    .help("Hold the other thing to this one instead")
                LabeledContent("Stands", value: Self.standing(state))
                Text("The two stay as they stood to each other when this was made, and move as one. Delete this to let them part.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } else {
            mateSettings(mate, ends: ends, known: known)
        }
    }

    @ViewBuilder
    private func mateSettings(_ mate: Feature.Mate, ends: MateEnds?, known: Things) -> some View {
        // What it is between first, then how it holds them.
        Section("Between") {
            LabeledContent(ends.map { known.label(of: $0.held) } ?? "Held") {
                HStack(spacing: 6) {
                    referenceLabel(mate.held.title(label: label))
                    matePickButton(held: true)
                }
            }
            // The other side of what a width holds.
            if let second = mate.heldPair {
                LabeledContent("And") { referenceLabel(second.title(label: label)) }
            }
            LabeledContent(ends.map { $0.target.map(known.label(of:)) ?? "This Part" } ?? "To") {
                HStack(spacing: 6) {
                    referenceLabel(mate.target.title(label: label))
                    matePickButton(held: false)
                }
            }
            if let second = mate.targetPair {
                LabeledContent("And") { referenceLabel(second.title(label: label)) }
            }
            if let about = mate.about {
                LabeledContent("Mirrored In") { referenceLabel(about.title(label: label)) }
            }
            // The other way about only where that is a mate too: a pin
            // between two faces holds no faces between a pin, and a thing
            // is not mirrored in a plane of its own.
            Button("Reverse") { set { $0.kind = .mate(mate.reversed) } }
                .disabled(
                    ends?.target == nil || (mate.kind == .width && mate.heldPair == nil)
                        || (mate.kind == .symmetric && ends?.aboutThing == ends?.target)
                )
                .help("Hold the other thing to this one instead")
        }
        Section("Mate") {
            // Any kind that can be between these two.
            let kinds = ends.map(mate.kinds(between:)) ?? [mate.kind]
            if kinds.count > 1 {
                Picker("Kind", selection: Binding(
                    get: { mate.kind },
                    set: { kind in
                        change("Change \(feature.label)") {
                            var m = mate
                            m.kind = kind
                            if !kind.takesDistance { m.distance = 0 }
                            if !kind.takesAngle { m.angle = 0 }
                            if !kind.takesFlip { m.isFlipped = nil }
                            // A distance or an angle begins as the two
                            // stand, so that asking for one moves nothing.
                            if kind == .distance || kind == .angle, let ends { m = m.asStands(between: ends, known: known) }
                            $0.kind = .mate(m)
                        }
                    }
                )) {
                    ForEach(kinds) { Text($0.title).tag($0) }
                }
            } else {
                LabeledContent("Kind", value: mate.kind.title)
            }
            if mate.kind.takesDistance {
                number(mate.kind.distanceTitle, mate.distance) { v in set { var m = mate; m.distance = v; $0.kind = .mate(m) } }
            }
            if mate.kind.takesAngle {
                number("Angle", mate.angle, unit: "°") { v in set { var m = mate; m.angle = v; $0.kind = .mate(m) } }
            }
            if mate.kind.takesFlip {
                Toggle("Flipped", isOn: Binding(
                    get: { mate.isFlipped ?? false },
                    set: { v in set { var m = mate; m.isFlipped = v; $0.kind = .mate(m) } }
                ))
                .help(mate.kind.flipHelp)
            }
            LabeledContent("Stands", value: Self.standing(state))
        }
        if let held = ends?.held, let freedom = session.evaluation.freedom[held] {
            Section(known.label(of: held)) {
                LabeledContent("Left to It", value: freedom.words)
            }
        }
    }

    /// What holds the thing this feature is, and what that leaves it: for
    /// a body, a part or an instance that mates hold.
    @ViewBuilder
    private var heldSection: some View {
        let geometry = session.evaluation.mates
        let known = contents.things
        if !geometry.isEmpty, let thing = known.thing(of: feature.id) {
            let mates = contents.mates(of: thing, with: geometry)
            // A body begun on a face of another stands on that face.
            let seat = contents.seat(of: thing, with: geometry)
            if !mates.holding.isEmpty || !mates.held.isEmpty || seat != nil {
                Section(mates.holding.isEmpty && mates.held.isEmpty ? "Held" : "Mates") {
                    if let seat {
                        HStack {
                            Label(
                                "On \(seat.on.map { known.label(of: $0) } ?? "a face"), by \(label(seat.sketch))",
                                systemImage: "square.stack.3d.up"
                            )
                            Spacer()
                            Button("Show") {
                                session.bodySelection = []
                                session.selection = [seat.sketch]
                            }
                            .buttonStyle(.borderless)
                            .help("Select the sketch it was begun with")
                        }
                        .help("It was begun on a face of this, so it stands on that face: its origin is kept in the face\u{2019}s plane, and goes with the face.")
                    }
                    ForEach(mates.holding + mates.held, id: \.self) { id in
                        HStack {
                            Label(label(id), systemImage: mates.holding.contains(id) ? "link" : "arrow.turn.down.right")
                                .foregroundStyle(session.evaluation.states[id]?.error == nil ? Color.primary : Color.red)
                            Spacer()
                            Button("Show") {
                                session.bodySelection = []
                                session.selection = [id]
                            }
                            .buttonStyle(.borderless)
                            .help("Select this mate")
                        }
                    }
                    if let freedom = session.evaluation.freedom[thing] {
                        LabeledContent("Left to It", value: freedom.words)
                    }
                }
            }
        }
    }

    /// How a mate stands, in a word or two.
    static func standing(_ state: Evaluation.State?) -> String {
        switch state?.mate {
        case .met: "Met"
        case .redundant: "Met by the others"
        case .conflict: "In conflict"
        case .ring: "Closes a ring"
        case .mismatch: "Not what it is between"
        case nil: state?.error == nil ? "—" : "Lost"
        }
    }

    /// The body this feature is all of, where the body has no row of its
    /// own to be picked by: a primitive or an import with nothing done to
    /// it. Not what makes no solid, nor a part, an instance or a lens.
    private var loneBody: FeatureBody? {
        guard !feature.isSketch, !feature.isOptical, !feature.isStudy, !feature.isPart,
              !feature.isDecal, !feature.isNote, !feature.showsAgain, !feature.isBinder, !feature.isDatum, !feature.isMate,
              let body = contents.body(containing: feature.id), !body.isShown, body.features == [feature.id]
        else { return nil }
        return body
    }

    /// What a body says once for all of it: what it is made of, how its
    /// surface gives off heat, and how it is drawn. Each is said where the
    /// body starts and by nothing later in it.
    @ViewBuilder
    private func bodyRows(_ whole: FeatureBody) -> some View {
        let look = contents.look(of: whole)
        MaterialMenu(title: "Material", none: "None", groups: contents.materialGroups, selection: madeOf) { material in
            editContents("Change Material") { $0.setMaterial(material, ofBodyContaining: whole.base) }
        }
        optionalNumber("Emissivity", look.emissivity, unit: "") { emissivity in
            changeLook("Change Emissivity", of: whole) { $0.emissivity = emissivity.map { min(max($0, 0), 1) } }
        }
        .help("How well the surface radiates heat, from 0 to 1. Empty is the bare material's.")
        if convectsFromSurfaces || look.film != nil {
            optionalNumber("Film Coefficient", look.film, unit: "W/(m²·K)") { film in
                changeLook("Change Film Coefficient", of: whole) { $0.film = film.map { max($0, 0) } }
            }
            .help("The heat its surfaces lose to the air beside them, per kelvin and square meter: about 5–10 in still air, 25–100 with a fan, 0 for none. Empty is the study's.")
        }
        colorRow(look.color, of: whole)
        optionalNumber("Opacity", look.opacity.map { $0 * 100 }, unit: "%") { percent in
            changeLook("Change Opacity", of: whole) { $0.opacity = percent.map { min(max($0, 0), 100) / 100 } }
        }
        .help("How much of what is behind it the solid is shown hiding. Empty is its material's: all of it, but for glass.")
    }

    /// Changes what `whole` says of how it looks, as one edit.
    private func changeLook(_ action: String, of whole: FeatureBody, _ body: @escaping (inout BodyLook) -> Void) {
        editContents(action) { contents in
            guard let now = contents.body(containing: whole.base) else { return }
            var look = contents.look(of: now)
            body(&look)
            contents.setLook(look, ofBodyContaining: whole.base)
        }
    }

    /// The color a body is drawn in: its own, or else what its file or
    /// its material gives it, which a color of its own wins over. Like its
    /// opacity, how it is shown and not what it is made of.
    @ViewBuilder
    private func colorRow(_ own: SIMD3<Float>?, of whole: FeatureBody) -> some View {
        let ids = Set(session.evaluation.partIDs(of: whole.tip))
        let shown = own ?? session.model.parts.first { ids.contains($0.id) }?.object.color
            ?? SIMD3<Float>(0.72, 0.76, 0.82)
        LabeledContent("Color") {
            HStack(spacing: 6) {
                if own != nil {
                    Button("Clear", systemImage: "xmark.circle.fill") {
                        changeLook("Clear Color", of: whole) { $0.color = nil }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Draw it in its file's or its material's color again")
                }
                ColorPicker("Color", selection: Binding(
                    get: { Color(.sRGB, red: Double(shown.x), green: Double(shown.y), blue: Double(shown.z)) },
                    set: { color in
                        let resolved = color.resolve(in: EnvironmentValues())
                        let rgb = SIMD3<Float>(resolved.red, resolved.green, resolved.blue)
                            .clamped(lowerBound: .zero, upperBound: .one)
                        // Rounded to what the document writes, so a drag
                        // that comes back to the same color changes nothing.
                        let written = (rgb * 255).rounded(.toNearestOrEven) / 255
                        guard written != own else { return }
                        changeLook("Change Color", of: whole) { $0.color = written }
                    }
                ), supportsOpacity: false)
                .labelsHidden()
            }
        }
        .help(own == nil
            ? "The color it is drawn in, its file's or its material's; pick one to give it its own"
            : "Its own color, which it is drawn in whatever its material")
    }

    /// Which line a revolution or a helix turns about, as the inspector
    /// offers it.
    private enum AxisChoice: Hashable {
        case sketchX, sketchY, line, datum(UUID)

        init(_ axis: Feature.Revolve.Axis) {
            switch axis {
            case .sketchX: self = .sketchX
            case .sketchY: self = .sketchY
            case .line: self = .line
            case let .datum(id): self = .datum(id)
            }
        }
    }

    /// The line a revolution or a helix turns about: its sketch's X or Y, a
    /// datum axis that comes before it, or a line of its own, which a
    /// straight edge picked on the canvas gives.
    @ViewBuilder
    private func axisRows(_ axis: Feature.Revolve.Axis, _ write: @escaping (Feature.Revolve.Axis) -> Void) -> some View {
        let index = contents.features.firstIndex { $0.id == feature.id } ?? contents.features.count
        let datums = contents.features[..<index].filter { $0.datum?.kind == .axis }
        Picker("Turns About", selection: Binding(
            get: { AxisChoice(axis) },
            set: { choice in
                guard choice != AxisChoice(axis) else { return }
                switch choice {
                case .sketchX: write(.sketchX)
                case .sketchY: write(.sketchY)
                case .line: break
                case let .datum(id): write(.datum(id))
                }
            }
        )) {
            Text("Sketch X").tag(AxisChoice.sketchX)
            Text("Sketch Y").tag(AxisChoice.sketchY)
            if case .line = axis { Text("A Line").tag(AxisChoice.line) }
            ForEach(datums) { Text($0.label).tag(AxisChoice.datum($0.id)) }
            if case let .datum(id) = axis, !datums.contains(where: { $0.id == id }) {
                Text(label(id)).tag(AxisChoice.datum(id))
            }
        }
        if case let .line(origin, direction) = axis {
            vector("Through", named: "Axis Through", origin) { v in write(.line(origin: v, direction: direction)) }
            vector("Direction", named: "Axis Direction", direction, unit: "") { v in write(.line(origin: origin, direction: v)) }
        }
        // A straight edge picked on the canvas is a line to turn about, in
        // the coordinates the feature is given in.
        LabeledContent("About an Edge") {
            selectionPickButton("axis", .edge, prompt: "Click the straight edge to turn about.") {
                guard let line = session.pickedLine else { return "That edge is not straight." }
                let inverse = contents.frame(of: feature.id).inverse
                write(.line(origin: inverse.place(line.point), direction: inverse.rotation.act(line.direction)))
                return nil
            }
        }
        if let line = session.pickedLine {
            Button("Turn About the Picked Edge") {
                let inverse = contents.frame(of: feature.id).inverse
                write(.line(origin: inverse.place(line.point), direction: inverse.rotation.act(line.direction)))
            }
            .help("The axis runs along the straight edge picked on the canvas. It has to lie in the sketch's plane to revolve about; a helix can also turn about a line square to it, which twists the sketch as it rises.")
        }
    }

    /// A choice of the document's datums of `kinds` that come before this
    /// feature, or none, for a feature that takes a plane or an axis.
    private func datumChoice(
        _ title: String, _ kinds: Set<Feature.Datum.Kind>, _ current: UUID?, none: String = "None",
        _ write: @escaping (UUID?) -> Void
    ) -> some View {
        let index = contents.features.firstIndex { $0.id == feature.id } ?? contents.features.count
        let offered = contents.features[..<index].filter { $0.datum.map { kinds.contains($0.kind) } ?? false }
        return Picker(title, selection: Binding(get: { current }, set: { if $0 != current { write($0) } })) {
            Text(none).tag(UUID?.none)
            ForEach(offered) { Text($0.label).tag(UUID?.some($0.id)) }
        }
        .disabled(offered.isEmpty && current == nil)
    }

    // MARK: Pieces

    /// What a face or an edge the feature refers to is called, marked
    /// where the solid no longer has it, or has more than one of it.
    @ViewBuilder
    func referenceLabel(_ title: String) -> some View {
        switch state?.references[title] {
        case .lost:
            Label(title, systemImage: "exclamationmark.triangle.fill")
                .font(.callout.monospaced())
                .foregroundStyle(.red)
                .help("Lost: the solid no longer has it. Pick it again, or remove it.")
        case let .many(count):
            Label(title, systemImage: "square.on.square")
                .font(.callout.monospaced())
                .foregroundStyle(.orange)
                .help("It now means \(count) faces or edges. Pick the one meant again.")
        default:
            Text(title).font(.callout.monospaced())
        }
    }

    func label(_ id: UUID) -> String {
        contents.feature(id)?.label ?? "Missing"
    }

    /// Which closed regions of its sketch a profile feature uses — all of
    /// it, or some picked on the canvas, shown filled there while it is
    /// selected — and a way back to all of it.
    @ViewBuilder
    private func regionsRow(_ regions: [SketchRegionID], of sketch: UUID, clear: @escaping () -> Void) -> some View {
        let count: Int = {
            guard case let .sketch(drawn)? = contents.feature(sketch)?.kind else { return 0 }
            return session.regions(of: sketch, drawn).regions.count
        }()
        LabeledContent("Regions", value: DocumentSession.regionsTitle(chosen: regions.count, of: count))
            .help(regions.isEmpty
                ? "Every closed region of the sketch. Select the sketch and click regions on the canvas to use some."
                : regions.map(\.description).joined(separator: "\n"))
        if !regions.isEmpty {
            Button("Use Whole Sketch", action: clear)
                .help("Sweep every closed region of the sketch, as when none is chosen")
        }
    }

    func change(_ action: String, _ body: (inout Feature) -> Void) {
        var changed = feature
        body(&changed)
        for (key, formula) in pending.formulas { changed.formulas[key] = formula }
        for (key, tolerance) in pending.tolerances { changed.tolerances[key] = tolerance }
        pending.formulas = [:]
        pending.tolerances = [:]
        if changed != feature { update(changed, action) }
    }

    /// Changes a boolean's base for one of its tools.
    private func swapBase(with tool: UUID) {
        let id = feature.id
        editContents("Swap Base and Tool") { $0.swapBase(of: id, with: tool) }
    }

    func set(_ body: (inout Feature) -> Void) {
        change("Change \(feature.label)", body)
    }

    /// The calculations fields have asked to keep or forget, which go into
    /// the feature with the change their numbers make.
    private final class Pending {
        var formulas: [String: String?] = [:]
        /// And what was typed after a number, or nil to forget one.
        var tolerances: [String: SizeTolerance?] = [:]
    }

    private let pending = Pending()

    /// A field for one of the feature's numbers, which keeps a calculation
    /// typed after an `=` under the field's name.
    private func field(
        _ title: String, named name: String? = nil, _ value: Double?, unit: String, width: CGFloat = 90,
        allowsEmpty: Bool = false, _ write: @escaping (Double?) -> Void
    ) -> some View {
        let key = Feature.formulaKey(name ?? title)
        // One of the numbers a calculation is followed into, or one that
        // only keeps what was typed.
        let follows = feature.number(key) != nil
        return NumberField(
            title: title, value: value, unit: unit, formula: feature.formulas[key], allowsEmpty: allowsEmpty,
            follows: follows,
            trouble: follows ? session.values.problem(.number(feature: feature.id, key: key)) : nil,
            // A size the part is made to keeps what it may be out by.
            tolerance: feature.tolerances[key],
            commitTolerance: follows ? { tolerance in pending.tolerances[key] = .some(tolerance) } : nil
        ) { new, formula in
            pending.formulas[key] = .some(formula)
            write(new)
        }
        .labelsHidden()
        .multilineTextAlignment(.trailing)
        .frame(maxWidth: width)
    }

    func number(
        _ title: String, named name: String? = nil, _ value: Double, unit: String = "mm",
        _ write: @escaping (Double) -> Void
    ) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                field(title, named: name, value, unit: unit) { if let new = $0 { write(new) } }
                if !unit.isEmpty { UnitText(unit).foregroundStyle(.secondary) }
            }
        }
    }

    private func swapLens(for item: LensCatalog.Item, holding held: LensCatalog.Held) {
        let id = feature.id
        editContents("Swap Lens") { contents in
            var swapped = contents
            // One with no focus to hold goes where the old one's face was.
            if (try? swapped.swapLens(id, for: item, holding: held)) == nil {
                swapped = contents
                guard (try? swapped.swapLens(id, for: item)) != nil else { return }
            }
            contents = swapped
        }
    }

    /// What makes a lens's face aspheric, as its data sheet gives it: put
    /// away while it is a sphere.
    private func asphere(_ title: String, _ face: Feature.LensFace, _ write: @escaping (Feature.LensFace) -> Void) -> some View {
        AsphereSection(title: "\(title) Asphere", isOpen: !face.isSpherical) {
            number("Conic Constant", named: "\(title) Conic", face.conic, unit: "") { v in
                var face = face
                face.conic = v
                write(face)
            }
            .help("k: 0 is a circle, −1 a parabola, less a hyperbola")
            ForEach(0..<Feature.LensFace.mostTerms, id: \.self) { index in
                let power = ["⁴", "⁶", "⁸", "¹⁰", "¹²", "¹⁴", "¹⁶"][index]
                number(
                    "h\(power) Term", named: Feature.LensFace.termTitle(title, index),
                    face.aspheric.indices.contains(index) ? face.aspheric[index] : 0, unit: ""
                ) { v in
                    var face = face
                    while face.aspheric.count <= index { face.aspheric.append(0) }
                    face.aspheric[index] = v
                    while face.aspheric.last == 0 { face.aspheric.removeLast() }
                    write(face)
                }
                .help("What h\(power) is times, in millimeters, h the height from the axis: A\(2 * index + 4) on a data sheet")
            }
        }
    }

    /// A number that may be left out: an empty field is none.
    func optionalNumber(
        _ title: String, _ value: Double?, unit: String, _ write: @escaping (Double?) -> Void
    ) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                field(title, value, unit: unit, allowsEmpty: true, write)
                UnitText(unit).foregroundStyle(.secondary)
            }
        }
    }

    /// A line of text that may be left out: an empty field is none.
    private func text(
        _ title: String, _ value: String?, prompt: String, _ write: @escaping (String?) -> Void
    ) -> some View {
        TextField(title, text: Binding(get: { value ?? "" }, set: { write($0.isEmpty ? nil : $0) }), prompt: Text(prompt))
            .multilineTextAlignment(.trailing)
    }

    func vector(
        _ title: String, named name: String? = nil, _ value: SIMD3<Double>, unit: String = "mm",
        _ write: @escaping (SIMD3<Double>) -> Void
    ) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { axis in
                    let letter = ["X", "Y", "Z"][axis]
                    field(letter, named: "\(name ?? title) \(letter)", value[axis], unit: unit, width: 58) { new in
                        guard let new else { return }
                        var v = value
                        v[axis] = new
                        write(v)
                    }
                }
                if !unit.isEmpty { UnitText(unit).foregroundStyle(.secondary) }
            }
        }
    }

    /// A move's or a binder's, as it is written: a turn about a point,
    /// then a slide; or `from` put on `to`, after a turn about `from`.
    @ViewBuilder
    private func motion(_ value: Feature.Motion, _ write: @escaping (Feature.Motion) -> Void) -> some View {
        Section("Move") {
            if let from = value.from, let to = value.to {
                vector("From", from) { v in var m = value; m.from = v; write(m) }
                vector("To", to) { v in var m = value; m.to = v; write(m) }
            } else {
                vector("By", value.by) { v in var m = value; m.by = v; write(m) }
            }
            vector("Axis", value.axis, unit: "") { v in var m = value; m.axis = v; write(m) }
            number("Angle", value.angle, unit: "°") { v in var m = value; m.angle = v; write(m) }
            if value.from == nil, value.turns {
                vector("About", value.about ?? .zero) { v in var m = value; m.about = v; write(m) }
            }
        }
    }

    private func placement(
        _ value: Placement, title: String = "Placement", _ write: @escaping (Placement) -> Void
    ) -> some View {
        Section(title) {
            vector("Position", named: "\(title) Position", value.position) { v in var p = value; p.position = v; write(p) }
            vector("Axis", named: "\(title) Axis", value.axis, unit: "") { v in var p = value; p.axis = v; write(p) }
            number("Angle", named: "\(title) Angle", value.angle, unit: "°") { v in var p = value; p.angle = v; write(p) }
        }
    }

    /// A fastener's standard, size and length, picked from the tables,
    /// what its thread is, and where to seat it.
    private func changeFastener(_ body: @escaping (inout Feature.Fastener) -> Void) {
        set { feature in
            guard case var .fastener(f) = feature.kind else { return }
            body(&f)
            feature.kind = .fastener(f)
        }
    }

    @ViewBuilder
    private func fastenerSection(_ fastener: Feature.Fastener) -> some View {
        let resolved = try? fastener.resolved()
        Section("Fastener") {
            Picker("Standard", selection: Binding(get: { resolved?.0.id ?? fastener.standard }, set: { id in changeFastener { $0.choose(standard: id) } })) {
                ForEach(FastenerStandard.Kind.allCases) { kind in
                    Section(kind.title) {
                        ForEach(FastenerCatalog.standards(kind)) { standard in
                            Text("\(standard.code) \(standard.title)").tag(standard.id)
                        }
                    }
                }
            }
            if let (standard, row) = resolved {
                Picker("Size", selection: Binding(get: { row.name }, set: { name in changeFastener { $0.choose(size: name) } })) {
                    ForEach(standard.sizes) { Text($0.name).tag($0.name) }
                }
                if standard.shape.hasLength {
                    let lengths = standard.lengths(of: row)
                    if !lengths.isEmpty {
                        Picker("Standard Length", selection: Binding(
                            get: { lengths.contains(fastener.length) ? fastener.length : -1 },
                            set: { length in if length > 0 { changeFastener { $0.length = length } } }
                        )) {
                            if !lengths.contains(fastener.length) { Text("Other").tag(-1.0) }
                            ForEach(lengths, id: \.self) { Text(short($0)).tag($0) }
                        }
                    }
                    number("Length", fastener.length) { v in changeFastener { $0.length = max(v, 0.1) } }
                }
                if standard.drive != .none {
                    LabeledContent("Drive", value: standard.drive.title + (row.recess.map { " " + $0 } ?? ""))
                }
                if row.pitch > 0, standard.isWood {
                    LabeledContent("Thread", value: "Wood, \(short(row.pitch)) pitch" + (row["d3"].map { ", ⌀\(short($0)) core" } ?? "") + ", cosmetic")
                } else if row.pitch > 0 {
                    LabeledContent("Thread", value: "\(row.name)×\(short(row.pitch)), cosmetic")
                }
                if let hole = standard.holeDiameter(row) {
                    LabeledContent("Hole", value: "⌀" + format(hole, "mm"))
                }
                // A wood screw's holes: its pilot where it is screwed in, and
                // the clearance for its shank in what it holds down.
                if let pilot = standard.woodHole(row, through: false) {
                    LabeledContent("Pilot Hole", value: "⌀" + format(pilot, "mm"))
                }
                if let shank = standard.woodHole(row, through: true) {
                    LabeledContent("Clearance Hole", value: "⌀" + format(shank, "mm"))
                }
                if standard.shape.hasLength, let b = standard.threadLength(of: row, length: fastener.length), fastener.length > b {
                    LabeledContent("Thread Length", value: format(b, "mm"))
                }
                Text(standard.source).font(.caption).foregroundStyle(.secondary)
            } else {
                Text("There is no table for \(fastener.standard) \(fastener.size).").foregroundStyle(.secondary)
            }
            Toggle("Modeled Thread", isOn: Binding(
                get: { fastener.isThreadModeled }, set: { on in changeFastener { $0.isThreadModeled = on } }
            ))
            .help("Cuts the thread as a helix; slower to build than a cosmetic one")
            if fastener.isThreadModeled {
                Toggle("Left-Handed", isOn: Binding(
                    get: { fastener.isLeftHanded }, set: { on in changeFastener { $0.isLeftHanded = on } }
                ))
            }
            LabeledContent("Seat") {
                selectionPickButton("seat", .edge, prompt: "Click the round edge the fastener sits on.") {
                    guard let picked = session.pickedSeat(in: contents) else { return "That is not the round edge of a hole." }
                    editContents("Seat \(feature.label)") { contents in
                        guard let index = contents.features.firstIndex(where: { $0.id == feature.id }),
                              case var .fastener(f) = contents.features[index].kind else { return }
                        f.seat = picked.seat
                        f.fit(to: picked.circle)
                        contents.features[index].kind = .fastener(f)
                        contents.features[index].container = picked.container
                    }
                    return nil
                }
            }
            Button("Seat on Picked Edge") {
                guard let picked = session.pickedSeat(in: contents) else { return }
                editContents("Seat \(feature.label)") { contents in
                    guard let index = contents.features.firstIndex(where: { $0.id == feature.id }),
                          case var .fastener(f) = contents.features[index].kind else { return }
                    f.seat = picked.seat
                    f.fit(to: picked.circle)
                    contents.features[index].kind = .fastener(f)
                    contents.features[index].container = picked.container
                }
            }
            .disabled(session.pickedSeat(in: contents) == nil)
            .help("Sits it on the round edge picked, facing out of its hole, following the edge, at the size that fits it")
        }
    }

    /// The holes at the same places in other bodies, each a link that
    /// selects it, to be changed on its own; and the hole carried on into
    /// one more.
    private func holeSeriesSection(_ hole: Feature.Hole) -> some View {
        Section("Series") {
            ForEach(contents.holeSeries(of: hole).filter { $0.id != feature.id }) { other in
                LabeledContent(contents.body(containing: other.id)?.label ?? other.label) {
                    Button(title(ofHole: other)) { session.selection = [other.id] }
                        .linkButtonStyle()
                        .help("Select \(other.label), the hole at the same places there: its size and depth are its own")
                }
            }
            Button("Continue Hole") { session.continueHole(feature.id, in: contents) }
                .help("Carry the hole on into the next body along it, at the same places, with a size and a depth of its own there")
        }
    }

    private func title(ofHole other: Feature) -> String {
        guard case let .hole(hole) = other.kind else { return other.label }
        return HoleRecipe(hole: hole).title
    }

    /// What is in a Hole feature's holes: each a link that selects it, its
    /// inspector having all the Fasten tool sets; or where nothing is in
    /// them yet, the Fasten tool taken up on them.
    @ViewBuilder
    private var fastenersSection: some View {
        let fastened = contents.fasteners(inHolesOf: feature)
        Section("Fasteners") {
            ForEach(fastened) { fastener in
                LabeledContent("In the Holes") {
                    Button(fastener.label) { session.selection = [fastener.id] }
                        .linkButtonStyle()
                        .help("Select \(fastener.label): its head, length, washers and nut are in its inspector")
                }
            }
            if fastened.isEmpty {
                Button("Fasten…") { session.beginFasteners(in: contents, hole: feature.id) }
                    .help("Put a screw in every hole, the size the holes are for, with the Fasten tool: a socket head cap screw unless another head is chosen, with washers under it and, through holes not threaded, a nut")
            }
        }
    }

    /// The Fasten tool's rows for this fastener in holes, a change to which
    /// is made at once: its length following what the holes need only when
    /// asked to, and holes drilled again for it with it.
    func fastenerControls() -> FastenerControls? {
        guard let tool = session.fastenerTool(editing: feature, in: contents), let (drilled, _) = tool.holeFeature else { return nil }
        let id = feature.id
        return FastenerControls(tool: tool) { [editContents] body in
            var changed = tool
            body(&changed)
            changed.followLength()
            guard changed != tool else { return }
            editContents("Change \(tool.feature.label)") { contents in
                guard let index = contents.features.firstIndex(where: { $0.id == id }) else { return }
                contents.features[index].kind = .fastener(changed.fastener)
                if let fitted = changed.fitted, let at = contents.features.firstIndex(where: { $0.id == drilled.id }) {
                    contents.features[at].kind = .hole(fitted)
                }
            }
        }
    }

    /// Where a seated fastener sits, and how it stands there.
    private func changeSeat(_ body: @escaping (inout Feature.Fastener.Seat) -> Void) {
        changeFastener { fastener in
            guard var changed = fastener.seat else { return }
            body(&changed)
            fastener.seat = changed
        }
    }

    @ViewBuilder
    private func seatSection(_ seat: Feature.Fastener.Seat) -> some View {
        Section("Seat") {
            LabeledContent("On", value: "\(seat.edge.title) of \(contents.features.first { $0.name == seat.solid }?.label ?? seat.solid)")
            number("Offset", seat.offset) { v in changeSeat { $0.offset = v } }
            number("Turn", seat.angle, unit: "°") { v in changeSeat { $0.angle = v } }
            Toggle("Flipped", isOn: Binding(get: { seat.isFlipped }, set: { on in changeSeat { $0.isFlipped = on } }))
                .help("Turns it round, to go into the hole from the other side")
            if let hole = contents.hole(under: feature.id) {
                Button("Fit \(hole.label) to It") {
                    editContents("Fit \(hole.label)") { contents in try? contents.fitHole(under: feature.id) }
                }
                .help("Makes the hole the one for this size: a clearance hole with the counterbore or countersink its head sits in, a tapped hole for a set screw, or the hole a pin, an insert or a shoulder goes into")
            }
            Button("Unseat") {
                // Left where it last stood.
                changeFastener { $0.seat = nil }
            }
        }
    }

    private func short(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }

    /// A length of the model, in the document's unit.
    private func format(_ value: Double, _ unit: String) -> String {
        unit == "mm" ? lengthUnit.said(value) : value.formatted(.number.precision(.fractionLength(0...3))) + " " + unit
    }
}

/// A sketch's dimensions and constraints.
///
/// The dimensions are editable whether or not the sketch is open: changing
/// one solves the sketch and rebuilds whatever was swept from it. Open, the
/// whole list is shown, and picking a constraint lights up what it holds.
private struct SketchInspector: View {
    var feature: Feature
    var sketch: Feature.Sketch
    var session: DocumentSession
    var editSketch: (UUID) -> Void
    var update: (Feature.Sketch, String) -> Void

    /// Why the last change to a constraint, by position, was refused.
    @State private var refusal: (constraint: Int, message: String)?
    /// What was typed after a dimension's number, handed over by its field
    /// just before the number itself.
    private let typedTolerance = TypedTolerance()
    /// Why the last equation typed for a spline, by position, or a change
    /// to its parameters, was refused.
    @State private var equationRefusal: (curve: Int, message: String)?

    private var isEditing: Bool { session.editing?.featureID == feature.id }

    /// The one spline selected, while it follows no equation: one can be
    /// typed for it here.
    private var bareSpline: Int? {
        guard isEditing, let selected = session.editing?.selected, selected.count == 1,
              SketchSelectionKind(selected[0], in: sketch.geometry) == .spline,
              sketch.equationConstraint(on: selected[0].geometry) == nil else { return nil }
        return selected[0].geometry
    }

    /// The B-spline the one thing selected is, or is a pole or a leg of,
    /// and which pole where it is one.
    private var selectedBSpline: (position: Int, curve: SketchBSpline, pole: Int?)? {
        guard isEditing, let selected = session.editing?.selected, selected.count == 1,
              let piece = sketch.geometry.piece(at: selected[0].geometry), piece.kind == .bspline,
              piece.copy == nil, piece.projection == nil, let curve = piece.bspline else { return nil }
        let element = selected[0]
        let pole: Int? = switch element.point {
        case .pole: element.index
        case .start where curve.isClamped: 0
        case .end where curve.isClamped: curve.poles.count - 1
        default: nil
        }
        return (piece.id, curve, pole)
    }

    /// Why the last change to a B-spline's degree or weight was refused.
    @State private var splineRefusal: String?
    /// Why the last change to a rectangle's corner radius was refused.
    @State private var shapeRefusal: String?

    /// The whole rounded rectangle the one thing selected is part of.
    private var selectedRoundedRectangle: SketchShape? {
        guard isEditing, let selected = session.editing?.selected, selected.count == 1, !selected[0].isFixedReference,
              let shape = sketch.shape(containing: selected[0].geometry), shape.kind.isRounded else { return nil }
        return shape
    }

    /// The radius the Rectangle tools round corners to, while one is in
    /// hand; and the corner radius of a rounded rectangle a piece of which
    /// is selected, all four corners at once, while it is one.
    @ViewBuilder private var rectangleSection: some View {
        if isEditing, let editing = session.editing, editing.tool == .rectangle || editing.tool == .centerRectangle {
            Section("Rectangle") {
                LabeledContent("Corner Radius") {
                    HStack(spacing: 4) {
                        NumberField(title: "Corner Radius", value: editing.rectangleRadius, places: 3) { value, _ in
                            if let value, value >= 0 { session.editing?.rectangleRadius = value }
                        }
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 90)
                        Text("mm").foregroundStyle(.secondary)
                    }
                }
                .help("Rounds the corners of the rectangles drawn next; 0 leaves them sharp")
            }
        } else if let shape = selectedRoundedRectangle, let radius = sketch.cornerRadius(of: shape) {
            Section("Rounded Rectangle \(shape.name)") {
                LabeledContent("Corner Radius") {
                    HStack(spacing: 4) {
                        NumberField(title: "Corner Radius", value: radius, places: 3) { value, _ in
                            guard let value, abs(value - radius) > 1e-12 else { return }
                            var changed = sketch
                            do {
                                try changed.setCornerRadius(value, of: shape)
                                shapeRefusal = nil
                                update(changed, "Change Corner Radius")
                            } catch {
                                shapeRefusal = error.localizedDescription
                            }
                        }
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 90)
                        Text("mm").foregroundStyle(.secondary)
                    }
                }
                .help("All four corners, which are held equal")
                if let shapeRefusal {
                    Text(shapeRefusal).font(.caption).foregroundStyle(.red)
                }
            }
            .onChange(of: sketch) { shapeRefusal = nil }
        }
    }

    /// A B-spline's degree, to change while its knots are evenly spaced,
    /// how many times its knots count, and the weight of the pole selected.
    @ViewBuilder private var bsplineSection: some View {
        if let (position, curve, pole) = selectedBSpline {
            Section("B-spline \(position + 1)") {
                if curve.hasUniformKnots {
                    Picker("Degree", selection: Binding(
                        get: { curve.degree },
                        set: { degree in
                            var changed = sketch
                            do {
                                try changed.setDegree(degree, of: position)
                                splineRefusal = nil
                                update(changed, "Change Degree")
                            } catch {
                                splineRefusal = error.localizedDescription
                            }
                        }
                    )) {
                        ForEach(1...max(1, min(5, curve.poles.count - 1)), id: \.self) { Text("\($0)").tag($0) }
                    }
                    .help("How smoothly the curve is drawn past its poles: 1 is its control polygon, 3 FreeCAD's usual cubic")
                } else {
                    LabeledContent("Degree", value: "\(curve.degree)")
                }
                LabeledContent("Poles", value: "\(curve.poles.count)")
                LabeledContent("Knots", value: curve.multiplicities.map { "\($0)" }.joined(separator: ", "))
                    .help("How many times each knot counts, from the start: the curve is as smooth through a knot as its degree less that")
                if let pole {
                    if sketch.constraints.tiedPoles(of: position).contains(pole) {
                        LabeledContent("Weight \(pole + 1)", value: curve.weights[pole].formatted())
                            .help("Its circle's radius, as FreeCAD ties them")
                    } else {
                        LabeledContent("Weight \(pole + 1)") {
                            NumberField(title: "Weight", value: curve.weights[pole], unit: "") { value, _ in
                                guard let value, TypedNumbers.differ(value, curve.weights[pole]) else { return }
                                var changed = sketch
                                do {
                                    try changed.setWeight(value, pole: pole, of: position)
                                    splineRefusal = nil
                                    update(changed, "Change Weight")
                                } catch {
                                    splineRefusal = error.localizedDescription
                                }
                            }
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 90)
                        }
                        .help("More draws the curve toward this pole, less lets it go; 1 for all is a plain B-spline")
                    }
                }
                if let splineRefusal {
                    Text(splineRefusal).font(.caption).foregroundStyle(.red)
                }
            }
            .onChange(of: sketch) { splineRefusal = nil }
        }
    }

    var body: some View {
        Section("Sketch") {
            LabeledContent("Geometry", value: "\(sketch.geometry.count)")
            LabeledContent("Constraints", value: "\(sketch.constraints.count)")
            if isEditing {
                // The solver's verdict is under the hint, at the top of
                // the inspector or over the canvas (`HintCard.sketch`).
                Button("Done") { session.finishSketch() }
            } else {
                Button("Edit Sketch") { editSketch(feature.id) }
            }
        }
        let dimensions = sketch.constraints.filter { $0.isDimensional && $0.isDriving }
        if !dimensions.isEmpty {
            Section("Dimensions") {
                ForEach(dimensions) { constraint in
                    let trouble = sketch.constraints.firstIndex { $0.id == constraint.id }.flatMap {
                        session.values.problem(.dimension(sketch: feature.id, constraint: $0))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        LabeledContent(title(constraint)) {
                            HStack(spacing: 4) {
                                NumberField(
                                    title: constraint.title, value: constraint.displayValue,
                                    unit: constraint.unit, formula: constraint.formula,
                                    follows: true, trouble: trouble,
                                    tolerance: constraint.displayTolerance,
                                    commitTolerance: { typedTolerance.value = $0 }
                                ) { shown, formula in
                                    if let shown {
                                        setDatum(shown, formula: formula, tolerance: typedTolerance.value, of: constraint)
                                    }
                                }
                                .labelsHidden()
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: constraint.tolerance == nil ? 90 : 140)
                                UnitText(constraint.unit).foregroundStyle(.secondary)
                            }
                        }
                        // A distance from a centerline, or across one:
                        // which of the two it is, to change here as well
                        // as by where its number was put down.
                        if let isAcross = sketch.isAcrossCenterline(constraint.id) {
                            Toggle("Across Centerline", isOn: Binding(
                                get: { isAcross },
                                set: { setAcrossCenterline($0, of: constraint) }
                            ))
                            .help("Measures the whole way across the centerline, to where the point would be on its far side: the size of what a revolve turns there, written ⌀. Off, it is how far the point is from the centerline.")
                        }
                        if let refusal, refusal.constraint == constraint.id {
                            Text(refusal.message).font(.caption).foregroundStyle(.red)
                        } else if let trouble {
                            Text(trouble).font(.caption).foregroundStyle(.red)
                        }
                    }
                }
            }
        }
        bsplineSection
        rectangleSection
        let equations = sketch.constraints.filter { $0.kind == .equation }
        if !equations.isEmpty || bareSpline != nil {
            Section("Equations") {
                ForEach(equations) { constraint in
                    equationRow(constraint)
                }
                if let curve = bareSpline {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Spline \(curve + 1)").font(.caption).foregroundStyle(.secondary)
                        EquationField(text: "") { setEquation($0, on: curve) }
                        if let equationRefusal, equationRefusal.curve == curve {
                            Text(equationRefusal.message).font(.caption).foregroundStyle(.red)
                        }
                    }
                }
            }
            // Why something was refused, until the sketch changes since.
            .onChange(of: sketch) { equationRefusal = nil }
        }
        if !sketch.patterns.isEmpty {
            Section("Mirrors and Patterns") {
                ForEach(sketch.patterns) { pattern in
                    patternRow(pattern)
                }
            }
        }
        if isEditing {
            Section("Constraints") {
                if sketch.constraints.isEmpty {
                    Text("None yet").foregroundStyle(.secondary)
                }
                ForEach(sketch.constraints) { constraint in
                    row(constraint)
                }
            }
        }
    }

    /// A mirror or a pattern: what it is and what it repeats, and, while
    /// the sketch is open, the way to change it or take it out.
    private func patternRow(_ pattern: SketchPattern) -> some View {
        let kind = SketchPatternKind(pattern.kind)
        let isOpen = session.editing?.patternEdit?.pattern.id == pattern.id
        let repeated: String = switch pattern.sources {
        case .all: "The whole sketch"
        case let .pieces(tags): tags.count == 1 ? "1 piece" : "\(tags.count) pieces"
        }
        return HStack {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(pattern.title)
                    Text(repeated).font(.caption).foregroundStyle(.secondary)
                }
            } icon: {
                Image(symbol: kind.symbol)
            }
            Spacer()
            if isEditing {
                Button(isOpen ? "Open" : "Change") { session.editSketchPattern(pattern.id) }
                    .disabled(isOpen)
                    .help("Change its count, spacing, axis or center, or what it repeats; or double-click one of its copies")
                Button("Delete", systemImage: "trash") {
                    if isOpen { session.cancelSketchPattern() }
                    var changed = sketch
                    changed.removePattern(pattern.id)
                    update(changed, "Delete \(kind.title)")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Take it out of the sketch, with its copies")
            }
        }
    }

    /// A spline's equation, to change, and each of its parameters: the
    /// value the solver fitted, or the one it is held at, with the lock
    /// that holds it or lets it go. Typing a value holds it there.
    private func equationRow(_ constraint: SketchConstraint) -> some View {
        let curve = constraint.elements.first?.geometry ?? 0
        let solver = isEditing ? session.editing?.solver : nil
        let isFlagged = solver?.flagged.contains(constraint.id) == true
        let message = equationRefusal.flatMap { $0.curve == curve ? $0.message : nil }
            ?? solver?.equations[constraint.id]?.problem
            ?? (isFlagged ? "The curve cannot follow it with the sketch's other constraints." : nil)
        return VStack(alignment: .leading, spacing: 4) {
            Text(constraint.elements.first?.describe(in: sketch.geometry) ?? "")
                .font(.caption).foregroundStyle(.secondary)
            EquationField(text: constraint.equation?.text ?? "", isTroubled: message != nil) {
                setEquation($0, on: curve)
            }
            // Its parameters, and on a curve in t where along t its ends are.
            ForEach((constraint.equation?.parameters ?? []) + (constraint.equation?.ends ?? []), id: \.name) { parameter in
                LabeledContent(parameter.name) {
                    HStack(spacing: 4) {
                        NumberField(title: parameter.name, value: parameter.value, unit: "", places: 6) { value, _ in
                            if let value, TypedNumbers.differ(value, parameter.value) || !parameter.isHeld {
                                hold(parameter.name, at: value, constraint)
                            }
                        }
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 110)
                        Button(parameter.isHeld ? "Held" : "Worked out",
                               systemImage: parameter.isHeld ? "lock.fill" : "lock.open") {
                            hold(parameter.name, at: parameter.isHeld ? nil : parameter.value, constraint)
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help(parameter.isHeld
                            ? "Held at this value. Click to have the solver work it out from the curve's points."
                            : "Worked out by the solver from the curve's points. Click to hold it at this value.")
                    }
                }
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(.red)
            }
        }
    }

    /// Holds the spline at `curve` to the equation typed, or with nothing
    /// typed lets it go; or says why the sketch cannot take it.
    private func setEquation(_ typed: String, on curve: Int) {
        let text = typed.trimmingCharacters(in: .whitespaces)
        let held = sketch.equationConstraint(on: curve)
        var changed = sketch
        do {
            if text.isEmpty {
                guard let held else { return }
                changed.removeConstraints([held])
                _ = try? changed.solve(analyze: false)
                update(changed, "Delete Equation")
            } else {
                guard text != held.flatMap({ sketch.constraints[$0].equation?.text }) else { return }
                try changed.setEquation(text, on: curve)
                update(changed, "Equation")
            }
            equationRefusal = nil
        } catch {
            equationRefusal = (curve, error.localizedDescription)
        }
    }

    /// Holds a parameter at `value`, or with nil has the solver work it out.
    private func hold(_ name: String, at value: Double?, _ constraint: SketchConstraint) {
        let curve = constraint.elements.first?.geometry ?? 0
        var changed = sketch
        do {
            try changed.holdParameter(name, at: value, constraint: constraint.id)
            equationRefusal = nil
            update(changed, value == nil ? "Work Out \(name)" : "Hold \(name)")
        } catch {
            equationRefusal = (curve, error.localizedDescription)
        }
    }

    private func title(_ constraint: SketchConstraint) -> String {
        guard constraint.name.isEmpty else { return constraint.name }
        let what = constraint.elements.map { $0.describe(in: sketch.geometry) }.joined(separator: ", ")
        return "\(constraint.type) · \(what)"
    }

    private func row(_ constraint: SketchConstraint) -> some View {
        let solver = session.editing?.solver
        let isHighlighted = session.editing?.pickedConstraints.contains { $0.id == constraint.id } == true
        return HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(constraint.title)
                Text(constraint.elements.map { $0.describe(in: sketch.geometry) }.joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if solver?.conflicting.contains(constraint.id) == true {
                Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(.red).help("Conflicts")
            } else if solver?.unsupported.contains(constraint.id) == true {
                Image(systemName: "questionmark.circle").foregroundStyle(.orange)
                    .help("Kept, but this solver does not apply it")
            }
            Button("Delete", systemImage: "trash") {
                var changed = sketch
                changed.removeConstraints([constraint.id])
                _ = try? changed.solve(analyze: false)
                update(changed, "Delete Constraint")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
        .contentShape(Rectangle())
        // Picked here or on the canvas. A plate behind it, as the form's
        // rows take no list row background.
        .background {
            if isHighlighted {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.accentColor.opacity(0.25))
                    .padding(.horizontal, -6)
                    .padding(.vertical, -3)
            }
        }
        .onTapGesture { session.highlightConstraint(constraint) }
        // Picked by the keys too, as a button is: reached by Tab with
        // keyboard navigation on, and pressed by Space or Return.
        .focusable(interactions: .activate)
        .onKeyPress(keys: [.space, .return]) { _ in
            session.highlightConstraint(constraint)
            return .handled
        }
        .accessibilityAddTraits(isHighlighted ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { session.highlightConstraint(constraint) }
    }

    /// Makes a distance from a centerline the distance across it, or back:
    /// the same dimension, its number doubled or halved and nothing moved,
    /// as one step; or says why the sketch cannot take it.
    private func setAcrossCenterline(_ across: Bool, of constraint: SketchConstraint) {
        let command: SketchConstraintCommand = across ? .acrossCenterline : .distance
        var changed = sketch
        do {
            try changed.switchDimension(constraint.id, to: command)
            refusal = nil
            update(changed, "Change to \(command.title)")
        } catch {
            refusal = (constraint.id, error.localizedDescription)
        }
    }

    private func setDatum(_ shown: Double, formula: String?, tolerance shownTolerance: SizeTolerance?, of constraint: SketchConstraint) {
        let value = constraint.datum(fromDisplay: shown)
        let tolerance = constraint.tolerance(fromDisplay: shownTolerance)
        guard abs(value - constraint.value) > 1e-12 || formula != constraint.formula
            || tolerance != constraint.tolerance?.written
        else { return }
        // A length or a radius of nothing is not a dimension.
        if !constraint.isAngle, !["DistanceX", "DistanceY"].contains(constraint.type), value <= 0 {
            refusal = (constraint.id, "It has to be more than zero.")
            return
        }
        var changed = sketch
        do {
            if abs(value - constraint.value) > 1e-12 { try changed.setDatum(value, constraint: constraint.id) }
            changed.setFormula(formula, constraint: constraint.id)
            changed.setTolerance(tolerance, constraint: constraint.id)
            refusal = nil
            update(changed, "Change Dimension")
        } catch {
            refusal = (constraint.id, error.localizedDescription)
        }
    }
}

/// The equation a sketch's spline follows, typed: taken on Return or when
/// the field is left.
private struct EquationField: View {
    var text: String
    var isTroubled = false
    var commit: (String) -> Void

    @State private var typed = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("Equation", text: $typed, prompt: Text("y = a*x^2 + c"))
            .labelsHidden()
            .font(.system(.body, design: .monospaced))
            .foregroundStyle(isTroubled ? Color.red : Color.primary)
            .focused($isFocused)
            .onSubmit(take)
            .onChange(of: isFocused) { _, focused in if !focused { take() } }
            .onChange(of: text, initial: true) { _, new in if !isFocused { typed = new } }
            .help("An equation in the sketch's x and y, such as y = a*x^2 + c or 2x^2 + y^2 = a, or two in t, such as x = r*cos(t), y = r*sin(t). Each other name is a parameter the solver fits to the curve's points; clear it to let the curve go.")
    }

    private func take() {
        if typed != text { commit(typed) }
    }
}

/// A field for a value an instance says over again: what it says, or,
/// dimmed, what the value is where nothing is said.
private struct OverrideField: View {
    var said: String
    var otherwise: String
    var commit: (String) -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(otherwise, text: $text)
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: 120)
            .focused($isFocused)
            .onSubmit { apply() }
            .onChange(of: isFocused) { _, focused in if !focused { apply() } }
            .onChange(of: said, initial: true) { _, said in text = said }
            .help("A quantity or a calculation, as in the values: 10 mm, 2 clearance")
    }

    private func apply() {
        let typed = text.trimmingCharacters(in: .whitespaces)
        if typed != said { commit(typed) }
    }
}

/// Numbers in a list, typed with commas between them, as a pattern's uneven
/// gaps or a light's wavelengths are: taken on Return or when the field is
/// left, and put back as they were where one of them is not a number.
struct NumberListField: View {
    var title: String
    var values: [Double]
    /// What the field says while empty.
    var prompt = "Even"
    /// Millimeters in one of what it shows, for lengths of the model.
    var scale = 1.0
    /// Whether they are lengths or angles, and not plain numbers, which
    /// may be of any size.
    var isMeasure = false
    var commit: ([Double]) -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(title, text: $text, prompt: Text(prompt))
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .focused($isFocused)
            .onSubmit(take)
            .onChange(of: isFocused) { _, focused in if !focused { take() } }
            .onAppear { text = said }
            .onChange(of: values) { _, new in if !isFocused { text = said(new) } }
    }

    private var shown: [Double] { values.map { $0 / scale } }

    private func said(_ values: [Double]) -> String {
        TypedNumbers.list(values.map { $0 / scale }, isMeasure: isMeasure)
    }

    /// What the field says while nobody is typing in it.
    private var said: String { said(values) }

    /// The numbers in `text`, or nil where any piece is not one.
    static func numbers(in text: String) -> [Double]? {
        let pieces = text.split { $0 == "," || $0 == ";" || $0 == " " }.map(String.init)
        var numbers = [Double]()
        for piece in pieces {
            guard let number = Double(piece) else { return nil }
            numbers.append(number)
        }
        return numbers
    }

    private func take() {
        // Left as it was, it is not a change to the numbers as rounded.
        guard text != said else { return }
        guard let numbers = Self.numbers(in: text) else {
            text = said
            return
        }
        if numbers != shown { commit(numbers.map { $0 * scale }) }
        text = said(numbers.map { $0 * scale })
    }
}

/// What a field has just handed over of what was typed after its number:
/// kept for the moment between that and the number, which comes next.
private final class TypedTolerance {
    var value: SizeTolerance?
}

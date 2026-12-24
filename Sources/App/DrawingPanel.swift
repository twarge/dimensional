// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import UniformTypeIdentifiers

/// What a sheet can be exported or copied as (`DrawingFormat`), as the
/// window names it.
extension DrawingFormat: @retroactive Identifiable {
    public var id: String { rawValue }
    var title: String { rawValue.uppercased() }
    var type: UTType {
        switch self {
        case .pdf: .pdf
        case .svg: .svg
        case .dxf: .dxf
        case .png: .png
        case .jpeg: .jpeg
        }
    }
}

/// Copy PDF, Copy SVG, Copy DXF, Copy PNG and Copy JPEG, for the menu of a drawing's
/// row: the sidebar's, and the Export sidebar's.
struct DrawingCopyButtons: View {
    var copy: (DrawingFormat) -> Void

    var body: some View {
        ForEach(DrawingFormat.allCases) { format in
            Button("Copy \(format.title)") { copy(format) }
        }
    }
}

/// A drawing's sheet on the pasteboard, as a file of one format.
enum DrawingClipboard {
    static func put(_ data: Data, as format: DrawingFormat) {
        // SVG as text as well: what draws from SVG mostly takes it pasted
        // as its text, and an editor shows it.
        let text = format == .svg ? String(data: data, encoding: .utf8) : nil
        #if os(macOS)
        let board = NSPasteboard.general
        board.clearContents()
        board.setData(data, forType: NSPasteboard.PasteboardType(format.type.identifier))
        if let text { board.setString(text, forType: .string) }
        #else
        var item: [String: Any] = [format.type.identifier: data]
        if let text { item[UTType.utf8PlainText.identifier] = text }
        UIPasteboard.general.setItems([item])
        #endif
    }
}

/// The inspector while a drawing is open: the sheet, the views on it, the
/// view that is picked, and the notes.
struct DrawingInspector: View {
    var drawing: Drawing
    var contents: DocumentContents
    var session: DocumentSession
    /// Changes the drawing as one step that Undo takes back.
    var change: (String, (inout Drawing) -> Void) -> Void
    var export: (DrawingFormat) -> Void

    private var extents: SIMD3<Double> { session.drawingGeometry.extents }
    /// The document's unit, which the model's lengths are shown in here.
    private var lengthUnit: LengthUnit { contents.lengthUnit }

    var body: some View {
        Section("Drawing") {
            TextField("Title", text: Binding(
                get: { drawing.title },
                set: { title in change("Rename Drawing") { $0.title = title } }
            ))
            LabeledContent("Name", value: drawing.name)
            TextField("Tolerance", text: Binding(
                get: { drawing.fields["tolerance"] ?? "" },
                set: { text in
                    change("Change General Tolerance") { $0.fields["tolerance"] = text.isEmpty ? nil : text }
                }
            ), prompt: Text(drawing.units.isImperial ? "±.005" : "±0.1"))
            .monospaced()
            .help("What every size without a tolerance of its own may be out by, written in the title block")
            // In a body of its own, as the scale is below: they follow the
            // views as they land, and the rest of the form is not made
            // again for it.
            Watching {
                TextField("Material", text: Binding(
                    get: { drawing.fields["material"] ?? "" },
                    set: { text in
                        change("Change Material Said") { $0.fields["material"] = text.isEmpty ? nil : text }
                    }
                ), prompt: Text(session.drawingGeometry.material.isEmpty ? "None" : session.drawingGeometry.material))
            }
            .help("What the title block gives as the material. Empty, it is what the parts drawn are made of.")
        }
        DrawingSourcesSection(drawing: drawing, contents: contents, session: session, change: change)
        sheet
        views
        if let picked = drawing.view(session.drawingView) { pickedView(picked) }
        if session.drawingDimension != nil, let picked = showing.dimension(session.drawingDimension) { pickedDimension(picked) }
        if let picked = drawing.breakItem(session.drawingBreak) { pickedBreak(picked) }
        dimensions
        notes
        Section("Export") {
            ForEach(DrawingFormat.allCases) { format in
                Button("Export as \(format.title)…") { export(format) }
            }
        }
    }

    private var sheet: some View {
        Section("Sheet") {
            Picker("Size", selection: Binding(
                get: { drawing.sheet.size },
                set: { size in resize { $0.sheet.size = size } }
            )) {
                ForEach(DrawingSheet.Size.allCases) { Text($0.title).tag($0) }
            }
            Picker("Orientation", selection: Binding(
                get: { drawing.sheet.isPortrait },
                set: { isPortrait in resize { $0.sheet.isPortrait = isPortrait } }
            )) {
                Text("Landscape").tag(false)
                Text("Portrait").tag(true)
            }
            Watching {
                Picker("Scale", selection: Binding(
                    // Zero is the one it fits the sheet at, as the model now is.
                    get: { drawing.scalesToFit ? 0 : drawing.scale },
                    set: { scale in
                        let geometry = session.drawingGeometry
                        change("Change Scale") {
                            $0.scalesToFit = scale == 0
                            if scale != 0 { $0.scale = scale }
                            $0.arrange(in: geometry)
                            $0.rearrange(extents: extents, picture: geometry.picture(of: $0))
                            // They stand clear of views that are now another size.
                            $0.arrangeDimensions(in: geometry)
                        }
                    }
                )) {
                    Text("To Fit (\(Drawing.scaleText(showing.scale)))").tag(0.0)
                    // The scale a hand-written drawing gives need not be one
                    // of the standard ones.
                    let scales = drawing.scalesToFit || Drawing.standardScales.contains(drawing.scale)
                        ? Drawing.standardScales : [drawing.scale] + Drawing.standardScales
                    ForEach(scales, id: \.self) { Text(Drawing.scaleText($0)).tag($0) }
                }
            }
            .help("To Fit works the scale out from the model each time the sheet is drawn")
            if drawing.views.contains(where: { $0.projection != nil && $0.isPlaced }) {
                Button("Arrange Views") {
                    change("Arrange Views") { drawing in
                        for index in drawing.views.indices where drawing.views[index].projection != nil {
                            drawing.views[index].isPlaced = false
                        }
                    }
                }
                .help("Puts the views where they go about Front, and keeps them there as the model changes")
            }
            Picker("Projection", selection: Binding(
                get: { drawing.angle },
                set: { angle in
                    let geometry = session.drawingGeometry
                    change("Change Projection") {
                        $0.angle = angle
                        $0.rearrange(extents: extents, picture: geometry.picture(of: $0))
                    }
                }
            )) {
                ForEach(Drawing.Angle.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Hidden lines", isOn: Binding(
                get: { drawing.showsHidden },
                set: { shows in change("Show or Hide Hidden Lines") { $0.showsHidden = shows } }
            ))
            Toggle("Decals", isOn: Binding(
                get: { drawing.showsDecals },
                set: { shows in change("Show or Hide Decals") { $0.showsDecals = shows } }
            ))
            Toggle("Shaded", isOn: Binding(
                get: { drawing.showsShading },
                set: { shows in change("Shade or Unshade Views") { $0.showsShading = shows } }
            ))
            .help("The part in its own color behind the lines of every view that does not say otherwise")
        }
    }

    /// Changes the sheet and keeps what is on it about its middle.
    private func resize(_ alter: @escaping (inout Drawing) -> Void) {
        change("Change Sheet") { drawing in
            let before = drawing.sheet.extent
            alter(&drawing)
            let shift = (drawing.sheet.extent - before) / 2
            for index in drawing.views.indices { drawing.views[index].position += shift }
        }
    }

    private var views: some View {
        Section("Views") {
            ForEach(DrawingProjection.allCases) { projection in
                Toggle(drawing.title(of: projection), isOn: Binding(
                    get: { drawing.view(showing: projection) != nil },
                    set: { isOn in
                        if isOn {
                            change("Add \(drawing.title(of: projection)) View") { $0.add(projection, extents: extents) }
                        } else if let view = drawing.view(showing: projection) {
                            change("Remove \(drawing.title(of: projection)) View") { $0.remove(view: view.id) }
                        }
                    }
                ))
                // The others are laid out about Front.
                .disabled(projection == .front && drawing.view(showing: .front) != nil)
            }
            ForEach(drawing.views.filter { $0.section != nil || $0.detail != nil || $0.flat != nil }) { view in
                Button {
                    session.drawingView = view.id
                } label: {
                    LabeledContent(title(of: view)) {
                        if session.drawingView == view.id { Image(systemName: "checkmark") }
                    }
                }
                .buttonStyle(.plain)
            }
            // Offered where what the drawing is of is sheet metal: one
            // flat pattern for each such body.
            let flattened = Set(drawing.flatViews.map { $0.flat?.body.map(contents.drawnKey) ?? sheetMetal.first })
            if let body = sheetMetal.first(where: { !flattened.contains($0) }) {
                Button("Add Flat Pattern") {
                    change("Add Flat Pattern") { drawing in
                        let added = drawing.addFlat(of: body == sheetMetal.first ? nil : body, extents: extents)
                        session.drawingView = added.id
                    }
                }
                .help("The sheet-metal part laid flat, with a line where each bend goes and a note on each")
            }
        }
    }

    /// The bodies the drawing is of that are sheet metal, by the feature at
    /// the end of each, in the order it draws them.
    private var sheetMetal: [UUID] {
        contents.bodies(drawnBy: drawing).filter { contents.isSheetMetal($0) }
    }

    /// What a view is called in the inspector: Front, a section's or a
    /// detail's letter, a picture by the picture it is.
    private func title(of view: Drawing.View) -> String {
        if view.detail != nil { return "Detail \(view.name)" }
        if view.flat != nil {
            return drawing.flatViews.count > 1 ? "Flat Pattern \(view.name)" : "Flat Pattern"
        }
        if view.section != nil { return "Section \(view.name)–\(view.name)" }
        if view.isIsometric { return (view.pictorial ?? .isometric).title }
        return view.projection?.title ?? view.name
    }

    /// Where a view's settings come from that it does not say itself: the
    /// view it is drawn as (`Drawing.parent(of:)`), or the sheet.
    private func asParent(_ view: Drawing.View, _ value: String) -> String {
        "As \(drawing.parent(of: view).map(title) ?? "the sheet") (\(value))"
    }

    /// Gives a view a scale of its own, or back the one it is drawn as;
    /// what stands about it, and about the views drawn as it is, then
    /// stands clear of them at their new size.
    private func setScale(_ view: Drawing.View, _ scale: Double?) {
        let geometry = session.drawingGeometry
        change("Change View Scale") { drawing in
            guard let index = drawing.views.firstIndex(where: { $0.id == view.id }) else { return }
            let before = drawing.views.map { drawing.scale(of: $0) }
            drawing.views[index].scale = scale
            for (other, was) in zip(drawing.views, before) where drawing.scale(of: other) != was {
                drawing.arrangeDimensions(on: other.id, in: geometry)
            }
        }
    }

    @ViewBuilder
    private func pickedView(_ view: Drawing.View) -> some View {
        let parent = drawing.parent(of: view)
        Section(view.projection != nil ? "\(title(of: view)) View" : title(of: view)) {
            if let flat = view.flat { flatControls(view, flat) }
            if view.isIsometric {
                Picker("Picture", selection: Binding(
                    get: { view.pictorial ?? .isometric },
                    set: { picture in alter(view, "Change Picture") { $0.pictorial = picture == .isometric ? nil : picture } }
                )) {
                    ForEach(Drawing.Pictorial.allCases) { Text($0.title).tag($0) }
                }
                .help("How the part is turned to show three sides at once: alike in an isometric, the one running back half as long in a dimetric")
            }
            // A detail's scale is its own, larger than what it is of: below.
            if view.detail == nil {
                let inherited = parent.map { drawing.scale(of: $0) } ?? drawing.scale
                let scales = Set(Drawing.standardScales.filter { $0 <= inherited * 10 && $0 >= inherited / 20 } + [view.scale ?? inherited])
                    .sorted(by: >)
                Picker("Scale", selection: Binding(get: { view.scale }, set: { setScale(view, $0) })) {
                    Text(asParent(view, Drawing.scaleText(inherited))).tag(Double?.none)
                    Divider()
                    ForEach(scales, id: \.self) { Text(Drawing.scaleText($0)).tag(Double?.some($0)) }
                }
                .help("This view's own scale, said under it; or the scale of the view it is drawn as")
            }
            Picker("Hidden lines", selection: Binding(
                get: { view.showsHidden },
                set: { shows in alter(view, "Show or Hide Hidden Lines") { $0.showsHidden = shows } }
            )) {
                Text(asParent(view, (parent.map { drawing.showsHidden(in: $0) } ?? drawing.showsHidden) ? "shown" : "not shown"))
                    .tag(Bool?.none)
                Text("Shown").tag(Bool?.some(true))
                Text("Not shown").tag(Bool?.some(false))
            }
            // A section shows what its plane cut, which no decal is on; a
            // detail shows its parent's lines alone; a flat pattern is of
            // the part laid flat, which no decal is on either.
            if view.section == nil, view.detail == nil, view.flat == nil {
                Picker("Decals", selection: Binding(
                    get: { view.showsDecals },
                    set: { shows in alter(view, "Show or Hide Decals") { $0.showsDecals = shows } }
                )) {
                    Text(asParent(view, (parent.map { drawing.showsDecals(in: $0) } ?? drawing.showsDecals) ? "shown" : "not shown"))
                        .tag(Bool?.none)
                    Text("Shown").tag(Bool?.some(true))
                    Text("Not shown").tag(Bool?.some(false))
                }
            }
            if view.flat == nil {
            Picker("Shaded", selection: Binding(
                get: { view.showsShading },
                set: { shows in alter(view, "Shade or Unshade View") { $0.showsShading = shows } }
            )) {
                Text(asParent(view, (parent.map { drawing.showsShading(in: $0) } ?? drawing.showsShading) ? "shaded" : "not shaded"))
                    .tag(Bool?.none)
                Text("Shaded").tag(Bool?.some(true))
                Text("Not shaded").tag(Bool?.some(false))
            }
            .help("The part in its own color behind this view's lines")
            }
            if view.detail == nil, !view.isIsometric, view.flat == nil {
                Picker("Ordinates", selection: Binding(
                    get: { view.ordinates },
                    set: { shows in alter(view, "Change Ordinates") { $0.ordinates = shows } }
                )) {
                    Text("As the sheet").tag(Bool?.none)
                    Text("On").tag(Bool?.some(true))
                    Text("Off").tag(Bool?.some(false))
                }
                .help("Whether this view gets ordinates for what the design leaves unplaced, when the drawing dimensions itself")
            }
            if let detail = view.detail {
                detailControls(view, detail)
            } else if let section = view.section {
                Picker("Cut square to", selection: Binding(
                    get: { section.axis },
                    set: { axis in
                        alterSection(view, "Change Section") {
                            $0.axis = axis
                            $0.tilt = 0
                            $0.position = session.drawingGeometry.origin[axis == .x ? 0 : axis == .y ? 1 : 2]
                        }
                    }
                )) {
                    ForEach(drawing.sectionAxes(of: section.parent)) { Text($0.title).tag($0) }
                }
                LabeledContent("Position") {
                    HStack(spacing: 4) {
                        TextField("Position", value: Binding(
                            get: { lengthUnit.length(section.position) },
                            set: { position in alterSection(view, "Move Section") { $0.position = lengthUnit.millimeters(position) } }
                        ), format: .number.precision(.fractionLength(0...lengthUnit.digits)))
                        .monospaced()
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        Text(lengthUnit.symbol).foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Slope") {
                    HStack(spacing: 4) {
                        TextField("Slope", value: Binding(
                            get: { section.tilt },
                            set: { tilt in
                                let pivot = session.drawingGeometry.origin
                                guard let frame = drawing.view(section.parent).map({ drawing.baseFrame(of: $0) }) else { return }
                                alterSection(view, "Slope Section") {
                                    $0.slope(to: min(max(tilt, -89), 89), about: pivot, seenThrough: frame)
                                }
                            }
                        ), format: .number.precision(.fractionLength(0...3)))
                        .monospaced()
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        Text("°").foregroundStyle(.secondary)
                    }
                }
                .help("How far the cutting line is turned from square, counterclockwise on the view it was cut on")
                Toggle("Look the other way", isOn: Binding(
                    get: { section.isFlipped },
                    set: { flipped in alterSection(view, "Flip Section") { $0.isFlipped = flipped } }
                ))
            } else if view.flat == nil {
                let axes = drawing.sectionAxes(of: view.id)
                if !axes.isEmpty {
                    Menu("Add Section") {
                        ForEach(axes) { axis in
                            Button("Cut Square to \(axis.title)") { addSection(of: view.id, axis: axis) }
                        }
                    }
                }
            }
            let breakAxes = drawing.breakAxes(of: view.id)
            if !breakAxes.isEmpty {
                Menu("Add Break") {
                    ForEach(breakAxes) { axis in
                        Button("Break Along \(axis.title)") { addBreak(on: view.id, along: axis) }
                    }
                    Divider()
                    ForEach(breakAxes) { axis in
                        Button("Break Along \(axis.title) to Fit a Larger Scale") { breakToFit(view.id, along: axis) }
                    }
                }
                .help("Leave out a stretch of the part and close the view up, so that a long part can be drawn larger")
            }
            // A detail's middle is a place in the model, which a flat
            // pattern does not show where the model has it.
            if view.detail == nil, view.flat == nil {
                Button("Add Detail…") { session.toggleDetailing() }
                    .help("Press on a view where the detail's middle goes and drag out to how far it reaches")
            }
            if view.projection != .front {
                Button("Remove View", role: .destructive) {
                    change("Remove View") { $0.remove(view: view.id) }
                    session.drawingView = nil
                }
            }
        }
    }

    private func alter(_ view: Drawing.View, _ action: String, _ alter: @escaping (inout Drawing.View) -> Void) {
        change(action) { drawing in
            guard let index = drawing.views.firstIndex(where: { $0.id == view.id }) else { return }
            alter(&drawing.views[index])
        }
    }

    /// The K-factor the document's own unfolding of the body `id` is in
    /// lays it flat at, where it has one.
    private func unfoldKFactor(_ id: UUID) -> Double? {
        guard let body = contents.body(containing: id) else { return nil }
        let names = Set(body.features.compactMap { contents.feature($0)?.name })
        for feature in contents.features.reversed() where !feature.isSuppressed {
            if case let .unfold(unfold) = feature.kind, names.contains(unfold.face.source) { return unfold.kFactor }
        }
        return nil
    }

    private func alterFlat(_ view: Drawing.View, _ action: String, _ alter: @escaping (inout Drawing.View.Flat) -> Void) {
        self.alter(view, action) { view in
            guard case var .flat(flat) = view.kind else { return }
            alter(&flat)
            view.kind = .flat(flat)
        }
    }

    /// A flat pattern's body, how it is laid flat, and how its bends are
    /// said; or why it cannot be drawn.
    @ViewBuilder
    private func flatControls(_ view: Drawing.View, _ flat: Drawing.View.Flat) -> some View {
        let geometry = session.drawingGeometry
        if let problem = geometry.flatProblems[view.id] {
            Text(problem).foregroundStyle(.secondary)
        }
        if sheetMetal.count > 1 {
            Picker("Body", selection: Binding(
                get: { flat.body.map(contents.drawnKey) ?? sheetMetal.first },
                set: { body in alterFlat(view, "Change Flat Pattern") { $0.body = body == sheetMetal.first ? nil : body } }
            )) {
                ForEach(sheetMetal, id: \.self) { id in
                    Text(contents.feature(id).map { $0.bodyName ?? $0.label } ?? "?").tag(UUID?.some(id))
                }
            }
        }
        let stockK = (flat.body ?? sheetMetal.first).map(unfoldKFactor) ?? nil
        LabeledContent("K-factor") {
            TextField("K-factor", value: Binding(
                get: { flat.kFactor },
                set: { k in
                    alterFlat(view, "Change K-Factor") { $0.kFactor = k.map { min(max($0, 0), 1) } }
                }
            ), format: .number.precision(.fractionLength(0...3)), prompt: Text(
                (stockK ?? Drawing.View.Flat.standardKFactor).formatted(.number.precision(.fractionLength(0...3)))
            ))
            .monospaced()
            .labelsHidden()
            .multilineTextAlignment(.trailing)
        }
        .help("How far through the thickness, from the inside of a bend, the line lies that neither stretches nor shrinks. Empty, it is the document's Unfold of the part, or 0.5")
        if let pattern = geometry.flats[view.id] {
            LabeledContent("Thickness", value: drawing.figures.length(pattern.thickness) + " " + drawing.units.symbol)
            LabeledContent("Bends", value: "\(pattern.bends.count)")
        }
        Picker("Bends said by", selection: Binding(
            get: { flat.bends },
            set: { bends in alterFlat(view, "Change Bend Notes") { $0.bends = bends } }
        )) {
            ForEach(Drawing.View.Flat.Bends.allCases) { Text($0.title).tag($0) }
        }
        .help("A note on each bend line, its direction, angle and inside radius; or a number on each and a table of them beside the view; or the lines alone")
        Toggle("Tangent lines", isOn: Binding(
            get: { flat.showsTangents },
            set: { shows in alterFlat(view, "Show or Hide Tangent Lines") { $0.showsTangents = shows } }
        ))
        .help("Where each bend leaves the flat and where it meets the next, either side of its bend line")
    }

    private func alterSection(
        _ view: Drawing.View, _ action: String, _ alter: @escaping (inout Drawing.View.Section) -> Void
    ) {
        self.alter(view, action) { view in
            guard case var .section(section) = view.kind else { return }
            alter(&section)
            view.kind = .section(section)
        }
    }

    /// A detail's scale and how far its circle reaches.
    @ViewBuilder
    private func detailControls(_ view: Drawing.View, _ detail: Drawing.View.Detail) -> some View {
        let parentScale = drawing.view(detail.parent).map { drawing.scale(of: $0) } ?? drawing.scale
        let scale = drawing.scale(of: view)
        // Larger than the parent's: what a detail is for.
        let scales = Set(Drawing.standardScales.filter { $0 > parentScale * (1 + 1e-9) } + [scale]).sorted(by: >)
        Picker("Scale", selection: Binding(
            get: { scale },
            set: { scale in alter(view, "Change Detail Scale") { $0.scale = scale } }
        )) {
            ForEach(scales, id: \.self) { Text(Drawing.scaleText($0)).tag($0) }
        }
        LabeledContent("Radius") {
            HStack(spacing: 4) {
                TextField("Radius", value: Binding(
                    get: { lengthUnit.length(detail.radius) },
                    set: { radius in
                        guard radius > 0 else { return }
                        alter(view, "Change Detail Radius") { view in
                            guard case var .detail(detail) = view.kind else { return }
                            detail.radius = lengthUnit.millimeters(radius)
                            view.kind = .detail(detail)
                        }
                    }
                ), format: .number.precision(.fractionLength(0...lengthUnit.digits)))
                .monospaced()
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                Text(lengthUnit.symbol).foregroundStyle(.secondary)
            }
        }
        .help("How far the circle reaches about its middle, in the model")
    }

    /// Breaks the view where it is plain and goes up to the largest scale
    /// the sheet then has room for.
    private func breakToFit(_ view: UUID, along axis: SectionPlane.Axis) {
        let geometry = session.drawingGeometry
        change("Break to Fit") { drawing in
            guard drawing.breakToFit(view, along: axis, in: geometry) != nil else { return }
            drawing.arrangeDimensions(in: geometry)
            session.drawingBreak = drawing.breaks.last { $0.axis == axis && $0.views.contains(view) }?.id
        }
    }

    private func addBreak(on view: UUID, along axis: SectionPlane.Axis) {
        let geometry = session.drawingGeometry
        change("Add Break") { drawing in
            if let made = drawing.addBreak(on: view, along: axis, in: geometry) { session.drawingBreak = made.id }
        }
    }

    /// The break that is picked: the stretch it leaves out, how its lines
    /// are drawn, and the views it shortens.
    @ViewBuilder
    private func pickedBreak(_ picked: Drawing.Break) -> some View {
        Section("Break Along \(picked.axis.title)") {
            breakEnd("From", picked.from, "Move Break") { value, made in made.from = min(value, made.to - 1e-3) }
            breakEnd("To", picked.to, "Move Break") { value, made in made.to = max(value, made.from + 1e-3) }
            LabeledContent("Left out", value: "\((picked.to - picked.from).formatted(.number.precision(.fractionLength(0...3)))) mm")
            Picker("Line", selection: Binding(
                get: { picked.style },
                set: { style in alterBreak(picked, "Change Break Line") { $0.style = style } }
            )) {
                ForEach(Drawing.Break.Style.allCases) { Text($0.title).tag($0) }
            }
            ForEach(drawing.views.filter { drawing.canBreak($0, along: picked.axis) }) { view in
                Toggle("Shortens \(view.name)", isOn: Binding(
                    get: { picked.views.contains(view.id) },
                    set: { on in
                        // A break that shortens nothing is no break: the
                        // last view stays.
                        guard on || picked.views.count > 1 else { return }
                        alterBreak(picked, on ? "Break View" : "Unbreak View") { made in
                            made.views.removeAll { $0 == view.id }
                            if on { made.views.append(view.id) }
                        }
                    }
                ))
            }
            LabeledContent("Gap") {
                HStack(spacing: 4) {
                    TextField("Gap", value: Binding(
                        get: { drawing.breakGap },
                        set: { gap in
                            guard gap >= 0 else { return }
                            let geometry = session.drawingGeometry
                            change("Change Break Gap") { drawing in drawing.changeBreaks(in: geometry) { $0.breakGap = gap } }
                        }
                    ), format: .number.precision(.fractionLength(0...2)))
                    .monospaced()
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    Text("mm").foregroundStyle(.secondary)
                }
            }
            .help("How far apart the pieces either side of every break are drawn, on the sheet")
            Toggle("Mark dimensions across breaks", isOn: Binding(
                get: { drawing.marksBrokenDimensions },
                set: { marks in change("Mark Dimensions Across Breaks") { $0.marksBrokenDimensions = marks } }
            ))
            .help("A small S in the line of a dimension that crosses a break, to say it is longer than it is drawn")
            Button("Remove Break", role: .destructive) {
                let geometry = session.drawingGeometry
                change("Remove Break") { drawing in
                    drawing.changeBreaks(in: geometry) { $0.breaks.removeAll { $0.id == picked.id } }
                }
                session.drawingBreak = nil
            }
        }
    }

    private func breakEnd(
        _ title: String, _ value: Double, _ action: String, _ set: @escaping (Double, inout Drawing.Break) -> Void
    ) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField(title, value: Binding(
                    get: { lengthUnit.length(value) },
                    set: { value in
                        guard let picked = drawing.breakItem(session.drawingBreak) else { return }
                        alterBreak(picked, action) { set(lengthUnit.millimeters(value), &$0) }
                    }
                ), format: .number.precision(.fractionLength(0...lengthUnit.digits)))
                .monospaced()
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                Text(lengthUnit.symbol).foregroundStyle(.secondary)
            }
        }
        .help("Where the stretch left out starts or stops along the model's axis")
    }

    private func alterBreak(_ picked: Drawing.Break, _ action: String, _ alter: @escaping (inout Drawing.Break) -> Void) {
        let geometry = session.drawingGeometry
        change(action) { drawing in
            drawing.changeBreaks(in: geometry) { drawing in
                guard let index = drawing.breaks.firstIndex(where: { $0.id == picked.id }) else { return }
                alter(&drawing.breaks[index])
            }
        }
    }

    private func addSection(of parent: UUID, axis: SectionPlane.Axis) {
        let geometry = session.drawingGeometry
        change("Add Section") { drawing in
            if let added = drawing.addSection(of: parent, axis: axis, in: geometry) { session.drawingView = added.id }
        }
    }

    /// The drawing with the dimensions the sheet shows: the ones it works
    /// out for itself, while it does that.
    private var showing: Drawing { session.showing(drawing) }


    /// The dimensions on the sheet, each by what it says and the view it
    /// is on, and the commands that make them and set them straight.
    private var dimensions: some View {
        Section("Dimensions") {
            Toggle("Automatic", isOn: Binding(
                get: { drawing.isAutomatic },
                set: { isOn in
                    let geometry = session.drawingGeometry
                    change(isOn ? "Dimension Automatically" : "Dimension by Hand") { $0.setAutomatic(isOn, in: geometry) }
                    session.drawingDimension = nil
                }
            ))
            .help("The drawing dimensions itself from what its views show, and follows the model. Changing a dimension by hand turns this off and keeps them as they are; turning it on again replaces them all")
            .disabled(drawing.dimensionable().isEmpty)
            if drawing.isAutomatic {
                Picker("From", selection: Binding(
                    get: { drawing.dimensionsFrom },
                    set: { from in change("Change Dimensioning") { $0.dimensionsFrom = from } }
                )) {
                    ForEach(Drawing.DimensionSource.allCases) { Text($0.title).tag($0) }
                }
                .help("Design Intent gives the numbers the history drives each body by, and reads a body with no history from its lines. Lines Only reads every body from its lines, as drawings did before")
            }
            // Which bodies have a history to dimension them by is the views'
            // to say, and only this follows them as they land: the rest of
            // the form is not made again for it.
            LengthsPicker(drawing: drawing, session: session, change: change)
            Picker("Names", selection: Binding(
                get: { drawing.valueNames },
                set: { names in change("Change Dimension Names") { $0.valueNames = names } }
            )) {
                ForEach(Drawing.ValueNames.allCases) { Text($0.title).tag($0) }
            }
            .help("Whether a dimension that gives one of the document's named values, such as plate width, says the name: small under the size, or in its place")
            Picker("Units", selection: Binding(
                get: { drawing.units },
                set: { units in change("Change Units") { $0.units = units; $0.decimals = nil } }
            )) {
                ForEach(LengthUnit.allCases) { unit in
                    Text(unit == lengthUnit ? "\(unit.title) (the Document's)" : unit.title).tag(unit)
                }
            }
            .help("What the dimensions are said in: the document's unit unless the drawing says another. The model is the same whichever it is; an inch drawing says its sizes in decimal inches, as ASME Y14.5 writes them, for a shop that works in inches")
            Stepper("Decimals: \(drawing.decimals ?? drawing.units.usualPlaces)", value: Binding(
                get: { drawing.decimals ?? drawing.units.usualPlaces },
                set: { places in change("Change Decimals") { $0.decimals = places == $0.units.usualPlaces ? nil : places } }
            ), in: 0...6)
            .help(drawing.units.isImperial
                ? "How many places after the point a size is said to, the zeros kept: .250 is three"
                : "How many places after the point a size is said to at most, the zeros after it dropped")
            if drawing.isAutomatic {
                Toggle("Ordinates for everything else", isOn: Binding(
                    get: { drawing.ordinates.isOn },
                    set: { isOn in change(isOn ? "Add Ordinates" : "Remove Ordinates") { $0.ordinates.isOn = isOn } }
                ))
                .help("Adds ordinate dimensions from the datum for features the design does not locate")
            } else {
                Button("Add Ordinates") {
                    let geometry = session.drawingGeometry
                    change("Add Ordinates") { _ = $0.addOrdinates(in: geometry) }
                }
                .help("Adds ordinate dimensions from the datum, once, for what this drawing's own dimensions leave unplaced")
                .disabled(drawing.dimensionable().isEmpty)
            }
            if drawing.ordinates.isOn || !drawing.isAutomatic || drawing.views.contains(where: { $0.ordinates == true }) {
                Picker("Datum", selection: Binding(
                    get: { drawing.ordinates.datum == .corner },
                    set: { isCorner in change("Change Datum") { $0.ordinates.datum = isCorner ? .corner : .origin } }
                )) {
                    Text("Object Origin").tag(false)
                    Text("Corner").tag(true)
                }
                .help("What ordinates count from: the origin of what is drawn, or each view's lower left corner")
            }
            DimensionList(drawing: drawing, session: session, change: change)
            NotShownRow(drawing: drawing, session: session, change: change)
            // One that dimensions itself sets them out itself.
            if !drawing.dimensions.isEmpty {
                Button("Tidy Dimensions") {
                    let geometry = session.drawingGeometry
                    change("Tidy Dimensions") { $0.arrangeDimensions(in: geometry) }
                }
            }
            if !drawing.dimensions.isEmpty || drawing.isAutomatic {
                Button("Remove All Dimensions", role: .destructive) {
                    change("Remove Dimensions") {
                        $0.isAutomatic = false
                        $0.dimensions = []
                    }
                    session.drawingDimension = nil
                }
            }
        }
    }

    /// The dimension that is picked: what it says, each size with what the
    /// model says it may be out by, and how many it speaks for.
    @ViewBuilder
    private func pickedDimension(_ dimension: Drawing.Dimension) -> some View {
        let measure = session.measure(dimension, of: drawing)
        Section("Dimension") {
            LabeledContent("Says", value: measure.map { Drawing.text(of: dimension, measuring: $0, figures: drawing.figures) } ?? Drawing.lostText)
            // Each size it says: typed over, where a number of the history
            // gives it, to change the model; and where none does, why not.
            DimensionFigureRows(dimension: dimension, drawing: showing, contents: contents, session: session)
            if measure == nil {
                Label(
                    "What it measured between is no longer on its view. The sheet marks where it was; remove it, or dimension the view again.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            Stepper("Alike: \(dimension.count)", value: Binding(
                get: { dimension.count },
                set: { count in alter(dimension, "Change Count") { $0.count = max(1, count) } }
            ), in: 1...99)
            TextField("Fit", text: Binding(
                get: { dimension.fit },
                set: { fit in alter(dimension, "Change Fit") { $0.fit = fit.trimmingCharacters(in: .whitespaces) } }
            ), prompt: Text("H7"))
            .monospaced()
            if dimension.kind != .hole {
                Toggle("Reference", isOn: Binding(
                    get: { dimension.isReference },
                    set: { isOn in alter(dimension, "Change Dimension") { $0.isReference = isOn } }
                ))
                .help("Writes the size in brackets, as one that other dimensions already hold: said for whoever reads the sheet, and nothing is made to it")
            }
            if dimension.kind == .horizontal || dimension.kind == .vertical, dimension.anchors.count == 2 {
                Toggle("Ordinate", isOn: Binding(
                    get: { dimension.isOrdinate },
                    set: { isOn in alter(dimension, "Change Dimension") { $0.isOrdinate = isOn } }
                ))
            }
            Button("Remove Dimension", role: .destructive) {
                let geometry = session.drawingGeometry
                change("Remove Dimension") {
                    $0.ownDimensions(in: geometry)
                    $0.remove(dimension: dimension.id)
                }
                session.drawingDimension = nil
            }
        }
    }

    private func alter(_ dimension: Drawing.Dimension, _ action: String, _ alter: @escaping (inout Drawing.Dimension) -> Void) {
        let geometry = session.drawingGeometry
        change(action) { drawing in
            drawing.ownDimensions(in: geometry)
            guard let index = drawing.dimensions.firstIndex(where: { $0.id == dimension.id }) else { return }
            alter(&drawing.dimensions[index])
        }
    }

    private var notes: some View {
        Section("Notes") {
            ForEach(drawing.notes) { note in
                HStack {
                    TextField("Note", text: Binding(
                        get: { note.text },
                        set: { text in
                            change("Edit Note") { drawing in
                                guard let index = drawing.notes.firstIndex(where: { $0.id == note.id }) else { return }
                                drawing.notes[index].text = text
                            }
                        }
                    ))
                    .labelsHidden()
                    Button("Remove Note", systemImage: "minus.circle") {
                        change("Remove Note") { $0.notes.removeAll { $0.id == note.id } }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
            }
            Button("Add Note") {
                change("Add Note") { drawing in
                    // Down the left of the sheet, inside the frame, each
                    // under the last.
                    let top = drawing.sheet.extent.y - DrawingSheet.margin - 12
                    drawing.notes.append(Drawing.Note(
                        text: "Note", position: SIMD2(DrawingSheet.margin + 8, top - 7 * Double(drawing.notes.count))
                    ))
                }
            }
        }
    }
}

/// The numbers the history drives the bodies by that no view shows true,
/// so that the drawing leaves them off: each with the view that would show
/// it, to add. A view of its own, so that only it follows the sheet.
struct NotShownRow: View {
    var drawing: Drawing
    var session: DocumentSession
    var change: (String, (inout Drawing) -> Void) -> Void

    var body: some View {
        // There whenever the drawing dimensions itself by the history, the
        // same row however many it has: the form is laid out again whole
        // when a row comes or goes, and the count comes in with the views.
        if drawing.isAutomatic, drawing.dimensionsFrom == .history {
            let missing = session.driversNotShown(of: drawing)
            DisclosureGroup {
                if missing.isEmpty {
                    Text("Every number is shown").foregroundStyle(.secondary)
                }
                ForEach(missing, id: \.id) { driver in
                    LabeledContent("\(Drawing.lengthText(driver.value)) · \(driver.label)") {
                        if let projection = drawing.viewToAdd(showing: driver) {
                            Button("Add \(drawing.title(of: projection)) View") {
                                let extents = session.drawingGeometry.extents
                                change("Add \(drawing.title(of: projection)) View") { $0.add(projection, extents: extents) }
                            }
                            .buttonStyle(.borderless)
                        } else {
                            Text("Needs a section").foregroundStyle(.secondary)
                        }
                    }
                }
            } label: {
                LabeledContent("Not Shown") { Text(missing.count, format: .number) }
            }
            .help("Numbers that drive the model but that no view shows at their true size. A view square to each would show it")
        }
    }
}

/// How lengths read from the lines are set out, when there are any: of
/// every body, or only of those with no history to give theirs.
struct LengthsPicker: View {
    var drawing: Drawing
    var session: DocumentSession
    var change: (String, (inout Drawing) -> Void) -> Void

    var body: some View {
        let geometry = session.drawingGeometry
        let driven = geometry.drivers.filter { !$0.isEmpty }.count
        let readFromLines = drawing.dimensionsFrom == .shapes || driven < geometry.features.count
        if readFromLines {
            Picker(drawing.dimensionsFrom == .history && driven > 0 ? "Lengths (no history)" : "Lengths", selection: Binding(
                get: { drawing.scheme },
                set: { scheme in change("Change Dimensioning") { $0.scheme = scheme } }
            )) {
                ForEach(Drawing.Scheme.allCases) { Text($0.title).tag($0) }
            }
            .help("How lengths read from the lines are set out: each from one side, each from the one before, or as figures counted from zero. A body with a history is dimensioned as it was designed")
        }
    }
}

/// The dimensions on a sheet, each by what it says and the view it is on.
/// A view of its own: the ones a drawing works out for itself come in from
/// away from the main thread when its views do, and only this list is to
/// be made again for them, not the whole inspector. Those, and any long
/// list, are folded away until asked for, so that the form keeps its shape
/// as they come and go: each row is laid out with the whole form, which on
/// a big drawing is slow.
struct DimensionList: View {
    var drawing: Drawing
    var session: DocumentSession
    var change: (String, (inout Drawing) -> Void) -> Void

    @State private var isUnfolded = false
    /// The most dimensions listed without being folded away.
    private static let listedAtOnce = 12

    var body: some View {
        let listed = session.showing(drawing).dimensions
        if drawing.isAutomatic || listed.count > Self.listedAtOnce {
            DisclosureGroup(isExpanded: $isUnfolded) {
                dimensionRows(listed)
            } label: {
                // The same however many there are, so that the form keeps
                // its shape when they come in.
                Text("Each Dimension")
            }
        } else {
            dimensionRows(listed)
        }
    }

    /// A row for each of `dimensions`: what it says, on which view, and a
    /// button to remove it.
    private func dimensionRows(_ dimensions: [Drawing.Dimension]) -> some View {
        ForEach(dimensions) { dimension in
            let view = drawing.view(dimension.view)
            let measure = session.measure(dimension, of: drawing)
            HStack {
                Button {
                    session.drawingDimension = dimension.id
                } label: {
                    LabeledContent(measure.map { Drawing.text(of: dimension, measuring: $0, figures: drawing.figures) } ?? Drawing.lostText) {
                        if measure == nil { Image(systemName: "exclamationmark.triangle") }
                        Text(view?.name.capitalized ?? "")
                        if session.drawingDimension == dimension.id { Image(systemName: "checkmark") }
                    }
                }
                .buttonStyle(.plain)
                // What it measured between is not on its view any more.
                .foregroundStyle(measure == nil ? .secondary : .primary)
                // What drives it in the history, to be found there.
                if let driver = dimension.driver.flatMap({ session.drawingGeometry.driver(called: $0) }) {
                    Button("intent") { session.selection = [driver.feature] }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .help(driver.isReference
                            ? "A reference dimension of \(driver.label). Selects it in the history"
                            : "Given by \(driver.label)\(driver.valueName.map { " · \($0)" } ?? ""). Selects it in the history")
                }
                Button("Remove Dimension", systemImage: "minus.circle") {
                    let geometry = session.drawingGeometry
                    change("Remove Dimension") {
                        $0.ownDimensions(in: geometry)
                        $0.remove(dimension: dimension.id)
                    }
                    if session.drawingDimension == dimension.id { session.drawingDimension = nil }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
            }
        }
    }
}

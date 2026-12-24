// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// The settings of a pattern or holes being set up: in the inspector when
// it is up beside the canvas, and otherwise in a card over the canvas, as
// an extrusion's are (`ExtrudeInspector`, `ExtrudePanel`). Numbers take the
// document's named values, and a calculation that names one is kept so that
// what is made follows it.

/// A tool's header and its rows, as a form in the inspector or a card over
/// the canvas.
struct ToolCard<Rows: View>: View {
    var title: String
    var symbol: Symbol
    var subtitle: String?
    var canFinish: Bool
    var failure: String?
    var isPanel: Bool
    /// Changing a feature already made, rather than adding one.
    var isEditing = false
    var cancel: () -> Void
    var done: () -> Void
    @ViewBuilder var rows: () -> Rows
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if isPanel {
            let palette = CanvasPalette(scheme)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(title, symbol: symbol).font(.system(size: 12, weight: .semibold))
                    Spacer()
                    if let subtitle { Text(subtitle).font(.system(size: 10.5)).foregroundStyle(.secondary) }
                }
                rows()
                    .font(.system(size: 11))
                    .controlSize(.small)
                failureLabel
            }
            .padding(10)
            .frame(width: 280, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.card)
                    .shadow(color: palette.tileShadow, radius: 3, y: 1)
            )
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.cardEdge))
        } else {
            Form {
                // What the tool expects, while the hint is here.
                InspectorHint()
                Section {
                    HStack(spacing: 8) {
                        Label(title, symbol: symbol).font(.headline).toolTitle()
                        Spacer(minLength: 8)
                        Button("Cancel", action: cancel).help("Put the history back as it was (Esc)")
                        Button("Done", action: done)
                            .buttonStyle(.borderedProminent)
                            .disabled(!canFinish)
                            .help(isEditing
                                ? "Put the change into the history as one step (Return)"
                                : "Add it to the history as one step (Return)")
                    }
                    if let subtitle { Text(subtitle).foregroundStyle(.secondary) }
                }
                Section(title) { rows() }
                if failure != nil { Section { failureLabel } }
            }
            .formStyle(.grouped)
        }
    }

    @ViewBuilder private var failureLabel: some View {
        if let failure {
            Label(failure, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }
}

/// A number with its unit, taking named values and calculations.
struct ToolNumber: View {
    var title: String
    var value: Double
    var unit: String
    var formula: String?
    var places = 3
    var commit: (Double, String?) -> Void

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                NumberField(title: title, value: value, unit: unit, formula: formula, places: places, follows: formula != nil) { value, formula in
                    if let value { commit(value, formula) }
                }
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 72)
                if !unit.isEmpty { UnitText(unit).foregroundStyle(.secondary).fixedSize() }
            }
        }
    }
}

/// A whole number to step, as a count of copies is.
private struct ToolCount: View {
    var title: String
    var value: Int
    var range: ClosedRange<Int>
    var commit: (Int) -> Void

    var body: some View {
        LabeledContent(title) {
            Stepper(value: Binding(get: { value }, set: { commit($0) }), in: range) {
                Text("\(value)").monospacedDigit()
            }
        }
    }
}

/// A direction said shortly: "X", "−Z", or its numbers.
func directionName(_ direction: SIMD3<Double>) -> String {
    let unit = simd_length(direction) > 1e-12 ? simd_normalize(direction) : direction
    for (axis, name) in ["X", "Y", "Z"].enumerated() where abs(abs(unit[axis]) - 1) < 1e-9 {
        return (unit[axis] < 0 ? "−" : "") + name
    }
    return (0..<3).map { unit[$0].formatted(.number.precision(.fractionLength(0...3))) }.joined(separator: ", ")
}

// MARK: Pattern

struct PatternSettings: View {
    var tool: PatternTool
    var failure: String?
    var session: DocumentSession
    var isPanel: Bool
    @Environment(\.lengthUnit) private var lengthUnit

    private var draft: PatternDraft { tool.draft }

    var body: some View {
        ToolCard(
            title: tool.heading, symbol: tool.symbol, subtitle: "Repeats \(tool.subject)", canFinish: true,
            failure: failure, isPanel: isPanel, isEditing: tool.isEditing,
            cancel: { session.cancelPattern() }, done: { session.finishPattern() }
        ) {
            Picker("Kind", selection: Binding(get: { draft.kind }, set: { session.setPatternKind($0) })) {
                ForEach(PatternKind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if tool.hasFeatures {
                Picker("Repeat", selection: Binding(get: { draft.isWholeSolid }, set: { session.setPatternWhole($0) })) {
                    Text("Features").tag(false)
                    Text("Whole Solid").tag(true)
                }
                .pickerStyle(.segmented)
                .help("Repeat the features picked, or the whole solid they are on")
            }
            // Copies of an instance, a part or a pattern of bodies are only
            // ever beside it: it has no solid of its own to join them to.
            if draft.isWholeSolid, !tool.base.repeatsShown(draft.target) {
                Picker("Copies", selection: Binding(get: { draft.isApart }, set: { session.setPatternApart($0) })) {
                    Text("In the Body").tag(false)
                    Text("Bodies").tag(true)
                }
                .pickerStyle(.segmented)
                .help("Join the copies to the body, in it, or make them bodies of their own beside it in its part, the body left as it is")
            }
            switch draft.kind {
            case .linear: linear
            case .polar: polar
            case .scaled: scaled
            case .mirror: mirror
            }
        }
    }

    private func change(_ body: (inout PatternDraft) -> Void) {
        session.updatePattern { body(&$0.draft) }
    }

    @ViewBuilder private var linear: some View {
        LabeledContent("Direction", value: directionName(draft.direction))
            .help("Click an edge or a face on the canvas to send the copies along it")
        ToolCount(title: "Count", value: draft.count, range: 1...200) { v in
            change { $0.count = v; $0.formulas["instances"] = nil }
        }
        ToolNumber(title: "Spacing", value: draft.spacing, unit: "mm", formula: draft.formulas["spacing"]) { v, f in
            change { $0.spacing = v; $0.formulas["spacing"] = f }
        }
        ToolCount(title: "Rows", value: draft.rows, range: 1...200) { v in change { $0.rows = v } }
        if draft.rows > 1 {
            LabeledContent("Row Direction", value: directionName(draft.rowDirection))
            ToolNumber(title: "Row Spacing", value: draft.rowSpacing, unit: "mm", formula: draft.formulas["spacing2"]) { v, f in
                change { $0.rowSpacing = v; $0.formulas["spacing2"] = f }
            }
        }
    }

    @ViewBuilder private var polar: some View {
        LabeledContent("Axis") {
            HStack(spacing: 6) {
                Text(axisTitle).lineLimit(1).truncationMode(.middle)
                if draft.axisReference != nil || draft.axisDatum != nil {
                    Button {
                        change { $0.isAxisReversed.toggle(); $0.axis = -$0.axis }
                    } label: { Image(systemName: "arrow.up.arrow.down") }
                    .buttonStyle(.borderless)
                    .help("Turn the copies the other way about it")
                    .accessibilityLabel("Reverse Axis")
                }
                Menu {
                    ForEach(OriginAxis.allCases) { axis in
                        Button("\(axis.rawValue) of the Origin") {
                            change {
                                $0.axisReference = nil
                                $0.axisDatum = nil
                                $0.isAxisReversed = false
                                $0.axis = axis.direction
                                $0.origin = .zero
                            }
                        }
                    }
                } label: { Image(systemName: "xmark.circle") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Turn about an axis of the origin instead")
                .accessibilityLabel("Clear Axis")
                axisPickButton
            }
        }
        .task { session.findAxisCandidates() }
        ToolCount(title: "Count", value: draft.polarCount, range: 2...360) { v in
            change { $0.polarCount = v; $0.formulas["instances"] = nil }
        }
        Toggle("Whole Turn", isOn: Binding(
            get: { abs(draft.sweep) >= 360 - 1e-9 },
            set: { v in change { $0.sweep = v ? 360 : 90 } }
        ))
        if abs(draft.sweep) < 360 - 1e-9 {
            ToolNumber(title: "Spread Over", value: draft.sweep, unit: "°", formula: nil) { v, _ in
                change { $0.sweep = max(min(v, 360), -360) }
            }
        }
        LabeledContent("Between", value: draft.angleBetween.formatted(.number.precision(.fractionLength(0...2))) + "°")
    }

    /// The target that has the next click on the model pick the axis, as
    /// `ReferencePickButton` is for the inspector's pickers: lit while
    /// clicks are taken for it.
    private var axisPickButton: some View {
        let isOn = session.patternTool?.picksAxis == true
        return Button {
            session.patternTool?.picksAxis.toggle()
            session.status = nil
            if session.patternTool?.picksAxis == true { session.findAxisCandidates() }
        } label: {
            Image(systemName: "scope")
                .foregroundStyle(isOn ? Color.white : Color.accentColor)
                .padding(3)
                .background(Circle().fill(isOn ? Color.accentColor : Color.clear))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(isOn ? "Stop Picking" : "Pick on the Model")
        .accessibilityIdentifier("pick.axis")
        .help(isOn
              ? "Clicks on the model are taken for the axis: a round face, an edge, a line or circle of a sketch, or a datum axis. Only those light up. Click here again to stop."
              : "Pick on the model: the next click on a round face, an edge, a line or circle of a sketch, or a datum axis turns the copies about it")
    }

    /// What the copies turn about, said: what was picked, or the line.
    private var axisTitle: String {
        let label = { (id: UUID) in session.current.feature(id)?.label ?? "Missing" }
        if let reference = draft.axisReference { return reference.title(label: label) + (draft.isAxisReversed ? " (reversed)" : "") }
        if let datum = draft.axisDatum { return label(datum) + (draft.isAxisReversed ? " (reversed)" : "") }
        return directionName(draft.axis)
    }

    @ViewBuilder private var scaled: some View {
        ToolCount(title: "Count", value: draft.scaledCount, range: 2...50) { v in
            change { $0.scaledCount = v; $0.formulas["instances"] = nil }
        }
        ToolNumber(title: "Last Is", value: draft.factor, unit: "×", formula: draft.formulas["factor"]) { v, f in
            change { $0.factor = max(v, 0.001); $0.formulas["factor"] = f }
        }
    }

    @ViewBuilder private var mirror: some View {
        LabeledContent("Plane Normal", value: directionName(draft.planeNormal))
            .help("Click a flat face on the canvas to mirror across it")
        LabeledContent("Through", value: (0..<3).map {
            LengthUnit.number(lengthUnit.length(draft.planeOrigin[$0]), digits: lengthUnit.usualPlaces)
        }.joined(separator: ", ") + " " + lengthUnit.symbol)
        if draft.isWholeSolid, !draft.isApart {
            Picker("Result", selection: Binding(get: { draft.joinsMirror }, set: { v in change { $0.joinsMirror = v } })) {
                Text("Joined").tag(true)
                Text("Separate").tag(false)
            }
            .pickerStyle(.segmented)
            .help("Join the image to the solid, or keep it a solid of its own")
        }
    }
}

/// What a pattern draws over the canvas: the run its arrow pulls, with the
/// copies and their spacing beside it; the axis copies turn about; the
/// plane a mirror is across.
struct PatternHandle: View {
    var tool: PatternTool
    var viewpoint: Viewpoint
    var model: DimensionalModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.lengthUnit) private var lengthUnit

    var body: some View {
        let ink = CanvasPalette(scheme).ink
        GeometryReader { geometry in
            let projection = viewpoint.screenProjection(in: geometry.size, model: model)
            let screen: (SIMD3<Double>) -> CGPoint? = { point in
                projection.project(SIMD3<Float>(point)).map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
            }
            let draft = tool.draft
            let reach = max(simd_reduce_max(draft.halfSize) * 2.2, 4)
            ZStack {
                if let arrow = tool.arrow, let from = screen(arrow.anchor), let to = screen(arrow.tip) {
                    Path { $0.move(to: from); $0.addLine(to: to) }
                        .stroke(ink.opacity(0.85), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    Circle().fill(ink).frame(width: 5, height: 5).position(from)
                    label("\(draft.count) × " + lengthUnit.said(draft.spacing, places: lengthUnit.usualPlaces))
                        .position(x: (from.x + to.x) / 2 + 40, y: (from.y + to.y) / 2)
                }
                if draft.kind == .polar {
                    let axis = simd_normalize(tool.frame.rotation.act(draft.axis))
                    let center = tool.frame.place(draft.origin)
                    if let a = screen(center - axis * reach), let b = screen(center + axis * reach) {
                        Path { $0.move(to: a); $0.addLine(to: b) }
                            .stroke(ink.opacity(0.85), style: StrokeStyle(lineWidth: 1, dash: [8, 3, 2, 3]))
                        // Its head, the way the copies turn about it by the right hand.
                        let length = max(hypot(b.x - a.x, b.y - a.y), 1)
                        let (ux, uy) = ((b.x - a.x) / length, (b.y - a.y) / length)
                        Path { path in
                            path.move(to: b)
                            path.addLine(to: CGPoint(x: b.x - ux * 10 - uy * 5, y: b.y - uy * 10 + ux * 5))
                            path.addLine(to: CGPoint(x: b.x - ux * 10 + uy * 5, y: b.y - uy * 10 - ux * 5))
                            path.closeSubpath()
                        }
                        .fill(ink.opacity(0.85))
                        label("\(draft.polarCount) × " + draft.angleBetween.formatted(.number.precision(.fractionLength(0...1))) + "°")
                            .position(x: b.x + 36, y: b.y)
                    }
                }
                if draft.kind == .mirror {
                    let normal = simd_normalize(tool.frame.rotation.act(draft.planeNormal))
                    // Square to the normal, about where the solid is.
                    let near = tool.frame.place(draft.center)
                    let on = tool.frame.place(draft.planeOrigin)
                    let middle = near - normal * simd_dot(near - on, normal)
                    let helper = abs(normal.z) < 0.9 ? SIMD3<Double>(0, 0, 1) : SIMD3(1, 0, 0)
                    let u = simd_normalize(simd_cross(normal, helper)), v = simd_cross(normal, u)
                    let corners = [u + v, u - v, -u - v, -u + v].map { middle + $0 * reach / 2 }.compactMap(screen)
                    if corners.count == 4 {
                        Path { path in path.addLines(corners); path.closeSubpath() }
                            .fill(Color.accentColor.opacity(0.12))
                        Path { path in path.addLines(corners); path.closeSubpath() }
                            .stroke(Color.accentColor.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(.black)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(.white))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(red: 0.25, green: 0.45, blue: 1), lineWidth: 1.5))
            .fixedSize()
    }
}

// MARK: Holes

struct HoleSettings: View {
    var tool: HoleTool
    var failure: String?
    var session: DocumentSession
    var isPanel: Bool
    @Environment(\.lengthUnit) private var lengthUnit

    private var recipe: HoleRecipe { tool.recipe }

    /// What a solid drilled is called: its body, not the last thing done to it.
    private func name(of solid: UUID) -> String {
        tool.base.body(containing: solid)?.label ?? tool.base.feature(solid)?.label ?? "Solid"
    }

    var body: some View {
        ToolCard(
            title: tool.original.map { "Edit \($0.hole.label)" } ?? "Hole", symbol: .hole,
            subtitle: tool.driving != nil && tool.target == nil ? "Click the solid"
                : tool.count == 0 ? (tool.driving == nil ? "Click a flat face" : "No circles")
                : tool.count == 1 ? "1 hole" : "\(tool.count) holes",
            canFinish: !tool.isEmpty, failure: failure, isPanel: isPanel, isEditing: tool.isEditing,
            cancel: { session.cancelHoles() }, done: { session.finishHoles() }
        ) {
            if let driving = tool.driving {
                LabeledContent("At", value: driving.label)
                    .help("A hole at the center of each circle and arc of the sketch, whatever size it is drawn, and at each of its points. They follow the sketch as it changes.")
                if let solids = driving.continuing?.solids, solids.count > 1, let target = tool.target, solids.contains(target) {
                    Picker("Into", selection: Binding(get: { target }, set: { session.continueHoles(into: $0) })) {
                        ForEach(solids, id: \.self) { Text(name(of: $0)).tag($0) }
                    }
                    .help("The bodies further along the hole, the nearest first; or click another solid")
                } else {
                    LabeledContent("Into", value: tool.target.map(name(of:)) ?? "Click the solid")
                }
            }
            Picker("For", selection: Binding(get: { recipe.use }, set: { v in change { $0.make(for: v) } })) {
                ForEach(HoleUse.allCases) { Text($0.title).tag($0) }
            }
            .help("A screw's hole is sized by its thread; a pin's, an insert's, a shoulder's or a ring's by what goes into it")
            if let takes = recipe.takes, let (standard, row) = takes.resolved {
                Picker("Standard", selection: Binding(get: { standard.id }, set: { v in change { $0.take(standard: v) } })) {
                    ForEach(recipe.use.standards, id: \.id) { Text("\($0.code) \($0.title)").tag($0.id) }
                    Divider()
                    Text(HoleStandard.custom.title).tag(HoleStandard.custom.id)
                }
                Picker("Size", selection: Binding(get: { row.name }, set: { v in change { $0.takes?.size = v } })) {
                    ForEach(standard.sizes) { Text($0.name).tag($0.name) }
                }
                LabeledContent("Drill", value: "⌀" + lengthUnit.said(recipe.diameter))
            } else {
            Picker("Standard", selection: Binding(get: { recipe.standard }, set: { v in change { $0.standard = v } })) {
                HoleStandardChoices()
            }
            .help("Whose sizes it is cut to; Custom keeps it as it is and lets every size be typed")
            if recipe.isCustom {
                ToolNumber(title: "Diameter", value: recipe.drill, unit: "mm", formula: nil) { v, _ in
                    change { $0.drill = max(v, 0.01) }
                }
            } else {
                Picker("Size", selection: Binding(get: { recipe.size }, set: { v in change { $0.size = v } })) {
                    ForEach(recipe.standard.sizes, id: \.name) { size in
                        Text(size.name.replacingOccurrences(of: "x", with: "×")).tag(size.name)
                    }
                }
                Picker("Fit", selection: Binding(get: { recipe.fit }, set: { v in change { $0.fit = v } })) {
                    ForEach(HoleFit.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                // ISO 273's three series, ASME B18.2.8's three fits.
                if recipe.fit == .clearance {
                    Picker("Clearance", selection: Binding(get: { recipe.clearanceClass }, set: { v in change { $0.clearanceClass = v } })) {
                        ForEach(ClearanceClass.allCases) { Text($0.title(inch: recipe.standard.isInch)).tag($0) }
                    }
                    .help(recipe.standard.isInch
                        ? "How much room the hole leaves its screw: ASME B18.2.8's close, normal and loose fits"
                        : "How much room the hole leaves its screw: ISO 273's fine, medium and coarse series")
                }
                // An inch size's drill by its name on the chart, and in inches.
                LabeledContent("Drill", value: recipe.drillName.map { "\($0) (⌀\(Inches.decimal(recipe.diameter, places: 4)) in)" }
                    ?? "⌀" + lengthUnit.said(recipe.diameter))
            }
            }
            Picker("Mouth", selection: Binding(get: { recipe.mouth }, set: { v in change { $0.mouth = v } })) {
                ForEach(HoleMouthKind.allCases) { Text($0.title).tag($0) }
            }
            // Sized for the screw by the standard until given by hand.
            let mouth = recipe.mouthSizes
            if let diameter = mouth.diameter {
                ToolNumber(title: "Mouth Diameter", value: diameter, unit: "mm", formula: nil) { v, _ in
                    change { $0.mouthDiameter = max(v, recipe.diameter) }
                }
            }
            if let depth = mouth.depth {
                ToolNumber(title: "Mouth Depth", value: depth, unit: "mm", formula: nil) { v, _ in
                    change { $0.mouthDepth = max(v, 0) }
                }
            }
            if let angle = mouth.angle {
                ToolNumber(title: "Mouth Angle", value: angle, unit: "°", formula: nil) { v, _ in
                    change { $0.mouthAngle = min(max(v, 1), 179) }
                }
            }
            Toggle("Through All", isOn: Binding(
                get: { recipe.depth == nil },
                set: { v in change { $0.depth = v ? nil : $0.usualDepth } }
            ))
            if let depth = recipe.depth {
                ToolNumber(title: "Depth", value: depth, unit: "mm", formula: nil) { v, _ in change { $0.depth = max(v, 0.01) } }
                Toggle("Drill Point", isOn: Binding(get: { recipe.point != nil }, set: { v in change { $0.point = v ? 118 : nil } }))
                    .help("End the hole in the cone a drill leaves, rather than flat")
                if let point = recipe.point {
                    ToolNumber(title: "Point Angle", value: point, unit: "°", formula: nil) { v, _ in
                        change { $0.point = min(max(v, 1), 179) }
                    }
                }
            }
            ToolNumber(title: "Taper", value: recipe.taper, unit: "°", formula: nil) { v, _ in
                change { $0.taper = min(max(v, -45), 45) }
            }
            .help("Degrees the side leans in from the mouth; a tapered hole's thread is not cut")
            Toggle("Reversed", isOn: Binding(get: { recipe.isReversed }, set: { v in change { $0.isReversed = v } }))
                .help("Drill out of the face rather than into the solid")
            if recipe.takes == nil, !recipe.isCustom, recipe.fit == .tapped {
                Toggle("Cosmetic Thread", isOn: Binding(get: { recipe.cosmeticThread }, set: { v in change { $0.cosmeticThread = v } }))
                    .help("Say the thread, which a drawing calls out and draws with thin lines; the hole is cut at its tap drill")
                if recipe.cosmeticThread {
                    Toggle("Modeled Thread", isOn: Binding(get: { recipe.modeledThread }, set: { v in change { $0.modeledThread = v } }))
                        .help("Also cut the thread's groove into the bore, out to its major diameter; slower to build")
                }
            }
            if let last = tool.points.last {
                ToolNumber(title: "Last X", value: last.x, unit: "mm", formula: nil) { v, _ in move { $0.x = v } }
                ToolNumber(title: "Last Y", value: last.y, unit: "mm", formula: nil) { v, _ in move { $0.y = v } }
                Button("Remove Last Hole", role: .destructive) {
                    session.updateHoles { _ = $0.points.popLast() }
                }
            }
        }
    }

    private func change(_ body: (inout HoleRecipe) -> Void) {
        session.updateHoles { $0.recipe = $0.recipe.changed(body) }
    }

    private func move(_ body: (inout SIMD2<Double>) -> Void) {
        session.updateHoles { tool in
            guard var last = tool.points.popLast() else { return }
            body(&last)
            tool.points.append(last)
        }
    }
}

/// What a hole's standard is chosen from: the standards, and then none.
struct HoleStandardChoices: View {
    var body: some View {
        ForEach(HoleStandard.allCases.filter { $0 != .custom }) { Text($0.title).tag($0) }
        Divider()
        Text(HoleStandard.custom.title).tag(HoleStandard.custom)
    }
}

/// Where the holes being placed are, marked over the canvas, with what
/// they are beside the last.
struct HoleMarks: View {
    var tool: HoleTool
    var viewpoint: Viewpoint
    var model: DimensionalModel

    var body: some View {
        GeometryReader { geometry in
            let projection = viewpoint.screenProjection(in: geometry.size, model: model)
            let points = tool.mouths.compactMap { projection.project(SIMD3<Float>($0)) }
                .map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
            ZStack {
                ForEach(points.indices, id: \.self) { index in
                    let point = points[index]
                    ZStack {
                        Circle().stroke(Color.accentColor, lineWidth: 1.5).frame(width: 12, height: 12)
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: 8)); path.addLine(to: CGPoint(x: 16, y: 8))
                            path.move(to: CGPoint(x: 8, y: 0)); path.addLine(to: CGPoint(x: 8, y: 16))
                        }
                        .stroke(Color.accentColor, lineWidth: 1)
                        .frame(width: 16, height: 16)
                    }
                    .position(point)
                }
                if let last = points.last {
                    Text(tool.recipe.title + (tool.recipe.depth.map { " ↧" + $0.formatted(.number.precision(.fractionLength(0...2))) } ?? " THRU"))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(.white))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(red: 0.25, green: 0.45, blue: 1), lineWidth: 1.5))
                        .fixedSize()
                        .position(x: last.x + 70, y: last.y - 18)
                }
            }
            .allowsHitTesting(false)
        }
    }
}

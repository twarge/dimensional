// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// The Fasten tool: a screw in every hole of a Hole feature, the size the
// holes are for, with washers under its head and, where the holes go right
// through and are not threaded, a nut and its washers on the far side; or a
// set screw, a shoulder screw, threaded rod, a pin, an insert or a retaining
// ring, and the holes fitted to it where they are not made for it
// (HoleFasteners.swift). Taken up from the rail with a Hole feature or a face
// of one selected, or with nothing and a hole then clicked; set in a panel,
// shown as it will be, and ended with Return as one feature in the history.

/// Fasteners being put in a Hole feature's holes.
struct FastenerTool: Equatable {
    /// The history as it was when the tool was taken up.
    var base: DocumentContents
    var fastener = Feature.Fastener()
    /// The feature it will leave, already named, so that each preview is
    /// of the same feature and its state can be asked after.
    var feature: Feature
    /// A fastener already in the history being changed.
    var original: Feature?
    /// How far along the holes from their mouths they come out of the
    /// solid, as the model drawn has it: what a length is suggested from.
    var exit: Double?
    /// Whether a length was chosen, which is then kept; until it is, the
    /// length follows what the holes and the washers and nut need.
    var lengthChosen = false
    /// The holes drilled again for what goes in them, where they were not
    /// made for it: the Hole feature is changed with the fasteners.
    var fitted: Feature.Hole?

    var holeFeature: (feature: Feature, hole: Feature.Hole)? {
        guard let (drilled, hole) = base.holeFeature(of: fastener) else { return nil }
        return (drilled, fitted ?? hole)
    }
    var isEmpty: Bool { fastener.holes == nil || holeFeature == nil }
    var isEditing: Bool { original != nil }
    /// How many holes it fills.
    var count: Int { holeFeature.map { base.holeCount(of: $0.hole) } ?? 0 }

    var contents: DocumentContents {
        guard !isEmpty else { return base }
        var made = feature
        made.kind = .fastener(fastener)
        var contents = base
        if let fitted, var drilled = base.holeFeature(of: fastener)?.feature {
            drilled.kind = .hole(fitted)
            contents.put(drilled)
        }
        contents.put(made)
        contents.nameFasteners()
        return contents
    }

    var heading: String { original.map { "Edit \($0.label)" } ?? "Fasten" }

    /// A length its screw is sold in that suits the holes.
    var suggestedLength: Double? {
        holeFeature.flatMap { fastener.suggestedLength(in: $0.hole, exit: exit) }
    }

    /// Its length what the holes and the washers and nut need, until one
    /// is chosen.
    mutating func followLength() {
        if !lengthChosen, let length = suggestedLength { fastener.length = length }
    }

    var prompt: String {
        guard let holeFeature else { return "Click inside a hole: a screw goes in every hole of its feature." }
        let noun = (try? fastener.resolved()).map { $0.0.noun.lowercased() + "s" } ?? "Screws"
        return "\(noun.prefix(1).uppercased() + noun.dropFirst()) in the \(count) holes of \(holeFeature.feature.label). Click another hole to move them there. Return finishes."
    }
}

extension DocumentSession {
    /// Fasten, from the rail: in the holes of the Hole feature selected, or
    /// of the one a selected face is a wall of; with neither, in the holes
    /// of the next one clicked. From a Hole feature's inspector, in the
    /// holes of `hole`.
    func beginFasteners(in contents: DocumentContents, hole: UUID? = nil) {
        let picked = hole.map { [$0] } ?? patternSelection(in: contents)
        cancelAnyTool()
        finishSketch()
        planePick = nil
        var scratch = contents
        let made = scratch.add(.fastener(Feature.Fastener()), named: "Screws")
        fastenerTool = FastenerTool(base: contents, feature: made)
        subSelection = []
        selection = []
        status = nil
        if let hole = contents.features.first(where: { picked.contains($0.id) && $0.isHoleFeature }) {
            pickFastenerHole(hole.id)
        }
    }

    /// A click while fasteners are being placed: in the holes of the Hole
    /// feature whose wall or counterbore it lands on, or down whose axis it
    /// looks. Always taken.
    func fastenerClick(at point: CGPoint, in size: CGSize, element: DimensionalSubElement?) -> Bool {
        guard let tool = fastenerTool else { return false }
        let ray = viewpoint.ray(through: point, in: size, model: model)
        let hit = model.firstFace(hitBy: ray)
        // A face a Hole feature made.
        if let face = hit?.subElement ?? element, case let .face(number) = face.element,
           let solid = feature(ofPart: face.objectID),
           let source = state(of: solid)?.topology?.reference(toFace: number)?.source,
           let maker = tool.base.features.first(where: { $0.name == source && $0.isHoleFeature }) {
            pickFastenerHole(maker.id)
            return true
        }
        // Down a hole, through it or onto the rim round it: the hole whose
        // axis the ray passes nearest, within its mouth.
        let origin = SIMD3<Double>(ray.origin), way = simd_normalize(SIMD3<Double>(ray.direction))
        var best: (id: UUID, distance: Double)?
        for drilled in tool.base.features where drilled.isHoleFeature && !drilled.isSuppressed {
            guard case let .hole(hole) = drilled.kind, let (mouths, _) = holeMouths(of: hole, in: tool.base) else { continue }
            let reach = hole.rimDiameter / 2
            for mouth in mouths {
                let along = simd_dot(mouth - origin, way)
                let distance = simd_length(mouth - origin - along * way)
                guard distance <= reach, distance < best?.distance ?? .infinity else { continue }
                best = (drilled.id, distance)
            }
        }
        if let best {
            pickFastenerHole(best.id)
        } else if hit != nil {
            status = "That is not a hole: click inside one."
        }
        return true
    }

    /// Where a Hole feature's holes start, in the document, as the part's
    /// mesh is and as the Hole tool has them, and which way they go.
    func holeMouths(of hole: Feature.Hole, in contents: DocumentContents) -> ([SIMD3<Double>], into: SIMD3<Double>)? {
        guard let marks = contents.feature(hole.sketch), case let .sketch(sketch) = marks.kind else { return nil }
        let drawn = state(of: marks.id)?.sketch ?? sketch
        let home = contents.partOf[marks.id]
        let frame = home.flatMap { contents.partFrames[$0] } ?? .identity
        let plane = frame.then(self.plane(of: sketch, id: marks.id))
        let mouths = Feature.Hole.centers(in: drawn).map { plane.place(SIMD3($0.x, $0.y, 0)) }
        return (mouths, (hole.isReversed ? 1.0 : -1.0) * plane.zAxis)
    }

    /// Puts the fasteners in the holes of the Hole feature `id`, keeping
    /// what goes with them where those holes can have it.
    func pickFastenerHole(_ id: UUID) {
        guard var tool = fastenerTool, let drilled = tool.base.feature(id), case let .hole(hole) = drilled.kind else { return }
        if let original = tool.original,
           let at = tool.base.features.firstIndex(where: { $0.id == original.id }),
           let order = tool.base.features.firstIndex(where: { $0.id == id }), order > at {
            status = "\(drilled.label) is made after \(original.label): it goes in holes made before it."
            return
        }
        var holes = tool.fastener.holes ?? Feature.Fastener.InHoles(hole: drilled.name)
        holes.hole = drilled.name
        if !hole.takesNut { holes.nut = nil }
        tool.fastener.holes = holes
        tool.fitted = nil
        // What a hole is made to take goes into it, unless that is what
        // the tool is putting in already.
        if tool.original == nil, let (made, _) = hole.takes?.resolved,
           FastenerCatalog.standard(tool.fastener.standard).flatMap(FastenedKind.init) != FastenedKind(made) {
            tool.fastener.choose(standard: made.id)
            tool.fastener.holes?.washer = false
            tool.fastener.holes?.lockWasher = false
            tool.fastener.holes?.nut = nil
        }
        if let standard = FastenerCatalog.standard(tool.fastener.standard),
           let size = Feature.Fastener.size(of: standard, for: hole) {
            tool.fastener.size = size.name
        }
        tool.feature.container = tool.base.partOf[id]
        tool.exit = holeExit(of: drilled, hole, in: tool.base)
        status = nil
        updateFasteners { $0 = tool }
    }

    /// How far along a Hole feature's holes from their mouths they come out
    /// of the solid they are in, as it is drawn: the deepest of them.
    func holeExit(of drilled: Feature, _ hole: Feature.Hole, in contents: DocumentContents) -> Double? {
        guard let (mouths, into) = holeMouths(of: hole, in: contents) else { return nil }
        let tip = contents.body(containing: drilled.id)?.tip ?? drilled.id
        guard let topology = state(of: tip)?.topology,
              let part = model.parts.first(where: { feature(ofPart: $0.id) == tip }) else { return nil }
        let own = Set(Set(part.mesh.vertices.map(\.faceID)).filter { topology.reference(toFace: Int($0))?.source == drilled.name })
        return hole.exits(mouths: mouths, into: into, mesh: part.mesh, isOwn: own.contains).compactMap { $0 }.max()
    }

    /// Changes the fasteners and shows what they now make: the length
    /// following what they need until one is chosen.
    func updateFasteners(_ change: (inout FastenerTool) -> Void) {
        guard var changed = fastenerTool else { return }
        let before = changed.contents
        change(&changed)
        changed.followLength()
        guard changed != fastenerTool else { return }
        fastenerTool = changed
        if changed.contents != before { preview(changed.contents) }
    }

    var fastenerFailure: String? {
        guard let fastenerTool, !fastenerTool.isEmpty, !isBuilding else { return nil }
        return state(of: fastenerTool.feature.id)?.error
    }

    func finishFasteners() {
        guard let finished = fastenerTool else { return }
        guard !finished.isEmpty else {
            cancelFasteners()
            return
        }
        let contents = finished.contents
        fastenerTool = nil
        commit?(finished.original.map { "Change \($0.label)" } ?? "Fasten") { document in
            guard document == finished.base else { return }
            document = contents
        }
        selection = [finished.feature.id]
        subSelection = []
        endFeatureEdit()
    }

    func cancelFasteners() {
        guard let canceled = fastenerTool else { return }
        fastenerTool = nil
        preview(canceled.base)
        endFeatureEdit()
    }

    /// A fastener in a Hole feature's holes, taken up by the Fasten tool:
    /// as its inspector has it, and with a click on another Hole feature
    /// moving it there.
    func editFasteners(_ feature: Feature, in contents: DocumentContents) -> Bool {
        guard let tool = fastenerTool(editing: feature, in: contents) else { return false }
        fastenerTool = tool
        return true
    }

    /// The Fasten tool on a fastener already in a Hole feature's holes, its
    /// length kept as it is: what its inspector changes it with, and what
    /// a double-click takes up.
    func fastenerTool(editing feature: Feature, in contents: DocumentContents) -> FastenerTool? {
        guard case let .fastener(fastener) = feature.kind, fastener.holes != nil else { return nil }
        var tool = FastenerTool(base: contents, fastener: fastener, feature: feature, original: feature, lengthChosen: true)
        if let (drilled, hole) = contents.holeFeature(of: fastener) { tool.exit = holeExit(of: drilled, hole, in: contents) }
        return tool
    }
}

extension Feature {
    var isHoleFeature: Bool { if case .hole = kind { true } else { false } }
}

/// A length as the panel shows it: 20, 2.5.
private func millimeters(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2))) }

/// The Fasten tool's settings: over the canvas, or in the inspector.
struct FastenerSettings: View {
    var tool: FastenerTool
    var failure: String?
    var session: DocumentSession
    var isPanel: Bool

    private var controls: FastenerControls {
        FastenerControls(tool: tool) { [session] body in session.updateFasteners(body) }
    }

    var body: some View {
        ToolCard(
            title: tool.heading, symbol: "screwdriver", subtitle: subtitle, canFinish: !tool.isEmpty,
            failure: failure, isPanel: isPanel, isEditing: tool.isEditing,
            cancel: { session.cancelFasteners() }, done: { session.finishFasteners() }
        ) {
            if let holes = tool.fastener.holes, let (drilled, hole) = tool.holeFeature {
                controls.screwRows(hole)
                controls.headRows(holes)
                controls.nutRows(holes, drilled: drilled, hole: hole)
            } else {
                Text("Click inside a hole, or select a Hole feature before taking up Fasten.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var subtitle: String? {
        guard let (drilled, _) = tool.holeFeature else { return nil }
        return "\(tool.count) \(tool.count == 1 ? "hole" : "holes") of \(drilled.label), \(tool.fastener.title)"
    }
}

/// What the Fasten tool sets, row by row: in its panel, where a change is
/// shown until Done, and in the inspector of fasteners already in holes,
/// where each is made at once, a step Undo takes back. `change` makes one.
@MainActor
struct FastenerControls {
    var tool: FastenerTool
    var change: (@escaping (inout FastenerTool) -> Void) -> Void

    private var head: FastenerHead? { FastenerHead.of(tool.fastener.standard) }
    private var standard: FastenerStandard? { FastenerCatalog.standard(tool.fastener.standard) }
    /// Whether what it is comes out of a hole's far side, so that there is
    /// a nut to say anything of (`nutRows`).
    var comesThrough: Bool { standard.map(Feature.Fastener.comesThrough) ?? true }
    private var kind: FastenedKind { standard.flatMap(FastenedKind.init) ?? .screw }
    /// Whether the holes are for inch hardware, which takes the inch
    /// standards.
    private var inch: Bool { tool.holeFeature?.hole.isInch ?? standard?.isInch ?? false }

    /// The standards of `kind` of the holes' units first, then the others.
    private func ordered(_ standards: [FastenerStandard]) -> [FastenerStandard] {
        standards.filter { $0.isInch == inch } + standards.filter { $0.isInch != inch }
    }

    /// A length as the standard says it: "20 mm", or "3/4 in".
    private func lengthLabel(_ length: Double, of standard: FastenerStandard) -> String {
        standard.isInch ? Inches.length(length) + " in" : millimeters(length) + " mm"
    }

    /// Made to `id`, at the holes' size, with what it cannot have taken off.
    private func choose(_ id: String, hole: Feature.Hole) {
        change { tool in
            tool.fastener.choose(standard: id)
            guard let standard = FastenerCatalog.standard(id) else { return }
            if let size = Feature.Fastener.size(of: standard, for: tool.holeFeature?.hole ?? hole) { tool.fastener.size = size.name }
            if !standard.shape.hasLength { tool.fastener.length = 0 }
            if !Feature.Fastener.hasWashers(standard) {
                tool.fastener.holes?.washer = false
                tool.fastener.holes?.lockWasher = false
            }
            if !Feature.Fastener.comesThrough(standard) { tool.fastener.holes?.nut = nil }
        }
    }

    @ViewBuilder func screwRows(_ hole: Feature.Hole) -> some View {
        Picker("Kind", selection: Binding<FastenedKind>(get: { kind }, set: { picked in
            guard picked != kind else { return }
            // What the holes are made to take, where they take one of it.
            let taken = (tool.holeFeature?.hole.takes?.resolved).flatMap { FastenedKind($0.0) == picked ? $0.0.id : nil }
            choose(taken ?? (picked == .screw ? FastenerHead.socket.standard(inch: inch) : ordered(picked.standards).first?.id ?? ""), hole: hole)
        })) {
            ForEach(FastenedKind.allCases) { Text($0.title).tag($0) }
        }
        if kind == .screw {
            Picker("Head", selection: Binding<FastenerHead>(get: { head ?? FastenerHead.socket }, set: { picked in
                // The same drive, where the head is made with it.
                let drive = standard?.drive ?? .hexSocket
                choose(picked.standard(drive: drive, inch: inch) ?? picked.standard(inch: inch), hole: hole)
            })) {
                ForEach(FastenerHead.allCases) { Text($0.title).tag($0) }
            }
            if let head, head.drives(inch: inch).count > 1 {
                Picker("Drive", selection: Binding<FastenerStandard.Drive>(get: { standard?.drive ?? .none }, set: { drive in
                    if let id = head.standard(drive: drive, inch: inch) { choose(id, hole: hole) }
                })) {
                    ForEach(head.drives(inch: inch)) { Text($0.title).tag($0) }
                }
            }
            if let head, let standard {
                let alike = head.standards(inch: standard.isInch).filter { $0.drive == standard.drive }
                if alike.count > 1 {
                    Picker("Standard", selection: Binding(get: { standard.id }, set: { id in choose(id, hole: hole) })) {
                        ForEach(alike) { Text("\($0.code) \($0.title)").tag($0.id) }
                    }
                }
            }
        } else if kind.standards.count > 1 {
            Picker("Standard", selection: Binding(get: { tool.fastener.standard }, set: { id in choose(id, hole: hole) })) {
                ForEach(ordered(kind.standards)) { Text("\($0.code) \($0.title)").tag($0.id) }
            }
        }
        if let (standard, row) = try? tool.fastener.resolved(), Feature.Fastener.size(of: standard, for: hole) != nil {
            LabeledContent("Size", value: row.name.hasPrefix("M") || standard.isInch ? row.name : "⌀" + row.name)
            let lengths = standard.lengths(of: row)
            if standard.shape == .threadedRod {
                ToolNumber(title: "Length", value: tool.fastener.length, unit: "mm") { value, _ in
                    change { $0.fastener.length = max(value, 1); $0.lengthChosen = true }
                }
            } else if standard.shape.hasLength {
                Picker(standard.shape.kind == .insert ? "Height" : "Length", selection: Binding(
                    get: { tool.fastener.length },
                    set: { length in change { $0.fastener.length = length; $0.lengthChosen = true } }
                )) {
                    ForEach(lengths, id: \.self) { Text(lengthLabel($0, of: standard)).tag($0) }
                    if !lengths.contains(tool.fastener.length) {
                        Text(lengthLabel(tool.fastener.length, of: standard)).tag(tool.fastener.length)
                    }
                }
            }
            if standard.shape.hasLength, tool.lengthChosen, let suggested = tool.suggestedLength, suggested != tool.fastener.length {
                Button("Use \(lengthLabel(suggested, of: standard)), What the Holes Need") {
                    change { $0.lengthChosen = false }
                }
                .help("Let the length follow the holes, the washers and the nut")
            }
        } else {
            Text("There is no \(standard?.code ?? tool.fastener.standard) for these holes.")
                .foregroundStyle(.secondary)
        }
        fitRows(hole)
    }

    /// Where the holes are not made for it: a button that drills them again
    /// for it.
    @ViewBuilder private func fitRows(_ hole: Feature.Hole) -> some View {
        if !tool.fastener.suits(hole), let drilled = tool.holeFeature?.feature, let fitted = try? tool.fastener.fitted(hole) {
            Text("\(drilled.label) is \(HoleRecipe(hole: hole).title), not made for it.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Make Them \(HoleRecipe(hole: fitted).title)") {
                change { tool in
                    tool.fitted = fitted
                    if let standard = FastenerCatalog.standard(tool.fastener.standard),
                       let size = Feature.Fastener.size(of: standard, for: fitted) { tool.fastener.size = size.name }
                }
            }
            .help("Drill \(drilled.label)'s holes again for it, with the mouth its standard has; whatever else is in them follows")
        }
        if tool.fitted != nil {
            Button("Keep the Holes as They Were") { change { $0.fitted = nil } }
        }
    }

    /// A plain washer's standard, picked from those there are tables for:
    /// nil for `usual`.
    private func washerPicker(_ title: String, _ said: String?, usual: String, set: @escaping (String?) -> Void) -> some View {
        Picker(title, selection: Binding(get: { said ?? usual }, set: { id in set(id == usual ? nil : id) })) {
            ForEach(ordered(FastenerCatalog.standards(.washer).filter { $0.shape == .washer })) { Text("\($0.code) \($0.title)").tag($0.id) }
        }
    }

    @ViewBuilder func headRows(_ holes: Feature.Fastener.InHoles) -> some View {
        if let standard, Feature.Fastener.hasWashers(standard) {
            Toggle("Washer", isOn: Binding(get: { holes.washer }, set: { on in change { $0.fastener.holes?.washer = on } }))
                .help("A plain washer under the head")
            if holes.washer {
                washerPicker("Washer Standard", holes.washerStandard, usual: Feature.Fastener.washerStandard(under: standard)) { id in
                    change { $0.fastener.holes?.washerStandard = id }
                }
            }
            if let note = spanNote(holes) {
                Text(note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Lock Washer", isOn: Binding(get: { holes.lockWasher }, set: { on in change { $0.fastener.holes?.lockWasher = on } }))
                .help(standard.isInch ? "A split lock washer under the head (ASME B18.21.1)" : "A split lock washer under the head (DIN 127 B)")
        } else if standard?.shape.isCountersunk ?? false {
            Text("A countersunk head sits in its countersink: there is no washer under it.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        let headless = kind != .screw && kind != .woodScrew && kind != .shoulder
        ToolNumber(title: "Offset", value: holes.offset, unit: "mm") { value, _ in
            change { $0.fastener.holes?.offset = value }
        }
        .help(headless
            ? "How far above the mouth its top stands; less than nothing sinks it below"
            : "How far above where it would bear the head stands: room for what is not in the model")
    }

    /// What is said of a washer under the head too wide for the counterbore.
    private func spanNote(_ holes: Feature.Fastener.InHoles) -> String? {
        guard let hole = tool.holeFeature?.hole, hole.seatDepth > 0,
              let id = holes.washer ? holes.washerStandard ?? standard.map(Feature.Fastener.washerStandard(under:)) ?? Feature.Fastener.washerStandard
                : holes.lockWasher ? standard.map(Feature.Fastener.lockWasherStandard(for:)) ?? Feature.Fastener.lockWasherStandard : nil,
              let washer = FastenerCatalog.standard(id), let row = washer.size(tool.fastener.size),
              !hole.takes(width: row.width) else { return nil }
        let across = washer.isInch ? Inches.decimal(row.width) + " in" : millimeters(row.width)
        return "The \(washer.code) washer is \(across) across, wider than the counterbore: it rests on the face round it, and the head on it."
    }

    @ViewBuilder func nutRows(_ holes: Feature.Fastener.InHoles, drilled: Feature, hole: Feature.Hole) -> some View {
        if let standard, !Feature.Fastener.comesThrough(standard) {
            EmptyView()
        } else if hole.takesNut {
            Toggle("Nut", isOn: Binding(
                get: { holes.nut != nil },
                set: { on in change { $0.fastener.holes?.nut = on ? Feature.Fastener.Nut() : nil } }
            ))
            .help("A nut on the far side")
            if let nut = holes.nut {
                let usualNut = (try? tool.fastener.resolved()).map { Feature.Fastener.nutStandard(for: $0.0, size: $0.1) } ?? "ISO4032"
                Picker("Nut Standard", selection: Binding(
                    get: { nut.standard ?? usualNut },
                    set: { id in change { $0.fastener.holes?.nut?.standard = id == usualNut ? nil : id } }
                )) {
                    ForEach(ordered(FastenerCatalog.standards(.nut))) { Text("\($0.code) \($0.title)").tag($0.id) }
                }
                Toggle("Washer Under Nut", isOn: Binding(
                    get: { nut.washer }, set: { on in change { $0.fastener.holes?.nut?.washer = on } }
                ))
                if nut.washer {
                    washerPicker(
                        "Washer Standard Under Nut", nut.washerStandard,
                        usual: standard.map(Feature.Fastener.nutWasherStandard(for:)) ?? Feature.Fastener.washerStandard
                    ) { id in
                        change { $0.fastener.holes?.nut?.washerStandard = id }
                    }
                }
                Toggle("Lock Washer Under Nut", isOn: Binding(
                    get: { nut.lockWasher }, set: { on in change { $0.fastener.holes?.nut?.lockWasher = on } }
                ))
                ToolNumber(title: "Depth", value: nut.depth ?? tool.exit ?? 0, unit: "mm") { value, _ in
                    change { $0.fastener.holes?.nut?.depth = value }
                }
                .help("How far along the hole from its mouth the nut's washers, or the nut, begin")
                if nut.depth != nil {
                    Button("Where the Hole Comes Out") { change { $0.fastener.holes?.nut?.depth = nil } }
                        .help("Put them against the far side of the solid, wherever that is")
                }
            }
        } else {
            Text(hole.depth != nil ? "\(drilled.label) is blind: there is no far side for a nut." : "\(drilled.label) is tapped: it holds the screw itself.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

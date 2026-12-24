// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// Mirror, Linear Pattern and Circular Pattern in the sketch editor.
//
// The operation goes into the sketch the moment its tile is clicked, made
// from what is selected, and its copies are drawn as they will be. Its card
// over the canvas changes it as it is looked at: a count, a spacing, an
// axis, a center. Clicking pieces on the canvas adds them to what it
// repeats or takes them off, and clicking one of its own copies skips that
// repeat. Done puts it into the history as one step, and Cancel takes it
// out again. Later, a double-click on a copy, or its row in the inspector,
// takes it up to change the same way (see SketchPattern.swift for how the
// copies follow).

/// The three the rail offers, on one tile.
enum SketchPatternKind: String, CaseIterable, Identifiable {
    case mirror, linear, circular

    var id: String { rawValue }

    init(_ kind: SketchPattern.Kind) {
        switch kind {
        case .mirror: self = .mirror
        case .linear: self = .linear
        case .circular: self = .circular
        }
    }

    var title: String {
        switch self {
        case .mirror: "Mirror"
        case .linear: "Linear Pattern"
        case .circular: "Circular Pattern"
        }
    }

    /// Short, for the kind picker.
    var shortTitle: String {
        switch self {
        case .mirror: "Mirror"
        case .linear: "Linear"
        case .circular: "Circular"
        }
    }

    var symbol: Symbol {
        switch self {
        case .mirror: .mirrored
        case .linear: .linearPattern
        case .circular: .polarPattern
        }
    }

    /// Its key in a sketch, where the drawing tools have taken the obvious
    /// letters: mIrror, liNear, and U for going round.
    var key: String {
        switch self {
        case .mirror: "i"
        case .linear: "n"
        case .circular: "u"
        }
    }

    var help: String {
        switch self {
        case .mirror: "Mirror the whole sketch, or what is selected, across a line or an axis; the copies follow"
        case .linear: "Repeat what is selected in a row, or a grid of rows, along the sketch's X and Y; the copies follow"
        case .circular: "Repeat what is selected round the origin or a point, shared out over a turn; a bolt circle"
        }
    }
}

/// A mirror or a pattern being set up, or changed, in the sketch editor.
struct SketchPatternEdit: Equatable {
    /// What the next click on the canvas picks.
    enum Pick: Equatable {
        /// What it repeats: a piece clicked joins or leaves; one of its
        /// own copies clicked is skipped or brought back.
        case pieces
        /// The line a mirror is across.
        case axis
        /// The point a circular pattern turns about.
        case center
    }

    /// The operation as it now stands, with its number in the sketch.
    var pattern: SketchPattern
    /// Made by this edit, rather than one the sketch had before.
    var isNew: Bool
    /// The sketch before the edit: what it is worked out from again at each
    /// change, and what Cancel goes back to.
    var before: Feature.Sketch
    var picking = Pick.pieces

    var kind: SketchPatternKind { SketchPatternKind(pattern.kind) }

    /// What the hint says while it is open.
    var prompt: String {
        switch picking {
        case .axis: "Click the line to mirror across, or the X or Y axis"
        case .center: "Click the point to turn about: a point, a center, a line's end, or the origin"
        case .pieces:
            switch pattern.sources {
            case .all: "Mirroring the whole sketch. Click pieces to mirror only those; Return finishes"
            case .pieces: "Click a piece to add it or take it off, or one of the copies to skip it; Return finishes"
            }
        }
    }

    /// The operation a rail tile starts from what is selected in `sketch`.
    ///
    /// A mirror with nothing selected mirrors the whole sketch across its Y
    /// axis. A line selected on its own, or a construction line among other
    /// pieces, or an axis, is what it mirrors across, and the other pieces
    /// selected are what it mirrors. A pattern repeats what is selected,
    /// spaced so that the copies clear one another.
    static func starting(_ kind: SketchPatternKind, selection: [SketchElement], in sketch: Feature.Sketch) -> SketchPattern {
        let geometry = sketch.geometry
        // The pieces selected, a point of a curve standing for its curve.
        var chosen = [Int]()
        for element in selection where element.geometry >= 0 && geometry.indices.contains(element.geometry) {
            let piece = geometry[element.geometry]
            guard piece.kind != .other, piece.projection == nil, !chosen.contains(piece.id) else { continue }
            chosen.append(piece.id)
        }
        let tags = { (positions: [Int]) in positions.map { geometry[$0].tag } }
        switch kind {
        case .mirror:
            var axis = SketchPattern.Axis.vertical
            if selection.contains(.horizontalAxis) { axis = .horizontal }
            let lines = chosen.filter { geometry[$0].kind == .line }
            if chosen.count == 1, let line = lines.first {
                return .mirror(.all, about: .line(geometry[line].tag))
            }
            if let line = lines.first(where: { geometry[$0].isConstruction }) {
                axis = .line(geometry[line].tag)
                chosen.removeAll { $0 == line }
            }
            return .mirror(chosen.isEmpty ? .all : .pieces(tags(chosen)), about: axis)
        case .linear:
            let box = bounds(of: chosen.map { geometry[$0] })
            return .linear(tags(chosen), SketchPattern.Linear(
                count: 2, spacing: clearing(box.x), rows: 1, rowSpacing: clearing(box.y)
            ))
        case .circular:
            return .circular(tags(chosen), SketchPattern.Circular(center: .origin, count: 4))
        }
    }

    /// How wide and how tall the pieces are together.
    static func bounds(of pieces: [SketchGeometry]) -> SIMD2<Double> {
        let points = pieces.flatMap { $0.kind == .point ? [$0.start] : $0.polyline() }
        guard let first = points.first else { return .zero }
        let (low, high) = points.reduce((first, first)) { (simd_min($0.0, $1), simd_max($0.1, $1)) }
        return high - low
    }

    /// A round spacing that leaves a gap of half as much again between
    /// copies `size` across: 10 for nothing.
    static func clearing(_ size: Double) -> Double {
        guard size > 1e-6 else { return 10 }
        let wanted = size * 1.5
        let step = pow(10, floor(log10(wanted)))
        for multiple in [1.0, 2, 2.5, 5, 10] where step * multiple >= wanted { return step * multiple }
        return step * 10
    }
}

extension DocumentSession {
    // MARK: Starting and finishing

    /// Starts a mirror or a pattern of what is selected, and draws its
    /// copies. One already being set up is finished first.
    func beginSketchPattern(_ kind: SketchPatternKind) {
        if editing?.patternEdit != nil { finishSketchPattern() }
        guard var editing, let sketch = working else { return }
        sketchPatternKind = kind
        let pattern = SketchPatternEdit.starting(kind, selection: editing.selected, in: sketch)
        var trial = sketch
        let id: Int
        do {
            id = try trial.addPattern(pattern)
        } catch {
            sketchFailure = error.localizedDescription
            return
        }
        sketchFailure = nil
        editing.tool = .select
        editing.pending = []
        editing.patternEdit = SketchPatternEdit(pattern: trial.pattern(id) ?? pattern, isNew: true, before: sketch)
        self.editing = editing
        take(trial)
        showPatternSources()
    }

    /// Takes up a mirror or a pattern the sketch has, to change it.
    func editSketchPattern(_ id: Int) {
        if let open = editing?.patternEdit {
            guard open.pattern.id != id else { return }
            finishSketchPattern()
        }
        guard var editing, let sketch = working, let pattern = sketch.pattern(id) else { return }
        sketchFailure = nil
        editing.tool = .select
        editing.pending = []
        editing.patternEdit = SketchPatternEdit(pattern: pattern, isNew: false, before: sketch)
        sketchPatternKind = SketchPatternKind(pattern.kind)
        self.editing = editing
        showPatternSources()
    }

    /// Changes the operation being set up, and makes its copies again from
    /// the sketch as it was before. A change the solver cannot take is
    /// refused, with the reason on the card.
    func updateSketchPattern(_ change: (inout SketchPattern) -> Void) {
        guard var edit = editing?.patternEdit else { return }
        var pattern = edit.pattern
        change(&pattern)
        guard pattern != edit.pattern else { return }
        var trial = edit.before
        do {
            if edit.isNew {
                // The same number it was given at the start: the sketch
                // before has not given that number to anything since.
                let id = try trial.addPattern(pattern)
                pattern.id = id
            } else {
                try trial.changePattern(pattern)
            }
        } catch {
            sketchFailure = error.localizedDescription
            return
        }
        sketchFailure = nil
        // What a sketch keeps of it: the pieces that are there, the skips
        // that can be.
        edit.pattern = trial.pattern(pattern.id) ?? pattern
        editing?.patternEdit = edit
        take(trial)
        showPatternSources()
    }

    /// Puts the operation into the history as one step.
    func finishSketchPattern() {
        guard let edit = editing?.patternEdit, let editingID = editing?.featureID, let sketch = working else { return }
        editing?.patternEdit = nil
        editing?.selected = []
        sketchFailure = nil
        guard sketch != edit.before else { return }
        writeSketch(sketch, to: editingID, action: edit.isNew ? edit.kind.title : "Change \(edit.kind.title)")
    }

    /// Leaves the sketch as it was before the operation was taken up.
    func cancelSketchPattern() {
        guard let edit = editing?.patternEdit else { return }
        editing?.patternEdit = nil
        editing?.selected = []
        sketchFailure = nil
        take(edit.before)
    }

    /// Takes the operation, and its copies, out of the sketch.
    func deleteSketchPattern() {
        guard let edit = editing?.patternEdit, let editingID = editing?.featureID else { return }
        editing?.patternEdit = nil
        editing?.selected = []
        sketchFailure = nil
        guard !edit.isNew else {
            take(edit.before)
            return
        }
        var sketch = edit.before
        sketch.removePattern(edit.pattern.id)
        writeSketch(sketch, to: editingID, action: "Delete \(edit.kind.title)")
    }

    /// Lights up what the operation repeats, as a selection would.
    private func showPatternSources() {
        guard let edit = editing?.patternEdit, let sketch = working else { return }
        guard case let .pieces(tags) = edit.pattern.sources else {
            editing?.selected = []
            return
        }
        editing?.selected = tags.compactMap { tag in
            sketch.geometry.first { $0.tag == tag }.map { piece in
                SketchElement(geometry: piece.id, point: piece.kind == .point ? .start : .curve)
            }
        }
    }

    // MARK: The card's changes

    /// Turns the operation into another kind, keeping what it repeats.
    func setSketchPatternKind(_ kind: SketchPatternKind) {
        guard let edit = editing?.patternEdit, edit.kind != kind, let sketch = working else { return }
        sketchPatternKind = kind
        // What it repeats as pieces: a pattern of the whole sketch would
        // be a pattern of its own copies' sources, which is what it is.
        let positions = Dictionary(sketch.geometry.map { ($0.tag, $0.id) }, uniquingKeysWith: { a, _ in a })
        let selection: [SketchElement] = switch edit.pattern.sources {
        case .all: []
        case let .pieces(tags): tags.compactMap { positions[$0] }.map { .curve($0) }
        }
        // A mirror goes across the Y axis to start with, whatever is chosen.
        let fresh = kind == .mirror ? .mirror(.vertical) : SketchPatternEdit.starting(kind, selection: selection, in: edit.before).kind
        updateSketchPattern { pattern in
            pattern.kind = fresh
            pattern.skipped = []
        }
        editing?.patternEdit?.picking = .pieces
    }

    /// What the next click picks.
    func pickForSketchPattern(_ pick: SketchPatternEdit.Pick) {
        editing?.patternEdit?.picking = editing?.patternEdit?.picking == pick ? .pieces : pick
    }

    /// A click on the canvas while an operation is open: a piece for what
    /// it repeats, or its axis or center, as `picking` says. Nothing at
    /// all is let go of with a word why.
    func patternClick(at point: SIMD2<Double>, tolerance: Double) {
        guard let editing, let edit = editing.patternEdit, let sketch = working else { return }
        let hit = SketchHitTest.element(at: point, in: editing.geometry, tolerance: tolerance)
        switch edit.picking {
        case .axis:
            guard let hit else {
                sketchFailure = "Click a line, or the X or Y axis."
                return
            }
            let axis: SketchPattern.Axis
            if hit == .horizontalAxis {
                axis = .horizontal
            } else if hit == .verticalAxis {
                axis = .vertical
            } else if !hit.isFixedReference, let piece = sketch.geometry.piece(at: hit.geometry), piece.kind == .line,
                      piece.copy?.pattern != edit.pattern.id {
                axis = .line(piece.tag)
            } else {
                sketchFailure = "A mirror is across a line, or the X or Y axis."
                return
            }
            self.editing?.patternEdit?.picking = .pieces
            updateSketchPattern { pattern in
                pattern.kind = .mirror(axis)
                // The axis is not mirrored across itself.
                if case let .pieces(tags) = pattern.sources, case let .line(tag) = axis {
                    pattern.sources = .pieces(tags.filter { $0 != tag })
                }
            }
        case .center:
            guard case var .circular(circular) = edit.pattern.kind else { return }
            guard let hit, hit == .origin || hit.isPoint else {
                sketchFailure = "Click a point, a center, a line's end, or the origin."
                return
            }
            if hit == .origin {
                circular.center = .origin
            } else if let piece = sketch.geometry.piece(at: hit.geometry), piece.copy?.pattern != edit.pattern.id {
                circular.center = .point(piece.tag, hit.point)
            } else {
                sketchFailure = "The pattern cannot turn about one of its own copies."
                return
            }
            self.editing?.patternEdit?.picking = .pieces
            updateSketchPattern { $0.kind = .circular(circular) }
        case .pieces:
            guard let hit, !hit.isFixedReference, let piece = sketch.geometry.piece(at: hit.geometry) else {
                sketchFailure = "Click a piece to add it to what is repeated, or take it off."
                return
            }
            if let copy = piece.copy, copy.pattern == edit.pattern.id {
                // One of its own: that repeat skipped. A mirror has the one.
                guard case .mirror = edit.pattern.kind else {
                    updateSketchPattern { $0.skipped.formSymmetricDifference([copy.instance]) }
                    return
                }
                sketchFailure = "That is the mirror's own copy. Click what it is a copy of to take it off."
                return
            }
            if let copy = piece.copy, let index = sketch.patterns.firstIndex(where: { $0.id == copy.pattern }),
               let own = sketch.patterns.firstIndex(where: { $0.id == edit.pattern.id }), index > own {
                sketchFailure = "That is a copy made after this; it can only repeat what comes before it."
                return
            }
            if case let .mirror(.line(axis)) = edit.pattern.kind, axis == piece.tag {
                sketchFailure = "That is the line it mirrors across."
                return
            }
            updateSketchPattern { pattern in
                var tags: [Int]
                switch pattern.sources {
                case .all:
                    // From the whole sketch to the pieces it is now, less or
                    // more the one clicked.
                    tags = sketch.pieces(repeatedBy: pattern.id).map { sketch.geometry[$0].tag }
                case let .pieces(chosen):
                    tags = chosen
                }
                if let at = tags.firstIndex(of: piece.tag) { tags.remove(at: at) } else { tags.append(piece.tag) }
                pattern.sources = .pieces(tags)
            }
        }
    }

    /// The pieces caught in a lasso while an operation is open become what
    /// it repeats, joining what it did.
    func patternLasso(_ caught: [Int]) {
        guard let edit = editing?.patternEdit, let sketch = working else { return }
        let own = sketch.patterns.firstIndex { $0.id == edit.pattern.id } ?? 0
        let earlier = Set(sketch.patterns.prefix(own).map(\.id))
        let tags = caught.compactMap { position -> Int? in
            guard let piece = sketch.geometry.piece(at: position), piece.projection == nil else { return nil }
            if let copy = piece.copy, !earlier.contains(copy.pattern) { return nil }
            if case let .mirror(.line(axis)) = edit.pattern.kind, axis == piece.tag { return nil }
            return piece.tag
        }
        guard !tags.isEmpty else { return }
        updateSketchPattern { pattern in
            var chosen: [Int] = if case let .pieces(existing) = pattern.sources { existing } else { [] }
            for tag in tags where !chosen.contains(tag) { chosen.append(tag) }
            pattern.sources = .pieces(chosen)
        }
    }
}

// MARK: The card

/// The settings of the mirror or pattern being set up, over the canvas.
struct SketchPatternPanel: View {
    var edit: SketchPatternEdit
    var geometry: [SketchGeometry]
    var failure: String?
    var session: DocumentSession

    private var pattern: SketchPattern { edit.pattern }

    var body: some View {
        ToolCard(
            title: edit.isNew ? edit.kind.title : "Change \(edit.kind.title)", symbol: edit.kind.symbol,
            subtitle: repeats, canFinish: true, failure: failure, isPanel: true, isEditing: !edit.isNew,
            cancel: { session.cancelSketchPattern() }, done: { session.finishSketchPattern() }
        ) {
            Picker("Kind", selection: Binding(get: { edit.kind }, set: { session.setSketchPatternKind($0) })) {
                ForEach(SketchPatternKind.allCases) { Text($0.shortTitle).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            switch pattern.kind {
            case let .mirror(axis): mirror(axis)
            case let .linear(linear): self.linear(linear)
            case let .circular(circular): self.circular(circular)
            }
            if !pattern.skipped.isEmpty {
                LabeledContent("Skipped") {
                    HStack(spacing: 6) {
                        Text(pattern.skipped.sorted().map(\.description).joined(separator: "; "))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Button("Restore") { session.updateSketchPattern { $0.skipped = [] } }
                    }
                }
                .help("Repeats left out: click one of the copies to skip it, or a gap's copy to bring it back")
            }
            HStack {
                if !edit.isNew {
                    Button("Delete", role: .destructive) { session.deleteSketchPattern() }
                        .help("Take it out of the sketch, with its copies")
                }
                Spacer()
                Button("Cancel") { session.cancelSketchPattern() }
                    .help("Leave the sketch as it was (Esc)")
                Button("Done") { session.finishSketchPattern() }
                    .buttonStyle(.borderedProminent)
                    .help("Put it into the sketch as one step (Return)")
            }
            .padding(.top, 2)
        }
    }

    /// What it repeats, said shortly.
    private var repeats: String {
        switch pattern.sources {
        case .all: return "The whole sketch"
        case let .pieces(tags):
            return tags.isEmpty ? "Nothing yet: click pieces" : tags.count == 1 ? "1 piece" : "\(tags.count) pieces"
        }
    }

    private func name(_ tag: Int) -> String {
        guard let piece = geometry.first(where: { $0.tag == tag }) else { return "e\(tag)" }
        return SketchElement.curve(piece.id).describe(in: geometry)
    }

    @ViewBuilder private func mirror(_ axis: SketchPattern.Axis) -> some View {
        LabeledContent("Across") {
            HStack(spacing: 6) {
                Picker("Across", selection: Binding(
                    get: { axis == .horizontal ? 0 : axis == .vertical ? 1 : 2 },
                    set: { choice in
                        if choice == 2 {
                            session.pickForSketchPattern(.axis)
                        } else {
                            session.updateSketchPattern { $0.kind = .mirror(choice == 0 ? .horizontal : .vertical) }
                        }
                    }
                )) {
                    Text("X Axis").tag(0)
                    Text("Y Axis").tag(1)
                    if case let .line(tag) = axis { Text(name(tag)).tag(2) } else { Text("A Line…").tag(2) }
                }
                .labelsHidden()
                .fixedSize()
                pickButton(.axis, help: "Click the line to mirror across")
            }
        }
        LabeledContent("Mirrors") {
            HStack(spacing: 6) {
                Text(repeats).foregroundStyle(.secondary)
                if case .pieces = pattern.sources {
                    Button("Whole Sketch") { session.updateSketchPattern { $0.sources = .all } }
                        .help("Mirror everything in the profile, drawn now or later")
                }
            }
        }
    }

    @ViewBuilder private func linear(_ linear: SketchPattern.Linear) -> some View {
        Text("Direction 1").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
        PatternCountField(title: "Count", value: linear.count, range: 1...500, focusesFirst: edit.isNew) { count in
            session.updateSketchPattern { set(&$0) { $0.count = count } }
        } submit: { session.finishSketchPattern() }
        PatternNumber(title: "Spacing", value: linear.spacing, unit: "mm") { value in
            session.updateSketchPattern { set(&$0) { $0.spacing = value } }
        }
        PatternNumber(title: "Angle", value: linear.angle * 180 / .pi, unit: "°") { value in
            session.updateSketchPattern { set(&$0) { $0.angle = value * .pi / 180 } }
        }
        Text("Direction 2").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
        PatternCountField(title: "Count", value: linear.rows, range: 1...500, focusesFirst: false) { count in
            session.updateSketchPattern { set(&$0) { $0.rows = count } }
        } submit: { session.finishSketchPattern() }
        PatternNumber(title: "Spacing", value: linear.rowSpacing, unit: "mm") { value in
            session.updateSketchPattern { set(&$0) { $0.rowSpacing = value } }
        }
        .disabled(linear.rows < 2)
        PatternNumber(title: "Angle", value: linear.rowAngle * 180 / .pi, unit: "°") { value in
            session.updateSketchPattern { set(&$0) { $0.rowAngle = value * .pi / 180 } }
        }
        .disabled(linear.rows < 2)
    }

    private func set(_ pattern: inout SketchPattern, _ change: (inout SketchPattern.Linear) -> Void) {
        guard case var .linear(linear) = pattern.kind else { return }
        change(&linear)
        pattern.kind = .linear(linear)
    }

    @ViewBuilder private func circular(_ circular: SketchPattern.Circular) -> some View {
        LabeledContent("About") {
            HStack(spacing: 6) {
                switch circular.center {
                case .origin: Text("Origin").foregroundStyle(.secondary)
                case let .point(tag, point):
                    if let piece = geometry.first(where: { $0.tag == tag }) {
                        Text(SketchElement(geometry: piece.id, point: point).describe(in: geometry)).foregroundStyle(.secondary)
                    }
                    Button("Origin") { change(circular) { $0.center = .origin } }
                }
                pickButton(.center, help: "Click the point to turn about")
            }
        }
        PatternCountField(title: "Count", value: circular.count, range: 2...720, focusesFirst: edit.isNew) { count in
            change(circular) { $0.count = count }
        } submit: { session.finishSketchPattern() }
        Toggle("Whole Turn", isOn: Binding(
            get: { circular.isWholeTurn },
            set: { whole in change(circular) { $0.angle = whole ? 2 * .pi : .pi / 2 } }
        ))
        if !circular.isWholeTurn {
            PatternNumber(title: "Spread Over", value: circular.angle * 180 / .pi, unit: "°") { value in
                change(circular) { $0.angle = max(min(value, 360), -360) * .pi / 180 }
            }
        }
        LabeledContent("Between", value: (circular.step * 180 / .pi).formatted(.number.precision(.fractionLength(0...2))) + "°")
    }

    private func change(_ circular: SketchPattern.Circular, _ body: (inout SketchPattern.Circular) -> Void) {
        var circular = circular
        body(&circular)
        session.updateSketchPattern { $0.kind = .circular(circular) }
    }

    private func pickButton(_ pick: SketchPatternEdit.Pick, help: String) -> some View {
        Button {
            session.pickForSketchPattern(pick)
        } label: {
            Image(systemName: edit.picking == pick ? "scope" : "cursorarrow.rays")
        }
        .buttonStyle(.bordered)
        .tint(edit.picking == pick ? .accentColor : nil)
        .help(edit.picking == pick ? "Picking on the canvas: click again to stop" : help)
    }
}

/// A count, typed or stepped. Each whole number typed is taken at once, so
/// the copies show it before Return, which finishes.
private struct PatternCountField: View {
    var title: String
    var value: Int
    var range: ClosedRange<Int>
    /// Takes the keyboard when the card opens, so that the number can just
    /// be typed: a circle selected, Circular Pattern, 6, Return.
    var focusesFirst: Bool
    var commit: (Int) -> Void
    var submit: () -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField(title, text: $text)
                    .numberEntry(calculates: false)
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 52)
                    .focused($isFocused)
                    .onChange(of: text) { _, typed in
                        if let count = Int(typed.trimmingCharacters(in: .whitespaces)), range.contains(count), count != value {
                            commit(count)
                        }
                    }
                    .onSubmit {
                        if let count = Int(text.trimmingCharacters(in: .whitespaces)), range.contains(count) {
                            if count != value { commit(count) }
                            submit()
                        } else {
                            text = "\(value)"
                        }
                    }
                    .onChange(of: isFocused) { _, focused in if !focused { text = "\(value)" } }
                    #if os(macOS)
                    .onExitCommand { isFocused = false }
                    #endif
                Stepper(title, value: Binding(get: { value }, set: { commit($0) }), in: range)
                    .labelsHidden()
            }
        }
        .onChange(of: value, initial: true) { _, value in
            if Int(text) != value { text = "\(value)" }
        }
        .task {
            guard focusesFirst else { return }
            // Once the card is on screen.
            try? await Task.sleep(for: .milliseconds(50))
            isFocused = true
        }
    }
}

/// A length or an angle, typed: a number or a calculation, in the unit
/// shown.
private struct PatternNumber: View {
    var title: String
    var value: Double
    var unit: String
    var commit: (Double) -> Void

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                NumberField(title: title, value: value, unit: unit == "°" ? "deg" : unit, places: 3) { value, _ in
                    if let value { commit(value) }
                }
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 72)
                UnitText(unit).foregroundStyle(.secondary).fixedSize()
            }
        }
    }
}

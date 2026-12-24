// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// MARK: The eraser

extension DocumentSession {
    /// The eraser came down on the sketch, with nothing under it yet.
    func eraserPress(at point: SIMD2<Double>) {
        editing?.selected = []
        editing?.highlighted = nil
        eraserAt = point
        eraserDrag(to: point, ended: false)
    }

    /// The eraser dragged: every piece it has crossed is picked, and all of
    /// them go together, as one step, when it lifts.
    func eraserDrag(to point: SIMD2<Double>, ended: Bool) {
        guard var editing, let from = eraserAt else { return }
        // It goes a long way between two reports, and a piece crossed in
        // between is crossed all the same.
        let reach = max(editing.snapDistance, 1e-9)
        let steps = min(200, max(1, Int((simd_distance(from, point) / reach).rounded(.up))))
        for step in 1...steps {
            let at = from + (point - from) * (Double(step) / Double(steps))
            guard let piece = piece(under: at, in: editing), !editing.selected.contains(.curve(piece)) else { continue }
            editing.selected.append(.curve(piece))
        }
        self.editing = editing
        eraserAt = ended ? nil : point
        if ended { erase(editing.selected.map(\.geometry)) }
    }

    /// The eraser tapped: the dimension, the constraint's mark or the piece
    /// under it goes.
    func eraserClick(at point: SIMD2<Double>) {
        eraserAt = nil
        guard var editing else { return }
        editing.selected = []
        editing.highlighted = nil
        self.editing = editing
        if let constraint = editing.dimension(at: point)?.constraint ?? editing.constraintMark(at: point) {
            deleteDimension(constraint.id)
        } else if let piece = piece(under: point, in: editing) {
            erase([piece])
        }
    }

    /// The piece of the sketch a point is on, by its end or its middle as
    /// much as by its line. Not the axes, which are not the sketch's.
    private func piece(under point: SIMD2<Double>, in editing: SketchSession) -> Int? {
        guard let hit = SketchHitTest.element(at: point, in: editing.geometry, tolerance: editing.snapDistance),
              !hit.isFixedReference else { return nil }
        return hit.geometry
    }

    private func erase(_ pieces: [Int]) {
        if !pieces.isEmpty { changeSketch("Delete") { $0.removeGeometry(pieces) } }
        editing?.selected = []
    }
}

extension DocumentView {
    /// Whether the eraser is in hand on the model, where a tap deletes.
    var erasesModel: Bool {
        session.erases && (workbench == .idle || workbench == .selection)
    }

    /// Takes up the eraser, or goes back to what was in hand before it.
    func toggleEraser() {
        if let tool = session.editing?.tool {
            guard session.editing?.patternEdit == nil else { return }
            session.editing?.tool = tool == .erase ? session.toolBeforeEraser : .erase
            if tool != .erase { session.toolBeforeEraser = tool }
            return
        }
        guard workbench == .idle || workbench == .selection else { return }
        session.erases.toggle()
        guard session.erases else { return }
        session.ruler = nil
        session.selection = []
        session.subSelection = []
        session.letGoOfOrigins()
    }

    /// The eraser on the model: the feature that made the face touched goes,
    /// as a double-click there would open it, or the sketch.
    func eraseOnModel(at point: CGPoint, in size: CGSize, element: DimensionalSubElement?) {
        let model = session.canvasModel
        let part = element?.objectID
            ?? model.firstPart(hitBy: session.viewpoint.ray(through: point, in: size, model: model))?.id
        guard let part, let made = maker(ofPart: part, at: element) else { return }
        edit("Delete") { $0.remove([made]) }
    }

    /// The feature that made the face struck — the hole whose wall it is,
    /// the pad whose end — and otherwise the solid's last, or the sketch.
    func maker(ofPart part: Int, at element: DimensionalSubElement?) -> UUID? {
        guard let solid = session.feature(ofPart: part) else { return nil }
        if let element, case let .face(number) = element.element,
           let source = session.state(of: solid)?.topology?.reference(toFace: number)?.source,
           let made = contents.features.first(where: { $0.name == source }), !made.isSketch, !made.isPart {
            return made.id
        }
        return solid
    }

    var eraserItem: RailItem {
        let isOn = session.editing.map { $0.tool == .erase } ?? session.erases
        return RailItem(
            id: "eraser", title: SketchTool.erase.title, symbol: SketchTool.erase.symbol, isOn: isOn,
            help: isOn ? "Put the eraser down" : "Delete what is touched"
        ) { toggleEraser() }
    }

    // MARK: The palette

    /// A double tap or a squeeze, with the tip at `point`.
    func pencil(_ action: PencilAction, at point: CGPoint, in size: CGSize, element: DimensionalSubElement?) {
        switch action {
        case .erase: toggleEraser()
        case .swap: pencilSwapped()
        case .palette:
            guard session.pencilPalette == nil else {
                session.pencilPalette = nil
                return
            }
            takeUnderTip(point, in: size, element: element)
            session.pencilPalette = point
        }
    }

    /// What is under the tip is picked, for the palette to be about it. What
    /// is picked already stays, with the rest that is; over nothing, and with
    /// a tool in hand, so does everything.
    private func takeUnderTip(_ point: CGPoint, in size: CGSize, element: DimensionalSubElement?) {
        let model = session.canvasModel, viewpoint = session.viewpoint
        let ray = viewpoint.ray(through: point, in: size, model: model)
        if let editing = session.editing {
            // As far as a click reaches: 8 points.
            let reach = Double(viewpoint.visibleHalfHeight(in: model) * 2 / Float(max(size.height, 1)) * 8)
            guard editing.tool == .select, editing.patternEdit == nil, let at = editing.plane.project(ray),
                  let hit = SketchHitTest.element(at: at, in: editing.geometry, tolerance: reach),
                  !hit.isFixedReference, !editing.selected.contains(hit) else { return }
            session.editing?.highlighted = nil
            session.editing?.selected = [hit]
            return
        }
        guard workbench == .idle || workbench == .selection, !session.erases, session.ruler == nil,
              session.referencePick == nil else { return }
        if let element {
            let whole = session.feature(ofPart: element.objectID)
            guard !session.subSelection.contains(element), whole.map(session.selection.contains) != true else { return }
            pickOnCanvas(element: element, extending: false)
        } else if let part = model.firstPart(hitBy: ray)?.id, let feature = session.feature(ofPart: part),
                  !session.selection.contains(feature) {
            pickOnCanvas(part: part, extending: false)
        }
    }

    /// What the palette offers, a row or more for each kind of thing: what
    /// can be done to what is picked, the tools, and the ways of looking.
    /// They are the rails' own items, less what cannot be done now.
    var pencilPaletteGroups: [[RailItem]] {
        func usable(_ items: [RailItem]) -> [RailItem] {
            items.filter { $0.isEnabled && $0.panel == nil && !["search", "exit"].contains($0.id) }
        }
        let fit = RailItem(id: "fit", title: "Fit", symbol: "arrow.up.left.and.arrow.down.right") {
            Motion.eased { session.fitAll() }
        }
        var groups = [[RailItem]]()
        switch workbench {
        case .sketch:
            let hasPick = session.editing.map { !$0.selected.isEmpty || !$0.pickedConstraints.isEmpty } ?? false
            let changes: Set = ["delete", "construction"]
            let rail = usable(railItems)
            if hasPick {
                groups.append(usable(constraintItems).filter { $0.id.hasPrefix("constraint.") } + rail.filter { changes.contains($0.id) })
            }
            // Each of a family's tools on its own: there is room for them.
            groups.append(rail.filter { !hasPick || !changes.contains($0.id) }.flatMap { item in
                item.id.hasPrefix("family.") ? usable(item.menu) : [item]
            }.filter { $0.id != "tool.erase" })
            groups.append([fit, eraserItem])
        case .tool, .planePick:
            var ways = [RailItem(id: "cancel", title: "Cancel", symbol: "xmark") { _ = stepBack() }]
            if workbench == .tool { ways.append(RailItem(id: "done", title: "Done", symbol: "checkmark") { _ = confirm() }) }
            groups.append(ways + [fit])
        case .idle, .selection:
            groups.append(usable(railItems))
            groups.append([fit, eraserItem] + (session.model.parts.isEmpty ? [] : [rulerItem]))
        case .drawing, .render:
            groups.append(usable(railItems))
        }
        return groups.filter { !$0.isEmpty }
    }
}

/// The tools for where an Apple Pencil's tip is, in a popover from it.
struct PencilPalette: View {
    var groups: [[RailItem]]
    var close: () -> Void

    private static let columns = Array(repeating: GridItem(.fixed(66), spacing: 4), count: 5)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(groups.indices, id: \.self) { index in
                    if index > 0 { Divider() }
                    LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 4) {
                        ForEach(groups[index]) { tile($0) }
                    }
                }
            }
            .padding(10)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 366)
        .frame(maxHeight: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func tile(_ item: RailItem) -> some View {
        Group {
            if item.menu.isEmpty {
                Button { run(item) } label: { face(item) }
            } else if item.isSplit {
                Menu { entries(item) } label: { face(item) } primaryAction: { run(item) }
            } else {
                Menu { entries(item) } label: { face(item) }
            }
        }
        .buttonStyle(.plain)
        #if !os(macOS)
        .hoverEffect(.highlight)
        #endif
        .accessibilityLabel(item.title)
    }

    private func entries(_ item: RailItem) -> some View {
        ForEach(item.menu.filter(\.isEnabled)) { entry in
            Button { run(entry) } label: { Label(entry.title, symbol: entry.symbol) }
        }
    }

    /// Put away first: what the item does may put something else up.
    private func run(_ item: RailItem) {
        close()
        item.action()
    }

    private func face(_ item: RailItem) -> some View {
        VStack(spacing: 3) {
            Label(item.title, symbol: item.symbol)
                .labelStyle(.iconOnly)
                .font(.system(size: 18, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .frame(height: 24)
            Text(item.title)
                .font(.caption2)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .foregroundStyle(item.isOn ? Color.white : item.isDestructive ? .red : .primary)
        .frame(width: 66, height: 50)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(item.isOn ? Color.accentColor : .clear)
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

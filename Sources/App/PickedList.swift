// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

#if os(macOS)
import AppKit
#endif

// One way of picking, for everything the inspector names on the model.
//
// A reference that names one thing — the solid a feature works on, the face
// an extrusion stops at, a polar pattern's axis — has a blue target beside
// it: pressed, the next click on the model, or on a row of the sidebar, is
// taken in place of what it named. A reference that names several — the
// faces a shell opens, a fillet's edges, a boolean's tools, a loft's
// sections, what a drawing draws — lists them (`PickedRows`): the target in
// its header adds what is clicked, or takes it off again where it is there
// already; each row has a target of its own, shown while the pointer is on
// the row, which picks another in its place, and a button to take it off;
// the same two are in the row's menu. While any of them is picking, only
// what would do lights under the pointer and can be clicked
// (`DocumentSession.canPick(_:for:)`), and a row of the sidebar of
// something that would do answers it as a click on the model would
// (`referenceRowTake`).
//
// A drawing's own reference is what it draws: bodies, parts and instances,
// picked whole. While it is being picked the sheet steps aside for the model,
// and comes back, drawn anew, when the picking ends. A click on a body that
// is in a part offers the part as well, in a menu at the pointer.

/// What a drawing's reference does with what was picked: as
/// `ReferencePick.Take`, for a drawing.
typealias DrawingTake = (inout Drawing, ReferencePick.Hit) -> String?

// MARK: The canvas and the sidebar

extension DocumentSession {
    /// Whether what a drawing draws is being picked: the model is up in
    /// place of its sheet meanwhile.
    var picksDrawingSources: Bool { referencePick?.owner == .drawing }

    /// Starts taking clicks on the model, and rows of the sidebar, for a
    /// drawing's reference, or, asked for the one being picked already,
    /// stops.
    func toggleDrawingPick(_ pick: ReferencePick, take: @escaping DrawingTake) {
        toggleReferencePick(pick) { _, _ in nil }
        referenceDrawingTake = referencePick == pick ? take : nil
    }

    /// Whether the canvas may light `element` and take a click on it while
    /// `pick` stands: only what it could take. A face where it wants a
    /// face, an edge where it wants an edge, a solid's face where it wants
    /// the solid, a line of a sketch where it wants the sketch.
    func canPick(_ element: DimensionalSubElement, for pick: ReferencePick) -> Bool {
        guard let id = feature(ofPart: element.objectID), let feature = current.feature(id) else { return false }
        let isFace = if case .face = element.element { true } else { false }
        let isSolid = !feature.isSketch && feature.datum == nil && !feature.isDecal && !feature.isNote && !feature.isStudy
        switch pick.wants {
        case .face: return isSolid && isFace
        case .edge: return isSolid && !isFace
        case .edgeOrFace: return isSolid
        case .solid: return isSolid && isFace
        case .drawn: return isSolid && isFace && drawnThing(id, in: current) != nil
        case .loaded: return isSolid && isFace
        case .sketch: return feature.isSketch
        case .any, .axis: return true
        }
    }

    /// What a drawing draws for a feature: the body it is in, by its tip,
    /// an instance or a part itself; nil for what is drawn as no solid.
    func drawnThing(_ id: UUID, in contents: DocumentContents) -> UUID? {
        guard let feature = contents.feature(id), !feature.isSketch, feature.datum == nil,
              !feature.isStudy, !feature.isOptical else { return nil }
        if feature.isPart || feature.showsAgain { return id }
        if let body = contents.body(containing: id) { return body.tip }
        return state(of: id)?.info != nil ? id : nil
    }

    /// The parts `id` is in, the one it is in first.
    func parts(holding id: UUID, in contents: DocumentContents) -> [UUID] {
        let partOf = contents.partOf
        var found = [UUID]()
        var at = id
        while let up = partOf[at], !found.contains(up) {
            found.append(up)
            at = up
        }
        return found
    }

    /// A click on the model while what a drawing draws is being picked:
    /// the body clicked, or, where it is in a part, a menu of it and the
    /// parts it is in.
    func drawingReferenceClick(at point: CGPoint, in size: CGSize, element: DimensionalSubElement?) -> Bool {
        let contents = current
        let struck = element?.objectID
            ?? model.firstPart(hitBy: viewpoint.ray(through: point, in: size, model: model))?.id
        guard let struck, let solid = feature(ofPart: struck), let drawn = drawnThing(solid, in: contents) else {
            referenceRefusal = "Click a body, a part or an instance. Escape stops picking."
            return true
        }
        let holders = parts(holding: drawn, in: contents)
        #if os(macOS)
        if !holders.isEmpty {
            offerDrawn([drawn] + holders, lighting: struck, contents: contents)
            return true
        }
        #endif
        return applyDrawingTake(ReferencePick.Hit(solid: drawn), contents: contents)
    }

    #if os(macOS)
    /// The menu, at the pointer, of a body clicked and the parts it is in:
    /// the one chosen is taken. The body is lit while the pointer is on it.
    private func offerDrawn(_ choices: [UUID], lighting part: Int, contents: DocumentContents) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let listener = CanvasPickMenuListener()
        listener.light = { [weak self] row in
            guard let self else { return }
            let lit: CanvasPickTarget? = row == 0 ? .body(part: part, face: nil) : nil
            if self.pickMenuLit != lit { self.pickMenuLit = lit }
        }
        listener.take = { [weak self] row in
            guard let self, choices.indices.contains(row) else { return }
            _ = self.applyDrawingTake(ReferencePick.Hit(solid: choices[row]), contents: self.current)
        }
        menu.delegate = listener
        let drawing = referencePick.flatMap { contents.drawing($0.feature) }
        for (row, id) in choices.enumerated() {
            let listed = drawing.map { contents.isListed(id, in: $0) } ?? false
            let item = NSMenuItem(
                title: contents.drawnName(id), action: #selector(CanvasPickMenuListener.choose(_:)), keyEquivalent: ""
            )
            item.target = listener
            item.tag = row
            let symbol = contents.drawnSymbol(id)
            item.image = switch symbol.source {
            case .system: NSImage(systemSymbolName: symbol.name, accessibilityDescription: nil)
            case .catalog: NSImage(named: symbol.name)
            }
            item.preferredImageVisibility = .visible
            // What it draws already is ticked: choosing it takes it off.
            item.state = listed ? .on : .off
            menu.addItem(item)
        }
        listener.menu = menu
        CanvasPickMenuListener.current = listener
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        listener.light(nil)
        listener.menu = nil
    }
    #endif

    /// A body chosen from the menu of what is under a right-click, while
    /// what a drawing draws is being picked: the body itself.
    func takeDrawnBody(part: Int) {
        guard let solid = feature(ofPart: part), let drawn = drawnThing(solid, in: current) else { return }
        // The parts a study is of are a feature's, picked whole the same way.
        guard referencePick?.owner == .drawing else {
            _ = applyReferenceTake(ReferencePick.Hit(solid: drawn), contents: current)
            return
        }
        _ = applyDrawingTake(ReferencePick.Hit(solid: drawn), contents: current)
    }

    /// Gives what was picked to the drawing's reference, as one step Undo
    /// takes back, or says why not.
    func applyDrawingTake(_ hit: ReferencePick.Hit, contents: DocumentContents) -> Bool {
        guard let pick = referencePick, let take = referenceDrawingTake, let drawing = contents.drawing(pick.feature) else {
            endReferencePick()
            return false
        }
        var changed = drawing
        if let refusal = take(&changed, hit) {
            referenceRefusal = refusal
            return true
        }
        referenceRefusal = nil
        if changed != drawing {
            commit?("Change What \(drawing.name) Draws") { contents in
                guard let index = contents.drawings.firstIndex(where: { $0.id == changed.id }) else { return }
                contents.drawings[index] = changed
            }
        }
        if !pick.isMany { endReferencePick() }
        return true
    }

    /// A row of the sidebar picked while a reference is being picked: the
    /// reference's, as a click on the model would be, where it is
    /// something it takes. True when the row was the pick's, taken or
    /// refused: it is then not selected.
    func referenceRowTake(_ id: UUID) -> Bool {
        guard let pick = referencePick else { return false }
        let contents = current
        guard let feature = contents.feature(id) else { return false }
        var taken: UUID?
        switch pick.wants {
        case .drawn, .loaded:
            taken = drawnThing(id, in: contents)
        case .solid:
            if !feature.isPart, !feature.showsAgain { taken = drawnThing(id, in: contents) }
        case .sketch:
            if feature.isSketch { taken = id }
        case .axis:
            if feature.datum?.kind == .axis { taken = id }
        case .face, .edge, .edgeOrFace, .any:
            break
        }
        guard let taken else {
            // A drawing's picking goes on whatever is clicked in the list;
            // a feature's ends, as another feature picked ends it.
            guard pick.owner == .drawing else { return false }
            referenceRefusal = "\(feature.label) is not \(pick.wants.noun)."
            return true
        }
        return applyReferenceTake(ReferencePick.Hit(solid: taken), contents: contents)
    }
}

// MARK: What a drawing draws

extension DocumentContents {
    /// What a drawing names for `id`: a body by its tip, else itself.
    func drawnKey(_ id: UUID) -> UUID { body(containing: id)?.tip ?? id }

    /// A body by its name, anything else by its label.
    func drawnName(_ id: UUID) -> String {
        body(containing: id)?.label ?? feature(id)?.label ?? "?"
    }

    func drawnSymbol(_ id: UUID) -> Symbol {
        guard let feature = feature(id), feature.isPart || feature.showsAgain else { return .body }
        return feature.isPart ? .part : .instance
    }

    /// Whether a drawing names `id`, by itself.
    func isListed(_ id: UUID, in drawing: Drawing) -> Bool {
        !drawing.drawsEverything && drawing.sources.contains { drawnKey($0) == drawnKey(id) }
    }

    /// What a drawing lists: what it names, or for a drawing of everything
    /// what is at the top of the document, each part that is in no other,
    /// each body and instance in none.
    func listed(by drawing: Drawing) -> [UUID] {
        guard drawing.drawsEverything else { return drawing.sources }
        let partOf = self.partOf
        var tops = [UUID]()
        for id in bodies(drawnBy: drawing) {
            var at = id
            var steps = 0
            while let up = partOf[at], steps < features.count {
                at = up
                steps += 1
            }
            if !tops.contains(at) { tops.append(at) }
        }
        return tops
    }

    /// Why `id` cannot be what a drawing draws in place of what it lists
    /// at `index`, or alongside what it lists for nil; nil where it can.
    func whyNotDrawn(_ id: UUID, in drawing: Drawing, replacing index: Int? = nil) -> String? {
        if drawing.drawsEverything {
            return "\(drawnName(id)) is drawn already: the drawing draws everything. Take something off the list to choose what it draws."
        }
        let others = drawing.sources.enumerated().filter { $0.offset != index }.map(\.element)
        if let part = others.first(where: { feature($0)?.isPart == true && members(of: $0).contains(id) }) {
            return "\(drawnName(id)) is drawn already, as \(drawnName(part)) is."
        }
        return nil
    }

    /// Adds `id` to what a drawing draws, or takes it off where it is
    /// there: a part takes the place of what it holds. Says why not.
    func toggleDrawn(_ id: UUID, in drawing: inout Drawing) -> String? {
        if let at = drawing.sources.firstIndex(where: { drawnKey($0) == drawnKey(id) }), !drawing.drawsEverything {
            drawing.sources.remove(at: at)
            return nil
        }
        if let refusal = whyNotDrawn(id, in: drawing) { return refusal }
        if feature(id)?.isPart == true {
            let held = members(of: id)
            drawing.sources.removeAll { held.contains($0) }
        }
        drawing.sources.append(id)
        return nil
    }

    /// Has a drawing draw `id` in place of what it lists at `index`.
    func replaceDrawn(at index: Int, with id: UUID, in drawing: inout Drawing) -> String? {
        guard drawing.sources.indices.contains(index) else { return "That is no longer listed." }
        if drawnKey(drawing.sources[index]) == drawnKey(id) { return nil }
        if drawing.sources.contains(where: { drawnKey($0) == drawnKey(id) }) { return "\(drawnName(id)) is drawn already." }
        if let refusal = whyNotDrawn(id, in: drawing, replacing: index) { return refusal }
        drawing.sources[index] = id
        if feature(id)?.isPart == true {
            let held = members(of: id)
            drawing.sources.removeAll { held.contains($0) }
        }
        return nil
    }
}

/// The section of a drawing's inspector that lists what it draws, with the
/// target to pick more on the model or in the sidebar.
struct DrawingSourcesSection: View {
    var drawing: Drawing
    var contents: DocumentContents
    var session: DocumentSession
    var change: (String, (inout Drawing) -> Void) -> Void

    var body: some View {
        let listed = contents.listed(by: drawing)
        let add = button(
            "sources", prompt: "Click a body, a part or an instance to draw, or one drawn to take it off; a body in a part offers the part. Rows of the sidebar can be picked too."
        ) { drawing, hit, contents in contents.toggleDrawn(hit.solid, in: &drawing) }
        Section {
            if drawing.drawsEverything {
                Text("Everything in the document, and whatever is added to it later.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if listed.isEmpty {
                Text("Nothing").foregroundStyle(.secondary)
            }
            PickedRows(
                items: listed,
                replace: drawing.drawsEverything ? nil : { index in
                    button("sources.\(index)", many: false, prompt: "Click the body, part or instance to draw in place of \(contents.drawnName(listed[index])).") {
                        drawing, hit, contents in contents.replaceDrawn(at: index, with: hit.solid, in: &drawing)
                    }
                },
                remove: { index in remove(listed[index], from: listed) }
            ) { _, id in
                Label { Text(contents.drawnName(id)) } icon: { Image(symbol: contents.drawnSymbol(id)) }
                    .help(contents.feature(id)?.isPart == true
                          ? "\(contents.drawnName(id)) and everything in it, whatever is added to it later"
                          : contents.drawnName(id))
            }
            if !drawing.drawsEverything {
                Button("Draw Everything") {
                    change("Draw Everything") { $0.drawsEverything = true; $0.sources = [] }
                }
                .help("Draw everything in the document, and whatever is added to it later")
            }
            if session.picksDrawingSources {
                Text("Click a body on the model, or a body, a part or an instance in the sidebar.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } header: {
            PickedHeader(title: "Draws", add: add)
                .disabled(drawing.drawsEverything)
                .help(drawing.drawsEverything ? "It draws everything: take something off the list to choose what it draws." : "")
        }
    }

    /// A pick button for this drawing: `take` is given the document as it
    /// is when the click comes.
    private func button(
        _ slot: String, many: Bool = true, prompt: String,
        take: @escaping (inout Drawing, ReferencePick.Hit, DocumentContents) -> String?
    ) -> ReferencePickButton {
        let pick = ReferencePick(
            feature: drawing.id, slot: slot, wants: .drawn, isMany: many, prompt: prompt, owner: .drawing
        )
        return ReferencePickButton(session: session, pick: pick, take: { _, _ in nil }) { [session] in
            session.toggleDrawingPick(pick) { drawing, hit in take(&drawing, hit, session.current) }
        }
    }

    /// Takes one thing off what it draws; for a drawing of everything, it
    /// then draws what else is listed.
    private func remove(_ id: UUID, from listed: [UUID]) {
        change("Stop Drawing \(contents.drawnName(id))") { drawing in
            if drawing.drawsEverything {
                drawing.drawsEverything = false
                drawing.sources = listed.filter { $0 != id }
            } else {
                drawing.sources.removeAll { contents.drawnKey($0) == contents.drawnKey(id) }
            }
        }
    }
}

// MARK: The list

/// The header of a list of things picked: its title, and the target that
/// adds to it.
struct PickedHeader: View {
    var title: String
    var add: ReferencePickButton

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            add
        }
    }
}

/// The rows of a list of things picked: each by its name, with a target to
/// pick another in its place, shown while the pointer is on the row or
/// while it picks, and a button to take it off; the row's menu has both.
struct PickedRows<Item: Hashable, RowLabel: View, Accessory: View>: View {
    var items: [Item]
    var replace: ((Int) -> ReferencePickButton)?
    var remove: ((Int) -> Void)?
    /// Whether a row may be taken off: not the last a list must keep.
    var canRemove: (Int) -> Bool = { _ in true }
    var removeHelp = "Take it off the list"
    @ViewBuilder var label: (Int, Item) -> RowLabel
    @ViewBuilder var accessory: (Int, Item) -> Accessory

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.element) { index, item in
            PickedRow(
                replace: replace?(index), canRemove: canRemove(index), removeHelp: removeHelp,
                remove: remove.map { remove in { remove(index) } }
            ) {
                label(index, item)
            } accessory: {
                accessory(index, item)
            }
        }
    }
}

extension PickedRows where Accessory == EmptyView {
    init(
        items: [Item], replace: ((Int) -> ReferencePickButton)?, remove: ((Int) -> Void)?,
        canRemove: @escaping (Int) -> Bool = { _ in true }, removeHelp: String = "Take it off the list",
        @ViewBuilder label: @escaping (Int, Item) -> RowLabel
    ) {
        self.init(
            items: items, replace: replace, remove: remove, canRemove: canRemove, removeHelp: removeHelp,
            label: label, accessory: { _, _ in EmptyView() }
        )
    }
}

private struct PickedRow<RowLabel: View, Accessory: View>: View {
    var replace: ReferencePickButton?
    var canRemove: Bool
    var removeHelp: String
    var remove: (() -> Void)?
    @ViewBuilder var label: () -> RowLabel
    @ViewBuilder var accessory: () -> Accessory
    @State private var isPointedAt = false

    var body: some View {
        HStack(spacing: 6) {
            label()
            Spacer(minLength: 4)
            accessory()
            if let replace {
                let shown = isPointedAt || replace.isOn
                replace
                    .opacity(shown ? 1 : 0)
                    .allowsHitTesting(shown)
            }
            if let remove {
                Button("Remove", systemImage: "minus.circle", action: remove)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .disabled(!canRemove)
                    .help(removeHelp)
            }
        }
        .onHover { isPointedAt = $0 }
        .contextMenu {
            if let replace {
                Button(replace.isOn ? "Stop Picking" : "Pick Another in Its Place") { replace.toggle() }
            }
            if let remove {
                Button("Remove", action: remove).disabled(!canRemove)
            }
        }
    }
}

// MARK: The inspector's lists

extension FeatureInspector {
    /// The target beside a face this feature lists, which has the next
    /// click on a face put that one in its place.
    func faceReplaceButton(_ index: Int) -> ReferencePickButton {
        pickButton("faces.\(index)", .face, prompt: "Click the face to put in its place.") { changed, hit in
            guard let face = hit.face, var faces = changed.listedFaces, faces.indices.contains(index) else {
                return "That is not a face."
            }
            if faces[index] == face { return nil }
            if faces.contains(face) { return "\(face.title) is listed already." }
            if let target = changed.target, !isOnSolid(target, hit.solid) { return "That face is on another solid." }
            if face.names.contains(where: { $0.hasPrefix(changed.name + ".") }) {
                return "That face is one \(changed.label) itself makes."
            }
            faces[index] = face
            changed.listedFaces = faces
            return nil
        }
    }

    /// A fillet's or a chamfer's own, and its kind back again.
    private static func blend(of feature: Feature) -> Feature.Blend? {
        switch feature.kind {
        case let .fillet(blend), let .chamfer(blend): blend
        default: nil
        }
    }

    private static func write(_ blend: Feature.Blend, to feature: inout Feature) {
        if case .fillet = feature.kind { feature.kind = .fillet(blend) } else { feature.kind = .chamfer(blend) }
    }

    /// The target beside an edge a fillet or a chamfer lists.
    func blendEdgeReplaceButton(_ index: Int) -> ReferencePickButton {
        pickButton("edges.\(index)", .edge, prompt: "Click the edge to put in its place.") { changed, hit in
            guard var b = Self.blend(of: changed), let edge = hit.edge, b.edges.indices.contains(index) else {
                return "That is not an edge."
            }
            guard isOnSolid(b.target, hit.solid) else { return "That edge is on another solid." }
            if (edge.a.names + edge.b.names).contains(where: { $0.hasPrefix(changed.name + ".") }) {
                return "That edge is one \(changed.label) itself makes."
            }
            if b.edges[index] == edge { return nil }
            if b.edges.contains(edge) { return "\(edge.title) is listed already." }
            b.edges[index] = edge
            Self.write(b, to: &changed)
            return nil
        }
    }

    /// The target beside a face a fillet or a chamfer takes whole.
    func blendFaceReplaceButton(_ index: Int) -> ReferencePickButton {
        pickButton("blendFaces.\(index)", .face, prompt: "Click the face to put in its place, for every edge round it.") { changed, hit in
            guard var b = Self.blend(of: changed), let face = hit.face, b.faces.indices.contains(index) else {
                return "That is not a face."
            }
            guard isOnSolid(b.target, hit.solid) else { return "That face is on another solid." }
            if face.names.contains(where: { $0.hasPrefix(changed.name + ".") }) {
                return "That face is one \(changed.label) itself makes."
            }
            if b.faces[index] == face { return nil }
            if b.faces.contains(face) { return "\(face.title) is listed already." }
            b.faces[index] = face
            Self.write(b, to: &changed)
            return nil
        }
    }

    /// The target that adds a boolean's tools, or takes one off again.
    var toolsPickButton: ReferencePickButton {
        let known = contents
        return pickButton("tools", .solid, many: true, prompt: "Click the solids to use as tools: a click adds one, or takes it off again.") { changed, hit in
            guard case var .boolean(b) = changed.kind else { return "That is not a boolean." }
            let body = known.body(containing: hit.solid)?.features ?? [hit.solid]
            if body.contains(changed.id) || body.contains(b.target) { return "That is the solid it works on." }
            if let at = b.tools.firstIndex(where: { body.contains($0) }) {
                guard b.tools.count > 1 else { return "It has to have a tool: pick another before taking this one off." }
                b.tools.remove(at: at)
            } else {
                if let refusal = refusal(ofSolid: hit.solid) { return refusal }
                b.tools.append(hit.solid)
            }
            changed.kind = .boolean(b)
            return nil
        }
    }

    /// The target that adds a loft's sections, after the last, or takes one
    /// off again.
    var loftSectionsPickButton: ReferencePickButton {
        pickButton("sections", .sketch, many: true, prompt: "Click the sketches to loft through, in order, or one listed to take it off. Rows of the sidebar can be picked too.") { changed, hit in
            guard case var .loft(l) = changed.kind else { return "That is not a loft." }
            if let at = l.sections.firstIndex(of: hit.solid) {
                guard l.sections.count > 2 else { return "A loft runs through two sections at least." }
                l.sections.remove(at: at)
            } else {
                if let refusal = refusal(ofSolid: hit.solid) { return refusal }
                l.sections.append(hit.solid)
            }
            changed.kind = .loft(l)
            return nil
        }
    }

    /// The target beside one of a loft's sections.
    func loftSectionReplaceButton(_ index: Int) -> ReferencePickButton {
        pickButton("sections.\(index)", .sketch, prompt: "Click the sketch to loft through in its place.") { changed, hit in
            guard case var .loft(l) = changed.kind, l.sections.indices.contains(index) else { return "That is not a loft." }
            if l.sections[index] == hit.solid { return nil }
            if l.sections.contains(hit.solid) { return "That sketch is a section already." }
            if let refusal = refusal(ofSolid: hit.solid) { return refusal }
            l.sections[index] = hit.solid
            changed.kind = .loft(l)
            return nil
        }
    }
}

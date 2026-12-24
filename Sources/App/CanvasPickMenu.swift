// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

#if os(macOS)
import AppKit
#endif

// The menu of what is under a right-click on the canvas.
//
// A click picks the nearest thing under the pointer, and what is behind it
// can only be reached by turning the view. A right-click that turned
// nothing lists everything the pointer is over, all the way through the
// model, nearest first, each by the name it has elsewhere: the faces the
// line of sight goes through and the edges within a click's reach of it,
// seen or hidden, as a face's or an edge's reference is said (`block.end`,
// `block.end × block.e1`); then what is picked whole, the bodies those are
// of, the sketches and the datums there, and the planes, axes and points of
// an origin drawn there. The first is what a click would have picked. As
// the pointer goes over the menu, what each row names is lit on the model,
// outlined over whatever is in front of it; choosing one picks it as a
// click on it would, with Shift or Command held adding it; and the menu put
// away with nothing chosen leaves what was picked as it was.
//
// Whose the choice is follows what a click there would be for. With nothing
// in hand it selects. While the inspector is picking a reference it answers
// that, with the faces, edges or solids it wants; with the ruler in hand it
// is what the ruler takes, corners among it; while a sketch's plane is
// being chosen it is the face to sketch on; and while a datum is being
// picked for, the corners there are listed too. With a tool at work whose
// click places something where it lands (a hole, a fastener, a pattern,
// an extrusion's handle) there is no menu: a row has no place to put it.
// In a sketch, with the select tool, the menu is of the sketch's own pieces
// and points under the pointer, which lie on one another and meet at their
// ends more often than not; a dimension's number keeps its own menu.
//
// The parts a solid is in, to work in one, were all a right-click on the
// model offered before, in a popover (`ScopeMenu`); on a Mac they are the
// foot of this menu. An iPad, which has no pointer to go over a menu, keeps
// the popover for a finger held still.

/// One of the things a right-click on the canvas was over.
enum CanvasPickTarget: Hashable {
    /// A face or an edge of a solid, or a line of a sketch, as a click
    /// picks it.
    case element(DimensionalSubElement)
    /// What is picked whole, by its part's number: a sketch, a datum, a
    /// study's mark.
    case whole(part: Int)
    /// The body a solid is, as an Option-click picks it, and a face of it
    /// the line of sight goes through, where it has faces: what says which
    /// solid to a reference that takes one.
    case body(part: Int, face: Int?)
    /// A corner of a solid, by its number from 1 on its part.
    case corner(part: Int, vertex: Int)
    /// A plane, an axis or the point of an origin drawn on the canvas.
    case origin(OriginPick)
    /// A piece of the sketch open, or one of its points.
    case sketch(SketchElement)

    /// The face or edge it is, to light as the pointer lights one.
    var element: DimensionalSubElement? {
        if case let .element(element) = self { element } else { nil }
    }
}

/// A row of the menu: what it picks, and what it is called.
struct CanvasPickEntry: Equatable {
    var target: CanvasPickTarget
    var title: String
    var symbol: Symbol
    /// Whether it is a thing picked whole, listed after the faces, edges
    /// and corners.
    var isWhole = false
}

/// Whose a choice from the menu is.
enum CanvasPickMode: Equatable {
    /// Nothing in hand: it selects.
    case selection
    /// The inspector is picking a reference, which wants this.
    case reference(ReferencePick.Wants)
    /// The ruler is in hand.
    case ruler
    /// A sketch's plane is being chosen.
    case plane
}

extension DocumentSession {
    /// Whose a choice from the menu would be now, or nil where there is no
    /// menu: in a sketch, which has its own, and with a tool at work.
    var pickMenuMode: CanvasPickMode? {
        guard editing == nil, !hasTool else { return nil }
        if planePick != nil { return .plane }
        if let referencePick { return .reference(referencePick.wants) }
        if ruler != nil { return .ruler }
        return .selection
    }

    /// Everything under a point of the canvas that a choice could pick:
    /// the faces, edges and corners, nearest first, then what is picked
    /// whole, nearest first. `clicked` is what a click there would pick,
    /// which comes first of all.
    func pickMenuEntries(
        at point: CGPoint, in size: CGSize, clicked: DimensionalSubElement?, contents: DocumentContents
    ) -> [CanvasPickEntry] {
        guard let mode = pickMenuMode, size.width > 0 else { return [] }
        let ray = viewpoint.ray(through: point, in: size, model: model)
        let projection = viewpoint.screenProjection(in: size, model: model)
        let pointer = SIMD2(Float(point.x), Float(point.y))
        let hits = model.everything(
            under: ray, pointer: pointer, edgeTolerance: ModelCanvas.edgeReach, solidEdges: viewpoint.lines.edges,
            project: projection.project
        )
        // What each mode's click can take.
        var faces = true, edges = true, bodies = true, wholes = true
        switch mode {
        case .selection: break
        case .ruler: wholes = false
        case .plane: (edges, bodies, wholes) = (false, false, false)
        case let .reference(wants):
            faces = wants == .face || wants == .edgeOrFace || wants == .any || wants == .axis || wants == .loaded
            edges = wants == .edge || wants == .edgeOrFace || wants == .any || wants == .axis
            bodies = wants == .solid || wants == .drawn || wants == .loaded
            wholes = false
        }

        var pieces = [(entry: CanvasPickEntry, depth: Float)]()
        var things = [(entry: CanvasPickEntry, depth: Float)]()
        var listed = Set<CanvasPickTarget>()
        func piece(_ target: CanvasPickTarget, _ title: String, _ symbol: Symbol, _ depth: Float) {
            guard listed.insert(target).inserted else { return }
            pieces.append((CanvasPickEntry(target: target, title: title, symbol: symbol), depth))
        }
        func thing(_ target: CanvasPickTarget, _ title: String, _ symbol: Symbol, _ depth: Float) {
            guard listed.insert(target).inserted else { return }
            things.append((CanvasPickEntry(target: target, title: title, symbol: symbol, isWhole: true), depth))
        }

        let parts = Dictionary(model.parts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A face of each part the line of sight goes through, the nearest.
        var faceOf = [Int: Int]()
        for hit in hits {
            if case let .face(number) = hit.element, faceOf[hit.partID] == nil { faceOf[hit.partID] = number }
        }
        for hit in hits {
            guard let part = parts[hit.partID], !part.isSectionCap, !part.isThermalSlice,
                  let id = feature(ofPart: hit.partID), let feature = contents.feature(id) else { continue }
            // A datum's lines are the datum, picked whole.
            if feature.isDatum {
                if wholes { thing(.whole(part: part.id), feature.label, feature.symbolName, hit.distance) }
                continue
            }
            // A sketch is picked whole by what it closes, and a line of it
            // by the line; so is anything whose mesh names no faces.
            guard let element = hit.element else {
                if wholes { thing(.whole(part: part.id), feature.label, feature.symbolName, hit.distance) }
                continue
            }
            let sub = DimensionalSubElement(objectID: part.id, element: element)
            // Picking a reference, only what it takes is offered; for an
            // axis, only what has a line.
            if case .reference = mode, !canPick(sub) { continue }
            if feature.isSketch || part.isSketch {
                if edges, mode == .selection || mode == .ruler, case let .edge(number) = element {
                    piece(.element(sub), "Edge \(number) of \(feature.label)", Self.edgeSymbol, hit.distance)
                }
                if wholes { thing(.whole(part: part.id), feature.label, feature.symbolName, hit.distance) }
                continue
            }
            let topology = state(of: id)?.topology ?? evaluation.partSources[part.id]?.topology
            switch element {
            case let .face(number):
                if faces {
                    let title = topology?.reference(toFace: number)?.title ?? "Face \(number) of \(feature.label)"
                    piece(.element(sub), title, Self.faceSymbol, hit.distance)
                }
            case let .edge(number):
                if edges {
                    let title = topology?.edgeReference(number)?.title ?? "Edge \(number) of \(feature.label)"
                    piece(.element(sub), title, Self.edgeSymbol, hit.distance)
                }
            }
            if bodies {
                let body = contents.body(containing: id)
                thing(
                    .body(part: part.id, face: faceOf[part.id]), body?.label ?? feature.label,
                    body?.isShown == true ? .body : feature.symbolName, hit.distance
                )
            }
        }
        // Corners, where a click takes them: for the ruler, and for a datum
        // being picked for.
        if mode == .ruler || (mode == .selection && datumTool != nil) {
            for corner in corners(near: pointer, along: ray, projection: projection, forDatum: mode == .selection) {
                piece(.corner(part: corner.part, vertex: corner.vertex), corner.title, Self.cornerSymbol, corner.depth)
            }
        }
        if mode == .selection {
            for origin in origins(near: pointer, along: ray, projection: projection, contents: contents) {
                thing(.origin(origin.pick), origin.title, origin.pick.origin.symbolName, origin.depth)
            }
        }
        var entries = pieces.sorted { $0.depth < $1.depth }.prefix(Self.mostPieces).map(\.entry)
        // What a click would pick, first: an edge is a little off the line
        // of sight, and need not be the nearest along it.
        if let clicked, let index = entries.firstIndex(where: { $0.target == .element(clicked) }), index > 0 {
            entries.insert(entries.remove(at: index), at: 0)
        }
        return entries + things.sorted { $0.depth < $1.depth }.prefix(Self.mostThings).map(\.entry)
    }

    /// As many faces, edges and corners as the menu lists, and as many
    /// things picked whole: past that it is no quicker than turning the
    /// view.
    private static let mostPieces = 24
    private static let mostThings = 12

    private static let faceSymbol: Symbol = "square.dashed.inset.filled"
    private static let edgeSymbol: Symbol = "line.diagonal"
    private static let cornerSymbol: Symbol = "smallcircle.filled.circle"

    /// The corners of the solids within a click's reach of the pointer,
    /// seen or hidden, and how far along the line of sight each is. For a
    /// datum, those the dots over the canvas are of (`DatumCornerOverlay`);
    /// for the ruler, those it takes (`corner(near:in:)`).
    private func corners(
        near pointer: SIMD2<Float>, along ray: DimensionalRay, projection: ScreenProjection, forDatum: Bool
    ) -> [(part: Int, vertex: Int, title: String, depth: Float)] {
        var found = [(part: Int, vertex: Int, title: String, depth: Float)]()
        for part in model.parts where !part.isSketch && !part.isSectionCap && !part.isUnpicked {
            guard let topology = cornerTopology(of: part.id, forDatum: forDatum) else { continue }
            for index in topology.vertices.indices {
                guard let at = cornerPosition(part: part.id, vertex: index + 1, forDatum: forDatum),
                      let screen = projection.project(at), simd_distance(screen, pointer) <= 7 else { continue }
                let reference = topology.reference(toVertex: index + 1)
                // A datum is made from a corner by what says which it is.
                if forDatum, reference == nil { continue }
                let label = feature(ofPart: part.id).flatMap { current.feature($0)?.label } ?? "the solid"
                let title = reference.map { "Corner of " + $0.faces.map(\.title).joined(separator: ", ") }
                    ?? "Corner \(index + 1) of \(label)"
                found.append((part.id, index + 1, title, simd_dot(at - ray.origin, ray.direction)))
            }
        }
        return found
    }

    /// The table a part's corners are numbered in: for a datum, its
    /// feature's, where the part is what that feature draws; for the
    /// ruler, the part's own as it is drawn.
    private func cornerTopology(of part: Int, forDatum: Bool) -> SolidTopology? {
        guard forDatum else { return evaluation.partSources[part]?.topology }
        guard let feature = feature(ofPart: part), evaluation.partID(of: feature) == part else { return nil }
        return state(of: feature)?.topology
    }

    /// Where a corner of a part is drawn.
    func cornerPosition(part: Int, vertex: Int, forDatum: Bool) -> SIMD3<Float>? {
        guard let topology = cornerTopology(of: part, forDatum: forDatum),
              topology.vertices.indices.contains(vertex - 1) else { return nil }
        let at = topology.vertices[vertex - 1].at
        if forDatum {
            guard let feature = feature(ofPart: part) else { return nil }
            return SIMD3<Float>(built.frame(of: feature).place(at))
        }
        return SIMD3<Float>(evaluation.partSources[part]?.placement?.place(at) ?? at)
    }

    /// A corner as a datum is picked from it.
    func pickedCorner(part: Int, vertex: Int) -> PickedCorner? {
        guard let feature = feature(ofPart: part), let topology = cornerTopology(of: part, forDatum: true),
              let reference = topology.reference(toVertex: vertex),
              let at = cornerPosition(part: part, vertex: vertex, forDatum: true) else { return nil }
        return PickedCorner(feature: feature, corner: reference, at: at)
    }

    /// The planes, axes and points of the origins drawn on the canvas that
    /// the pointer is over, and how far along the line of sight each is.
    private func origins(
        near pointer: SIMD2<Float>, along ray: DimensionalRay, projection: ScreenProjection, contents: DocumentContents
    ) -> [(pick: OriginPick, title: String, depth: Float)] {
        let size = Double(Self.tileSize(forRadius: viewpoint.radius(in: model)))
        var found = [(pick: OriginPick, title: String, depth: Float)]()
        for pick in drawnOrigins(in: contents) {
            let frame = contents.originFrame(of: pick.owner)
            func seen(_ local: SIMD3<Double>) -> (screen: SIMD2<Float>, at: SIMD3<Float>)? {
                let at = SIMD3<Float>(frame.place(local))
                return projection.project(at).map { ($0, at) }
            }
            var depth: Float?
            if let plane = pick.origin.principalPlane {
                // Its square, as `OriginMarks` draws it: the pointer inside.
                let corners = [SIMD3<Double>(1, 1, 0), SIMD3(-1, 1, 0), SIMD3(-1, -1, 0), SIMD3(1, -1, 0)]
                    .compactMap { seen(plane.placement.place($0 * size)) }
                guard corners.count == 4, Self.contains(corners.map(\.screen), pointer) else { continue }
                depth = corners.map { simd_dot($0.at - ray.origin, ray.direction) }.reduce(0, +) / 4
            } else if case let .line(_, direction, _) = pick.origin.stand {
                guard let a = seen(-direction * size * 1.2), let b = seen(direction * size * 1.2) else { continue }
                let span = b.screen - a.screen
                let along = simd_length_squared(span) > 1e-9
                    ? max(0, min(1, simd_dot(pointer - a.screen, span) / simd_length_squared(span))) : 0
                guard simd_distance(pointer, a.screen + span * along) <= ModelCanvas.edgeReach else { continue }
                depth = simd_dot(a.at + (b.at - a.at) * along - ray.origin, ray.direction)
            } else if let point = seen(.zero) {
                guard simd_distance(pointer, point.screen) <= 7 else { continue }
                depth = simd_dot(point.at - ray.origin, ray.direction)
            }
            guard let depth else { continue }
            found.append((pick, "\(pick.origin.rowTitle) of \(contents.originOwnerName(pick.owner))", depth))
        }
        return found
    }

    /// The parts the nearest solid under a point is in, from the outermost
    /// in, to work in one, and whether a part is being worked in, to go
    /// back out of: what `ScopeMenu` offers, for the foot of the menu.
    func scopeChoices(at point: CGPoint, in size: CGSize, contents: DocumentContents) -> (parts: [Feature], active: UUID?) {
        guard pickMenuMode != nil, pickMenuMode != .plane else { return ([], nil) }
        let ray = viewpoint.ray(through: point, in: size, model: model)
        let parts = model.firstFace(hitBy: ray).map { parts(holdingPart: $0.partID, in: contents) } ?? []
        return (parts.compactMap { contents.feature($0) }, scope(in: contents))
    }

    /// The pieces and points of the sketch open that a click at `point`
    /// could mean, the one it does first: with the select tool only, whose
    /// click picks them.
    func sketchPickEntries(at point: SIMD2<Double>, tolerance: Double) -> [CanvasPickEntry] {
        guard let editing, editing.tool == .select, editing.patternEdit == nil else { return [] }
        return SketchHitTest.elements(at: point, in: editing.geometry, tolerance: tolerance).map { element in
            CanvasPickEntry(
                target: .sketch(element), title: element.describe(in: editing.geometry),
                symbol: element.isPoint || element == .origin ? Self.cornerSymbol : Self.edgeSymbol
            )
        }
    }

    /// Picks a piece of the sketch open as a click on it does: it joins
    /// what is selected, or leaves it if it was there.
    func takeSketchPick(_ element: SketchElement) {
        guard var editing else { return }
        editing.highlighted = nil
        if let index = editing.selected.firstIndex(of: element) {
            editing.selected.remove(at: index)
        } else {
            editing.selected.append(element)
        }
        self.editing = editing
    }
}

extension DocumentView {
    /// A click on a part of the model: a solid, a sketch or a datum picked
    /// whole, or nothing, which lets go.
    func pickOnCanvas(part: Int?, extending: Bool) {
        let feature = part.flatMap { session.feature(ofPart: $0) }
        // A solid, or a sketch, picked whole lets go of faces and
        // edges, and of origins picked in the list.
        if !extending {
            session.subSelection = []
            session.letGoOfOrigins()
        }
        select(feature, extending: extending)
    }

    /// An Option-click on a part of the model: the whole body it is.
    func pickBodyOnCanvas(part: Int?, adding: Bool) {
        if !adding { session.letGoOfOrigins() }
        guard let feature = part.flatMap({ session.feature(ofPart: $0) }) else {
            if !adding { session.selection = []; session.subSelection = [] }
            return
        }
        session.selectBody(containing: feature, in: contents, adding: adding)
    }

    /// A click on a face or an edge of the model, or on neither.
    func pickOnCanvas(element: DimensionalSubElement?, extending: Bool) {
        if !extending { session.letGoOfOrigins() }
        // A datum's lines are the datum, picked whole.
        if let element, let datum = session.feature(ofPart: element.objectID), contents.feature(datum)?.isDatum == true {
            if !extending { session.subSelection = [] }
            select(datum, extending: extending)
            return
        }
        // What was said of the last pick goes with it.
        let said = session.unusablePickNote
        if let element {
            if extending {
                session.subSelection.formSymmetricDifference([element])
            } else {
                session.subSelection = [element]
                // Not a face and its solid both: a command would not
                // know which was meant, and Delete would take the solid.
                session.selection = []
            }
        } else if !extending {
            session.subSelection = []
        }
        // A face or an edge with no name can be picked and not
        // used: said now, and not left to a command that is grayed
        // out or quietly takes fewer than were picked.
        let note = session.unusablePickNote
        if note != nil || (said != nil && session.status == said) { session.status = note }
    }

    /// What was chosen from the menu, picked as a click on it would pick
    /// it: selected, with nothing in hand, and otherwise given to what the
    /// click is for. `extending` is Shift or Command held as it was chosen.
    func takePick(_ target: CanvasPickTarget, extending: Bool, at point: CGPoint, in size: CGSize) {
        if case let .sketch(element) = target {
            session.takeSketchPick(element)
            return
        }
        guard let mode = session.pickMenuMode else { return }
        switch (mode, target) {
        case let (.plane, .element(face)):
            session.planeTake(face)
        case let (.reference, .element(element)):
            _ = session.referenceClick(at: point, in: size, element: element, contents: contents)
        case let (.reference(.drawn), .body(part, _)):
            // What a drawing draws: the body itself, chosen here.
            session.takeDrawnBody(part: part)
        case let (.reference(.loaded), .body(part, _)):
            // What a fixture, a load or heat is on: the body whole.
            session.takeLoadedBody(part: part)
        case let (.reference, .body(part, face?)):
            // Any face of a solid says which solid.
            let element = DimensionalSubElement(objectID: part, element: .face(face))
            _ = session.referenceClick(at: point, in: size, element: element, contents: contents)
        case let (.ruler, .element(element)):
            session.rulerTake(.element(element))
        case let (.ruler, .body(part, _)):
            session.rulerTake(.solid(part: part))
        case let (.ruler, .corner(part, vertex)):
            session.rulerTake(.corner(part: part, vertex: vertex))
        case let (.selection, .element(element)):
            pickOnCanvas(element: element, extending: extending)
        case let (.selection, .whole(part)):
            pickOnCanvas(part: part, extending: extending)
        case let (.selection, .body(part, _)):
            pickBodyOnCanvas(part: part, adding: extending)
        case let (.selection, .corner(part, vertex)):
            if let corner = session.pickedCorner(part: part, vertex: vertex) { session.toggleCorner(corner) }
        case let (.selection, .origin(origin)):
            // As its row in the list picks it: alone, or with Shift or
            // Command added to the origins picked, or taken from them.
            if extending {
                if let index = session.pickedOrigins.firstIndex(of: origin) {
                    session.pickedOrigins.remove(at: index)
                } else {
                    session.pickedOrigins.append(origin)
                }
            } else {
                session.selection = []
                session.subSelection = []
                session.letGoOfOrigins()
                session.pickedOrigins = [origin]
            }
        default:
            break
        }
    }

    /// A right-click that turned nothing, or a finger held still, on the
    /// model: on a Mac, the menu of everything under it, with the parts to
    /// work in at its foot; on an iPad, those parts alone, in a popover.
    /// True when it put a menu up.
    func canvasSecondaryClick(at point: CGPoint, in size: CGSize, clicked: DimensionalSubElement?) -> Bool {
        #if os(macOS)
        let entries = session.pickMenuEntries(at: point, in: size, clicked: clicked, contents: contents)
        let scopes = session.scopeChoices(at: point, in: size, contents: contents)
        guard !entries.isEmpty || !scopes.parts.isEmpty || scopes.active != nil else { return false }
        session.scopeMenu = nil
        showPickMenu(entries, scopes: scopes, at: point, in: size)
        return true
        #else
        return session.scopeSecondaryClick(at: point, in: size, contents: contents)
        #endif
    }

    /// The same in a sketch: on a dimension's number, the menu of its other
    /// kinds; otherwise, on a Mac and with the select tool, the menu of the
    /// sketch's pieces and points under the pointer.
    func sketchSecondaryClick(at point: SIMD2<Double>, tolerance: Double, screen: CGPoint) -> Bool {
        if session.sketchSecondaryClick(at: point, tolerance: tolerance, screen: screen) { return true }
        #if os(macOS)
        let entries = session.sketchPickEntries(at: point, tolerance: tolerance)
        guard !entries.isEmpty else { return false }
        showPickMenu(entries, scopes: ([], nil), at: screen, in: .zero)
        return true
        #else
        return false
        #endif
    }

    #if os(macOS)
    /// Puts the menu up under the pointer and waits on it, as a menu is
    /// waited on: from the click itself, with the window going on drawing
    /// meanwhile. What the pointer is on in it is lit on the canvas until
    /// it is put away.
    private func showPickMenu(
        _ entries: [CanvasPickEntry], scopes: (parts: [Feature], active: UUID?), at point: CGPoint, in size: CGSize
    ) {
        let session = session
        let menu = NSMenu()
        menu.autoenablesItems = false
        let listener = CanvasPickMenuListener()
        let inSketch = entries.contains { if case .sketch = $0.target { true } else { false } }
        listener.light = { row in
            let target = row.flatMap { entries.indices.contains($0) ? entries[$0].target : nil }
            // A piece of the sketch is lit as the pointer lights one there.
            if inSketch {
                if case let .sketch(element) = target { session.pointer.hovered = element } else { session.pointer.hovered = nil }
            } else if session.pickMenuLit != target {
                session.pickMenuLit = target
            }
        }
        listener.take = { row in
            if entries.indices.contains(row) {
                let extending = !NSEvent.modifierFlags.intersection([.shift, .command]).isEmpty
                takePick(entries[row].target, extending: extending, at: point, in: size)
            } else if scopes.parts.indices.contains(row - CanvasPickMenuListener.firstScope) {
                session.makeActive(part: scopes.parts[row - CanvasPickMenuListener.firstScope].id)
            } else if row == CanvasPickMenuListener.wholeDocument {
                session.makeActive(part: nil)
            }
        }
        menu.delegate = listener
        func item(_ title: String, _ symbol: Symbol, row: Int) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: #selector(CanvasPickMenuListener.choose(_:)), keyEquivalent: "")
            item.target = listener
            item.tag = row
            item.image = switch symbol.source {
            case .system: NSImage(systemSymbolName: symbol.name, accessibilityDescription: nil)
            case .catalog: NSImage(named: symbol.name)
            }
            // Its picture says which kind of thing a row is, a face from an
            // edge from a corner, so it is kept where menus leave theirs out.
            item.preferredImageVisibility = .visible
            return item
        }
        for (row, entry) in entries.enumerated() {
            // The things picked whole, after the faces, edges and corners.
            if entry.isWhole, row > 0, !entries[row - 1].isWhole { menu.addItem(.separator()) }
            menu.addItem(item(entry.title, entry.symbol, row: row))
        }
        if !scopes.parts.isEmpty || scopes.active != nil {
            if !entries.isEmpty { menu.addItem(.separator()) }
            for (index, part) in scopes.parts.enumerated() {
                let row = item("Work in \(part.label)", .part, row: CanvasPickMenuListener.firstScope + index)
                row.state = part.id == scopes.active ? .on : .off
                menu.addItem(row)
            }
            if scopes.active != nil {
                menu.addItem(item("Work in the Whole Document", "square.dashed", row: CanvasPickMenuListener.wholeDocument))
            }
        }
        // Kept until the next one: what was chosen is said to it as the
        // menu goes, whichever of the two comes first.
        listener.menu = menu
        CanvasPickMenuListener.current = listener
        // Where the click was, which is where the pointer is.
        var place = NSEvent.mouseLocation
        if let click = NSApp.currentEvent, click.type == .rightMouseUp, let window = click.window {
            place = window.convertPoint(toScreen: click.locationInWindow)
        }
        menu.popUp(positioning: nil, at: place, in: nil)
        listener.light(nil)
        listener.menu = nil
    }
    #endif
}

#if os(macOS)
/// The menu's other end: told which row the pointer is on as it moves, and
/// which was chosen.
@MainActor
final class CanvasPickMenuListener: NSObject, NSMenuDelegate {
    /// The rows after the things under the pointer: the parts to work in,
    /// and the whole document.
    static let firstScope = 10_000
    static let wholeDocument = 9_999
    /// The one whose menu is up, or was last.
    static var current: CanvasPickMenuListener?
    /// Its menu, while that is about.
    weak var menu: NSMenu?

    /// The row the pointer is on, or none.
    var light: (Int?) -> Void = { _ in }
    var take: (Int) -> Void = { _ in }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        light(item.flatMap { $0.isSeparatorItem ? nil : $0.tag })
    }

    func menuDidClose(_ menu: NSMenu) {
        light(nil)
    }

    @objc func choose(_ item: NSMenuItem) {
        take(item.tag)
    }
}
#endif

/// What the pointer is on in the menu, lit over the canvas: outlined over
/// whatever is in front of it, since what is listed is as often behind
/// something as not. A face is tinted and its edges drawn, an edge drawn
/// heavier, a body, a sketch or a datum drawn by all its edges, a corner
/// ringed, and a plane, an axis or a point of an origin drawn as one picked
/// is. A face or an edge in sight is lit by the scene as well, as the
/// pointer lights it.
struct CanvasPickLight: View {
    var target: CanvasPickTarget
    var session: DocumentSession
    var contents: DocumentContents
    var viewpoint: Viewpoint
    @Environment(\.colorScheme) private var scheme

    /// More triangles than this are not tinted: the outline says enough.
    private static let mostTinted = 60_000

    /// What to draw of a part: its surface or one face of it tinted, and
    /// its edges or some of them drawn, or a corner ringed.
    private struct Lit {
        var mesh: DimensionalMesh?
        /// The one face to tint, or every face for nil; none where
        /// `tints` is off.
        var face: Int?
        var tints = false
        var tint = 0.18
        /// The edges to draw, or all of them for nil; none where `draws`
        /// is off.
        var edges: Set<Int>?
        var draws = false
        var width: CGFloat = 2
        var corner: SIMD3<Float>?
    }

    private var lit: Lit {
        let model = session.model
        func mesh(_ id: Int) -> DimensionalMesh? { model.parts.first { $0.id == id }?.mesh }
        switch target {
        case let .element(element):
            let part = element.objectID
            switch element.element {
            case let .face(number):
                // The edges round it, where the solid says which they are.
                let topology = session.evaluation.partSources[part]?.topology
                    ?? session.feature(ofPart: part).flatMap { session.state(of: $0)?.topology }
                let round = topology.map { topology in
                    Set(topology.edges.indices.filter { topology.edges[$0].faces.contains(number) }.map { $0 + 1 })
                }
                return Lit(mesh: mesh(part), face: number, tints: true, tint: 0.3, edges: round, draws: round != nil)
            case let .edge(number):
                return Lit(mesh: mesh(part), edges: [number], draws: true, width: 4)
            }
        case let .whole(part), let .body(part, _):
            return Lit(mesh: mesh(part), tints: true, draws: true)
        case let .corner(part, vertex):
            return Lit(corner: session.cornerPosition(part: part, vertex: vertex, forDatum: session.pickMenuMode != .ruler))
        case .origin, .sketch:
            return Lit()
        }
    }

    var body: some View {
        if case let .origin(pick) = target {
            OriginMarks(
                marks: [OriginMark(frame: contents.originFrame(of: pick.owner), origin: pick.origin, isLit: true)],
                viewpoint: viewpoint, model: session.model
            )
        } else {
            let lit = lit
            let model = session.model
            let hover = CanvasPalette(scheme).hover
            let tint = Color(red: Double(hover.x), green: Double(hover.y), blue: Double(hover.z))
            let most = Self.mostTinted
            Canvas { context, size in
                let projection = viewpoint.screenProjection(in: size, model: model)
                func seen(_ point: SIMD3<Float>) -> CGPoint? {
                    projection.project(point).map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
                }
                if let mesh = lit.mesh, lit.tints, mesh.triangleCount <= most {
                    var surface = Path()
                    for triangle in 0..<mesh.triangleCount {
                        let first = mesh.vertices[Int(mesh.indices[triangle * 3])]
                        if let face = lit.face, first.faceID != UInt32(face) { continue }
                        guard let a = seen(first.position),
                              let b = seen(mesh.vertices[Int(mesh.indices[triangle * 3 + 1])].position),
                              let c = seen(mesh.vertices[Int(mesh.indices[triangle * 3 + 2])].position) else { continue }
                        surface.addLines([a, b, c])
                        surface.closeSubpath()
                    }
                    context.fill(surface, with: .color(tint.opacity(lit.tint)))
                }
                if let mesh = lit.mesh, lit.draws {
                    var lines = Path()
                    for segment in 0..<mesh.edgeCount {
                        if let wanted = lit.edges {
                            guard let number = mesh.edgeID(ofSegment: segment), wanted.contains(Int(number)) else { continue }
                        }
                        guard let a = seen(mesh.vertices[Int(mesh.edgeIndices[segment * 2])].position),
                              let b = seen(mesh.vertices[Int(mesh.edgeIndices[segment * 2 + 1])].position) else { continue }
                        lines.move(to: a)
                        lines.addLine(to: b)
                    }
                    context.stroke(
                        lines, with: .color(tint), style: StrokeStyle(lineWidth: lit.width, lineCap: .round, lineJoin: .round)
                    )
                }
                if let center = lit.corner.flatMap(seen) {
                    let ring = Path(ellipseIn: CGRect(x: center.x - 7, y: center.y - 7, width: 14, height: 14))
                    context.fill(ring, with: .color(tint.opacity(0.35)))
                    context.stroke(ring, with: .color(tint), lineWidth: 2)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

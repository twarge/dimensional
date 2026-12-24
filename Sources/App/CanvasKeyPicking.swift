// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// Picking on the canvas by keys.
//
// A click picks the face, the edge or (Option-click) the solid under the
// pointer; without a pointer, the arrow keys step through the same things,
// while the canvas has the keyboard (`KeyHolder.canvas`):
//
//   → ←    the next or the previous thing of the kind picked: the next
//          solid, the next face of the solid, the next edge round the face
//   ↓ ↑    in and out: from a solid to its faces, from a face to its edges,
//          and back
//   ⇧→ ⇧←  the same step, adding what it comes to to what is picked, or
//          taking it out if it was picked already, as a Shift-click does
//   Return opens what is picked, as a double-click does
//   ⌥ arrows turn the view, ⌥⇧ arrows slide it
//
// Solids come in the order of the history. Faces come as they are seen now,
// top to bottom and then left to right by where each face's middle is on the
// screen, those in sight before those behind; edges round the face they were
// come to from, clockwise from twelve o'clock. Where the keys are is lit as
// the pointer lights what it is over, picked or not, and a reference being
// picked for the inspector takes it with Space.

/// Where the arrow keys are on the canvas.
enum KeyCursor: Equatable {
    /// A drawn solid, sketch or datum, by its part's number.
    case solid(Int)
    case face(DimensionalSubElement)
    /// An edge, and the face it was come to from, whose edges the arrows go
    /// round; none when it was picked some other way.
    case edge(DimensionalSubElement, around: Int?)
    /// A piece of the sketch open, or one of its points.
    case sketch(SketchElement)

    var part: Int {
        switch self {
        case let .solid(part): part
        case let .face(element), let .edge(element, _): element.objectID
        case .sketch: -1
        }
    }

    var element: DimensionalSubElement? {
        switch self {
        case .solid, .sketch: nil
        case let .face(element), let .edge(element, _): element
        }
    }
}

/// What was picked as the keys left it.
struct KeyCursorPicks: Equatable {
    var selection: Set<UUID>
    var subSelection: Set<DimensionalSubElement>
}

/// The canvas's solids, faces and edges in the order the arrow keys step
/// through them, as the model is seen now.
struct CanvasKeyPicker {
    var model: DimensionalModel
    var view: ScreenProjection
    /// The parts that can be picked, in the order of the history.
    var parts: [Int]
    /// The names behind a part's numbered faces and edges, where it has them.
    var topology: (Int) -> SolidTopology?

    /// A face or an edge: a point on it, where that is on the screen, and
    /// whether it is in sight there.
    struct Spot {
        var element: DimensionalElement
        var point: SIMD3<Float>
        var screen: SIMD2<Float>
        var isSeen: Bool
    }

    /// Model units a point may lie behind a surface and still count as in
    /// front of it.
    private var slack: Float { max(1e-4, model.bounds.radius * 2e-3) }

    private func part(_ id: Int) -> DimensionalPart? { model.parts.first { $0.id == id } }

    /// Whether a point of the model is in sight: nothing stands between it
    /// and the eye.
    func isSeen(_ point: SIMD3<Float>) -> Bool {
        guard view.project(point) != nil else { return false }
        let ray = view.ray(toward: point)
        let reach = simd_dot(point - ray.origin, ray.direction)
        guard reach > 0 else { return false }
        guard let hit = model.firstFace(hitBy: ray) else { return true }
        return hit.distance >= reach - slack
    }

    /// Where a part is on the screen: the middle of its box.
    func middle(of id: Int) -> SIMD2<Float>? {
        guard let part = part(id), !part.localMesh.vertices.isEmpty else { return nil }
        return view.project(part.bounds.center)
    }

    /// A part's faces, in order.
    func faces(of id: Int) -> [Spot] {
        guard let part = part(id) else { return [] }
        let mesh = part.mesh
        var area = [UInt32: Float]()
        var weighted = [UInt32: SIMD3<Float>]()
        var triangles = [UInt32: [(center: SIMD3<Float>, area: Float)]]()
        for triangle in 0..<mesh.triangleCount {
            let first = Int(mesh.indices[triangle * 3])
            let face = mesh.vertices[first].faceID
            guard face > 0 else { continue }
            let a = mesh.vertices[first].position
            let b = mesh.vertices[Int(mesh.indices[triangle * 3 + 1])].position
            let c = mesh.vertices[Int(mesh.indices[triangle * 3 + 2])].position
            let size = simd_length(simd_cross(b - a, c - a)) / 2
            guard size > 0 else { continue }
            let center = (a + b + c) / 3
            area[face, default: 0] += size
            weighted[face, default: .zero] += center * size
            triangles[face, default: []].append((center, size))
        }
        var spots = [Spot]()
        for (face, total) in area {
            guard let pieces = triangles[face], let sum = weighted[face] else { continue }
            let middle = sum / total
            // The piece nearest the face's middle first, and then a few of
            // the largest, spread over it: a bore's middle is on its axis,
            // off the face, and the side of it nearest may be the far one.
            var tries = [pieces.min { simd_distance_squared($0.center, middle) < simd_distance_squared($1.center, middle) }!.center]
            let largest = pieces.sorted { $0.area > $1.area }
            let step = max(1, largest.count / 6)
            for index in stride(from: 0, to: largest.count, by: step).prefix(6) { tries.append(largest[index].center) }
            let seen = tries.first(where: isSeen)
            let point = seen ?? tries[0]
            guard let screen = view.project(point) else { continue }
            spots.append(Spot(element: .face(Int(face)), point: point, screen: screen, isSeen: seen != nil))
        }
        return readingOrder(spots)
    }

    /// A part's edges, in order: round a face, or all of them.
    func edges(of id: Int, around face: Int?) -> [Spot] {
        guard let part = part(id), !part.mesh.edgeIDs.isEmpty else { return [] }
        let mesh = part.mesh
        var bounding: Set<Int>?
        if let face {
            if let topology = topology(id), !topology.edges.isEmpty {
                bounding = Set(topology.edges.indices.filter { topology.edges[$0].faces.contains(face) }.map { $0 + 1 })
            } else {
                bounding = edges(bounding: face, of: mesh)
            }
        }
        var length = [Int: Float]()
        var weighted = [Int: SIMD3<Float>]()
        var middles = [Int: [SIMD3<Float>]]()
        for segment in 0..<mesh.edgeCount {
            guard let number = mesh.edgeID(ofSegment: segment).map(Int.init), number > 0,
                  bounding?.contains(number) ?? true else { continue }
            let a = mesh.vertices[Int(mesh.edgeIndices[segment * 2])].position
            let b = mesh.vertices[Int(mesh.edgeIndices[segment * 2 + 1])].position
            let size = max(simd_distance(a, b), 1e-9)
            let middle = (a + b) / 2
            length[number, default: 0] += size
            weighted[number, default: .zero] += middle * size
            middles[number, default: []].append(middle)
        }
        var spots = [Spot]()
        for (number, total) in length {
            guard let sum = weighted[number], let pieces = middles[number] else { continue }
            let center = sum / total
            // The middle of the piece of it nearest its middle: on the edge,
            // where the middle of a circle is not.
            let point = pieces.min { simd_distance_squared($0, center) < simd_distance_squared($1, center) }!
            guard let screen = view.project(point) else { continue }
            spots.append(Spot(element: .edge(number), point: point, screen: screen, isSeen: isSeen(point)))
        }
        guard face != nil, !spots.isEmpty else { return readingOrder(spots) }
        // Round the face, clockwise from twelve o'clock on the screen, about
        // the middle of its edges.
        let middle = spots.reduce(SIMD2<Float>.zero) { $0 + $1.screen } / Float(spots.count)
        func angle(_ spot: Spot) -> Float {
            let turn = atan2(spot.screen.x - middle.x, middle.y - spot.screen.y)
            return turn < 0 ? turn + 2 * .pi : turn
        }
        return spots.sorted { (angle($0), $0.element.name) < (angle($1), $1.element.name) }
    }

    /// The edges whose every point is a corner of the face's pieces, for a
    /// mesh with no names behind its numbers.
    private func edges(bounding face: Int, of mesh: DimensionalMesh) -> Set<Int> {
        DocumentSession.edges(bounding: face, of: mesh, radius: model.bounds.radius)
    }

    /// Top to bottom and then left to right, in rows a sixth of the height
    /// the spots take; those in sight first.
    private func readingOrder(_ spots: [Spot]) -> [Spot] {
        let heights = spots.map(\.screen.y)
        let row = max(24, ((heights.max() ?? 0) - (heights.min() ?? 0)) / 6)
        return spots.sorted { a, b in
            if a.isSeen != b.isSeen { return a.isSeen }
            let rows = ((a.screen.y / row).rounded(.down), (b.screen.y / row).rounded(.down))
            if rows.0 != rows.1 { return rows.0 < rows.1 }
            if a.screen.x != b.screen.x { return a.screen.x < b.screen.x }
            return a.element.name < b.element.name
        }
    }

    /// The face of an edge the arrows go out to: one in sight, else the
    /// first.
    func face(of edge: Int, on id: Int) -> Int? {
        guard let topology = topology(id), topology.edges.indices.contains(edge - 1) else { return nil }
        let joined = topology.edges[edge - 1].faces
        let spots = faces(of: id)
        return joined.first { face in spots.contains { $0.element == .face(face) && $0.isSeen } } ?? joined.first
    }
}

extension DocumentView {
    /// The size the keys' picker sees the canvas at: only its shape counts.
    private var keyPickingSize: CGSize {
        CGSize(width: 1000 * CGFloat(max(session.viewpoint.aspect, 0.1)), height: 1000)
    }

    /// Whether the arrows pick: on the model, as a click there would —
    /// not while a sketch is open, nor a plane is being picked for one.
    var canStepPicks: Bool {
        guard session.openDrawing == nil, session.openBOM == nil, session.openRender == nil,
              session.model.parts.contains(where: { !$0.isUnpicked }) else { return false }
        switch workbench {
        case .idle, .selection, .tool, .planePick: return true
        default: return session.referencePick != nil
        }
    }

    /// Whether ⌥ and the arrows turn the view: on the model, and not a
    /// render's view that is locked.
    var canTurnByKeys: Bool {
        session.openDrawing == nil && session.openBOM == nil && !session.holdsView
    }

    func keyPicker() -> CanvasKeyPicker {
        let hidden = session.editing.flatMap { session.evaluation.partID(of: $0.featureID) }
        var place = [UUID: Int]()
        for (index, feature) in contents.features.enumerated() where place[feature.id] == nil { place[feature.id] = index }
        let parts = session.model.parts.filter {
            !$0.isUnpicked && $0.id != hidden && !$0.localMesh.vertices.isEmpty && session.feature(ofPart: $0.id) != nil
        }
        .sorted {
            let a = session.feature(ofPart: $0.id).flatMap { place[$0] } ?? .max
            let b = session.feature(ofPart: $1.id).flatMap { place[$0] } ?? .max
            return (a, $0.id) < (b, $1.id)
        }
        .map(\.id)
        let session = session
        return CanvasKeyPicker(
            model: session.model,
            view: session.viewpoint.screenProjection(in: keyPickingSize, model: session.model),
            parts: parts,
            topology: { part in session.feature(ofPart: part).flatMap { session.state(of: $0)?.topology } }
        )
    }

    /// Where the keys are: where they were left, while what is picked is as
    /// they left it; otherwise what is picked.
    func currentKeyCursor(in picker: CanvasKeyPicker) -> KeyCursor? {
        let picks = KeyCursorPicks(selection: session.selection, subSelection: session.subSelection)
        if let cursor = session.keyCursor, session.keyCursorPicks == picks, picker.parts.contains(cursor.part) {
            return cursor
        }
        if let element = session.subSelection.sorted(by: { $0.description < $1.description }).first,
           picker.parts.contains(element.objectID) {
            switch element.element {
            case .face: return .face(element)
            case .edge: return .edge(element, around: nil)
            }
        }
        let picked = session.selectedParts
        return picker.parts.first(where: picked.contains).map(KeyCursor.solid)
    }

    /// Whether the keys are where they were left: nothing has been picked
    /// since but by them.
    private var keyCursorIsCurrent: Bool {
        session.keyCursor != nil
            && session.keyCursorPicks == KeyCursorPicks(selection: session.selection, subSelection: session.subSelection)
    }

    /// What the keys have come to and not picked, to be lit as the pointer
    /// lights what it is over.
    var keyLit: DimensionalSubElement? {
        guard keyCursorIsCurrent, let element = session.keyCursor?.element,
              !session.subSelection.contains(element) else { return nil }
        return element
    }

    /// The arrow keys on the canvas; true when one was used.
    func handleArrow(_ stroke: KeyStroke) -> Bool {
        switch stroke.modifiers {
        case [.option]: return turnByKey(stroke.key)
        case [.option, .shift]: return slideByKey(stroke.key)
        case [], [.shift]:
            if workbench == .sketch { return stepSketch(stroke.key, adding: stroke.modifiers == [.shift]) }
            return stepPick(stroke.key, adding: stroke.modifiers == [.shift])
        default: return false
        }
    }

    /// The arrows in a sketch, with the select tool in hand: → and ← go
    /// through its pieces in the order they were drawn, and then the
    /// origin and the two axes; ↓ goes in to a piece's points, its ends
    /// and its center, → and ← round those, and ↑ back out. What they come
    /// to is selected alone, as a click selects it; with ⇧, added to what
    /// is selected, or taken out, for a constraint between them.
    func stepSketch(_ key: KeyStroke.Key, adding: Bool) -> Bool {
        guard var editing = session.editing, !editing.tool.draws, editing.tool != .dimension,
              editing.patternEdit == nil else { return false }
        let doubled = Feature.Sketch.doubledCopies(in: editing.geometry)
        let pieces = editing.geometry.filter { !doubled.contains($0.id) }
        func piece(_ element: SketchElement) -> SketchGeometry? {
            element.isFixedReference ? nil : pieces.first { $0.id == element.geometry }
        }
        // A sketch point is its point; anything else, its curve.
        func whole(_ piece: SketchGeometry) -> SketchElement {
            piece.kind == .point ? SketchElement(geometry: piece.id, point: piece.pointPositions.first ?? .start) : .curve(piece.id)
        }
        func points(of piece: SketchGeometry) -> [SketchElement] {
            piece.kind == .point ? [] : piece.pointPositions.map { SketchElement(geometry: piece.id, point: $0) }
        }
        func around(_ items: [SketchElement], _ now: SketchElement?, forward: Bool) -> SketchElement? {
            guard !items.isEmpty else { return nil }
            guard let now, let index = items.firstIndex(of: now) else { return forward ? items.first : items.last }
            return items[(index + (forward ? 1 : items.count - 1)) % items.count]
        }
        let wholes = pieces.map(whole) + [.origin, .horizontalAxis, .verticalAxis]
        // Where the keys left off, while that is still lit or selected;
        // otherwise the last thing selected.
        var now = editing.selected.last
        if case let .sketch(element) = session.keyCursor,
           session.pointer.hovered == element || editing.selected.contains(element) {
            now = element
        }
        var next: SketchElement?
        switch key {
        case .right, .left:
            if let now, now.isPoint, let piece = piece(now), piece.kind != .point {
                next = around(points(of: piece), now, forward: key == .right)
            } else {
                next = around(wholes, now, forward: key == .right)
            }
        case .down:
            guard let now, !now.isPoint, let piece = piece(now) else { return now != nil }
            next = points(of: piece).first
        case .up:
            guard let now, now.isPoint, let piece = piece(now), piece.kind != .point else { return now != nil }
            next = .curve(piece.id)
        default:
            return false
        }
        guard let next else { return true }
        editing.highlighted = nil
        if adding {
            if let index = editing.selected.firstIndex(of: next) {
                editing.selected.remove(at: index)
            } else {
                editing.selected.append(next)
            }
        } else {
            editing.selected = [next]
        }
        session.editing = editing
        session.pointer.hovered = next
        session.keyCursor = .sketch(next)
        return true
    }

    /// Steps the keys to the next thing, and picks it, unless a reference
    /// is being picked for the inspector, which takes it with Space.
    func stepPick(_ key: KeyStroke.Key, adding: Bool) -> Bool {
        guard canStepPicks else { return false }
        if session.planePick != nil { return stepPlanePick(key) }
        let picker = keyPicker()
        guard !picker.parts.isEmpty else { return false }
        let now = currentKeyCursor(in: picker)
        guard let next = step(from: now, key, in: picker) else { return false }
        let isLevel = key == .down || key == .up
        if session.referencePick == nil {
            pick(next, adding: adding && !isLevel)
        }
        session.keyCursor = next
        session.keyCursorPicks = KeyCursorPicks(selection: session.selection, subSelection: session.subSelection)
        return true
    }

    private func step(from now: KeyCursor?, _ key: KeyStroke.Key, in picker: CanvasKeyPicker) -> KeyCursor? {
        func around(_ items: [Int], _ current: Int?, forward: Bool) -> Int? {
            guard !items.isEmpty else { return nil }
            guard let current, let index = items.firstIndex(of: current) else { return forward ? items.first : items.last }
            return items[(index + (forward ? 1 : items.count - 1)) % items.count]
        }
        func number(_ element: DimensionalElement) -> Int {
            switch element {
            case let .face(number), let .edge(number): number
            }
        }
        func sub(_ part: Int, _ element: DimensionalElement) -> DimensionalSubElement {
            DimensionalSubElement(objectID: part, element: element)
        }
        /// Whether a part has faces to go into: a solid's, not a sketch's
        /// or a datum's, which are picked whole.
        func isSolid(_ part: Int) -> Bool {
            guard let feature = session.feature(ofPart: part).flatMap(contents.feature) else { return false }
            return !feature.isSketch && !feature.isDatum
        }
        switch now {
        case .sketch:
            return nil
        case nil:
            switch key {
            case .right, .down: return picker.parts.first.map(KeyCursor.solid)
            case .left: return picker.parts.last.map(KeyCursor.solid)
            default: return nil
            }
        case let .solid(part):
            switch key {
            case .right, .left: return around(picker.parts, part, forward: key == .right).map(KeyCursor.solid)
            case .down:
                guard isSolid(part) else { return nil }
                let faces = picker.faces(of: part)
                // The face in sight nearest the middle of the solid.
                let middle = picker.middle(of: part) ?? .zero
                let best = faces.filter(\.isSeen).min {
                    simd_distance_squared($0.screen, middle) < simd_distance_squared($1.screen, middle)
                } ?? faces.first
                return best.map { .face(sub(part, $0.element)) }
            default: return nil
            }
        case let .face(element):
            let part = element.objectID
            switch key {
            case .right, .left:
                let faces = picker.faces(of: part).map { number($0.element) }
                return around(faces, number(element.element), forward: key == .right).map { .face(sub(part, .face($0))) }
            case .down:
                let face = number(element.element)
                return picker.edges(of: part, around: face).first.map { .edge(sub(part, $0.element), around: face) }
            case .up:
                return .solid(part)
            default: return nil
            }
        case let .edge(element, face):
            let part = element.objectID
            switch key {
            case .right, .left:
                let edges = picker.edges(of: part, around: face).map { number($0.element) }
                return around(edges, number(element.element), forward: key == .right).map { .edge(sub(part, .edge($0)), around: face) }
            case .up:
                if let face = face ?? picker.face(of: number(element.element), on: part) {
                    return .face(sub(part, .face(face)))
                }
                return .solid(part)
            default: return nil
            }
        }
    }

    /// Picks what the keys came to, as a click on it would: a solid as an
    /// Option-click picks it, a face or an edge as a click does; adding it
    /// to what is picked, or taking it out, as with Shift.
    private func pick(_ cursor: KeyCursor, adding: Bool) {
        switch cursor {
        case .sketch:
            return
        case let .solid(part):
            guard let feature = session.feature(ofPart: part) else { return }
            if !adding { session.letGoOfOrigins() }
            // A datum is picked as itself, as a click on its lines picks it.
            if contents.feature(feature)?.isDatum == true {
                session.subSelection = []
                if adding {
                    session.selection.formSymmetricDifference([feature])
                } else {
                    session.selection = [feature]
                }
                return
            }
            session.selectBody(containing: feature, in: contents, adding: adding)
        case let .face(element), let .edge(element, _):
            let said = session.unusablePickNote
            if adding {
                session.subSelection.formSymmetricDifference([element])
            } else {
                session.letGoOfOrigins()
                session.subSelection = [element]
                session.selection = []
            }
            let note = session.unusablePickNote
            if note != nil || (said != nil && session.status == said) { session.status = note }
        }
    }

    /// The arrows while a plane is being chosen for a sketch: ← and → go
    /// round the three planes' tiles, lit as the pointer lights them; ↓ goes
    /// in to the faces of the model, ← and → round those, and ↑ back out to
    /// the planes. Return or Space takes the one lit (`takePlaneByKey`).
    private func stepPlanePick(_ key: KeyStroke.Key) -> Bool {
        guard let pick = session.planePick else { return false }
        let planes = PrincipalPlane.allCases
        if case let .face(element) = session.keyCursor, keyCursorIsCurrent {
            let picker = keyPicker()
            switch key {
            case .right, .left:
                let faces = picker.faces(of: element.objectID).map(\.element)
                guard let index = faces.firstIndex(of: element.element) ?? (faces.isEmpty ? nil : 0) else { return false }
                let next = faces[(index + (key == .right ? 1 : faces.count - 1)) % faces.count]
                session.keyCursor = .face(DimensionalSubElement(objectID: element.objectID, element: next))
            case .up:
                session.keyCursor = nil
                session.planePick?.hovered = planes.first
            case .down:
                // The next solid's faces.
                guard let index = picker.parts.firstIndex(of: element.objectID), picker.parts.count > 1 else { return true }
                let part = picker.parts[(index + 1) % picker.parts.count]
                guard let face = picker.faces(of: part).first else { return true }
                session.keyCursor = .face(DimensionalSubElement(objectID: part, element: face.element))
            default: return false
            }
            session.keyCursorPicks = KeyCursorPicks(selection: session.selection, subSelection: session.subSelection)
            return true
        }
        switch key {
        case .right, .left:
            let index = pick.hovered.flatMap(planes.firstIndex) ?? (key == .right ? planes.count - 1 : 0)
            session.planePick?.hovered = planes[(index + (key == .right ? 1 : planes.count - 1)) % planes.count]
        case .down:
            let picker = keyPicker()
            for part in picker.parts {
                guard let face = picker.faces(of: part).first(where: \.isSeen) else { continue }
                session.planePick?.hovered = nil
                session.keyCursor = .face(DimensionalSubElement(objectID: part, element: face.element))
                session.keyCursorPicks = KeyCursorPicks(selection: session.selection, subSelection: session.subSelection)
                return true
            }
        default: break
        }
        return true
    }

    /// Return or Space while a plane is being chosen: the sketch begins on
    /// the plane or the face the arrows lit, as a click on it would begin it.
    func takePlaneByKey() -> Bool {
        guard let pick = session.planePick else { return false }
        if let plane = pick.hovered, !keyCursorIsCurrent || session.keyCursor?.element == nil {
            session.planePick = nil
            session.newSketch(on: plane.placement)
            return true
        }
        guard keyCursorIsCurrent, case let .face(face) = session.keyCursor else { return false }
        session.subSelection = [face]
        if let plane = session.pickedPlane {
            let host = session.pickedHost
            session.planePick = nil
            session.keyCursor = nil
            session.newSketch(on: plane, host: host)
        } else {
            session.subSelection = []
            session.status = "That face is not flat; a sketch needs a plane."
        }
        return true
    }

    /// Space while a reference is being picked for the inspector: it takes
    /// what the keys are on, as a click on it would.
    func takeKeyCursorForReference() -> Bool {
        guard let pick = session.referencePick else { return false }
        let picker = keyPicker()
        guard let cursor = currentKeyCursor(in: picker) else { return false }
        var element = cursor.element
        if element == nil {
            // A solid, for what takes a solid: any face of it says which.
            guard pick.wants == .solid || pick.wants == .any else {
                session.referenceRefusal = "That is a solid. ↓ goes in to its faces, and ↓ again to a face's edges."
                return true
            }
            element = picker.faces(of: cursor.part).first.map { DimensionalSubElement(objectID: cursor.part, element: $0.element) }
        }
        guard let element else { return false }
        _ = session.referenceClick(at: .zero, in: keyPickingSize, element: element, contents: contents)
        session.keyCursorPicks = KeyCursorPicks(selection: session.selection, subSelection: session.subSelection)
        return true
    }

    /// Return with nothing to finish: what is picked is opened, as a
    /// double-click on it opens it — a sketch to draw in, and anything else
    /// to change as it was made; a face, the feature that made it.
    func openPicked() -> Bool {
        guard workbench == .selection else { return false }
        if session.selection.isEmpty, session.subSelection.count == 1, let element = session.subSelection.first {
            guard let solid = session.feature(ofPart: element.objectID), let feature = contents.feature(solid) else {
                return false
            }
            if feature.isSketch {
                session.editSketch(feature)
                return true
            }
            var maker = solid
            if case let .face(number) = element.element,
               let source = session.state(of: solid)?.topology?.reference(toFace: number)?.source,
               let made = contents.features.first(where: { $0.name == source }), !made.isSketch, !made.isPart {
                maker = made.id
            }
            editFeature(maker)
            return true
        }
        guard session.subSelection.isEmpty, session.selection.count == 1, let id = session.selection.first,
              let feature = contents.feature(id) else { return false }
        if feature.isSketch {
            session.editSketch(feature)
        } else if feature.isPart {
            session.makeActive(part: id)
        } else {
            editFeature(id)
        }
        return true
    }

    /// ⌥ and an arrow: the view turned a twelfth of a half turn, as a drag
    /// that way would turn it.
    private func turnByKey(_ key: KeyStroke.Key) -> Bool {
        guard canTurnByKeys else { return false }
        let from = session.viewGoal ?? session.viewpoint
        let step = Float.pi / 12
        var azimuth = from.azimuth, elevation = from.elevation
        switch key {
        case .left: azimuth -= step
        case .right: azimuth += step
        case .up: elevation += step
        case .down: elevation -= step
        default: return false
        }
        // Not over the top: square on from above or below is as far as it goes.
        elevation = min(max(elevation, -.pi / 2), .pi / 2)
        session.turnView(toAzimuth: azimuth, elevation: elevation)
        return true
    }

    /// ⌘= and ⌘−: the model brought nearer by `factor`, or taken further
    /// off, about the middle of the view.
    func zoomByKey(_ factor: Float) {
        guard canTurnByKeys, factor > 0 else { return }
        var goal = session.viewGoal ?? session.viewpoint
        goal.zoom = min(40, max(0.02, goal.zoom / factor))
        session.glide(to: goal, duration: DocumentSession.turnDuration / 2)
    }

    /// ⌥⇧ and an arrow: the view slid that way by a tenth of what it shows.
    private func slideByKey(_ key: KeyStroke.Key) -> Bool {
        guard canTurnByKeys else { return false }
        let model = session.model
        let view = session.viewpoint.screenProjection(in: keyPickingSize, model: model)
        let step = session.viewpoint.distance(forRadius: session.viewpoint.radius(in: model)) * 0.1
        var target = session.viewpoint.lookAt(in: model)
        switch key {
        case .left: target -= view.right * step
        case .right: target += view.right * step
        case .up: target += view.up * step
        case .down: target -= view.up * step
        default: return false
        }
        session.viewpoint.target = target
        return true
    }
}

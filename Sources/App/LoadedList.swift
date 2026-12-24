// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

// What a fixture, a load or heat is on is one list, and so are the parts a
// study is of.
//
// A fixture names faces by what made them, `Pad.end`, and a name like that
// is a face only of one solid, so each face is kept with its part
// (`Feature.Loaded`); a part with no faces named is the part whole. The
// inspector lists them as they are chosen, a row for each whole part and
// one for each face, of however many parts. The target in the list's
// header adds what is clicked or takes it off again: a face of the model
// by a click on it, and a body, a part or an instance whole by its row in
// the sidebar, or by the body in the menu a right-click on the model
// brings up. Each row has a target of its own, to pick another in its
// place, and a button to take it off.
//
// The parts a study is of are picked whole the same way (`studiedSection`):
// none listed is every part there is.

/// One row of what a fixture, a load or heat is on.
enum LoadedRow: Hashable {
    /// A part, a body or an instance, whole.
    case whole(UUID)
    /// One face of a part.
    case face(UUID, FaceReference)

    var part: UUID {
        switch self {
        case let .whole(part), let .face(part, _): part
        }
    }

    /// The rows of a list, in the order it was chosen.
    static func rows(of on: [Feature.Loaded]) -> [LoadedRow] {
        on.flatMap { loaded in loaded.isWhole ? [.whole(loaded.part)] : loaded.faces.map { .face(loaded.part, $0) } }
    }
}

extension DocumentContents {
    /// Whether two features name one part: they are in one body.
    func isSamePart(_ a: UUID, _ b: UUID) -> Bool { a == b || drawnKey(a) == drawnKey(b) }

    /// `on` without what `row` shows: a part's last face takes the part
    /// off with it.
    func removing(_ row: LoadedRow, from on: [Feature.Loaded]) -> [Feature.Loaded] {
        var on = on
        switch row {
        case let .whole(part):
            on.removeAll { $0.part == part && $0.isWhole }
        case let .face(part, face):
            guard let at = on.firstIndex(where: { $0.part == part && $0.faces.contains(face) }) else { return on }
            on[at].faces.removeAll { $0 == face }
            if on[at].faces.isEmpty { on.remove(at: at) }
        }
        return on
    }

    /// Whether `on` lists what was picked already: that face, or that
    /// part whole.
    func lists(_ hit: ReferencePick.Hit, in on: [Feature.Loaded]) -> Bool {
        on.contains { loaded in
            isSamePart(loaded.part, hit.solid) && (hit.face.map(loaded.faces.contains) ?? loaded.isWhole)
        }
    }

    /// `on` with what was picked: a face among its part's, or its part
    /// whole. A part listed whole and then picked by a face is on that
    /// face alone, and one listed by its faces and picked whole is whole.
    func adding(_ hit: ReferencePick.Hit, to on: [Feature.Loaded]) -> [Feature.Loaded] {
        var on = on
        let at = on.firstIndex { isSamePart($0.part, hit.solid) }
        if let face = hit.face {
            if let at {
                if !on[at].faces.contains(face) { on[at].faces.append(face) }
            } else {
                on.append(Feature.Loaded(part: hit.solid, faces: [face]))
            }
        } else if let at {
            on[at].faces = []
        } else {
            on.append(Feature.Loaded(part: hit.solid))
        }
        return on
    }

    /// `on` with what was picked added, or taken off where it is listed.
    func toggling(_ hit: ReferencePick.Hit, in on: [Feature.Loaded]) -> [Feature.Loaded] {
        guard lists(hit, in: on), let at = on.firstIndex(where: { isSamePart($0.part, hit.solid) }) else {
            return adding(hit, to: on)
        }
        return removing(hit.face.map { .face(on[at].part, $0) } ?? .whole(on[at].part), from: on)
    }

    /// Adds `id` to the parts a study is of, or takes it off where it is
    /// there: a part takes the place of what it holds. Says why not.
    func toggleStudied(_ id: UUID, in parts: inout [UUID]) -> String? {
        if let at = parts.firstIndex(where: { drawnKey($0) == drawnKey(id) }) {
            parts.remove(at: at)
            return nil
        }
        if let part = parts.first(where: { feature($0)?.isPart == true && members(of: $0).contains(id) }) {
            return "\(partName(of: id)) is studied already, as all of \(partName(of: part)) is."
        }
        if feature(id)?.isPart == true {
            let held = members(of: id)
            parts.removeAll { held.contains($0) }
        }
        parts.append(id)
        return nil
    }
}

extension DocumentSession {
    /// A body chosen from the menu of what is under a right-click, while
    /// what a fixture, a load or heat is on is being picked: the body whole.
    func takeLoadedBody(part: Int) {
        guard let solid = feature(ofPart: part), let drawn = drawnThing(solid, in: current) else { return }
        _ = applyReferenceTake(ReferencePick.Hit(solid: drawn), contents: current)
    }

    /// What is selected, as the parts a study begun now is of: the bodies,
    /// parts and instances picked whole. None where nothing of the kind is
    /// selected, and the study is of every part.
    func partsSelected(in contents: DocumentContents) -> [UUID] {
        var parts = [UUID]()
        for feature in contents.features where selection.contains(feature.id) {
            guard let thing = drawnThing(feature.id, in: contents), !parts.contains(where: { contents.drawnKey($0) == contents.drawnKey(thing) })
            else { continue }
            parts.append(thing)
        }
        // A part chosen stands for what it holds.
        let held = parts.filter { contents.feature($0)?.isPart == true }.reduce(into: Set<UUID>()) { $0.formUnion(contents.members(of: $1)) }
        return parts.filter { !held.contains($0) }
    }

    /// What is picked on the model, as what a fixture or a load made now
    /// is on: the faces picked, of however many parts, or with none the
    /// bodies, parts and instances selected whole.
    func pickedLoaded(in contents: DocumentContents) -> [Feature.Loaded] {
        var on = [Feature.Loaded]()
        for element in subSelection.sorted(by: { $0.description < $1.description }) {
            guard case let .face(number) = element.element, let solid = feature(ofPart: element.objectID),
                  let face = state(of: solid)?.topology?.reference(toFace: number) else { continue }
            on = contents.adding(ReferencePick.Hit(solid: solid, face: face), to: on)
        }
        if !on.isEmpty { return on }
        return partsSelected(in: contents).map { Feature.Loaded(part: $0) }
    }
}

extension FeatureInspector {
    /// What a fixture, a load or heat is on: every part and face chosen,
    /// in one list, with the target that adds to it.
    func loadedSection(_ title: String, _ on: [Feature.Loaded], whole: String) -> some View {
        let rows = LoadedRow.rows(of: on)
        let known = contents
        return Section {
            if rows.isEmpty {
                Text("Nothing yet. Pick faces on the model, or a body in the sidebar.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            PickedRows(
                items: rows, replace: { loadedReplaceButton($0, rows[$0]) },
                remove: { index in set { $0.loadedOn = known.removing(rows[index], from: on) } }
            ) { _, row in
                switch row {
                case let .whole(part):
                    Label { Text(known.partName(of: part)) } icon: { Image(symbol: known.drawnSymbol(part)) }
                        .help("\(known.partName(of: part)), whole: \(whole)")
                case let .face(_, face):
                    Label { referenceLabel(face.title) } icon: { Image(systemName: "square.dashed.inset.filled") }
                }
            } accessory: { _, row in
                // Whose face it is.
                if case let .face(part, _) = row {
                    Text(known.partName(of: part)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            // Faces picked on the canvas before are ones to add; while a
            // reference is being picked what is lit is what is listed.
            let picked = session.referencePick == nil ? session.pickedLoaded(in: known).filter { !$0.isWhole } : []
            let added = picked.reduce(on) { on, loaded in
                loaded.faces.reduce(on) { known.adding(ReferencePick.Hit(solid: loaded.part, face: $1), to: $0) }
            }
            if !picked.isEmpty, added != on {
                Button("Add the Picked Faces") { set { $0.loadedOn = added } }
            }
            if session.isPicking("on", of: feature.id) {
                Text("Click a face on the model to add it, or one listed to take it off. A body, a part or an instance picked in the sidebar is taken whole, and so is a body chosen by a right-click on the model.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } header: {
            PickedHeader(title: title, add: loadedPickButton)
        }
    }

    /// The target that adds to what a fixture, a load or heat is on, or
    /// takes off what is there: a face by a click on the model, and a
    /// body, a part or an instance whole by its row in the sidebar.
    var loadedPickButton: ReferencePickButton {
        let known = contents
        return pickButton(
            "on", .loaded, many: true,
            prompt: "Click the faces \(feature.label) is on, of any part: a click adds one, or takes it off again. A row of the sidebar picks a body, a part or an instance whole."
        ) { changed, hit in
            guard let on = changed.loadedOn else { return "\(changed.label) is on nothing of the model." }
            changed.loadedOn = known.toggling(hit, in: on)
            return nil
        }
    }

    /// The target beside one row of what a fixture, a load or heat is on,
    /// which puts the next thing picked in its place.
    func loadedReplaceButton(_ index: Int, _ row: LoadedRow) -> ReferencePickButton {
        let known = contents
        return pickButton(
            "on.\(index)", .loaded,
            prompt: "Click the face to put in its place, or pick a body, a part or an instance in the sidebar for the whole of it."
        ) { changed, hit in
            guard let on = changed.loadedOn else { return "\(changed.label) is on nothing of the model." }
            if known.lists(hit, in: on) {
                let isItself = known.isSamePart(row.part, hit.solid) && {
                    switch row {
                    case .whole: hit.face == nil
                    case let .face(_, face): hit.face == face
                    }
                }()
                return isItself ? nil : "\(hit.face?.title ?? known.partName(of: hit.solid)) is listed already."
            }
            changed.loadedOn = known.adding(hit, to: known.removing(row, from: on))
            return nil
        }
    }

    /// The parts a study is of, at the top of its inspector: every part
    /// there is, until some are chosen.
    func studiedSection(_ parts: [UUID]) -> some View {
        let known = contents
        return Section {
            if parts.isEmpty {
                Text("Every part in the document, and whatever is added to it later.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            PickedRows(
                items: parts, replace: nil,
                remove: { index in set { $0.studiedParts = parts.enumerated().filter { $0.offset != index }.map(\.element) } }
            ) { _, id in
                Label { Text(known.partName(of: id)) } icon: { Image(symbol: known.drawnSymbol(id)) }
                    .help(known.feature(id)?.isPart == true
                          ? "\(known.partName(of: id)) and everything in it, whatever is added to it later"
                          : known.partName(of: id))
            }
            if !parts.isEmpty {
                Button("Study Every Part") { set { $0.studiedParts = [] } }
                    .help("Study every part in the document, and whatever is added to it later")
            }
            if session.isPicking("studied", of: feature.id) {
                Text("Click a body on the model, or a body, a part or an instance in the sidebar: a click adds it, or takes it off again. What is left out is drawn faint, and is not solved for.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } header: {
            PickedHeader(title: "Parts", add: studiedPickButton)
        }
    }

    /// The target that adds to the parts a study is of, or takes one off.
    var studiedPickButton: ReferencePickButton {
        let known = contents
        return pickButton(
            "studied", .drawn, many: true,
            prompt: "Click the bodies \(feature.label) is of, or a body, a part or an instance in the sidebar: a click adds one, or takes it off again."
        ) { [session] changed, hit in
            guard var parts = changed.studiedParts else { return "\(changed.label) is not a study." }
            guard let thing = session.drawnThing(hit.solid, in: known) else { return "Click a body, a part or an instance." }
            if let refusal = known.toggleStudied(thing, in: &parts) { return refusal }
            changed.studiedParts = parts
            return nil
        }
    }
}

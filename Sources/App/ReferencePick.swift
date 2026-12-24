// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

/// A reference of a feature that the inspector has asked the canvas for.
///
/// A feature says what it works on by name: the faces a shell opens, the
/// edge a sheet is bent along, the part a load pushes on. A click on the
/// model picks a face or an edge and lets go of the feature, so until now
/// they could only be changed by Shift-clicking with the feature kept
/// selected, and nothing said so. While one of these stands, a click on
/// the model is the reference's instead: the feature stays selected, its
/// inspector stays up, and what was clicked goes into it.
struct ReferencePick: Equatable {
    enum Wants: Equatable {
        case solid, face, edge
        /// An edge, or a face for every edge round it: what a fillet or a
        /// chamfer is of.
        case edgeOrFace
        /// A face, an edge or a solid, whichever the click is on.
        case any
        /// What has a line to turn about: a round face, an edge, a line or
        /// circle of a sketch, a datum axis (PatternAxisPick.swift).
        case axis
        /// What a drawing draws, picked whole: a body, a part or an
        /// instance (PickedList.swift).
        case drawn
        /// A sketch, by a click on one of its lines or by its row.
        case sketch
        /// What a fixture, a load or heat is on: a face of a part, by a
        /// click on it, or a body, a part or an instance whole, by its
        /// row in the sidebar (LoadedList.swift).
        case loaded

        /// What to click, as the hint says it.
        var noun: String {
            switch self {
            case .solid: "a solid"
            case .face: "a face"
            case .edge: "an edge"
            case .edgeOrFace: "an edge, or a face for every edge round it"
            case .any: "a face, an edge or a solid"
            case .axis: "a round face, an edge, a line or circle of a sketch, or a datum axis"
            case .drawn: "a body, a part or an instance"
            case .sketch: "a sketch"
            case .loaded: "a face, or in the sidebar a body, a part or an instance for the whole of it"
            }
        }
    }

    /// The feature whose reference it is, and which of its references:
    /// the two together are what a row of the inspector knows itself by.
    var feature: UUID
    var slot: String
    var wants: Wants
    /// Each click adds what it is on, or takes it off again, until the
    /// picking is ended; otherwise the first click that is taken ends it.
    var isMany: Bool
    /// What the hint over the canvas says.
    var prompt: String
    /// A plane picked by its row in the history answers it too: a datum
    /// plane's, or a plane of a body's or a part's origin. A sketch's
    /// plane is, which need not be a face (`referenceRowPick`).
    var takesPlanes = false
    /// Whose reference it is: `feature` names a feature, or a drawing.
    var owner = Owner.feature

    enum Owner: Equatable {
        case feature
        /// What a drawing draws (PickedList.swift).
        case drawing
    }

    /// Whether the faces or edges the feature lists are lit on the model
    /// while one is picked: a list of faces, of edges or of a blend's both
    /// is, each click adding to what is lit or taking from it, and so are
    /// the others of a list while one of them is picked again.
    var listsWhatIsLit: Bool { owner == .feature && (picksOfSolid || wants == .loaded) }

    /// Whether what is picked is a face or an edge of a solid: of the
    /// solid the feature works on as it finds it, which the view is rolled
    /// back to meanwhile (`DocumentSession.placeBefore`).
    var picksOfSolid: Bool { wants == .face || wants == .edge || wants == .edgeOrFace }

    /// What a click was on.
    struct Hit {
        /// The feature whose solid it is.
        var solid: UUID
        var face: FaceReference?
        var edge: EdgeReference?
        /// The same, as the canvas numbers it.
        var element: DimensionalSubElement?
    }

    /// Puts what was clicked into the feature, or says why it cannot be.
    typealias Take = (inout Feature, Hit) -> String?

    /// A plane picked by its row in the history, in place of a click on
    /// the model.
    enum ListedPlane: Equatable {
        /// A datum plane, by its feature.
        case datum(UUID)
        /// A plane of a body's or a part's origin.
        case origin(OriginPick)
    }
}

extension DocumentSession {
    /// Starts taking clicks on the model for one of a feature's references,
    /// or, asked for the one being picked already, stops.
    func toggleReferencePick(_ pick: ReferencePick, take: @escaping ReferencePick.Take) {
        if referencePick?.feature == pick.feature, referencePick?.slot == pick.slot {
            endReferencePick()
            return
        }
        // One reference at a time: the view is as it was before the last.
        endReferencePick()
        // A feature taken up by a double-click stays taken up while one of
        // its own references is picked; any other tool is put down.
        if featureEdit?.feature != pick.feature || hasTool { cancelAnyTool() }
        ruler = nil
        planePick = nil
        // What is picked already would be taken for what is to be; what
        // the feature lists is lit instead, to be added to or taken from.
        subSelection = pick.listsWhatIsLit ? current.feature(pick.feature).map { listedElements(of: $0, in: current) } ?? [] : []
        referencePick = pick
        referenceTake = take
        referenceRefusal = nil
        // A face or an edge of the solid the feature works on is one of
        // that solid as the feature finds it, which what the feature does
        // to it and everything built on it since have changed: the edge a
        // fillet rounds is gone from the model as it ends up. So the view
        // is rolled back to before the feature while one is picked, where
        // what it lists is there to be lit and what can be added is there
        // to be clicked. The build that follows lights what is listed
        // (`lightListed`).
        if let before = placeBefore(pick), !shownUpTo.contains(before) {
            referenceRollBack = ReferenceRollBack(to: before, restoring: shownUpTo)
            toggleShownUpTo(before, in: current)
        }
    }

    func endReferencePick() {
        guard let pick = referencePick else { return }
        referencePick = nil
        referenceTake = nil
        referenceRefusal = nil
        if pick.listsWhatIsLit { subSelection = [] }
        // Forward again, to where the view was; not where it has been
        // rolled somewhere else meanwhile.
        if let rolled = referenceRollBack {
            referenceRollBack = nil
            if shownUpTo.contains(rolled.to) { shownUpTo = rolled.restoring }
        }
    }

    /// The feature the view is rolled back to while `pick` goes on: what
    /// made the solid the feature works on, as the feature finds it. Nil
    /// for a pick of anything but a face or an edge, for a feature that
    /// works on no solid, and for a fixture or a load, which are on a part
    /// as it ends up.
    func placeBefore(_ pick: ReferencePick) -> UUID? {
        let contents = current
        guard pick.owner == .feature, pick.picksOfSolid, let feature = contents.feature(pick.feature),
              feature.loadedOn == nil, var before = feature.target else { return nil }
        // One that is suppressed did nothing: what it works on is found.
        while let found = contents.feature(before), found.isSuppressed {
            guard let further = found.target else { return nil }
            before = further
        }
        return canShowUpTo(before) ? before : nil
    }

    /// What the hint says besides, while the view is rolled back for the
    /// reference being picked.
    var referenceRollBackNote: String? {
        guard let pick = referencePick, let rolled = referenceRollBack, shownUpTo.contains(rolled.to),
              let label = current.feature(pick.feature)?.label else { return nil }
        return " The model is shown as it was before \(label)."
    }

    /// Lights what the feature whose reference is being picked lists, on
    /// the model as it has just been built: rolled back, it is another
    /// solid than the one they were lit on.
    func lightListed(in contents: DocumentContents) {
        guard let pick = referencePick, pick.listsWhatIsLit, let feature = contents.feature(pick.feature) else { return }
        subSelection = listedElements(of: feature, in: contents)
    }

    /// The faces and edges a feature lists, as the canvas numbers them on
    /// the solid as it is drawn now: what is lit while they are picked.
    /// One that a later feature has done away with is not among them.
    func listedElements(of feature: Feature, in contents: DocumentContents) -> Set<DimensionalSubElement> {
        /// The solid as drawn: where its body has got to. (A fixture or a
        /// load is drawn too, as its marks, which are no solid.)
        func drawn(_ solid: UUID) -> (part: Int, topology: SolidTopology)? {
            let drawn = (contents.body(containing: solid)?.features.reversed() ?? [solid]).first { id in
                state(of: id)?.topology != nil && evaluation.partID(of: id).map { part in evaluation.featureIDs[part] == id } ?? false
            }
            guard let drawn, let part = evaluation.partID(of: drawn), let topology = state(of: drawn)?.topology else { return nil }
            return (part, topology)
        }
        var lit = Set<DimensionalSubElement>()
        // What a fixture, a load or heat is on, of however many parts: the
        // faces it names of each, and every face of one it is on whole (of
        // every body in it, where that is a part).
        if let on = feature.loadedOn {
            for loaded in on {
                guard loaded.isWhole else {
                    guard let (part, topology) = drawn(loaded.part) else { continue }
                    for face in loaded.faces {
                        for number in topology.resolve(face).numbers {
                            lit.insert(DimensionalSubElement(objectID: part, element: .face(number)))
                        }
                    }
                    continue
                }
                let solids = contents.feature(loaded.part)?.isPart == true
                    ? Array(Set(contents.members(of: loaded.part).map(contents.drawnKey))) : [loaded.part]
                for solid in solids {
                    guard let (part, topology) = drawn(solid) else { continue }
                    for number in topology.faces.indices {
                        lit.insert(DimensionalSubElement(objectID: part, element: .face(number + 1)))
                    }
                }
            }
            return lit
        }
        guard let solid = feature.target, let (part, topology) = drawn(solid) else { return [] }
        for face in feature.listedFaces ?? [] {
            for number in topology.resolve(face).numbers { lit.insert(DimensionalSubElement(objectID: part, element: .face(number))) }
        }
        for edge in feature.listedEdges ?? [] {
            for number in topology.resolve(edge).numbers { lit.insert(DimensionalSubElement(objectID: part, element: .edge(number))) }
        }
        return lit
    }

    /// A plane picked by its row in the history, or a datum plane clicked
    /// on the model, while a sketch's plane is being picked: the sketch
    /// goes onto it, and the picking ends. On a
    /// datum plane it is attached, and follows the datum; on a plane of an
    /// origin it lies where that plane now is, as a sketch begun there
    /// does. True when the pick was this reference's, taken or refused:
    /// the row is then not selected, and the sketch stays the one picked.
    func referenceRowPick(_ plane: ReferencePick.ListedPlane) -> Bool {
        guard let pick = referencePick, pick.takesPlanes else { return false }
        let contents = current
        let id = pick.feature
        guard contents.feature(id)?.isSketch == true else { return false }
        lastRowPick = (plane, .now)
        switch plane {
        case let .datum(datum):
            // Where the datum stands now, for the sketch to be on at once.
            let stands = state(of: datum)?.datum.flatMap { $0.kind == .plane ? $0.frame : nil }
            var trial = contents
            if let refused = trial.putSketch(id, onDatum: datum, plane: stands) {
                referenceRefusal = refused
                return true
            }
            commit?("Move Sketch to Plane") { contents in contents.putSketch(id, onDatum: datum, plane: stands) }
        case let .origin(origin):
            guard let principal = origin.origin.principalPlane, contents.feature(origin.owner) != nil else {
                referenceRefusal = "A sketch lies on a plane: pick a plane of the origin, not an axis or its point."
                return true
            }
            // The plane as the document has it, in the sketch's own
            // coordinates: its part's, or its body's where that stands
            // somewhere of its own.
            let stands = contents.originFrame(of: origin.owner).then(principal.placement)
            let plane = (contents.frames[id] ?? .identity).inverse.then(stands)
            commit?("Move Sketch to Plane") { contents in
                guard let index = contents.features.firstIndex(where: { $0.id == id }),
                      case var .sketch(sketch) = contents.features[index].kind else { return }
                sketch.attachment = nil
                sketch.datum = nil
                sketch.plane = plane
                contents.features[index].kind = .sketch(sketch)
            }
        }
        referenceRefusal = nil
        endReferencePick()
        return true
    }

    /// Whether one of a feature's references is the one being picked.
    func isPicking(_ slot: String, of feature: UUID) -> Bool {
        referencePick?.feature == feature && referencePick?.slot == slot
    }

    /// A click on the canvas while a reference is being picked: taken, and
    /// what it is on given to the feature. A click on nothing, or on what
    /// is not wanted, says what is and leaves the picking going.
    func referenceClick(
        at point: CGPoint, in size: CGSize, element: DimensionalSubElement?, contents: DocumentContents
    ) -> Bool {
        guard let pick = referencePick else { return false }
        // A drawing's is of what it draws, picked whole (PickedList.swift).
        if pick.owner == .drawing { return drawingReferenceClick(at: point, in: size, element: element) }
        guard referenceTake != nil, contents.feature(pick.feature) != nil else {
            endReferencePick()
            return false
        }
        let struck = element?.objectID
            ?? model.firstPart(hitBy: viewpoint.ray(through: point, in: size, model: model))?.id
        guard let struck, let solid = self.feature(ofPart: struck) else {
            referenceRefusal = "Click \(pick.wants.noun) of the model. Escape stops picking."
            return true
        }
        // A datum plane clicked on the model answers a sketch's plane as
        // its row in the history does.
        if pick.takesPlanes, element == nil, contents.feature(solid)?.datum?.kind == .plane,
           referenceRowPick(.datum(solid)) { return true }
        var hit = ReferencePick.Hit(solid: solid, element: element)
        let topology = state(of: solid)?.topology
        if let element {
            switch element.element {
            case let .face(number): hit.face = topology?.reference(toFace: number)
            case let .edge(number): hit.edge = topology?.edgeReference(number)
            }
        }
        switch pick.wants {
        case .solid, .any, .drawn:
            break
        case .sketch:
            guard contents.feature(solid)?.isSketch == true else {
                referenceRefusal = "That is not a sketch. Click a line of one, or its row in the sidebar."
                return true
            }
        case .loaded:
            // A face, or what has no faces to name: what an instance
            // shows, which is taken whole.
            guard hit.face != nil || contents.feature(solid)?.showsAgain == true else {
                referenceRefusal = element == nil || hit.edge != nil
                    ? "That is not a face. Click a face, away from its edges; a row of the sidebar picks the whole of a body, a part or an instance."
                    : "That face has no name to be referred to by."
                return true
            }
        case .axis:
            // Only what has a line can be clicked; the rest is nothing.
            guard element != nil else {
                referenceRefusal = "That has no line to turn about. Click \(pick.wants.noun)."
                return true
            }
        case .face:
            guard hit.face != nil else {
                referenceRefusal = element == nil || hit.edge != nil
                    ? "That is not a face. Click a face, away from its edges."
                    : "That face has no name to be referred to by."
                return true
            }
        case .edge:
            guard hit.edge != nil else {
                referenceRefusal = element == nil || hit.face != nil
                    ? "That is not an edge. Click on an edge."
                    : "That edge has no name to be referred to by."
                return true
            }
        case .edgeOrFace:
            guard hit.edge != nil || hit.face != nil else {
                referenceRefusal = element == nil
                    ? "Click an edge, or a face for every edge round it."
                    : "That has no name to be referred to by."
                return true
            }
        }
        return applyReferenceTake(hit, contents: contents)
    }

    /// Gives what was picked, by a click on the model or by its row in the
    /// sidebar, to the reference being picked, as one step Undo takes
    /// back; or says why it cannot be. Ends a pick that takes one thing.
    func applyReferenceTake(_ hit: ReferencePick.Hit, contents: DocumentContents) -> Bool {
        guard let pick = referencePick else { return false }
        if pick.owner == .drawing { return applyDrawingTake(hit, contents: contents) }
        guard let take = referenceTake, var feature = contents.feature(pick.feature) else {
            endReferencePick()
            return false
        }
        let before = feature
        if let refusal = take(&feature, hit) {
            referenceRefusal = refusal
            return true
        }
        referenceRefusal = nil
        if feature != before {
            let changed = feature
            // Lit as the solid is drawn now; the build that follows carries
            // each to where it then is.
            if pick.listsWhatIsLit { subSelection = listedElements(of: changed, in: contents) }
            commit?("Change \(feature.label)") { contents in
                guard let index = contents.features.firstIndex(where: { $0.id == changed.id }) else { return }
                contents.features[index] = changed
            }
        }
        if !pick.isMany { endReferencePick() }
        return true
    }
}

// MARK: The inspector's side

/// Where the view was rolled back to for a reference being picked.
struct ReferenceRollBack: Equatable {
    /// The feature it was rolled back to.
    var to: UUID
    /// What it was rolled back to before, to put back after.
    var restoring: Set<UUID>
}

/// The button beside a reference that has the canvas pick it: lit while
/// clicks on the model are this reference's.
struct ReferencePickButton: View {
    var session: DocumentSession
    var pick: ReferencePick
    var take: ReferencePick.Take
    /// Starts or stops the picking in place of `take`: for a reference
    /// that is not a feature's, a drawing's (PickedList.swift).
    var start: (() -> Void)?

    /// Whether clicks on the model are this reference's now.
    var isOn: Bool { session.isPicking(pick.slot, of: pick.feature) }

    /// Starts picking for it, or stops.
    func toggle() {
        if let start { start() } else { session.toggleReferencePick(pick, take: take) }
    }

    var body: some View {
        let isOn = isOn
        Button {
            toggle()
        } label: {
            Image(systemName: "scope")
                .foregroundStyle(isOn ? Color.white : Color.accentColor)
                .padding(3)
                .background(Circle().fill(isOn ? Color.accentColor : Color.clear))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(isOn ? "Stop Picking" : "Pick on the Model")
        .accessibilityIdentifier("pick.\(pick.slot)")
        .help(isOn
              ? "Clicks on the model are being taken for this. Click here again, or press Escape, to stop."
              : pick.takesPlanes
              ? "Pick on the model, or in the sidebar: the next click on a flat face, or on a plane's row there, is used in place of this"
              : pick.isMany
              ? "Pick on the model: each click on \(pick.wants.noun) adds it, or takes it off again"
              : "Pick on the model: the next click on \(pick.wants.noun) is used in place of this")
    }
}

extension Feature {
    /// The solid a feature of this kind works on, changed to another;
    /// false for a kind that works on none, which is left as it was.
    @discardableResult
    mutating func retarget(to solid: UUID) -> Bool {
        switch kind {
        case var .extrude(extrude): extrude.target = solid; kind = .extrude(extrude)
        case var .revolve(revolve): revolve.target = solid; kind = .revolve(revolve)
        case var .helix(helix): helix.target = solid; kind = .helix(helix)
        case var .hole(hole): hole.target = solid; kind = .hole(hole)
        case var .boolean(boolean): boolean.target = solid; kind = .boolean(boolean)
        case var .fillet(blend): blend.target = solid; kind = .fillet(blend)
        case var .chamfer(blend): blend.target = solid; kind = .chamfer(blend)
        case var .shell(shell): shell.target = solid; kind = .shell(shell)
        case var .defeature(defeature): defeature.target = solid; kind = .defeature(defeature)
        case var .offset(offset): offset.target = solid; kind = .offset(offset)
        case var .moveFaces(moveFaces): moveFaces.target = solid; kind = .moveFaces(moveFaces)
        case var .fullRound(fullRound): fullRound.target = solid; kind = .fullRound(fullRound)
        case var .draft(draft): draft.target = solid; kind = .draft(draft)
        case var .thread(thread): thread.target = solid; kind = .thread(thread)
        case var .surface(surface): surface.target = solid; kind = .surface(surface)
        case var .sweep(sweep): sweep.target = solid; kind = .sweep(sweep)
        case var .loft(loft): loft.target = solid; kind = .loft(loft)
        case var .move(move): move.target = solid; kind = .move(move)
        case var .mirror(mirror): mirror.target = solid; kind = .mirror(mirror)
        case var .mirrored(mirrored): mirrored.target = solid; kind = .mirrored(mirrored)
        case var .linearPattern(pattern): pattern.target = solid; kind = .linearPattern(pattern)
        case var .polarPattern(pattern): pattern.target = solid; kind = .polarPattern(pattern)
        case var .scaledPattern(pattern): pattern.target = solid; kind = .scaledPattern(pattern)
        case var .bend(bend): bend.target = solid; kind = .bend(bend)
        case var .thicken(thicken): thicken.target = solid; kind = .thicken(thicken)
        default: return false
        }
        return true
    }

    /// The faces a feature of this kind lists, to read and to write; nil
    /// for a kind that lists none. A fillet's or a chamfer's are the faces
    /// it takes whole, every edge round them. What a fixture, a load or
    /// heat is on is not among them: `loadedOn`.
    var listedFaces: [FaceReference]? {
        get {
            switch kind {
            case let .fillet(blend), let .chamfer(blend): blend.faces
            case let .shell(shell): shell.faces
            case let .draft(draft): draft.faces
            case let .defeature(defeature): defeature.faces
            case let .thicken(thicken): thicken.faces
            case let .moveFaces(moveFaces): moveFaces.faces
            case let .fullRound(fullRound): fullRound.faces
            case let .surface(surface): surface.faces
            default: nil
            }
        }
        set {
            guard let faces = newValue else { return }
            switch kind {
            case var .fillet(blend): blend.faces = faces; kind = .fillet(blend)
            case var .chamfer(blend): blend.faces = faces; kind = .chamfer(blend)
            case var .shell(shell): shell.faces = faces; kind = .shell(shell)
            case var .draft(draft): draft.faces = faces; kind = .draft(draft)
            case var .defeature(defeature): defeature.faces = faces; kind = .defeature(defeature)
            case var .thicken(thicken): thicken.faces = faces; kind = .thicken(thicken)
            case var .moveFaces(moveFaces): moveFaces.faces = faces; kind = .moveFaces(moveFaces)
            case var .fullRound(fullRound): fullRound.faces = faces; kind = .fullRound(fullRound)
            case var .surface(surface): surface.faces = faces; kind = .surface(surface)
            default: break
            }
        }
    }

    /// The edges a fillet or a chamfer lists one by one; nil for any other
    /// feature.
    var listedEdges: [EdgeReference]? {
        switch kind {
        case let .fillet(blend), let .chamfer(blend): blend.edges
        default: nil
        }
    }

    /// What a fixture, a load or heat is on, each a part whole or some of
    /// its faces; nil for any other feature, whose faces are its own
    /// solid's.
    var loadedOn: [Feature.Loaded]? {
        get {
            switch kind {
            case let .structural(.fixture(fixture)): fixture.on
            case let .structural(.load(load)): load.on
            case let .heat(heat): heat.on
            default: nil
            }
        }
        set {
            guard let on = newValue else { return }
            switch kind {
            case var .structural(.fixture(fixture)): fixture.on = on; kind = .structural(.fixture(fixture))
            case var .structural(.load(load)): load.on = on; kind = .structural(.load(load))
            case var .heat(heat): heat.on = on; kind = .heat(heat)
            default: break
            }
        }
    }
}

extension FeatureInspector {
    /// The pick button for one of this feature's references.
    func pickButton(
        _ slot: String, _ wants: ReferencePick.Wants, many: Bool = false, planes: Bool = false, prompt: String,
        take: @escaping ReferencePick.Take
    ) -> ReferencePickButton {
        ReferencePickButton(
            session: session,
            pick: ReferencePick(
                feature: feature.id, slot: slot, wants: wants, isMany: many, prompt: prompt, takesPlanes: planes
            ),
            take: take
        )
    }

    /// A pick button for something that is worked out from what is selected
    /// of the model, as the buttons beside it are: the click selects the
    /// face or the edge alone, and `act` is run on that — which says why
    /// not, or does it.
    func selectionPickButton(
        _ slot: String, _ wants: ReferencePick.Wants, planes: Bool = false, prompt: String, act: @escaping () -> String?
    ) -> ReferencePickButton {
        pickButton(slot, wants, planes: planes, prompt: prompt) { [session] _, hit in
            guard let element = hit.element else { return "Click \(wants.noun)." }
            session.subSelection = [element]
            let refusal = act()
            session.subSelection = []
            return refusal
        }
    }

    /// The button that has the next pick say what a sketch lies on: a flat
    /// face clicked on the model, which it is attached to, or a plane
    /// picked by its row in the sidebar, a datum plane's or one of a
    /// body's or a part's origin (`DocumentSession.referenceRowPick`).
    var sketchPlanePickButton: ReferencePickButton {
        selectionPickButton(
            "face", .face, planes: true,
            prompt: "Click the flat face or the datum plane the sketch goes on, or pick a datum plane or a plane of an origin in the sidebar."
        ) {
            if let refused = session.whyNotOnFace(feature.id) { return refused }
            session.attachSketch(feature.id, action: "Move Sketch to Face")
            return nil
        }
    }

    /// Whether what was clicked is the solid `target` names, as far as its
    /// history has got: the two are in one body.
    func isOnSolid(_ target: UUID, _ clicked: UUID) -> Bool {
        target == clicked || clicked == feature.id
            || (contents.body(containing: target).map { $0.features.contains(clicked) } ?? false)
    }

    /// The features a reference to a solid may be changed to: every solid
    /// built before this feature that nothing else has taken up, and the
    /// one it names now.
    func solidChoices(now current: UUID?) -> [Feature] {
        let place = contents.features.firstIndex { $0.id == feature.id } ?? contents.features.count
        return contents.features.enumerated().compactMap { index, candidate in
            if candidate.id == current { return candidate }
            guard index < place, !candidate.isSuppressed, !candidate.isSketch,
                  let state = session.state(of: candidate.id), state.info != nil, !state.isConsumed, state.error == nil
            else { return nil }
            return candidate
        }
    }

    /// Whether a solid clicked on the canvas can be what this feature works
    /// on: it has to have been built before the feature, or be the
    /// feature's own, which stands for the one it was made from.
    func refusal(ofSolid solid: UUID) -> String? {
        guard let place = contents.features.firstIndex(where: { $0.id == feature.id }),
              let at = contents.features.firstIndex(where: { $0.id == solid }) else { return "That is not in the history." }
        return at < place ? nil : "\(label(solid)) is built after \(feature.label), which cannot work on what is not there yet."
    }

    /// A row naming the solid a feature works on, with a menu of the
    /// solids it could work on instead and a button to click one on the
    /// canvas. `asBase` for the solid it changes, which an instance cannot
    /// be: it shows a solid made elsewhere and has none of its own.
    func solidRow(
        _ title: String, _ solid: UUID, slot: String = "solid", asBase: Bool = false,
        _ write: @escaping (inout Feature, UUID) -> Void
    ) -> some View {
        let choices = solidChoices(now: solid).filter { !asBase || $0.id == solid || $0.whyNotBase == nil }
        return HStack(spacing: 6) {
            if choices.count > 1 {
                Picker(title, selection: Binding(
                    get: { solid },
                    set: { chosen in
                        guard chosen != solid else { return }
                        set { write(&$0, chosen) }
                    }
                )) {
                    ForEach(choices) { Text($0.label).tag($0.id) }
                    if !choices.contains(where: { $0.id == solid }) { Text(label(solid)).tag(solid) }
                }
            } else {
                LabeledContent(title, value: label(solid))
            }
            solidPickButton(slot, asBase: asBase, write)
        }
    }

    /// The button that has a click on the model say which solid a feature
    /// works on.
    func solidPickButton(
        _ slot: String = "solid", asBase: Bool = false, _ write: @escaping (inout Feature, UUID) -> Void
    ) -> ReferencePickButton {
        let known = contents
        return pickButton(slot, .solid, prompt: "Click the solid \(feature.label) is to work on.") { changed, hit in
            // What is drawn is where a solid has got to: the feature works
            // on it as it stood before the feature, which for its own solid
            // is what it works on already.
            let body = known.body(containing: hit.solid)?.features ?? [hit.solid]
            guard !body.contains(changed.id) else { return nil }
            if asBase, let refusal = known.feature(hit.solid)?.whyNotBase { return refusal }
            if let refusal = refusal(ofSolid: hit.solid) { return refusal }
            write(&changed, hit.solid)
            return nil
        }
    }

    /// The same, for a feature whose solid is the one `Feature.target`
    /// names. Not shown for a feature that works on the solid it stands
    /// on in its body (a fillet, a shell, a draft, a pattern, a thread):
    /// where it stands in the history says which solid that is, in the
    /// sidebar, and a row saying it again was one more thing to read.
    func targetRow(_ title: String, _ solid: UUID) -> some View {
        solidRow(title, solid, asBase: true) { $0.retarget(to: $1) }
    }

    /// A row naming the sketch a feature is made from, with the target
    /// that takes another. It has no menu of the sketches drawn before
    /// it: a sketch is picked where it is, on the model or in the sidebar.
    func sketchRow(_ title: String, _ sketch: UUID, _ write: @escaping (inout Feature, UUID) -> Void) -> some View {
        HStack(spacing: 6) {
            LabeledContent(title, value: label(sketch))
            // Another is the sketch clicked, on the model or in the sidebar.
            pickButton("sketch.\(title)", .sketch, prompt: "Click the sketch for \(title), or its row in the sidebar.") { changed, hit in
                if let refusal = refusal(ofSolid: hit.solid) { return refusal }
                write(&changed, hit.solid)
                return nil
            }
        }
    }
}

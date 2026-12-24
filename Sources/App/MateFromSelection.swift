// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// Assemble, on the rail: a mate made from what is picked, a face or an edge
// of each of two things, or of one and an origin plane, axis or datum; or,
// with two or three of each picked, as many mates at once. Its tile says
// under it which mate that would be and what is held to what, or, grayed,
// why there is none: one face is picked, both are of one thing, or it would
// conflict with a mate that holds the thing already. The kind and the check
// are DocumentContents.mateProposal (MateProposal.swift). See
// docs/design/assembly.md, "The other ways to a mate".

/// What the kernel said a solid's faces and edges are, and what was known
/// of the solid it said it of; no landmarks where it could not say.
struct ReadLandmarks {
    var landmarks: SolidLandmarks?
    var info: SolidInfo?
}

extension DocumentSession {
    /// What is picked that a mate could hold by: faces and edges in the
    /// order picked, then datums, corners and origin planes, axes and
    /// points. Sketches and solids picked whole are no ends of a mate.
    private var mateEndsPicked: Int {
        let contents = current
        let datums = contents.features.filter { selection.contains($0.id) && $0.isDatum }.count
        let solids = subSelection.filter { feature(ofPart: $0.objectID).flatMap(contents.feature)?.isSketch == false }.count
        return solids + datums + pickedCorners.count + pickedOrigins.count
    }

    /// Whether Assemble is on the rail: something is picked that a mate
    /// could hold by, and there is something to hold it to, an origin or
    /// datum picked with it or another thing beside the one it is of: in
    /// the part that is in, or in any part round that one.
    func offersAssemble(in contents: DocumentContents) -> Bool {
        guard editing == nil, mateEndsPicked > 0 else { return false }
        if !pickedOrigins.isEmpty || contents.features.contains(where: { selection.contains($0.id) && $0.isDatum }) {
            return true
        }
        let known = contents.things
        for owner in pickedSolids(in: contents) {
            guard var thing = known.thing(of: owner) else { continue }
            for _ in 0...contents.features.count {
                let scope = known.scope(of: thing)
                if known.things(in: scope).count > 1 { return true }
                guard let scope else { break }
                thing = .part(scope)
            }
        }
        return false
    }

    /// The feature each face, edge and corner picked is drawn for, in the
    /// order picked: sketches and datums are no solids.
    private func pickedSolids(in contents: DocumentContents) -> [UUID] {
        subSelectionOrder.filter(subSelection.contains).compactMap { element -> UUID? in
            guard let owner = feature(ofPart: element.objectID), let shown = contents.feature(owner),
                  !shown.isDatum, !shown.isSketch else { return nil }
            return owner
        } + pickedCorners.map(\.feature)
    }

    /// The part a mate of what is picked goes in: the one being worked in,
    /// or, where all that is picked is inside one part of it, that part
    /// (`DocumentContents.mateScope`). Two bodies of a part hold to one
    /// another in the part, whether or not it is the one made active.
    func mateScope(in contents: DocumentContents) -> UUID? {
        let datums = contents.features.filter { selection.contains($0.id) && $0.isDatum }.map { contents.partOf[$0.id] }
        return contents.mateScope(
            from: activePart(in: contents), solids: pickedSolids(in: contents),
            others: datums + pickedOrigins.map { Optional($0.owner) }
        )
    }

    /// What is picked, as the ends of a mate, in the order picked; or why
    /// some of it cannot be one. Nil while what a picked face is has still
    /// to be read from the kernel, which it is asked for.
    func matePicks(in contents: DocumentContents) -> Result<[MatePick], MateRefusal>? {
        let known = contents.things
        let scope = mateScope(in: contents)
        let scopeName = scope.flatMap { contents.feature($0)?.label } ?? "the document"
        var picks = [MatePick]()
        var reading = false
        for element in subSelectionOrder where subSelection.contains(element) {
            guard let owner = feature(ofPart: element.objectID), let shown = contents.feature(owner) else { continue }
            if shown.isDatum { continue }
            if shown.isSketch {
                return .failure(MateRefusal(
                    "Not of a sketch", "A sketch is not held by a mate: pick a face or an edge of a solid."
                ))
            }
            guard let source = evaluation.partSources[element.objectID], let topology = source.topology else { continue }
            guard let thing = known.thing(holding: owner, in: scope) else {
                let name = known.thing(of: owner).map(known.label(of:)) ?? shown.label
                return .failure(MateRefusal(
                    "\(name) is outside \(scopeName)",
                    "\(name) is outside \(scopeName), the part being worked in: a mate holds things directly in it. Make the part it is in active to mate it."
                ))
            }
            // Shown by an instance, it is that showing of it.
            var through = [UUID]()
            if owner != source.feature, case let .instance(instance) = shown.kind {
                guard instance.overrides.isEmpty else {
                    return .failure(MateRefusal(
                        "\(shown.label) changes values",
                        "A mate on what \(shown.label) shows is not kept while it changes values."
                    ))
                }
                through = [owner]
            }
            let what: Feature.Mate.Reference? = switch element.element {
            case let .face(number): topology.reference(toFace: number).map { Feature.Mate.Reference(.face($0), through: through) }
            case let .edge(number): topology.edgeReference(number).map { Feature.Mate.Reference(.edge($0), through: through) }
            }
            guard let what else {
                return .failure(MateRefusal(
                    "It has no name", topology.unusable(element.element) ?? "That has no name for a mate to keep it by."
                ))
            }
            guard let read = mateLandmarks(of: source) else {
                reading = true
                continue
            }
            guard let landmarks = read.landmarks else {
                return .failure(MateRefusal("Could not be read", "What that face or edge is could not be read from its solid."))
            }
            let frame = source.placement ?? .identity
            let size = source.info?.diagonal ?? 0
            let pick: MatePick? = switch element.element {
            case let .face(number):
                landmarks.faces.indices.contains(number - 1)
                    ? MatePick.face(landmarks.faces[number - 1], reference: what, of: thing, frame: frame, size: size) : nil
            case let .edge(number):
                landmarks.edges.indices.contains(number - 1)
                    ? MatePick.edge(landmarks.edges[number - 1], reference: what, of: thing, frame: frame, size: size) : nil
            }
            guard let pick else {
                let noun = if case .face = element.element { "That face is neither flat nor round" } else { "That edge is neither straight nor round" }
                return .failure(MateRefusal("Not flat, round or straight", "\(noun), so a mate has nothing of it to hold by."))
            }
            picks.append(pick)
        }
        for feature in contents.features where selection.contains(feature.id) && feature.isDatum {
            guard contents.partOf[feature.id] == scope else {
                return .failure(MateRefusal(
                    "\(feature.label) is outside \(scopeName)",
                    "\(feature.label) is in another part: a mate holds things to the datums of the part it is in."
                ))
            }
            guard let geometry = state(of: feature.id)?.datum else {
                return .failure(MateRefusal("\(feature.label) did not build", "\(feature.label) did not build, so nothing can be held to it."))
            }
            picks.append(.datum(feature.id, geometry: geometry, frame: known.interior(of: scope)))
        }
        for corner in pickedCorners {
            guard let thing = known.thing(holding: corner.feature, in: scope) else {
                let name = known.thing(of: corner.feature).map(known.label(of:)) ?? "That corner"
                return .failure(MateRefusal("\(name) is outside \(scopeName)", "\(name) is outside \(scopeName), the part being worked in."))
            }
            let through = contents.feature(corner.feature)?.isInstance == true ? [corner.feature] : []
            let size = evaluation.partSources.values.first { $0.feature == corner.feature }?.info?.diagonal ?? 0
            picks.append(.corner(
                SIMD3<Double>(corner.at), reference: Feature.Mate.Reference(.vertex(corner.corner), through: through),
                of: thing, size: size
            ))
        }
        for origin in pickedOrigins {
            if origin.owner == scope {
                picks.append(.origin(origin.origin, of: nil, frame: known.interior(of: scope)))
                continue
            }
            guard let thing = known.thing(of: origin.owner), thing.id == origin.owner, known.scope(of: thing) == scope else {
                let name = contents.feature(origin.owner)?.label ?? "That origin"
                return .failure(MateRefusal(
                    "\(name) is outside \(scopeName)",
                    "\(name)\u{2019}s \(origin.origin.title) is not of a thing directly in \(scopeName), the part being worked in."
                ))
            }
            picks.append(.origin(origin.origin, of: thing, frame: known.standing(of: thing)))
        }
        return reading ? nil : .success(picks)
    }

    /// What the kernel said the faces and edges of `source` are, of the
    /// solid drawn now; otherwise asked for, and nil until it answers.
    private func mateLandmarks(of source: PartSource) -> ReadLandmarks? {
        if let read = mateLandmarks[source.feature], read.info == source.info { return read }
        if let asked = mateLandmarksAsked[source.feature], asked == source.info { return nil }
        mateLandmarksAsked[source.feature] = source.info
        let evaluator = evaluator, feature = source.feature, info = source.info
        Task { [weak self] in
            let built = await evaluator.landmarks(of: [feature])
            self?.mateLandmarks[feature] = ReadLandmarks(landmarks: built[feature]?.landmarks, info: built[feature]?.info ?? info)
        }
        return nil
    }

    /// The mate Assemble would make of what is picked, or the mates where
    /// two or three of each thing are picked: of `kinds` or the kinds they
    /// call for; or why it would make none. Nil while what a face picked is
    /// has still to be read.
    func mateProposal(_ kinds: [Feature.Mate.Kind]? = nil) -> Result<MateProposal, MateRefusal>? {
        let contents = current
        guard let picked = matePicks(in: contents) else { return nil }
        switch picked {
        case let .failure(refusal):
            return .failure(refusal)
        case let .success(picks):
            return contents.mateProposal(between: picks, kinds: kinds, in: mateScope(in: contents), geometry: evaluation.mates)
        }
    }

    /// Makes what Assemble offers, as one step: the held thing goes where
    /// the mates put it, gliding there on the canvas (`glideThings`), and
    /// they are selected, so the inspector can flip or reverse one. What
    /// is refused says why.
    func assembleSelection(_ kinds: [Feature.Mate.Kind]? = nil) {
        guard let result = mateProposal(kinds) else {
            status = "What is picked is still being read: try again in a moment."
            return
        }
        let proposal: MateProposal
        switch result {
        case let .failure(refusal):
            status = refusal.reason
            return
        case let .success(made):
            proposal = made
        }
        var geometry = evaluation.mates
        var made = [Feature]()
        var anchored: String?
        var change: (from: DocumentContents, to: DocumentContents)?
        adoptsNewFeatures = false
        commit?(proposal.action) { contents in
            let before = contents
            defer { change = (before, contents) }
            // The first mate of a part: its first thing is anchored, so
            // that what is mated has something that stays put to go to.
            if let anchor = contents.anchorFirst(in: proposal.scope) {
                geometry[anchor.feature.id] = anchor.ends
                anchored = contents.things.label(of: anchor.ends.held)
            }
            for pair in proposal.pairs {
                let feature = contents.add(.mate(pair.mate), named: pair.mate.kind.title)
                contents.features[contents.features.count - 1].container = proposal.scope
                geometry[feature.id] = pair.ends
                made.append(feature)
            }
            contents.settle(with: geometry)
            // Which way round is read off the faces as built, which the
            // thing now stands in line with.
            for feature in made {
                if let index = contents.features.firstIndex(where: { $0.id == feature.id }), case var .mate(mate) = contents.features[index].kind {
                    mate.isFlipped = nil
                    contents.features[index].kind = .mate(mate)
                }
            }
        }
        adoptsNewFeatures = true
        guard !made.isEmpty else { return }
        if let change { glideThings(from: change.from, to: change.to) }
        subSelection = []
        letGoOfOrigins()
        pickedCorners = []
        selection = Set(made.map(\.id))
        let names = ListFormatter.localizedString(byJoining: made.map(\.label))
        status = "\(proposal.heldLabel) is held to \(proposal.targetLabel) by \(names)."
            + (anchored.map { " \($0) is anchored, and stays where it is: delete Anchored to let it move." } ?? "")
    }

    /// The one thing selected whole, where it is beside others in its
    /// part: what Anchor is of.
    func anchorable(in contents: DocumentContents) -> Thing? {
        guard editing == nil, subSelection.isEmpty, pickedOrigins.isEmpty, pickedCorners.isEmpty else { return nil }
        let known = contents.things
        var found = Set<Thing>()
        if bodySelection.isEmpty {
            for id in selection {
                guard let feature = contents.feature(id), feature.isPart || feature.isInstance, let thing = known.thing(of: id)
                else { return nil }
                found.insert(thing)
            }
        } else {
            for tip in bodySelection {
                guard let thing = known.thing(of: tip) else { return nil }
                found.insert(thing)
            }
        }
        guard found.count == 1, let thing = found.first, known.things(in: known.scope(of: thing)).count > 1 else { return nil }
        return thing
    }

    /// Anchors what is selected, or lets it go if it is anchored.
    func toggleAnchor() {
        let contents = current
        guard let thing = anchorable(in: contents) else { return }
        let known = contents.things
        let scope = known.scope(of: thing)
        let label = known.label(of: thing)
        if let anchor = contents.anchors(in: scope)[thing] {
            commit?("Free \(label)") { $0.remove([anchor]) }
            status = "\(label) is no longer anchored."
        } else {
            adoptsNewFeatures = false
            commit?("Anchor \(label)") { $0.anchor(thing, in: scope) }
            adoptsNewFeatures = true
            status = "\(label) is anchored: it stays where it is, and what is mated to it goes to it."
        }
    }
}

extension DocumentView {
    /// Anchor: with one thing selected whole, beside others in its part,
    /// whether it is kept where it stands. On while it is.
    var anchorItem: RailItem? {
        guard let thing = session.anchorable(in: contents) else { return nil }
        let known = contents.things
        let isOn = contents.anchors(in: known.scope(of: thing))[thing] != nil
        var item = RailItem(id: "anchor", title: "Anchor", symbol: Feature.Mate.Kind.anchored.symbolName) { session.toggleAnchor() }
        item.isOn = isOn
        item.help = isOn
            ? "\(known.label(of: thing)) is anchored: no mate moves it and it is not dragged. Click to let it move."
            : "Keep \(known.label(of: thing)) where it stands: no mate moves it, and what is mated to it goes to it."
        return item
    }

    /// Assemble: with two things' faces or edges picked, the mate they
    /// make, named under the tile with what is held to what; with two or
    /// three of each, the mates; grayed, why there is none. A click makes
    /// it; its menu has the other kinds the picks could be held by.
    var assembleItem: RailItem? {
        guard session.offersAssemble(in: contents) else { return nil }
        let proposed = session.mateProposal()
        var item = RailItem(
            id: "assemble", title: "Assemble", symbol: "link", shortcut: RailShortcut(key: "a"), isEnabled: false
        ) { session.assembleSelection() }
        // What else they could be: other kinds for one mate, other sets of
        // kinds for several.
        let others: [[Feature.Mate.Kind]]
        switch proposed {
        case nil:
            item.subtitle = "Reading what is picked…"
            item.help = "What the faces picked are is being read."
            others = []
        case let .success(proposal)?:
            item.symbol = proposal.mate.kind.symbolName
            item.subtitle = proposal.brief
            item.isEnabled = true
            let then = proposal.freedom.map { " What is left to \(proposal.heldLabel): \($0.words)." } ?? ""
            item.help = "Hold \(proposal.heldLabel) to \(proposal.targetLabel), \(proposal.title.lowercased()): \(proposal.heldLabel) moves to meet it."
                + (proposal.isRedundant ? " The mates there are hold it so already." : "") + then
            others = proposal.sets.isEmpty ? proposal.kinds.map { [$0] } : proposal.sets
        case let .failure(refusal)?:
            item.subtitle = refusal.brief
            item.help = refusal.reason
            others = refusal.sets.isEmpty ? refusal.kinds.map { [$0] } : refusal.sets
        }
        // Each said as the tile says it.
        if others.count > 1 {
            item.menu = others.map { kinds in
                let each = kinds == others.first ? proposed : session.mateProposal(kinds)
                var entry = RailItem(
                    id: "assemble." + kinds.map(\.rawValue).joined(separator: "+"), title: Feature.Mate.Kind.title(of: kinds),
                    symbol: kinds[0].symbolName, isEnabled: false
                ) { session.assembleSelection(kinds) }
                switch each {
                case let .success(proposal)?:
                    entry.isEnabled = true
                    entry.help = proposal.brief
                case let .failure(refusal)?:
                    entry.help = refusal.reason
                case nil:
                    break
                }
                return entry
            }
            item.isSplit = true
            item.keepsMenu = true
            let names = others.dropFirst().map(Feature.Mate.Kind.title(of:)).joined(separator: ", ")
            if item.isEnabled {
                item.help = (item.help ?? "") + " Right-click or hold for \(names)."
            } else if item.opensMenuDisabled {
                let usable = item.menu.filter(\.isEnabled).map(\.title).joined(separator: " or ")
                item.help = (item.help ?? "") + " Click for the other kinds: \(usable) can hold them."
            }
        }
        return item
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

// Rows of the sidebar's tree taken somewhere else in it.
//
// The tree is read from the history (FeatureTree.swift), so a row is put
// somewhere by changing what the tree is read from: the order of the
// history, the part a thing says it is in, the body a sketch says it is
// in, and, for a feature taken up or down its own body, which solid each
// feature of the body changes.
//
// Not every place can be had. The history is kept a body at a time and a
// part at a time, each feature after what it names (PartOrder.swift), and a
// feature cannot come before what it is made from. So a row is put where it
// was asked to go, the history is put in the order it is kept in, and the
// tree is read again: where the row is not then where it was asked to be,
// it cannot go there, and nothing is changed.

/// Where rows dragged in the tree are let go of, by the row there
/// (`FeatureNode.id`).
public enum TreeSpot: Hashable, Sendable {
    /// Beside a row, as what comes just before it or just after it.
    case before(String)
    case after(String)
    /// In a part or a body, after what is in it; with nil, in no part.
    case into(String?)
}

extension Feature {
    /// Has it change `solid` in place of the solid it changes. Nothing for
    /// what changes none.
    mutating func retarget(to solid: UUID) {
        guard target != nil else { return }
        switch kind {
        case var .extrude(extrude):
            extrude.target = solid
            kind = .extrude(extrude)
        case var .revolve(revolve):
            revolve.target = solid
            kind = .revolve(revolve)
        case var .helix(helix):
            helix.target = solid
            kind = .helix(helix)
        case var .hole(hole):
            hole.target = solid
            kind = .hole(hole)
        case var .thread(thread):
            thread.target = solid
            kind = .thread(thread)
        case var .boolean(boolean):
            boolean.target = solid
            kind = .boolean(boolean)
        case var .fillet(blend):
            blend.target = solid
            kind = .fillet(blend)
        case var .chamfer(blend):
            blend.target = solid
            kind = .chamfer(blend)
        case var .shell(shell):
            shell.target = solid
            kind = .shell(shell)
        case var .defeature(defeature):
            defeature.target = solid
            kind = .defeature(defeature)
        case var .offset(offset):
            offset.target = solid
            kind = .offset(offset)
        case var .moveFaces(moveFaces):
            moveFaces.target = solid
            kind = .moveFaces(moveFaces)
        case var .fullRound(fullRound):
            fullRound.target = solid
            kind = .fullRound(fullRound)
        case var .draft(draft):
            draft.target = solid
            kind = .draft(draft)
        case var .surface(surface):
            surface.target = solid
            kind = .surface(surface)
        case var .sweep(sweep):
            sweep.target = solid
            kind = .sweep(sweep)
        case var .loft(loft):
            loft.target = solid
            kind = .loft(loft)
        case var .move(move):
            move.target = solid
            kind = .move(move)
        case var .mirror(mirror):
            mirror.target = solid
            kind = .mirror(mirror)
        case var .mirrored(mirrored):
            mirrored.target = solid
            kind = .mirrored(mirrored)
        case var .linearPattern(pattern):
            pattern.target = solid
            kind = .linearPattern(pattern)
        case var .polarPattern(pattern):
            pattern.target = solid
            kind = .polarPattern(pattern)
        case var .scaledPattern(pattern):
            pattern.target = solid
            kind = .scaledPattern(pattern)
        case var .step(step):
            step.replacing = solid
            kind = .step(step)
        case var .bend(bend):
            bend.target = solid
            kind = .bend(bend)
        default:
            break
        }
    }

    /// Whether it is listed with a study and not in the model's tree: what
    /// light is followed with, and what a study is and is solved with.
    var isListedWithStudies: Bool {
        switch kind {
        case .source, .detector, .thermal, .heat, .structural: true
        default: false
        }
    }
}

/// Where each row of a tree is in it.
private struct TreePlaces {
    struct Place {
        var node: FeatureNode
        /// The row it is under; nil at the top.
        var parent: String?
    }

    var places = [String: Place]()
    /// The rows under each row, in order; those at the top under nil.
    var children = [String?: [String]]()
    /// Every row, in the order the tree lists them.
    var order = [String]()

    init(_ tree: [FeatureNode]) {
        func walk(_ nodes: [FeatureNode], under parent: String?) {
            for node in nodes {
                places[node.id] = Place(node: node, parent: parent)
                children[parent, default: []].append(node.id)
                order.append(node.id)
                walk(node.children, under: node.id)
            }
        }
        walk(tree, under: nil)
    }

    /// Whether a row is under another, however far.
    func isUnder(_ row: String, anyOf rows: Set<String>) -> Bool {
        var at = places[row]?.parent
        while let next = at {
            if rows.contains(next) { return true }
            at = places[next]?.parent
        }
        return false
    }
}

/// What a row that is dragged takes with it.
private enum TreeUnit: Hashable {
    /// A part, with all that is in it; an instance.
    case part(UUID)
    case instance(UUID)
    /// A body, by the feature it starts from, with all it is made from.
    case body(UUID)
    /// A sketch, a datum or a binder that nothing has used.
    case loose(UUID)
    /// One feature of a body, taken up or down the body.
    case step(UUID, body: UUID)

    var root: UUID {
        switch self {
        case let .part(id), let .instance(id), let .body(id), let .loose(id), let .step(id, _): id
        }
    }

    /// The row it has, in a tree read after it was moved.
    func row(in places: TreePlaces) -> String? {
        let body = "body-\(root.uuidString)"
        if case .body = self, places.places[body] != nil { return body }
        return places.places[root.uuidString] == nil ? nil : root.uuidString
    }
}

extension DocumentContents {
    /// The features that each need another of them, which no order builds.
    private var ringed: Set<UUID> {
        var position = [UUID: Int](minimumCapacity: features.count)
        for (index, feature) in features.enumerated() { position[feature.id] = index }
        let named = Dictionary(features.map { ($0.name, $0.id) }, uniquingKeysWith: { first, _ in first })
        let shown = shownByTools
        let needs = features.map { feature in
            Array(Set((feature.mentions(named) + (shown[feature.id] ?? [])).compactMap { position[$0] }))
        }
        let rings = NeedOrder.sorted(features.count) { needs[$0] }.rings
        return Set(rings.joined().map { features[$0].id })
    }

    /// What dragging a row takes: nil for a row that goes where something
    /// else does (a sketch a pad was made from, a solid a boolean used up, a
    /// decal), or that is listed elsewhere (a mate, a study).
    private func unit(of row: String, in places: TreePlaces, chains: [UUID: FeatureBody]) -> TreeUnit? {
        guard let place = places.places[row] else { return nil }
        let parent = place.parent.flatMap { places.places[$0]?.node }
        // Under a part, or under nothing.
        var isAtLevel = parent == nil
        if case let .feature(holder)? = parent?.content, holder.isPart { isAtLevel = true }
        switch place.node.content {
        case .constraints:
            return nil
        case let .body(_, base, _):
            return isAtLevel ? .body(base) : nil
        case let .feature(feature):
            if feature.isPart { return .part(feature.id) }
            if feature.isMate || feature.isDecal || feature.isListedWithStudies { return nil }
            if case let .body(_, base, _)? = parent?.content {
                if chains[feature.id]?.base == base { return .step(feature.id, body: base) }
                return feature.isSketch || feature.isDatum || feature.isBinder || feature.isNote ? .loose(feature.id) : nil
            }
            guard isAtLevel else { return nil }
            if feature.isInstance { return .instance(feature.id) }
            if feature.isSketch || feature.isDatum || feature.isBinder || feature.isNote { return .loose(feature.id) }
            return chains[feature.id]?.base == feature.id ? .body(feature.id) : nil
        }
    }

    /// The document with the rows `rows` of its tree taken to `spot`, in
    /// the order it is kept in; nil where they cannot go there, or are
    /// there already.
    ///
    /// Beside a row at the top or in a part goes a body, a part, an
    /// instance, or a sketch or a datum nothing has used: into the part
    /// that row is in, where it stands in the document
    /// (`move(_:into:)`), and before or after that row in the history.
    /// Beside a row of a body goes a sketch or a datum, which is then in
    /// that body, or another feature of the same body, which is then done
    /// to the body earlier or later: each feature of the body changes the
    /// solid the one before it left, in the order they are now in.
    public func placing(_ rows: [String], at spot: TreeSpot) -> DocumentContents? {
        let places = TreePlaces(tree)
        var chains = [UUID: FeatureBody]()
        for body in bodies {
            for id in body.features { chains[id] = body }
        }
        let dragged = Set(rows)
        // One under another that is dragged goes with that one.
        var units = [TreeUnit]()
        for row in places.order where dragged.contains(row) && !places.isUnder(row, anyOf: dragged) {
            if let unit = unit(of: row, in: places, chains: chains) { units.append(unit) }
        }
        guard !units.isEmpty else { return nil }

        let beside: (row: String, isAfter: Bool)?
        let holder: String?
        switch spot {
        case let .into(row):
            beside = nil
            holder = row
        case let .before(row):
            beside = (row, false)
            holder = places.places[row]?.parent
        case let .after(row):
            beside = (row, true)
            holder = places.places[row]?.parent
        }
        if let beside {
            // Not beside itself, nor beside what goes with it.
            guard places.places[beside.row] != nil, !dragged.contains(beside.row),
                  !places.isUnder(beside.row, anyOf: dragged) else { return nil }
        }
        guard let holder else { return placing(units, inPart: nil, beside: beside) }
        switch places.places[holder]?.node.content {
        case let .feature(part)? where part.isPart:
            return placing(units, inPart: part.id, beside: beside)
        case let .body(_, base, _)?:
            return placing(units, inBody: base, beside: beside, places: places)
        default:
            return nil
        }
    }

    /// `placing`, at the top or in a part.
    private func placing(_ units: [TreeUnit], inPart part: UUID?, beside: (row: String, isAfter: Bool)?) -> DocumentContents? {
        for unit in units {
            if case .step = unit { return nil }
        }
        var changed = self
        // A sketch said to be in a body is let go of by it.
        let loose = Set(units.compactMap { unit -> UUID? in if case let .loose(id) = unit { id } else { nil } })
        for index in changed.features.indices where loose.contains(changed.features[index].id) {
            changed.features[index].inBody = nil
        }
        let partOf = changed.partOf
        let moving = Set(units.map(\.root).filter { partOf[$0] != part })
        if !moving.isEmpty {
            guard changed.canMove(moving, into: part) else { return nil }
            changed.move(moving, into: part)
        }
        if let beside {
            let now = TreePlaces(changed.tree)
            guard let target = now.places[beside.row]?.node else { return nil }
            let membership = changed.bodyMembership
            /// All that a row is of the history: what is under it, and
            /// what is in the body it is.
            func block(_ node: FeatureNode) -> Set<UUID> {
                var ids = Set(node.features)
                let base: UUID? = switch node.content {
                case let .body(_, base, _): base
                case let .feature(feature): feature.isPart ? nil : feature.id
                case .constraints: nil
                }
                if let base {
                    for (id, body) in membership where body == base { ids.insert(id) }
                }
                return ids
            }
            var carried = Set<UUID>()
            for unit in units {
                guard let row = unit.row(in: now), let node = now.places[row]?.node else { return nil }
                carried.formUnion(block(node))
            }
            let anchor = block(target).subtracting(carried)
            let taken = changed.features.filter { carried.contains($0.id) }
            var rest = changed.features.filter { !carried.contains($0.id) }
            let at = rest.indices.filter { anchor.contains(rest[$0].id) }
            guard let first = at.first, let last = at.last else { return nil }
            rest.insert(contentsOf: taken, at: beside.isAfter ? last + 1 : first)
            changed.features = rest
        }
        return settled(changed, units, under: part?.uuidString, beside: beside)
    }

    /// `placing`, in a body.
    private func placing(
        _ units: [TreeUnit], inBody base: UUID, beside: (row: String, isAfter: Bool)?, places: TreePlaces
    ) -> DocumentContents? {
        let holder = "body-\(base.uuidString)"
        guard let body = bodies.first(where: { $0.base == base }), places.places[holder] != nil else { return nil }
        var steps = [UUID](), loose = [UUID]()
        for unit in units {
            switch unit {
            case let .step(id, of): if of == base { steps.append(id) } else { return nil }
            case let .loose(id): loose.append(id)
            default: return nil
            }
        }
        // A feature goes beside another in its body, not only into it.
        guard beside != nil || steps.isEmpty else { return nil }
        var changed = self
        if !loose.isEmpty {
            // Into the part the body is in, where it stands; then into the body.
            let partOf = changed.partOf
            let home = partOf[base]
            let moving = Set(loose.filter { partOf[$0] != home })
            if !moving.isEmpty {
                guard changed.canMove(moving, into: home) else { return nil }
                changed.move(moving, into: home)
            }
            for index in changed.features.indices where loose.contains(changed.features[index].id) {
                changed.features[index].inBody = base
            }
        }
        // The body's rows in the order asked for.
        let carried = units.map(\.root.uuidString)
        var order = (places.children[holder] ?? []).filter { !carried.contains($0) }
        var at = order.count
        if let beside {
            guard let found = order.firstIndex(of: beside.row),
                  case let .feature(target)? = places.places[beside.row]?.node.content, !target.isDecal else { return nil }
            at = beside.isAfter ? found + 1 : found
        }
        order.insert(contentsOf: carried, at: at)

        // Each feature of the body changes what the one before it left.
        let inChain = Set(body.features)
        let listed = order.compactMap { UUID(uuidString: $0) }.filter(inChain.contains)
        // What has no row leads: a body with nothing made in it yet.
        let chain = body.features.filter { !listed.contains($0) } + listed
        if chain != body.features {
            guard !steps.isEmpty, chain.first == body.base else { return nil }
            for (before, id) in zip(chain, chain.dropFirst()) {
                guard let index = changed.features.firstIndex(where: { $0.id == id }) else { return nil }
                guard changed.features[index].target != nil else { return nil }
                if changed.features[index].target != before { changed.features[index].retarget(to: before) }
            }
            // What used the body from outside uses it as it now ends.
            if let was = body.features.last, let now = chain.last, was != now {
                for index in changed.features.indices where !inChain.contains(changed.features[index].id) {
                    changed.features[index].replaceInputs { $0 == was ? now : $0 }
                }
                for index in changed.drawings.indices {
                    changed.drawings[index].mapBodies { $0 == was ? now : $0 }
                }
                // And the body is shown or hidden as it was, which is
                // said of the solid it ends with.
                if let old = changed.features.firstIndex(where: { $0.id == was }),
                   let new = changed.features.firstIndex(where: { $0.id == now }) {
                    let hidden = changed.features[old].isHidden
                    changed.features[old].isHidden = changed.features[new].isHidden
                    changed.features[new].isHidden = hidden
                }
            }
        }
        // And each is in the history where its row is: after the row
        // before it, or before the one after.
        for row in carried {
            guard let id = UUID(uuidString: row), let from = changed.features.firstIndex(where: { $0.id == id }),
                  let place = order.firstIndex(of: row) else { return nil }
            let feature = changed.features.remove(at: from)
            if place > 0, let before = UUID(uuidString: order[place - 1]),
               let index = changed.features.firstIndex(where: { $0.id == before }) {
                changed.features.insert(feature, at: index + 1)
            } else if place + 1 < order.count, let after = UUID(uuidString: order[place + 1]),
                      let index = changed.features.firstIndex(where: { $0.id == after }) {
                changed.features.insert(feature, at: index)
            } else {
                changed.features.insert(feature, at: from)
            }
        }
        return settled(changed, units, under: holder, beside: beside)
    }

    /// `changed` in the order a history is kept in, if `units` are then
    /// where they were asked to be: under `holder`, and next to the row
    /// `beside` on the side asked for. Nil where they are not, where
    /// nothing has changed, or where features now each need another.
    private func settled(
        _ changed: DocumentContents, _ units: [TreeUnit], under holder: String?, beside: (row: String, isAfter: Bool)?
    ) -> DocumentContents? {
        let changed = changed.inBodyOrder().inPartOrder()
        guard changed.features != features else { return nil }
        guard changed.ringed.isSubset(of: ringed) else { return nil }
        let now = TreePlaces(changed.tree)
        var rows = [String]()
        for unit in units {
            guard let row = unit.row(in: now), now.places[row]?.parent == holder else { return nil }
            rows.append(row)
        }
        guard let beside else { return changed }
        // Among the rows the list shows there.
        let listedRows = (now.children[holder] ?? []).filter { row in
            switch now.places[row]?.node.content {
            case let .feature(feature)?: !feature.isListedWithStudies && !feature.isMate
            case .body?: true
            default: false
            }
        }
        guard let target = listedRows.firstIndex(of: beside.row) else { return nil }
        let window = beside.isAfter
            ? listedRows[(target + 1)...].prefix(rows.count) : listedRows[..<target].suffix(rows.count)
        return Set(window) == Set(rows) ? changed : nil
    }

    /// The rows of the tree that are made of `added` and nothing else,
    /// each the outermost that is: what was put into the document by what
    /// added those features.
    public func rows(madeOf added: Set<UUID>) -> [FeatureNode] {
        var found = [FeatureNode]()
        func walk(_ nodes: [FeatureNode]) {
            for node in nodes {
                if case .constraints = node.content {
                    walk(node.children)
                } else if !node.features.isEmpty, node.features.allSatisfy(added.contains) {
                    found.append(node)
                } else {
                    walk(node.children)
                }
            }
        }
        walk(tree)
        return found
    }
}

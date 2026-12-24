// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

// The history as a tree, the way PartDesign shows one.
//
// Nothing here is stored. The document is still a flat history in build
// order; this reads the structure that order already has. A feature that
// changes a solid follows the feature that made it, so the features that
// worked on one solid in turn form a chain — a body — and what a feature
// consumed on the way (the sketch a pad swept, the solids a boolean cut
// with) hangs under it.

/// One row of the tree: a body, a feature, or the constraints of a part
/// or of the document.
public struct FeatureNode: Identifiable, Hashable, Sendable {
    public enum Content: Hashable, Sendable {
        /// A solid and everything done to it since. `base` is the feature it
        /// started from, which is what identifies it; `tip` is the last, the
        /// one whose solid is the body's.
        case body(label: String, base: UUID, tip: UUID)
        case feature(Feature)
        /// The mates made in a part, or with nil in the document, under
        /// it: at the end of where they were made, as an assembly keeps
        /// its mates, and not among the bodies they hold.
        case constraints(scope: UUID?)
    }

    public var content: Content
    public var children: [FeatureNode]

    public var id: String {
        switch content {
        case let .body(_, base, _): "body-\(base.uuidString)"
        case let .feature(feature): feature.id.uuidString
        case let .constraints(scope): "constraints-\(scope?.uuidString ?? "document")"
        }
    }

    /// The feature a row stands for: its own, or a body's tip; for the
    /// constraints of a part, the part, and for the document's, none
    /// (`noFeature`).
    public var featureID: UUID {
        switch content {
        case let .body(_, _, tip): tip
        case let .feature(feature): feature.id
        case let .constraints(scope): scope ?? Self.noFeature
        }
    }

    /// The id of no feature.
    public static let noFeature = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    public var isBody: Bool {
        if case .body = content { true } else { false }
    }

    /// Every feature in or under this row.
    public var features: [UUID] {
        var found = [UUID]()
        if case let .feature(feature) = content { found.append(feature.id) }
        for child in children { found += child.features }
        // A body with nothing in it yet has no row for what it starts from.
        if case let .body(_, base, tip) = content, base == tip, !found.contains(base) { found.insert(base, at: 0) }
        return found
    }

    /// Whether this is the row of a body with nothing made in it yet
    /// (`Feature.EmptyBody`): none of the rows under it is what it starts
    /// from.
    public var isEmptyBody: Bool {
        guard case let .body(_, base, tip) = content, base == tip else { return false }
        func has(_ node: FeatureNode) -> Bool {
            if case let .feature(feature) = node.content, feature.id == base { return true }
            return node.children.contains(where: has)
        }
        return !children.contains(where: has)
    }
}

/// How a body's solid is drawn and gives off heat, which the body says
/// once for all of it, as it says what it is made of: each nil for its
/// material's, or for a film, the study's.
public struct BodyLook: Hashable, Sendable {
    public var color: SIMD3<Float>?
    /// How much of what is behind it its surface hides, from 0 to 1.
    public var opacity: Double?
    /// How well its surface radiates heat, from 0 to 1.
    public var emissivity: Double?
    /// W/(m²·K) its surfaces lose to the air beside them, where a thermal
    /// study convects from the parts. 0 passes none.
    public var film: Double?

    public init(color: SIMD3<Float>? = nil, opacity: Double? = nil, emissivity: Double? = nil, film: Double? = nil) {
        self.color = color
        self.opacity = opacity
        self.emissivity = emissivity
        self.film = film
    }

    public var isEmpty: Bool { color == nil && opacity == nil && emissivity == nil && film == nil }

    /// This, with what `later` says in place of what it says.
    func over(_ later: BodyLook) -> BodyLook {
        BodyLook(
            color: later.color ?? color, opacity: later.opacity ?? opacity,
            emissivity: later.emissivity ?? emissivity, film: later.film ?? film
        )
    }
}

extension Feature {
    /// What it says of how its body's solid is drawn and gives off heat.
    public var look: BodyLook {
        get { BodyLook(color: color, opacity: opacity, emissivity: emissivity, film: film) }
        set {
            color = newValue.color
            opacity = newValue.opacity
            emissivity = newValue.emissivity
            film = newValue.film
        }
    }
}

/// A solid and what was built on it: the features of one chain, in order.
public struct FeatureBody: Hashable, Sendable {
    public var label: String
    public var features: [UUID]
    /// Whether the tree gives it a row of its own. One primitive or import
    /// with nothing done to it is just itself, and so is a single feature
    /// that only exists to be another solid's tool.
    public var isShown = true
    public var base: UUID { features[0] }
    public var tip: UUID { features[features.count - 1] }
}

/// What is worked out of a history alone — its bodies, the part each
/// feature is in, where each stands — kept for the last few histories it
/// was asked of. A window asks these of the one document dozens of times
/// at every edit, from its toolbars, its menus, its lists and its
/// inspector, and each is a pass or several over the history: in a
/// document of hundreds of parts that was most of what letting go of a
/// move cost.
///
/// A history is known again by its being the same array, not one equal to
/// it: the copies of a document that views and the session hand about
/// share the one, and telling two apart costs nothing. One kept here
/// cannot be changed where it is, so the same array is the same history.
enum HistoryMemo {
    private struct Kept {
        var features: [Feature]
        var made: [String: any Sendable]
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var kept = [Kept]()
    /// How many histories are kept: the document before an edit and after,
    /// the one built, and a few that the edit made on its way.
    private static let room = 8

    private static func isSame(_ a: [Feature], _ b: [Feature]) -> Bool {
        a.count == b.count && a.withUnsafeBufferPointer { a in b.withUnsafeBufferPointer { a.baseAddress == $0.baseAddress } }
    }

    static func made<Value: Sendable>(_ what: String, of features: [Feature], _ make: () -> Value) -> Value {
        guard !features.isEmpty else { return make() }
        lock.lock()
        if let found = kept.last(where: { isSame($0.features, features) })?.made[what] as? Value {
            lock.unlock()
            return found
        }
        lock.unlock()
        // Made with nothing held: what is made asks for others of these.
        let value = make()
        lock.lock()
        defer { lock.unlock() }
        if let index = kept.lastIndex(where: { isSame($0.features, features) }) {
            kept[index].made[what] = value
        } else {
            if kept.count >= room { kept.removeFirst() }
            kept.append(Kept(features: features, made: [what: value]))
        }
        return value
    }
}

extension DocumentContents {
    /// The bodies in the document, in the order they start.
    ///
    /// Every feature that makes or changes a solid is in exactly one. A
    /// feature whose target another feature has already built on starts a
    /// body of its own rather than forking one: a solid has one successor.
    public var bodies: [FeatureBody] {
        HistoryMemo.made("bodies", of: features) { madeBodies }
    }

    private var madeBodies: [FeatureBody] {
        var successor = [UUID: UUID]()
        var continues = Set<UUID>()
        // Looked up in a set: finding each target by walking the history
        // made this the square of its length, and a list of a few hundred
        // imported parts asks for it often.
        let present = Set(features.map(\.id))
        // One that is named as a body starts that body, whatever it is built
        // onto: a body may start from another's solid.
        for feature in features {
            if let target = feature.target, successor[target] == nil, present.contains(target), feature.bodyName == nil {
                successor[target] = feature.id
                continues.insert(feature.id)
            }
        }
        var tools = Set<UUID>()
        for feature in features {
            for input in feature.tools { tools.insert(input) }
        }
        // One with no name of its own is numbered past those that have one.
        let named = Set(features.compactMap(\.bodyName))
        var unnamed = 0
        var bodies = [FeatureBody]()
        // A decal is on a solid and is none: nothing is built onto it. Nor
        // is a binder, which is what another body made.
        // Nor is a datum, which is no solid.
        // Nor is a note.
        for feature in features where !feature.isSketch && !feature.isDecal && !feature.isBinder && !feature.isDatum && !feature.isMate
            && !feature.isNote
            && !continues.contains(feature.id) {
            var chain = [feature.id]
            while let next = successor[chain[chain.count - 1]] { chain.append(next) }
            var isShown = chain.count > 1 || feature.bodyName != nil || feature.bodyValues != nil || feature.isEmptyBody
            if !isShown, !tools.contains(feature.id) {
                switch feature.kind {
                case .extrude, .revolve, .helix, .sweep, .loft, .sheet: isShown = true
                default: break
                }
            }
            var label = feature.bodyName
            if label == nil, isShown {
                repeat { unnamed += 1 } while named.contains(unnamed == 1 ? "Body" : "Body \(unnamed)")
                label = unnamed == 1 ? "Body" : "Body \(unnamed)"
            }
            bodies.append(FeatureBody(label: label ?? feature.label, features: chain, isShown: isShown))
        }
        return bodies
    }

    /// The body a feature belongs to.
    public func body(containing id: UUID) -> FeatureBody? {
        let bodies = self.bodies
        // Which body each feature is in, the first where two have it.
        let places: [UUID: Int] = HistoryMemo.made("bodyPlaces", of: features) {
            var places = [UUID: Int]()
            for (index, body) in bodies.enumerated() {
                for id in body.features where places[id] == nil { places[id] = index }
            }
            return places
        }
        return places[id].map { bodies[$0] }
    }

    /// Makes all of the body a feature is in of one material, or of none:
    /// said once, where the body starts, and by nothing later in it, which
    /// would say otherwise for what comes after. A feature in no body (a
    /// decal, a sketch) is given it itself.
    public mutating func setMaterial(_ material: PartMaterial?, ofBodyContaining id: UUID) {
        let members = Set(body(containing: id)?.features ?? [id])
        let base = body(containing: id)?.base ?? id
        for index in features.indices where members.contains(features[index].id) {
            features[index].material = features[index].id == base ? material : nil
        }
    }

    /// What a body says of how its solid is drawn and gives off heat: the
    /// last of its features to say each, which is where it starts once it
    /// has been said for the body (`setLook(_:ofBodyContaining:)`).
    public func look(of body: FeatureBody) -> BodyLook {
        var look = BodyLook()
        for id in body.features {
            guard let said = feature(id)?.look else { continue }
            look = look.over(said)
        }
        return look
    }

    /// For every feature of a body, what the body says (`look(of:)`), so
    /// that whichever of its features is drawn is drawn as the body is.
    public var bodyLooks: [UUID: BodyLook] {
        var byID = [UUID: Feature]()
        for feature in features { byID[feature.id] = feature }
        var looks = [UUID: BodyLook]()
        for body in bodies {
            var look = BodyLook()
            for id in body.features { if let said = byID[id]?.look { look = look.over(said) } }
            guard !look.isEmpty else { continue }
            for id in body.features { looks[id] = look }
        }
        return looks
    }

    /// Gives the whole body a feature is in `look`, said once where the
    /// body starts and by nothing later in it, as its material is.
    public mutating func setLook(_ look: BodyLook, ofBodyContaining id: UUID) {
        let members = Set(body(containing: id)?.features ?? [id])
        let base = body(containing: id)?.base ?? id
        for index in features.indices where members.contains(features[index].id) {
            features[index].look = features[index].id == base ? look : BodyLook()
        }
    }

    /// Says each body's material and look once, where it starts: what the
    /// last of its features to say each said. What is read from another
    /// program's file may have them on any of a body's features.
    public mutating func gatherBodySettings() {
        var at = [UUID: Int]()
        for (index, feature) in features.enumerated() { at[feature.id] = index }
        for body in bodies where body.features.count > 1 {
            let indices = body.features.compactMap { at[$0] }
            guard indices.dropFirst().contains(where: { features[$0].material != nil || !features[$0].look.isEmpty })
            else { continue }
            var look = BodyLook()
            var material: PartMaterial?
            for index in indices {
                look = look.over(features[index].look)
                material = features[index].material ?? material
            }
            for (place, index) in indices.enumerated() {
                features[index].look = place == 0 ? look : BodyLook()
                features[index].material = place == 0 ? material : nil
            }
        }
    }

    /// The sketch of each hole that goes on from another (`Hole.startsAtEntry`),
    /// by the hole: it is the other's, wherever the two bodies come in the
    /// history. A sketch that only such holes are at is not among them.
    private var continuedSketches: [UUID: UUID] {
        var found = [UUID: UUID]()
        for feature in features {
            if case let .hole(hole) = feature.kind, hole.startsAtEntry { found[feature.id] = hole.sketch }
        }
        guard !found.isEmpty else { return found }
        var owned = Set<UUID>()
        for feature in features where found[feature.id] == nil { owned.formUnion(feature.tools) }
        return found.filter { owned.contains($0.value) }
    }

    /// The history as PartDesign shows it: bodies, the features of each in
    /// order, and under each feature what it was made from; and the mates
    /// of each part, and of the document, in a row at the end of it.
    public var tree: [FeatureNode] {
        let bodies = self.bodies
        var bodyOfTip = [UUID: FeatureBody]()
        var bodyOf = [UUID: FeatureBody]()
        for body in bodies {
            bodyOfTip[body.tip] = body
            for id in body.features { bodyOf[id] = body }
        }
        // What some feature consumed other than the solid it changes: these
        // are shown under their consumer, not on their own.
        var consumed = Set<UUID>()
        for feature in features {
            for input in feature.tools { consumed.insert(input) }
        }
        let continued = continuedSketches
        var placed = Set<UUID>()
        // Looked up by id at every row: by a table, not by going through
        // the history each time, which on a long one is most of the work.
        let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A decal is listed with the body it is on, after what built it.
        var decals = [UUID: [Feature]]()
        for feature in features {
            guard case let .decal(decal) = feature.kind, let body = bodyOf[decal.on] else { continue }
            decals[body.base, default: []].append(feature)
        }
        // A sketch, a datum or a binder that is in a body (`bodyMembership`:
        // drawn there, or said in its braces to be there) and that nothing
        // has used up yet is listed in the body, where it comes in the
        // history; once something uses it, it is under that instead.
        let historyIndex = Dictionary(features.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        var within = [UUID: [Feature]]()
        let unused = features.filter { ($0.isSketch || $0.isDatum || $0.isBinder || $0.isNote) && !consumed.contains($0.id) }
        if !unused.isEmpty, bodies.contains(where: \.isShown) {
            let membership = bodyMembership
            for feature in unused {
                guard let base = membership[feature.id], let body = bodyOf[base], body.base == base, body.isShown else { continue }
                within[base, default: []].append(feature)
            }
        }
        let inBodies = Set(within.values.joined().map(\.id))

        func node(for body: FeatureBody) -> FeatureNode {
            // An empty body is its row and no feature under it.
            if byID[body.base]?.isEmptyBody == true { placed.insert(body.base) }
            var ordered = body.features.compactMap { byID[$0] }.filter { !$0.isEmptyBody }
                .map { (historyIndex[$0.id] ?? 0, node(for: $0)) }
            for member in within[body.base] ?? [] where !placed.contains(member.id) {
                ordered.append((historyIndex[member.id] ?? 0, node(for: member)))
            }
            ordered.sort { $0.0 < $1.0 }
            var rows = ordered.map(\.1)
            for decal in decals[body.base] ?? [] where !placed.contains(decal.id) { rows.append(node(for: decal)) }
            if !body.isShown, rows.count == 1 { return rows[0] }
            return FeatureNode(content: .body(label: body.label, base: body.base, tip: body.tip), children: rows)
        }

        func node(for feature: Feature) -> FeatureNode {
            placed.insert(feature.id)
            var children = [FeatureNode]()
            for input in feature.tools where !placed.contains(input) && continued[feature.id] != input {
                guard let made = byID[input] else { continue }
                if made.isSketch || made.isBinder {
                    children.append(node(for: made))
                } else if let body = bodyOf[input], !body.features.contains(where: placed.contains) {
                    // A solid used as a tool comes with its whole history.
                    children.append(node(for: body))
                }
            }
            return FeatureNode(content: .feature(feature), children: children)
        }

        var roots = [FeatureNode]()
        for feature in features where !placed.contains(feature.id) {
            if feature.isPart { continue }
            if feature.isSketch || feature.isBinder || feature.isDatum || feature.isMate || feature.isNote {
                if !consumed.contains(feature.id), !inBodies.contains(feature.id) { roots.append(node(for: feature)) }
            } else if let body = bodyOf[feature.id], body.base == feature.id, !consumed.contains(body.tip) {
                roots.append(node(for: body))
            }
        }
        // Whatever the walk above could not reach — a tool of something that
        // is itself gone — still has to be somewhere the user can find it.
        for feature in features where !placed.contains(feature.id) {
            if feature.isPart { continue }
            if let body = bodyOf[feature.id] {
                if body.base == feature.id { roots.append(node(for: body)) }
            } else {
                roots.append(node(for: feature))
            }
        }
        // The mates are gathered at the end of where they were made, the
        // part they are in or the document, in a row of their own, in the
        // order of the history.
        func isMate(_ node: FeatureNode) -> Bool {
            if case let .feature(feature) = node.content { feature.isMate } else { false }
        }
        let mates = roots.filter(isMate)
        roots.removeAll(where: isMate)
        func constraints(of scope: UUID?, _ mates: [FeatureNode]) -> [FeatureNode] {
            mates.isEmpty ? [] : [FeatureNode(content: .constraints(scope: scope), children: mates)]
        }
        // Parts hold what is in them, in the order of the history, and are
        // themselves where they come in it.
        let parts = features.filter(\.isPart)
        guard !parts.isEmpty else { return roots + constraints(of: nil, mates) }
        let partOf = self.partOf
        let order = historyIndex
        var held = [UUID: [FeatureNode]]()
        var loose = [FeatureNode]()
        for root in roots {
            // A row is in the part its first feature is in.
            let owner: UUID
            switch root.content {
            case let .body(_, base, _): owner = base
            case let .feature(feature): owner = feature.id
            case .constraints: continue
            }
            if let part = partOf[owner] { held[part, default: []].append(root) } else { loose.append(root) }
        }
        var matesIn = [UUID: [FeatureNode]]()
        var looseMates = [FeatureNode]()
        for mate in mates {
            if let part = partOf[mate.featureID] { matesIn[part, default: []].append(mate) } else { looseMates.append(mate) }
        }
        func position(_ node: FeatureNode) -> Int {
            switch node.content {
            case let .body(_, base, _): order[base] ?? 0
            case let .feature(feature): order[feature.id] ?? 0
            case .constraints: .max
            }
        }
        var building = Set<UUID>()
        // The parts directly in each, in the order of the history.
        var partsIn = [UUID: [Feature]]()
        for inner in parts {
            if let outer = partOf[inner.id] { partsIn[outer, default: []].append(inner) }
        }
        func node(forPart part: Feature) -> FeatureNode {
            building.insert(part.id)
            var children = held[part.id] ?? []
            for inner in partsIn[part.id] ?? [] where !building.contains(inner.id) {
                children.append(node(forPart: inner))
            }
            children.sort { position($0) < position($1) }
            return FeatureNode(content: .feature(part), children: children + constraints(of: part.id, matesIn[part.id] ?? []))
        }
        for part in parts where partOf[part.id] == nil { loose.append(node(forPart: part)) }
        // A part in a ring of parts is in none, and is not lost for it.
        for part in parts where !building.contains(part.id) { loose.append(node(forPart: part)) }
        return loose.sorted { position($0) < position($1) } + constraints(of: nil, looseMates)
    }

    // MARK: Parts

    /// The part each feature is in: its own, or that of the solid it was
    /// built onto, so that a body is where its first feature is.
    public var partOf: [UUID: UUID] {
        HistoryMemo.made("partOf", of: features) { madePartOf }
    }

    private var madePartOf: [UUID: UUID] {
        let parts = Set(features.lazy.filter(\.isPart).map(\.id))
        var found = [UUID: UUID]()
        for feature in features {
            if let container = feature.container, parts.contains(container), container != feature.id {
                found[feature.id] = container
            } else if let target = feature.target, let inherited = found[target] {
                found[feature.id] = inherited
            }
        }
        return found
    }

    /// Where each part stands in the document: its own placement, in that
    /// of the part it is in, and so on out. Only those that stand anywhere
    /// but at the origin, unturned, so a document whose parts were never
    /// moved has none.
    public var partFrames: [UUID: Placement] {
        HistoryMemo.made("partFrames", of: features) { madePartFrames }
    }

    private var madePartFrames: [UUID: Placement] {
        var own = [UUID: Placement]()
        for feature in features {
            if case let .part(part) = feature.kind { own[feature.id] = part.placement }
        }
        guard own.values.contains(where: { !$0.isIdentity }) else { return [:] }
        let partOf = self.partOf
        var found = [UUID: Placement]()
        // A part in a ring of parts is in none: the walk out stops where
        // it comes back on itself.
        func frame(_ id: UUID, _ seen: Set<UUID>) -> Placement {
            if let known = found[id] { return known }
            var whole = own[id] ?? .identity
            if let outer = partOf[id], !seen.contains(outer) {
                whole = frame(outer, seen.union([outer])).then(whole)
            }
            found[id] = whole
            return whole
        }
        for id in own.keys.sorted(by: { $0.uuidString < $1.uuidString }) { _ = frame(id, [id]) }
        return found.filter { !$0.value.isIdentity }
    }

    /// Where the coordinates each feature is given in stand in the
    /// document: the frame of the part it is in, and for what is in a body
    /// that stands somewhere of its own (`Feature.bodyPlacement`), that
    /// body's place in the part. Only for features whose frame is not the
    /// document's own.
    public var frames: [UUID: Placement] { frames(withBodies: true) }

    /// The same, with bodies' own placements, or without: then each
    /// feature's frame is its part's alone.
    public func frames(withBodies: Bool) -> [UUID: Placement] {
        HistoryMemo.made(withBodies ? "frames" : "partFramesOfEach", of: features) { madeFrames(withBodies: withBodies) }
    }

    private func madeFrames(withBodies: Bool) -> [UUID: Placement] {
        let parts = partFrames
        let placed = withBodies && features.contains { $0.bodyPlacement.map { !$0.isIdentity } ?? false }
        guard !parts.isEmpty || placed else { return [:] }
        let partOf = self.partOf
        var found = [UUID: Placement]()
        for (id, part) in partOf {
            if let frame = parts[part] { found[id] = frame }
        }
        guard placed else { return found }
        let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, base) in bodyMembership {
            guard let body = byID[base]?.bodyPlacement, !body.isIdentity else { continue }
            let outer = partOf[base].flatMap { parts[$0] } ?? .identity
            found[id] = outer.then(body)
        }
        return found
    }

    /// The body each feature is in, by the body's first feature: every
    /// feature of the body, the sketches and binders of sketches they are
    /// made from, and the decals on it. What a body's placement moves. A
    /// sketch that two bodies are made from is in the first, and one that
    /// a hole goes on from (`continuedSketches`) in the one it goes on from.
    ///
    /// And what is made from the body for it to go on with: a datum off
    /// one of its faces that it is then built from, and a tool made on it
    /// that it then uses up. A body is built whole (PartOrder.swift), so
    /// those are part of how it is built.
    public var bodyMembership: [UUID: UUID] {
        HistoryMemo.made("bodyMembership", of: features) { madeBodyMembership }
    }

    private var madeBodyMembership: [UUID: UUID] {
        let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var found = [UUID: UUID]()
        let bodies = self.bodies
        for body in bodies {
            for id in body.features where found[id] == nil { found[id] = body.base }
        }
        // What is said to be in a body is in it (`Feature.inBody`): a
        // sketch or a datum, or a solid made there and left apart, with
        // whatever was since built onto that. Said of what starts a body,
        // or it says nothing; and a body is in no other.
        let bases = Set(bodies.lazy.map(\.base))
        var said = [UUID: UUID]()
        for feature in features {
            guard let body = feature.inBody, bases.contains(body), body != feature.id, byID[body]?.inBody == nil else { continue }
            said[feature.id] = body
        }
        for (id, body) in said { found[id] = body }
        for body in bodies {
            guard let outer = said[body.base] else { continue }
            for id in body.features { found[id] = outer }
        }
        // A body of one feature built from nothing, with no name of its
        // own, that only a body's features use, is a tool made in that
        // body: PartDesign's additive box, say.
        //
        // So is an instance that the features of one body use up, a
        // boolean's tool, where it is in the part the body is in: it is
        // where the tool is put for that body, and is given in the body's
        // coordinates, so that the body is the same shape wherever it
        // stands (PartInstances.swift). So is a pattern of bodies that
        // places copies, used up the same way. One that nothing uses up,
        // or that two bodies do, stands in its part where it was put.
        let partOf = features.contains(where: \.showsAgain) ? self.partOf : [:]
        let lone = Set(bodies.lazy.filter { $0.features.count == 1 }.map(\.base))
        var claimed = [UUID: Set<UUID>]()
        // And the bodies whose features use each one up, as a tool.
        var spent = [UUID: Set<UUID>]()
        for body in bodies {
            for id in body.features {
                guard let feature = byID[id] else { continue }
                for input in Set(feature.inputs + feature.tools) where input != id { claimed[input, default: []].insert(body.base) }
                for tool in feature.tools where tool != id { spent[tool, default: []].insert(body.base) }
            }
        }
        let continued = continuedSketches
        for body in bodies {
            // What a solid left apart in a body is made from is in that
            // body with it.
            let owner = said[body.base] ?? body.base
            for id in body.features {
                guard let feature = byID[id] else { continue }
                for input in Set(feature.inputs + feature.tools) where input != id && continued[id] != input {
                    guard let used = byID[input] else { continue }
                    if used.isSketch || used.isBinder {
                        if found[input] == nil || found[input] == input { found[input] = owner }
                    } else if lone.contains(input), used.bodyName == nil, used.inputs.isEmpty, !used.showsAgain,
                              claimed[input] == [body.base], found[input] == input {
                        found[input] = owner
                    } else if used.showsAgain, feature.tools.contains(input), spent[input] == [body.base], claimed[input] == [body.base],
                              found[input] == input, partOf[input] == partOf[body.base] {
                        found[input] = owner
                    }
                }
            }
        }
        // A body that one other body uses up, and that is made from that
        // one, is made in it: a tool sketched on the face it is to cut. A
        // body is built whole, so what is made from it part way, for it to
        // go on with, is part of how it is built.
        let named = Dictionary(features.map { ($0.name, $0.id) }, uniquingKeysWith: { first, _ in first })
        var made = [UUID: UUID]()
        /// The body something is in, as far as is known.
        func top(_ id: UUID) -> UUID? {
            guard let base = found[id] else { return nil }
            return said[base] ?? made[base] ?? base
        }
        var inEach = [UUID: [UUID]]()
        for feature in features {
            if let base = found[feature.id] { inEach[base, default: []].append(feature.id) }
        }
        var holds = Set(bodies.compactMap { said[$0.base] })
        for body in bodies where body.features.contains(where: { spent[$0] != nil }) {
            let base = body.base
            guard let first = byID[base], first.startsSolid, found[base] == base, said[base] == nil,
                  first.bodyPlacement.map(\.isIdentity) ?? true else { continue }
            var users = Set<UUID>()
            for id in body.features { users.formUnion((spent[id] ?? []).compactMap(top)) }
            users.remove(base)
            // One level of them: neither is in a body, or has one in it.
            guard users.count == 1, let outer = users.first, found[outer] == outer, said[outer] == nil, made[outer] == nil,
                  !holds.contains(base), byID[outer]?.container == first.container else { continue }
            let isFromIt = (inEach[base] ?? []).contains { id in
                byID[id]?.mentions(named).contains { top($0) == outer } == true
            }
            if isFromIt {
                made[base] = outer
                holds.insert(outer)
            }
        }
        // What is in a solid that is itself in a body is in that body.
        for (id, base) in found {
            if let outer = said[base] ?? made[base] { found[id] = outer }
        }
        // A datum made from a body that the body is then built from is in
        // it too: a plane off a face that the next sketch is on. So is a
        // sketch or a binder that is, and whatever of those lies between.
        func isBetween(_ feature: Feature) -> Bool { feature.isDatum || feature.isSketch || feature.isBinder }
        let loose = features.filter { isBetween($0) && found[$0.id] == nil }
        if !loose.isEmpty {
            var users = [UUID: [UUID]]()
            for feature in features {
                for input in Set(feature.inputs) where input != feature.id { users[input, default: []].append(feature.id) }
            }
            /// The bodies one of them is made from, and those made from
            /// it, through whatever others of them lie between.
            func bodies(of id: UUID, from: Bool, _ seen: inout Set<UUID>) -> Set<UUID> {
                guard seen.insert(id).inserted, let feature = byID[id] else { return [] }
                var all = Set<UUID>()
                for other in from ? feature.mentions(named) : users[id] ?? [] {
                    if let body = found[other] {
                        all.insert(body)
                    } else if byID[other].map(isBetween) == true {
                        all.formUnion(bodies(of: other, from: from, &seen))
                    }
                }
                return all
            }
            var between = [UUID: UUID]()
            for feature in loose {
                var seen = Set<UUID>()
                let from = bodies(of: feature.id, from: true, &seen)
                guard !from.isEmpty else { continue }
                seen = []
                let both = from.intersection(bodies(of: feature.id, from: false, &seen))
                // The first of them, as the bodies come.
                if let body = features.first(where: { both.contains($0.id) }) { between[feature.id] = body.id }
            }
            for (id, body) in between { found[id] = body }
        }
        for feature in features {
            if case let .decal(decal) = feature.kind, found[feature.id] == nil, let base = found[decal.on] {
                found[feature.id] = base
            }
        }
        return found
    }

    /// Takes the move at the end of a body that only says where the body
    /// stands, as a document before format 4 has, into the body's own
    /// placement: a move of the feature before it, with the body's name,
    /// in the same part. What referred to the move refers to the body's
    /// last feature, which now stands where the move put it.
    ///
    /// A sketch that only a stored shape lists (`StepImport.madeFrom`) was
    /// given where the body put it, being in no body then; it is given in
    /// the body's coordinates now that it is in one. Every other sketch the
    /// body is made from was in them already.
    mutating func foldBodyMoves(called: [UUID: String] = [:]) {
        // A move given in no part is in the one its target is in.
        let partOf = self.partOf
        for body in bodies where body.features.count > 1 {
            guard let baseIndex = features.firstIndex(where: { $0.id == body.base }),
                  let label = features[baseIndex].bodyName, features[baseIndex].bodyPlacement == nil,
                  let tipIndex = features.firstIndex(where: { $0.id == body.tip }),
                  case let .move(move) = features[tipIndex].kind,
                  move.target == body.features[body.features.count - 2],
                  called[body.tip] ?? features[tipIndex].shortName == label, !features[tipIndex].isSuppressed,
                  // Only a move given in numbers: what follows a value
                  // would be lost in the body's placement.
                  features[tipIndex].formulas.isEmpty,
                  partOf[body.tip] == partOf[body.base],
                  canFold(body)
            else { continue }
            let tip = features[tipIndex]
            features[baseIndex].bodyPlacement = move.placement
            if let targetIndex = features.firstIndex(where: { $0.id == move.target }) {
                if features[targetIndex].color == nil { features[targetIndex].color = tip.color }
                if features[targetIndex].opacity == nil { features[targetIndex].opacity = tip.opacity }
                if tip.isHidden { features[targetIndex].isHidden = true }
            }
            // The sketches only a stored shape lists, back into the body.
            let made = Set(body.features.dropLast().flatMap { id in features.first { $0.id == id }?.inputs ?? [] })
            for id in body.features {
                guard case let .step(step)? = features.first(where: { $0.id == id })?.kind else { continue }
                for sketch in step.madeFrom where !made.contains(sketch) {
                    guard let index = features.firstIndex(where: { $0.id == sketch }),
                          case var .sketch(drawn) = features[index].kind, drawn.attachment == nil else { continue }
                    drawn.plane = move.placement.inverse.then(drawn.plane)
                    features[index].kind = .sketch(drawn)
                }
            }
            features.remove(at: tipIndex)
            for index in features.indices { features[index].replaceInputs { $0 == tip.id ? move.target : $0 } }
            for index in drawings.indices {
                drawings[index].mapBodies { $0 == tip.id ? move.target : $0 }
            }
        }
    }

    /// Whether the move at the end of `body` can be its placement with
    /// nothing anywhere coming out otherwise: nothing but an instance, a
    /// decal or a drawing uses the move; what the body is made from is
    /// all in it (its features, their sketches, tools made for it), with
    /// no binder; and nothing outside it uses anything in it. Everything
    /// in it then goes on being given in the same coordinates as one
    /// another, and the placement puts it where the move did.
    private func canFold(_ body: FeatureBody) -> Bool {
        let tip = body.tip
        var membership = bodyMembership
        // As it will be: the move is gone and the body ends before it.
        membership[tip] = nil
        let members = Set(membership.filter { $0.value == body.base }.keys)
        for feature in features where feature.id != tip {
            let uses = Set(feature.inputs + feature.tools)
            if uses.contains(tip) {
                switch feature.kind {
                case .instance, .decal: break
                default: return false
                }
            }
            if members.contains(feature.id) {
                if feature.isBinder { return false }
                for input in uses where input != tip && !members.contains(input) { return false }
                if case .decal = feature.kind { return false }
            } else if !uses.subtracting([tip]).isDisjoint(with: members) {
                switch feature.kind {
                case .instance: break
                default: return false
                }
            }
        }
        return true
    }

    /// Keeps each sketch, or tool made for a body, where it stands in the
    /// document when what is made from it has taken it into a body, or out
    /// of one, since `old`: it is given again in the coordinates it is now
    /// in. A sketch attached to a face follows the face anyway. A body
    /// moved is not this: what is in it moves with it.
    public mutating func keepSketchesInPlace(since old: DocumentContents) {
        guard features.contains(where: { $0.bodyPlacement != nil })
            || old.features.contains(where: { $0.bodyPlacement != nil }) else { return }
        let was = old.bodyMembership, now = bodyMembership
        let known = Set(old.features.lazy.map(\.id))
        let moved = features.indices.filter { index in
            let id = features[index].id
            return known.contains(id) && was[id] != now[id]
        }
        guard !moved.isEmpty else { return }
        let from = old.frames, to = frames
        for index in moved {
            let id = features[index].id
            if case let .sketch(sketch) = features[index].kind, sketch.attachment != nil { continue }
            let across = (to[id] ?? .identity).inverse.then(from[id] ?? .identity)
            if case var .instance(instance) = features[index].kind {
                // It puts what it shows by its own placement, in a body
                // or in none, so that is all there is to give again.
                guard !across.isIdentity else { continue }
                instance.placement = across.then(instance.placement)
                features[index].kind = .instance(instance)
                features[index].formulas = features[index].formulas.filter { !$0.key.hasPrefix("placement") }
                continue
            }
            guard !across.isIdentity else { continue }
            _ = features[index].express(across: across)
        }
    }

    /// Puts the sketch just made, the history's last feature, in the body
    /// it was drawn in (`Feature.inBody`), by the feature the body starts
    /// from. It is given in the body's coordinates from then on, so a
    /// sketch on a plane is given again in them, and stays where it was
    /// drawn; one on a face follows the face.
    public mutating func putLastSketch(in body: UUID?) {
        guard let body, let index = features.indices.last, features[index].isSketch, features[index].id != body else { return }
        let loose = self
        features[index].inBody = body
        keepSketchesInPlace(since: loose)
    }

    /// Lets go of the sketches `made` is swept from, from the body they
    /// were drawn in, where `made` is in another body and nothing else
    /// uses them: a sketch drawn in one body that starts another, or goes
    /// onto it, is in the body it built. `keepSketchesInPlace` then gives
    /// it in that body's coordinates. `sweep` and `loft` do it themselves.
    public mutating func releaseSketches(usedBy made: UUID) {
        guard let feature = feature(made) else { return }
        let home = body(containing: made)?.base
        var users = [UUID: Int]()
        for other in features {
            for input in Set(other.tools + other.inputs) where input != other.id { users[input, default: 0] += 1 }
        }
        for tool in Set(feature.tools) {
            guard let index = features.firstIndex(where: { $0.id == tool }), features[index].isSketch,
                  let said = features[index].inBody, said != home, users[tool] == 1,
                  // Drawn in a body with nothing in it yet, it is what that
                  // body is first made from (`fillEmptyBodies`).
                  self.feature(said)?.isEmptyBody != true else { continue }
            features[index].inBody = nil
        }
    }

    /// Where the coordinates `feature` is given in stand in the document.
    public func frame(of feature: UUID) -> Placement {
        frames[feature] ?? .identity
    }

    /// The features a hidden part hides: everything in it, and in the
    /// parts in it.
    public var hiddenByPart: Set<UUID> {
        let partOf = self.partOf
        guard !partOf.isEmpty else { return [] }
        let hiddenParts = Set(features.lazy.filter { $0.isPart && $0.isHidden }.map(\.id))
        guard !hiddenParts.isEmpty else { return [] }
        var hidden = Set<UUID>()
        for feature in features {
            var at = partOf[feature.id]
            var steps = 0
            while let part = at, steps < features.count {
                if hiddenParts.contains(part) {
                    hidden.insert(feature.id)
                    break
                }
                at = partOf[part]
                steps += 1
            }
        }
        return hidden
    }

    /// Everything in a part, and in the parts in it; not the part itself.
    public func members(of part: UUID) -> Set<UUID> {
        let partOf = self.partOf
        var found = Set<UUID>()
        for feature in features {
            var at = partOf[feature.id]
            var steps = 0
            while let next = at, steps < features.count {
                if next == part {
                    found.insert(feature.id)
                    break
                }
                at = partOf[next]
                steps += 1
            }
        }
        return found
    }

    /// Gathers `ids` into a new part, which goes before the first of them
    /// and into whatever part they were all in. The part stands where that
    /// one does, and what goes into it stays where it stands in the
    /// document, wherever it came from.
    @discardableResult
    public mutating func group(_ ids: Set<UUID>, named name: String = "Part") -> Feature {
        let partOf = self.partOf
        // A body goes by its first feature; what is picked may be any of it.
        var bases = Set<UUID>()
        for id in ids {
            if let feature = feature(id), feature.isPart || feature.isInstance {
                bases.insert(id)
            } else {
                bases.insert(body(containing: id)?.base ?? id)
            }
        }
        var part = Feature(name: freeName(name), kind: .part(Feature.Part()))
        let homes = Set(bases.map { partOf[$0] })
        if homes.count == 1, let home = homes.first { part.container = home }
        // A part cannot be in something that is in it.
        let first = features.firstIndex { bases.contains($0.id) } ?? features.count
        features.insert(part, at: first)
        move(bases, into: part.id)
        // Called what nothing written beside it is, now it is where it goes.
        provisional.bases[part.id] = name
        settleNames(of: [part.id])
        return feature(part.id) ?? part
    }

    /// Takes `ids` out of the part they are in, into the one that is in,
    /// each staying where it stands in the document.
    public mutating func ungroup(_ ids: Set<UUID>) {
        let partOf = self.partOf
        var leaving = [UUID?: Set<UUID>]()
        for feature in features where ids.contains(feature.id) {
            let base = feature.isPart || feature.isInstance ? feature.id : body(containing: feature.id)?.base ?? feature.id
            guard let part = partOf[base] else { continue }
            leaving[partOf[part], default: []].insert(base)
        }
        for (outer, bases) in leaving { move(bases, into: outer) }
    }

    // MARK: PartDesign's sketch-based features

    /// Adds a pad, pocket, revolution, groove or helix of a sketch.
    ///
    /// Onto `body`'s solid when one is given — its tip, whatever the body
    /// has become — and as a solid of its own otherwise, which only an
    /// additive feature can be. Of the sketch's `regions` where some are
    /// given, and of the whole sketch otherwise.
    @discardableResult
    public mutating func sweep(
        _ sketch: UUID, as shape: SweptShape, onto body: UUID? = nil, regions: [SketchRegionID] = []
    ) -> Feature? {
        let tip = body.flatMap { self.body(containing: $0)?.tip }
        guard tip != nil || shape.isAdditive else { return nil }
        let operation: SolidOperation = tip == nil ? .new : (shape.isAdditive ? .add : .cut)
        switch shape {
        case .pad, .pocket:
            var extrude = Feature.Extrude(sketch: sketch)
            extrude.operation = operation
            extrude.target = tip
            // A pocket goes into the solid the sketch lies on.
            extrude.isReversed = shape == .pocket
            extrude.regions = regions
            return released(add(.extrude(extrude), named: shape.title))
        case .revolution, .groove:
            var revolve = Feature.Revolve(sketch: sketch)
            revolve.operation = operation
            revolve.target = tip
            revolve.regions = regions
            return released(add(.revolve(revolve), named: shape.title))
        case .helix, .subtractiveHelix:
            var helix = Feature.Helix(sketch: sketch)
            helix.operation = operation
            helix.target = tip
            helix.regions = regions
            return released(add(.helix(helix), named: shape == .helix ? "Helix" : "SubtractiveHelix"))
        }
    }

    /// `made`, once the sketches it used up are in its body
    /// (`releaseSketches`).
    private mutating func released(_ made: Feature) -> Feature {
        releaseSketches(usedBy: made.id)
        return made
    }
}

extension DocumentContents {
    /// Adds a sweep of one sketch along another, or a loft through several:
    /// joined to `body`'s solid when one is given, and a solid of its own
    /// otherwise.
    @discardableResult
    public mutating func sweep(_ profile: UUID, along path: UUID, onto body: UUID? = nil) -> Feature {
        let tip = body.flatMap { self.body(containing: $0)?.tip }
        var sweep = Feature.Sweep(profile: profile, path: path)
        sweep.operation = tip == nil ? .new : .add
        sweep.target = tip
        return released(add(.sweep(sweep), named: "Sweep"))
    }

    /// The bodies with nothing made in them yet that have nothing drawn in
    /// them either, no sketch and no datum: all there is of one is its
    /// origin, which is what it is started on.
    public var bareBodies: Set<UUID> {
        var bare = Set(features.lazy.filter(\.isEmptyBody).map(\.id))
        guard !bare.isEmpty else { return bare }
        for feature in features {
            if let body = feature.inBody { bare.remove(body) }
        }
        return bare
    }

    /// Adds a body with nothing made in it yet, in the part `part`.
    ///
    /// It is called what no body and nothing else is: Body, Body 2, and so
    /// on, said as its own name, so that no other body's name gives way to
    /// it when the document is written.
    @discardableResult
    public mutating func addEmptyBody(in part: UUID? = nil) -> Feature {
        let labels = Set(bodies.map(\.label))
        var label = "Body"
        var number = 1
        while labels.contains(label) || freeName(label) != label {
            number += 1
            label = "Body \(number)"
        }
        add(.emptyBody(Feature.EmptyBody()), named: label)
        features[features.count - 1].bodyName = label
        features[features.count - 1].container = part.flatMap { feature($0)?.isPart == true ? $0 : nil }
        return features[features.count - 1]
    }

    /// Gives each body with nothing made in it yet the first solid made
    /// for it: one built onto it, or made from a sketch drawn in it. That
    /// solid starts the body from then on, under the body's name and where
    /// the body stood, with what was drawn in it, and the empty body is
    /// gone. Returns what each became, by the empty body it was.
    @discardableResult
    public mutating func fillEmptyBodies() -> [UUID: UUID] {
        var became = [UUID: UUID]()
        for empty in features where empty.isEmptyBody {
            let drawn = Set(features.lazy.filter { $0.inBody == empty.id }.map(\.id))
            guard let first = features.first(where: { feature in
                guard feature.startsSolid, !feature.isEmptyBody, !feature.isSuppressed else { return false }
                if feature.target == empty.id { return feature.startsOwnSolid != nil }
                return feature.target == nil && feature.inBody == nil && feature.profileSketches.contains(where: drawn.contains)
            })?.id, fillEmptyBody(empty.id, with: first) else { continue }
            became[empty.id] = first
        }
        return became
    }

    /// Makes the solid `first` what the empty body `empty` is from then on:
    /// see `fillEmptyBodies`, which finds the solid meant for each. This is
    /// for a solid made on its own while an empty body is the active one,
    /// which nothing else ties to it. False, and nothing changed, when
    /// `first` cannot start a body: a cut, or what is built onto another.
    @discardableResult
    public mutating func fillEmptyBody(_ empty: UUID, with first: UUID) -> Bool {
        guard let was = feature(empty), was.isEmptyBody, let index = features.firstIndex(where: { $0.id == first }),
              features[index].startsSolid, !features[index].isEmptyBody, let own = features[index].startsOwnSolid
        else { return false }
        features[index] = own
        features[index].bodyName = was.bodyName ?? features[index].bodyName
        features[index].bodyPlacement = was.bodyPlacement ?? features[index].bodyPlacement
        features[index].bodyValues = was.bodyValues ?? features[index].bodyValues
        features[index].material = was.material ?? features[index].material
        features[index].container = was.container
        features[index].inBody = was.inBody
        for other in features.indices where features[other].inBody == empty { features[other].inBody = first }
        features.removeAll { $0.id == empty }
        return true
    }

    @discardableResult
    public mutating func loft(_ sections: [UUID], onto body: UUID? = nil) -> Feature {
        let tip = body.flatMap { self.body(containing: $0)?.tip }
        var loft = Feature.Loft(sections: sections)
        loft.operation = tip == nil ? .new : .add
        loft.target = tip
        return released(add(.loft(loft), named: "Loft"))
    }
}

// MARK: Sheet metal

extension DocumentContents {
    /// How thick the sheet that `id` is, or is built on, was made: the
    /// thickness of the sheet its body began as. Nil for a solid that is
    /// no sheet, which is not offered a wall or an unfolding.
    public func sheetThickness(of id: UUID) -> Double? {
        guard let body = body(containing: id) else { return nil }
        for member in body.features {
            if case let .sheet(sheet) = feature(member)?.kind { return sheet.thickness }
        }
        return nil
    }

    /// Adds a sheet of `sketch`: its outline given a thickness, to bend
    /// walls from.
    @discardableResult
    public mutating func sheet(of sketch: UUID, thickness: Double = 1) -> Feature {
        add(.sheet(Feature.Sheet(sketch: sketch, thickness: thickness)), named: "Sheet")
    }

    /// Adds a wall along each of `edges` of the sheet `target`, each bent
    /// from what the one before made: a right angle, about an inside
    /// radius as thick as the sheet. The last is returned, which is the
    /// sheet as it now stands.
    @discardableResult
    public mutating func bend(_ edges: [EdgeReference], of target: UUID) -> Feature? {
        let radius = sheetThickness(of: target)
        var on = target
        var made: Feature?
        for edge in edges {
            var bend = Feature.Bend(target: on, edge: edge)
            if let radius { bend.radius = radius }
            let feature = add(.bend(bend), named: "Bend")
            on = feature.id
            made = feature
        }
        return made
    }

    /// Adds the sheet `face` is on laid flat from it, beside it.
    @discardableResult
    public mutating func unfold(from face: FaceReference) -> Feature {
        add(.unfold(Feature.Unfold(face: face)), named: "Unfold")
    }
}

/// What PartDesign makes of a sketch.
public enum SweptShape: String, CaseIterable, Identifiable, Sendable {
    case pad, pocket, revolution, groove, helix, subtractiveHelix

    public var id: String { rawValue }
    public var title: String { self == .subtractiveHelix ? "Subtractive Helix" : rawValue.capitalized }
    public var isAdditive: Bool { self == .pad || self == .revolution || self == .helix }

    public var symbolName: Symbol {
        switch self {
        case .pad: .pad
        case .pocket: .pocket
        case .revolution: .revolution
        case .groove: .groove
        case .helix, .subtractiveHelix: .helix
        }
    }
}

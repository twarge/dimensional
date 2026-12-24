// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

// The history kept a part at a time.
//
// A document is one flat history, and the parts the sidebar shows are read
// from it (FeatureTree.swift). Nothing in that keeps a part's statements
// together: `add` puts each new feature at the end, and an import puts the
// parts first and their features after in the order the other program had
// them. So two people who each add to a different part both write at the
// end of model.cadmium, and git cannot merge them.
//
// `inPartOrder` puts the history in the order the sidebar shows the parts,
// each part's statements in one run, without changing what anything
// builds. Order means more here than what names what: a face is looked for
// on whatever its solid has become by the time the feature that names it
// comes (Evaluator.swift, `faceSource` and attachments), and the first
// feature built onto a solid is the one that carries its body on
// (`bodies`). So every pair of features whose order any of that hangs on
// keeps the order it has, and the rest are sorted by part. Where keeping a
// pair in order takes a feature out of its part's run, it stays out: right
// matters more than tidy.
//
// A body's own features are together before any of this, and what names a
// body from outside comes after all of it, but for bodies that each need
// another and are built in turns: `inBodyOrder`, at the end of this file,
// which the history is put through first.

/// The parts of a document as runs of its history.
struct PartSections {
    /// The parts, depth first in the order the sidebar shows them.
    var parts: [UUID]
    /// The run each feature is in: an index into `parts`, or `loose` for
    /// what is in no part. A part's own statement is in its own run.
    var section: [UUID: Int]
    /// What each part's run is called in the text: its label and those
    /// of the parts it is in, outermost first (`Rig ▸ Frame`).
    var titles: [String] = []
    /// The run of what is in no part, which comes after the parts'.
    var loose: Int { parts.count }

    func title(_ section: Int) -> String {
        titles.indices.contains(section) ? titles[section] : "In no part"
    }
}

extension DocumentContents {
    /// The history in part order: each part's statements together, the
    /// parts in the order the sidebar shows them, with what is in no part
    /// after them; and each feature still after everything it names, and
    /// before or after whatever else its meaning depends on, as it was.
    /// What it builds is the same.
    public func inPartOrder() -> DocumentContents {
        // With no parts there is one run, which is the history as it is.
        guard features.contains(where: \.isPart) else { return self }
        var contents = self
        // A feature pulled forward into an earlier part's run can take its
        // part's statement with it, which moves that part up the sidebar;
        // sorted again from there it settles, usually at once.
        for _ in 0..<8 {
            guard let order = contents.partOrderPass(), order != Array(order.indices) else { break }
            contents.features = order.map { contents.features[$0] }
        }
        return contents
    }

    /// Each feature's run, and the runs in order.
    var partSections: PartSections {
        let parts = features.filter(\.isPart)
        guard !parts.isEmpty else { return PartSections(parts: [], section: [:]) }
        let partOf = self.partOf
        let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // The parts depth first, each part's own before those in it, and
        // those in it in the order they come, which is how the sidebar
        // lists them.
        var inner = [UUID?: [UUID]]()
        for part in parts { inner[partOf[part.id], default: []].append(part.id) }
        var order = [UUID]()
        var index = [UUID: Int]()
        func visit(_ part: UUID) {
            guard index[part] == nil else { return }
            index[part] = order.count
            order.append(part)
            for child in inner[part] ?? [] { visit(child) }
        }
        for part in inner[nil] ?? [] { visit(part) }
        // A part in a ring of parts is in none, and still has a run.
        for part in parts { visit(part.id) }
        let loose = order.count

        // What is in no part goes where the sidebar shows it: a sketch or
        // a solid used up by something goes with that, and a decal with the
        // solid it is on.
        var successor = [UUID: UUID]()
        var consumer = [UUID: UUID]()
        for feature in features {
            if let target = feature.target, successor[target] == nil, byID[target] != nil {
                successor[target] = feature.id
            }
            for tool in feature.tools where consumer[tool] == nil { consumer[tool] = feature.id }
        }
        var section = [UUID: Int]()
        var underway = Set<UUID>()
        func run(of id: UUID) -> Int {
            if let known = section[id] { return known }
            guard let feature = byID[id], underway.insert(id).inserted else { return loose }
            defer { underway.remove(id) }
            var found = loose
            if feature.isPart {
                found = index[id] ?? loose
            } else if let part = partOf[id] {
                found = index[part] ?? loose
            } else if case let .decal(decal) = feature.kind, byID[decal.on] != nil {
                found = run(of: decal.on)
            } else if let user = consumer[id] {
                found = run(of: user)
            } else {
                // A body is where what its last feature is used by is.
                var tip = id
                var steps = 0
                while let next = successor[tip], steps < features.count {
                    tip = next
                    steps += 1
                }
                if tip != id, let user = consumer[tip] { found = run(of: user) }
            }
            section[id] = found
            return found
        }
        for feature in features { _ = run(of: feature.id) }

        let titles = order.map { part -> String in
            var labels = [String]()
            var at: UUID? = part
            var seen = Set<UUID>()
            while let id = at, seen.insert(id).inserted, let feature = byID[id] {
                labels.append(feature.label)
                at = partOf[id]
            }
            return labels.reversed()
                .map { $0.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ") }
                .joined(separator: " ▸ ")
        }
        return PartSections(parts: order, section: section, titles: titles)
    }

    /// One sorting: the indices of the features in the order they go, or
    /// nil where the history cannot be sorted (two features with one id).
    private func partOrderPass() -> [Int]? {
        let count = features.count
        var position = [UUID: Int](minimumCapacity: count)
        for (index, feature) in features.enumerated() {
            guard position.updateValue(index, forKey: feature.id) == nil else { return nil }
        }
        var byName = [String: [Int]]()
        for (index, feature) in features.enumerated() { byName[feature.name, default: []].append(index) }

        // The pairs that keep the order they have, each as the later one's
        // list of those that must stay before it. Every pair keeps the
        // order it has now, even one that names a later feature, which
        // fails to build and goes on failing: what builds is the same.
        var before = [[Int]](repeating: [], count: count)
        func keep(_ a: Int, _ b: Int) {
            guard a != b else { return }
            if a < b { before[b].append(a) } else { before[a].append(b) }
        }
        func keep(_ a: Int, _ id: UUID?) {
            if let id, let b = position[id] { keep(a, b) }
        }

        /// The feature whose solid stands for `id`: itself, or for a
        /// suppressed one, whatever it would have changed.
        func resolved(_ id: UUID) -> UUID? {
            var current = id
            var steps = 0
            while let at = position[current], features[at].isSuppressed, steps <= count {
                guard let target = features[at].target else { return nil }
                current = target
                steps += 1
            }
            return position[current] == nil ? nil : current
        }

        var users = [[Int]](repeating: [], count: count)
        var sharing = [UUID: [Int]]()
        var studies = [Int]()
        var structuralStudies = [Int]()
        for (index, feature) in features.enumerated() {
            // A mate comes after everything it names, wherever that is
            // now, and nothing comes after a mate for the mate's sake: it
            // is read once all it names has been.
            if let mate = feature.mate {
                for id in mate.datums + mate.things + (feature.container.map { [$0] } ?? []) {
                    if let at = position[id], at != index { before[index].append(at) }
                }
                for source in mate.sources {
                    for other in byName[source] ?? [] where other != index { before[index].append(other) }
                }
                continue
            }
            // What it names by id: what it is built from, the part it is
            // in, what it is on, heats or shows.
            for input in feature.inputs {
                keep(index, input)
                if let at = position[input] { users[at].append(index) }
            }
            keep(index, feature.container)
            switch feature.kind {
            case let .decal(decal): keep(index, decal.on)
            case let .heat(heat): heat.parts.forEach { keep(index, $0) }
            case let .structural(structural):
                if structural.isOnParts { structural.parts.forEach { keep(index, $0) } } else { structuralStudies.append(index) }
                // After the heat study it is warmed by.
                if case let .study(study) = structural, let heat = study.heat { keep(index, heat) }
            case let .instance(instance): keep(index, instance.of)
            case .thermal: studies.append(index)
            default: break
            }
            // What it names a face of.
            for face in feature.faceReferences {
                for other in byName[String(face.prefix { $0 != "." })] ?? [] { keep(index, other) }
            }
            // Features built from one solid keep their order: the first
            // carries the solid's body on, and a face, a decal or a heat
            // load is looked for on whatever the solid has become along
            // the first of them.
            var solids = Set(feature.inputs)
            for input in feature.inputs { if let solid = resolved(input) { solids.insert(solid) } }
            for solid in solids where position[solid] != nil { sharing[solid, default: []].append(index) }
        }
        for group in sharing.values {
            for (a, b) in zip(group, group.dropFirst()) { keep(a, b) }
        }
        // Only the first thermal study is worked out.
        for (a, b) in zip(studies, studies.dropFirst()) { keep(a, b) }
        for (a, b) in zip(structuralStudies, structuralStudies.dropFirst()) { keep(a, b) }

        // "By now": a sketch on a face, or an extrusion up to a face of a
        // solid of its own, finds the face on whatever its solid has
        // become by the time it comes. So it stays on the same side of
        // everything built, directly or not, from the solid the face is
        // named after.
        let shown = shownByTools
        for (index, feature) in features.enumerated() {
            var named: [Int]
            if let attachment = feature.attachment {
                named = (byName[attachment.source] ?? []).filter { !features[$0].isSketch }
            } else if let source = feature.faceSource {
                named = byName[source] ?? []
            } else if let body = feature.repeatedBody, let at = position[body] {
                // A pattern of bodies, of the body as it has ended up.
                named = [at]
            } else {
                named = []
            }
            // An extrusion that starts at a face finds that one so too.
            if let source = feature.startSource {
                named += (byName[source] ?? []).filter { !features[$0].isSketch && !named.contains($0) }
            }
            // And one whose second side goes up to a face.
            if let source = feature.behindSource {
                named += (byName[source] ?? []).filter { !features[$0].isSketch && !named.contains($0) }
            }
            // A boolean that uses an instance, what that shows as it is by then.
            named += (shown[feature.id] ?? []).compactMap { position[$0] }
            guard !named.isEmpty else { continue }
            var reached = Set(named)
            var queue = named
            while let next = queue.popLast() {
                keep(index, next)
                for user in users[next] where reached.insert(user).inserted { queue.append(user) }
            }
        }

        // Sorted by run, and in a run by where each is now; a part's own
        // statement leads its run.
        let sections = partSections
        // The last run of each part and all that is in it: where its
        // mates go, after the things they hold, which may be parts.
        var lastRun = [Int](sections.parts.indices)
        if features.contains(where: \.isMate) {
            let partOf = self.partOf
            for (run, part) in sections.parts.enumerated() {
                var outer = partOf[part]
                var steps = 0
                while let next = outer, let at = sections.parts.firstIndex(of: next), steps <= sections.parts.count {
                    lastRun[at] = Swift.max(lastRun[at], run)
                    outer = partOf[next]
                    steps += 1
                }
            }
        }
        let keys = features.indices.map { index -> (Int, Int) in
            let feature = features[index]
            let section = sections.section[feature.id] ?? sections.loose
            let leads = feature.isPart && sections.parts.indices.contains(section) && sections.parts[section] == feature.id
            if feature.isMate {
                return (lastRun.indices.contains(section) ? lastRun[section] : section, count + index)
            }
            return (section, leads ? -1 : index)
        }
        func earlier(_ a: Int, _ b: Int) -> Bool { keys[a] < keys[b] }
        for index in before.indices {
            before[index] = Array(Set(before[index])).sorted(by: earlier)
        }

        // Each in turn, and before it whatever must come before it that
        // has not yet: what is needed is pulled forward, and nothing else.
        var placed = [Bool](repeating: false, count: count)
        var order = [Int]()
        order.reserveCapacity(count)
        for start in features.indices.sorted(by: earlier) where !placed[start] {
            var stack = [(index: start, next: 0)]
            while let top = stack.last {
                let needed = before[top.index]
                if top.next < needed.count {
                    stack[stack.count - 1].next += 1
                    if !placed[needed[top.next]] { stack.append((needed[top.next], 0)) }
                } else {
                    stack.removeLast()
                    if !placed[top.index] {
                        placed[top.index] = true
                        order.append(top.index)
                    }
                }
            }
        }
        return order
    }
}

// The history kept a body at a time.
//
// A body is built whole. In the text it is one statement, with all that is
// done to it in its braces, so whatever names something of it from outside
// comes after all of it and finds it finished: a sketch on a face of it is
// where the face ended up. `inBodyOrder` puts the history in that order,
// which is the order its text reads back in: each body's features
// together, as they come, with a body made in it together among them; and
// the bodies, and what is in none, each after what it names and otherwise
// as they come. So what is seen is what is saved.
//
// Bodies that each need something of another, a lid from the box and then
// holes in the box from the lid, cannot each be whole before the other.
// They stay the bodies they are declared as, and the order is worked out
// from what each feature names: they are built in turns, each as far as
// it goes before it needs what another has not made yet (`inTurns`).
// Features that each need another of them have no order at all, and say
// so where they fail (`unbuildable`).

/// Things put after what they need.
enum NeedOrder {
    /// `count` things, each after those `needs` gives for it and otherwise
    /// in the order they are in. Things that each need another, a ring of
    /// them, come together in the order they are in, where the last of
    /// them to be reached would; `rings` has each ring.
    static func sorted(_ count: Int, needs: (Int) -> [Int]) -> (order: [Int], rings: [[Int]]) {
        let all = (0 ..< count).map { index in needs(index).filter { $0 >= 0 && $0 < count && $0 != index } }
        var number = [Int](repeating: -1, count: count)
        var low = [Int](repeating: 0, count: count)
        var open = [Bool](repeating: false, count: count)
        var reached = [Int]()
        var next = 0
        var order = [Int]()
        order.reserveCapacity(count)
        var rings = [[Int]]()
        // Not by calling itself: a long history named from its start is
        // as deep as it is long.
        for start in 0 ..< count where number[start] < 0 {
            var stack = [(thing: start, next: 0)]
            number[start] = next
            low[start] = next
            next += 1
            reached.append(start)
            open[start] = true
            while let top = stack.last {
                if top.next < all[top.thing].count {
                    stack[stack.count - 1].next += 1
                    let needed = all[top.thing][top.next]
                    if number[needed] < 0 {
                        number[needed] = next
                        low[needed] = next
                        next += 1
                        reached.append(needed)
                        open[needed] = true
                        stack.append((needed, 0))
                    } else if open[needed] {
                        low[top.thing] = min(low[top.thing], number[needed])
                    }
                    continue
                }
                stack.removeLast()
                if let under = stack.last { low[under.thing] = min(low[under.thing], low[top.thing]) }
                guard low[top.thing] == number[top.thing] else { continue }
                var ring = [Int]()
                while let last = reached.popLast() {
                    open[last] = false
                    ring.append(last)
                    if last == top.thing { break }
                }
                ring.sort()
                order += ring
                if ring.count > 1 { rings.append(ring) }
            }
        }
        return (order, rings)
    }

    /// Things that are built in turns: `units`, each a run of things in
    /// the order it is written in, where none can be whole before the
    /// others because each needs something of another. One is begun and
    /// goes on for as long as what it comes to next has what it needs;
    /// then one begun earlier goes on, the earliest that can, or the next
    /// not yet begun is. So each is as near whole as the others let it
    /// be, and what names something of another finds as much of that one
    /// made as could be.
    ///
    /// Where none can go on with what it comes to next, the first thing
    /// further on in a run that has what it needs is built out of its
    /// turn. Where there is no such thing either, what is left needs
    /// itself, and no order builds it: `stuck` has it, and it comes last
    /// as it is written.
    ///
    /// Put back in runs, each where its first thing came, the order comes
    /// out the same again, so long as nothing was built out of its turn.
    static func inTurns(_ units: [[Int]], needs: (Int) -> [Int]) -> (order: [Int], stuck: [Int]) {
        var unitOf = [Int: Int]()
        for (unit, things) in units.enumerated() {
            for thing in things { unitOf[thing] = unit }
        }
        // How many of the things each waits for are still to come, and
        // what waits for each.
        var waits = [Int: Int]()
        var waiting = [Int: [Int]]()
        for things in units {
            for thing in things {
                let needed = Set(needs(thing)).filter { $0 != thing && unitOf[$0] != nil }
                waits[thing] = needed.count
                for other in needed { waiting[other, default: []].append(thing) }
            }
        }
        let count = units.reduce(0) { $0 + $1.count }
        var built = Set<Int>()
        var at = [Int](repeating: 0, count: units.count)
        var begun = [Int]()
        var isBegun = [Bool](repeating: false, count: units.count)
        var current: Int?
        var order = [Int]()
        order.reserveCapacity(count)

        /// What a unit comes to next, if it has what it needs.
        func next(_ unit: Int) -> Int? {
            while at[unit] < units[unit].count, built.contains(units[unit][at[unit]]) { at[unit] += 1 }
            guard at[unit] < units[unit].count else { return nil }
            let thing = units[unit][at[unit]]
            return waits[thing] == 0 ? thing : nil
        }
        /// The first thing further on in a unit that has what it needs.
        func ahead(_ unit: Int) -> Int? {
            guard at[unit] < units[unit].count else { return nil }
            return units[unit][at[unit]...].first { !built.contains($0) && waits[$0] == 0 }
        }
        /// The units to go on with, in turn: the one being built, those
        /// begun, and those not.
        func found(_ can: (Int) -> Int?) -> Int? {
            if let current, let thing = can(current) { return thing }
            for unit in begun where unit != current {
                if let thing = can(unit) { return thing }
            }
            for unit in units.indices where !isBegun[unit] {
                if let thing = can(unit) { return thing }
            }
            return nil
        }
        while order.count < count {
            guard let thing = found(next) ?? found(ahead), let unit = unitOf[thing] else { break }
            order.append(thing)
            built.insert(thing)
            for other in waiting[thing] ?? [] { waits[other, default: 1] -= 1 }
            if !isBegun[unit] {
                isBegun[unit] = true
                begun.append(unit)
            }
            current = unit
        }
        let stuck = units.flatMap { $0.filter { !built.contains($0) } }
        return (order + stuck, stuck)
    }
}

extension Feature {
    /// What it names: the features it is built from, is in, is on or
    /// shows, by id, and those it names a face of, by name.
    var mentioned: (ids: [UUID], names: [String]) {
        var ids = inputs
        if let container { ids.append(container) }
        var names = faceReferences.map { String($0.prefix { $0 != "." }) }
        switch kind {
        case let .decal(decal): ids.append(decal.on)
        case let .heat(heat): ids += heat.parts
        case let .thermal(study): ids += study.parts
        case let .structural(structural):
            ids += structural.parts
            if case let .study(study) = structural {
                ids += study.parts
                if let heat = study.heat { ids.append(heat) }
            }
        case let .instance(instance): ids.append(instance.of)
        case .mirror, .linearPattern, .polarPattern, .scaledPattern:
            if let body = repeatedBody { ids.append(body) }
        case let .mate(mate):
            ids += mate.datums + mate.things
            names += mate.sources
        default: break
        }
        if let source = attachment?.source { names.append(source) }
        if let faceSource { names.append(faceSource) }
        if let startSource { names.append(startSource) }
        if let behindSource { names.append(behindSource) }
        return (ids, names)
    }

    /// The features it names, where `named` has each by its name.
    func mentions(_ named: [String: UUID]) -> [UUID] {
        let (ids, names) = mentioned
        return (ids + names.compactMap { named[$0] }).filter { $0 != id }
    }
}

/// How the history is written as bodies: which of them in braces, which of
/// those in another's, and whose braces each feature is in.
struct BodyLayout {
    /// The bodies written in braces, by their first feature. One
    /// primitive, import or sweep with nothing done to it, no name and no
    /// place of its own is a statement and not one of these, unless
    /// something written beside it is called what it or its sketch is: a
    /// name is its braces' own, and so it has braces (NameScopes.swift).
    var braced = [UUID: FeatureBody]()
    /// The body each of those made in another is in.
    var within = [UUID: UUID]()
    /// The body whose braces each feature is written in: the innermost.
    var blockOf = [UUID: UUID]()
    /// The bodies the sidebar lists as bodies, by their first feature: not
    /// one primitive or import with nothing done to it, which is listed as
    /// the feature it is.
    var listed = Set<UUID>()

    /// The body a feature is written in that is in no other.
    func top(_ feature: UUID) -> UUID? {
        blockOf[feature].map { within[$0] ?? $0 }
    }
}

extension DocumentContents {
    /// What is in each body's braces, as `bodyMembership` has it: all that
    /// is built onto the body's solid; the sketches and datums it is made
    /// from; and the solids made in it and left apart, of which one that
    /// more was done to, or that has a name, is a body in its braces.
    var bodyLayout: BodyLayout {
        let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let membership = bodyMembership
        let bodies = self.bodies
        var chainOf = [UUID: UUID]()
        for body in bodies {
            for id in body.features { chainOf[id] = body.base }
        }
        // A body with more in it than what is built onto its solid and
        // the sketches of that has braces to say so, though it be one
        // feature: something said to be in it, a datum, a solid.
        var holds = Set<UUID>()
        for feature in features {
            guard let body = membership[feature.id], chainOf[feature.id] != body else { continue }
            if feature.inBody != nil || feature.isDatum || chainOf[feature.id] != nil { holds.insert(body) }
        }
        var layout = BodyLayout()
        for body in bodies {
            guard let base = byID[body.base], base.startsSolid, let outer = membership[body.base] else { continue }
            let plain = body.features.count == 1 && base.bodyName == nil && base.bodyPlacement == nil && base.target == nil
                && base.bodyValues == nil && !base.isEmptyBody
            if outer != body.base {
                // Left apart in a body: a statement there unless it is
                // more. It stands where that body does.
                guard !plain, base.bodyPlacement.map(\.isIdentity) ?? true else { continue }
                layout.within[body.base] = outer
                layout.braced[body.base] = body
            } else if !plain || holds.contains(body.base) {
                layout.braced[body.base] = body
            }
        }
        for (inner, outer) in layout.within where layout.braced[outer] == nil || layout.within[outer] != nil {
            layout.within[inner] = nil
        }
        for feature in features {
            if layout.braced[feature.id] != nil {
                layout.blockOf[feature.id] = feature.id
            } else if let chain = chainOf[feature.id], layout.within[chain] != nil {
                layout.blockOf[feature.id] = chain
            } else if let said = feature.inBody, layout.within[said] != nil {
                layout.blockOf[feature.id] = said
            } else if let base = membership[feature.id], layout.braced[base] != nil {
                layout.blockOf[feature.id] = base
            }
        }
        // A body that would be a statement beside others has braces where
        // one of its names is taken there: by something in no body, or by
        // such a body before it. Each body numbers its own features, so
        // two made the same way are both `Sketch` and `Extrude`. One the
        // sidebar lists as the feature it is, a box with nothing done to
        // it, is numbered with what is beside it, and needs none.
        layout.listed = Set(bodies.lazy.filter(\.isShown).map(\.base))
        let parts = Set(features.lazy.filter(\.isPart).map(\.id))
        func level(_ feature: Feature) -> UUID? {
            feature.container.flatMap { parts.contains($0) && $0 != feature.id ? $0 : nil }
        }
        var plain = [UUID: [Feature]]()
        var taken = [UUID?: Set<String>]()
        for feature in features where layout.blockOf[feature.id] == nil {
            if let base = membership[feature.id], let first = byID[base], first.startsSolid, membership[base] == base,
               layout.listed.contains(base) {
                plain[base, default: []].append(feature)
            } else {
                taken[level(feature), default: []].insert(feature.shortName)
            }
        }
        for body in bodies {
            guard let members = plain[body.base] else { continue }
            if members.contains(where: { taken[level($0)]?.contains($0.shortName) == true }) {
                layout.braced[body.base] = body
                for member in members { layout.blockOf[member.id] = body.base }
            } else {
                for member in members { taken[level(member), default: []].insert(member.shortName) }
            }
        }
        // A sketch or a datum that only a body made in another is made
        // from is in that one's braces.
        guard !layout.within.isEmpty else { return layout }
        var users = [UUID: [UUID]]()
        for feature in features {
            for input in Set(feature.inputs) where input != feature.id { users[input, default: []].append(feature.id) }
        }
        for feature in features.reversed() where feature.inBody == nil && (feature.isSketch || feature.isBinder || feature.isDatum) {
            guard let own = layout.blockOf[feature.id], layout.within[own] == nil, let all = users[feature.id] else { continue }
            let blocks = Set(all.map { layout.blockOf[$0] })
            if blocks.count == 1, let block = blocks.first ?? nil, layout.within[block] == own {
                layout.blockOf[feature.id] = block
            }
        }
        return layout
    }

    /// The history in body order: each body's features together, a body
    /// made in it together among them, and every body and loose feature
    /// after what it names and otherwise where it was. The order its text
    /// is read back in, so that what names a body from outside finds it
    /// finished here as it will there.
    ///
    /// Bodies that each need another cannot each be whole before the
    /// other. They stay the bodies they are, and are built in turns
    /// (`NeedOrder.inTurns`): each as far as it goes before it needs what
    /// another has not made yet. Their features are then not together
    /// here, though each body is still written whole, in its own braces.
    public func inBodyOrder() -> DocumentContents {
        var contents = self
        // In order, it stays as it is. It is put in order again to see
        // that it does: where something was built out of its turn, it is
        // a pass or two before it does.
        for _ in 0 ..< 6 {
            let order = contents.bodyOrder()
            guard order != Array(order.indices) else { break }
            contents.features = order.map { contents.features[$0] }
        }
        return contents
    }

    /// `inBodyOrder`, of a history that was in it as `old`: put in order
    /// again only where what the order goes by has changed since.
    public func inBodyOrder(since old: DocumentContents) -> DocumentContents {
        guard features.count == old.features.count else { return inBodyOrder() }
        for (feature, was) in zip(features, old.features) where feature != was {
            guard feature.id == was.id, feature.name == was.name, feature.inBody == was.inBody,
                  (feature.bodyName == nil) == (was.bodyName == nil), (feature.bodyValues == nil) == (was.bodyValues == nil),
                  (feature.bodyPlacement?.isIdentity ?? true) == (was.bodyPlacement?.isIdentity ?? true),
                  feature.startsSolid == was.startsSolid, feature.isSketch == was.isSketch, feature.isDatum == was.isDatum,
                  feature.tools == was.tools
            else { return inBodyOrder() }
            let now = feature.mentioned, then = was.mentioned
            guard now.ids == then.ids, now.names == then.names else { return inBodyOrder() }
        }
        return self
    }

    /// What each feature needs to have been built: the features it names,
    /// by where they are in the history.
    private var featureNeeds: [[Int]]? {
        var position = [UUID: Int](minimumCapacity: features.count)
        for (index, feature) in features.enumerated() {
            guard position.updateValue(index, forKey: feature.id) == nil else { return nil }
        }
        let named = Dictionary(features.map { ($0.name, $0.id) }, uniquingKeysWith: { first, _ in first })
        // A boolean that uses an instance is built after what that shows.
        let shown = shownByTools
        return features.map { feature in
            let needed = feature.mentions(named) + (shown[feature.id] ?? []).filter { $0 != feature.id }
            return Array(Set(needed.compactMap { position[$0] })).sorted()
        }
    }

    /// The features by where they are now, in the order `inBodyOrder`
    /// puts them in.
    private func bodyOrder() -> [Int] {
        let count = features.count
        guard var needs = featureNeeds else { return Array(0 ..< count) }
        let layout = bodyLayout
        // An instance a body uses up, or a pattern of bodies, comes after
        // the solid the body starts from, which is what its braces begin
        // with, whatever it shows; unless that solid is made with it.
        if features.contains(where: \.showsAgain) {
            let position = Dictionary(features.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
            for (index, feature) in features.enumerated() where feature.showsAgain {
                guard let body = layout.top(feature.id), body != feature.id, let base = position[body],
                      !needs[base].contains(index) else { continue }
                needs[index].append(base)
            }
        }

        /// `members` in groups: those `block` gives the same body
        /// together, where the first of them is, and each other alone.
        func grouped(_ members: [Int], by block: (Int) -> UUID?) -> (groups: [[Int]], bodies: [UUID?], of: [Int: Int]) {
            var groups = [[Int]](), bodies = [UUID?](), of = [Int: Int](), byBody = [UUID: Int]()
            for index in members {
                let body = block(index)
                if let body, let group = byBody[body] {
                    groups[group].append(index)
                    of[index] = group
                    continue
                }
                if let body { byBody[body] = groups.count }
                of[index] = groups.count
                groups.append([index])
                bodies.append(body)
            }
            return (groups, bodies, of)
        }
        /// `members` each after what it needs among them.
        func inOrder(_ members: [Int]) -> [Int] {
            let at = Dictionary(uniqueKeysWithValues: members.enumerated().map { ($1, $0) })
            return NeedOrder.sorted(members.count) { needs[members[$0]].compactMap { at[$0] } }.order.map { members[$0] }
        }
        /// The groups each after those it needs, each as `inside` has
        /// it; and those that each need another, in turns.
        func arranged(_ groups: [[Int]], _ of: [Int: Int], _ inside: (Int) -> [Int]) -> [Int] {
            let found = NeedOrder.sorted(groups.count) { group in
                Array(Set(groups[group].flatMap { needs[$0] }.compactMap { of[$0] })).sorted()
            }
            var ringOf = [Int: Int]()
            for (number, ring) in found.rings.enumerated() {
                for group in ring { ringOf[group] = number }
            }
            var done = Set<Int>()
            var order = [Int]()
            order.reserveCapacity(groups.reduce(0) { $0 + $1.count })
            for group in found.order {
                guard let number = ringOf[group] else {
                    order += inside(group)
                    continue
                }
                guard done.insert(number).inserted else { continue }
                order += NeedOrder.inTurns(found.rings[number].map(inside)) { needs[$0] }.order
            }
            return order
        }

        // Whole bodies, and what is in none.
        let top = grouped(Array(0 ..< count)) { layout.top(features[$0].id) }
        return arranged(top.groups, top.of) { group in
            guard let body = top.bodies[group], top.groups[group].count > 1 else { return top.groups[group] }
            // In its braces: the bodies made in it, and each other
            // statement.
            let inner = grouped(top.groups[group]) { index in
                layout.blockOf[features[index].id].flatMap { $0 == body ? nil : $0 }
            }
            return arranged(inner.groups, inner.of) { part in
                inner.bodies[part] == nil ? inner.groups[part] : inOrder(inner.groups[part])
            }
        }
    }

    /// The order the history is built in, with what each feature waits
    /// for, the bodies built in turns, and what no order builds.
    public var buildOrder: BuildOrder {
        let ordered = inBodyOrder()
        guard let needs = ordered.featureNeeds else { return BuildOrder() }
        let features = ordered.features
        let layout = ordered.bodyLayout
        var labels = [UUID: String]()
        for (base, body) in layout.braced { labels[base] = features.first { $0.id == base }?.bodyName ?? body.label }
        var order = BuildOrder()
        order.steps = features.enumerated().map { index, feature in
            BuildOrder.Step(
                feature: feature.id, name: feature.name, body: layout.top(feature.id).flatMap { labels[$0] },
                needs: needs[index].map { features[$0].id }
            )
        }
        // Bodies whose features are not together are the ones in turns.
        var last = [UUID: Int](), seen = [UUID: Int](), broken = [UUID]()
        for (index, feature) in features.enumerated() {
            guard let body = layout.top(feature.id), labels[body] != nil else { continue }
            if let before = last[body], before != index - 1, seen[body] == nil {
                seen[body] = index
                broken.append(body)
            }
            last[body] = index
        }
        // Each with the bodies it is in turns with: those begun before
        // it ended and not ended before it began.
        var first = [UUID: Int]()
        for (index, feature) in features.enumerated() {
            if let body = layout.top(feature.id), labels[body] != nil, first[body] == nil { first[body] = index }
        }
        var inTurns = Set<UUID>(broken)
        for body in broken {
            guard let from = first[body], let to = last[body] else { continue }
            for (other, start) in first where other != body && start > from && start < to { inTurns.insert(other) }
        }
        order.turns = features.compactMap { feature in inTurns.contains(feature.id) ? labels[feature.id] : nil }
        order.rings = NeedOrder.sorted(features.count) { needs[$0] }.rings.map { $0.map { features[$0].id } }
        return order
    }

    /// What each feature in a ring of features that each need another is
    /// told: the circular dependency it is in, by the bodies round it and
    /// a feature of each that needs one of the next. A feature in no body
    /// is named as itself. Each is told of the shortest way round from
    /// its own body, begun at the body that comes first, so that those
    /// on one ring are told the same.
    var unbuildable: [UUID: String] {
        guard let needs = featureNeeds else { return [:] }
        let rings = NeedOrder.sorted(features.count, needs: { needs[$0] }).rings
        guard !rings.isEmpty else { return [:] }
        let layout = bodyLayout
        var labels = [UUID: String]()
        for (base, body) in layout.braced { labels[base] = features.first { $0.id == base }?.bodyName ?? body.label }
        /// The body a feature is in, or the feature itself in none.
        func unit(_ index: Int) -> UUID {
            layout.top(features[index].id).flatMap { labels[$0] == nil ? nil : $0 } ?? features[index].id
        }
        func listed(_ names: [String]) -> String {
            let names = names.count > 4 ? Array(names.prefix(3)) + ["\(names.count - 3) more"] : names
            guard let last = names.last, names.count > 1 else { return names.first ?? "" }
            return names.dropLast().joined(separator: ", ") + " and " + last
        }
        struct Link {
            var from: UUID
            var to: UUID
            var needing: Int
            var needed: Int
        }
        var told = [UUID: String]()
        for ring in rings.map({ $0.sorted() }) {
            let inRing = Set(ring)
            // What needs what between the bodies, by the first features
            // that say so, and where each body starts.
            var links = [UUID: [Link]](), starts = [UUID: Int]()
            for index in ring {
                let own = unit(index)
                if starts[own] == nil { starts[own] = index }
                for need in needs[index] where inRing.contains(need) {
                    let other = unit(need)
                    guard other != own, links[own]?.contains(where: { $0.to == other }) != true else { continue }
                    links[own, default: []].append(Link(from: own, to: other, needing: index, needed: need))
                }
            }
            // All in one body: its features need each other.
            guard starts.count > 1 else {
                let body = starts.keys.first.flatMap { labels[$0] }
                let problem = "\(BuildOrder.circularLead)\(body.map { " in \($0)" } ?? ""): "
                    + "\(listed(ring.map { features[$0].label })) each need another of them, so none can be built first."
                for index in ring { told[features[index].id] = problem }
                continue
            }
            /// The shortest way round from a body and back to it.
            func round(from start: UUID) -> [Link] {
                var came = [UUID: Link](), queue = [start], seen: Set<UUID> = [start]
                while !queue.isEmpty {
                    let here = queue.removeFirst()
                    for link in links[here] ?? [] {
                        if link.to == start {
                            var way = [link], at = here
                            while let before = came[at] {
                                way.insert(before, at: 0)
                                at = before.from
                            }
                            return way
                        }
                        if seen.insert(link.to).inserted {
                            came[link.to] = link
                            queue.append(link.to)
                        }
                    }
                }
                return []
            }
            var problems = [UUID: String]()
            for start in starts.keys {
                var way = round(from: start)
                guard way.count > 1 else { continue }
                if let first = way.indices.min(by: { (starts[way[$0].from] ?? 0) < (starts[way[$1].from] ?? 0) }) {
                    way = Array(way[first...] + way[..<first])
                }
                func name(_ unit: UUID) -> String { labels[unit] ?? self.feature(unit)?.label ?? "" }
                let needs = way.map { link in
                    "\(features[link.needing].label)\(labels[link.from].map { " in \($0)" } ?? "") needs \(features[link.needed].label)"
                }
                let said = needs.count > 4 ? Array(needs.prefix(3)) + ["so on round to \(name(way[0].from))"] : needs
                problems[start] = "\(BuildOrder.circularLead) \(way.count == 2 ? "between" : "among") "
                    + "\(listed(way.map { name($0.from) })): "
                    + said.dropLast().joined(separator: ", ") + ", and " + (said.last ?? "") + ". "
                    + (way.count == 2 ? "Neither can be built first." : "None of them can be built first.")
            }
            for index in ring { told[features[index].id] = problems[unit(index)] }
        }
        return told
    }
}

extension Evaluation {
    /// The circular dependencies that features did not build for
    /// (`DocumentContents.unbuildable`), each said once.
    public var circular: [String] {
        Set(states.values.compactMap(\.error).filter { $0.hasPrefix(BuildOrder.circularLead) }).sorted()
    }

    /// How many features did not build for something else.
    public var otherFailures: Int {
        states.values.count { $0.error.map { !$0.hasPrefix(BuildOrder.circularLead) } ?? false }
    }
}

extension DocumentContents {
    /// What is built from what: each feature with a feature it is built
    /// from or names a face of, which is what the order things are built
    /// in goes by. The part a thing is in is not of this, nor what mates,
    /// instances and studies name.
    public var buildNeeds: [(needed: UUID, needing: UUID)] {
        let named = Dictionary(features.map { ($0.name, $0.id) }, uniquingKeysWith: { first, _ in first })
        let known = Set(features.map(\.id))
        let shown = shownByTools
        var found = [(needed: UUID, needing: UUID)]()
        for feature in features {
            var names = feature.faceReferences.map { String($0.prefix { $0 != "." }) }
            if let source = feature.attachment?.source { names.append(source) }
            if let source = feature.faceSource { names.append(source) }
            var seen = Set<UUID>()
            for id in feature.inputs + names.compactMap({ named[$0] }) + (feature.repeatedBody.map { [$0] } ?? [])
                + (shown[feature.id] ?? []) {
                guard id != feature.id, known.contains(id), seen.insert(id).inserted else { continue }
                found.append((id, feature.id))
            }
        }
        return found
    }
}

/// The order a history is built in: see `DocumentContents.buildOrder`.
public struct BuildOrder {
    /// How what a feature in a ring of features is told begins, which is
    /// how it is known for that among what did not build.
    public static let circularLead = "Circular dependency"

    public struct Step {
        public var feature: UUID
        public var name: String
        /// The body it is in, by what the body is called.
        public var body: String?
        /// The features it names, which are built before it.
        public var needs: [UUID]
    }

    /// Every feature, in the order built.
    public var steps = [Step]()
    /// The bodies that are built in turns, because each needs another.
    public var turns = [String]()
    /// Features that each need another of them: no order builds these.
    public var rings = [[UUID]]()
}

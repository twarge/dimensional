// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

// Things copied out of a document, to be pasted into it or into another.
//
// What is copied is text, in Cadmium, as a document is: a document of its
// own that holds what was copied and all that it is made from, so that it
// can be pasted anywhere that takes text and read by anything that reads
// Cadmium. A body comes with its sketches, its datums and the solids it
// used up; a part with all that is in it; and whatever any of that is made
// from outside itself (the body a sketch is drawn on a face of, the body an
// instance shows, the study a fixture is in) comes too, so that the text
// builds by itself.
//
// Pasted back into the document it was copied from, what only came along
// is not made a second time: the copy of a sketch on a face is on that same
// face, and the copy of an instance shows the same body. `Clip.context`
// names what came along, and the paste is told when it is into the same
// document (`paste(_:reusing:into:)`).
//
// What is copied is given where it stands in the document, whatever part it
// was in, and pasted into a part it is given again in that part's
// coordinates: a copy lies where what it was copied from lies.

/// What a copy puts on the pasteboard.
public struct Clip: Hashable, Sendable {
    /// A document of what was copied and what it is made from, in Cadmium.
    public var text: String
    /// What was copied itself, by what each is called.
    public var copied: [String]
    /// What only came along, because what was copied is made from it: by
    /// its name in the text, said from outside every part and body, the
    /// name its faces carry in the document it was copied from.
    public var context: [String: String]
}

extension DocumentContents {
    /// What copying `ids` copies as its own: each as the thing it is of, a
    /// feature of a body as the body, with all that is in it. It is also
    /// what cutting them takes out. `roots` are the things themselves.
    public func clipped(_ ids: Set<UUID>) -> (roots: Set<UUID>, owned: Set<UUID>) {
        let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var chains = [UUID: FeatureBody]()
        for body in bodies {
            for id in body.features { chains[id] = body }
        }
        var inBodies = [UUID: [UUID]]()
        for (id, base) in bodyMembership { inBodies[base, default: []].append(id) }
        var roots = Set<UUID>()
        for id in ids {
            guard let feature = byID[id] else { continue }
            if feature.isPart || feature.isInstance || feature.isSketch || feature.isBinder || feature.isDatum
                || feature.isDecal || feature.isNote || feature.isMate {
                roots.insert(id)
            } else {
                roots.insert(chains[id]?.base ?? id)
            }
        }
        var owned = Set<UUID>()
        for root in roots {
            owned.insert(root)
            if byID[root]?.isPart == true {
                owned.formUnion(members(of: root))
            } else if let body = chains[root], body.base == root {
                owned.formUnion(body.features)
                owned.formUnion(inBodies[root] ?? [])
            }
            // A study with what it is solved with.
            if byID[root]?.isStudyHead == true { owned.formUnion(conditions(of: root).map(\.id)) }
        }
        return (roots, owned)
    }

    /// What copying `ids` copies. Nil where none of them is anything.
    public func clip(of ids: Set<UUID>) -> Clip? {
        let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var chains = [UUID: FeatureBody]()
        for body in bodies {
            for id in body.features { chains[id] = body }
        }
        var inBodies = [UUID: [UUID]]()
        for (id, base) in bodyMembership { inBodies[base, default: []].append(id) }
        // What was copied itself, with all that is its own.
        let (roots, own) = clipped(ids)
        var owned = own
        guard !roots.isEmpty else { return nil }

        // And all that any of it is made from, a body whole.
        let named = Dictionary(features.map { ($0.name, $0.id) }, uniquingKeysWith: { first, _ in first })
        var all = owned
        var queue = Array(owned)
        while let id = queue.popLast() {
            guard let feature = byID[id] else { continue }
            // The part a thing is in does not come with it.
            var needed = feature.mentions(named).filter { $0 != feature.container }
            // What a study is solved with is written in its braces, so
            // the study comes along with it.
            if feature.isCondition, let study = study(of: feature) { needed.append(study.id) }
            if feature.isPart {
                needed += members(of: id)
            } else if let body = chains[id] {
                needed += body.features + (inBodies[body.base] ?? [])
            }
            for other in needed where byID[other] != nil && all.insert(other).inserted { queue.append(other) }
        }

        // Given where it stands in the document: whatever is in a part
        // that does not come is taken out of it.
        var scratch = self
        let partOf = scratch.partOf
        let leaving = all.filter { id in partOf[id].map { !all.contains($0) } ?? false }
        if !leaving.isEmpty { scratch.move(Set(leaving), into: nil) }
        // A move may have put a feature after an import to say where it is.
        for feature in scratch.features where byID[feature.id] == nil {
            all.insert(feature.id)
            if let target = feature.target, owned.contains(target) { owned.insert(feature.id) }
        }
        // A sketch said to be in a body that does not come is in none.
        let said = scratch
        for index in scratch.features.indices where all.contains(scratch.features[index].id) {
            if let body = scratch.features[index].inBody, !all.contains(body) { scratch.features[index].inBody = nil }
        }
        scratch.keepSketchesInPlace(since: said)
        for index in scratch.features.indices where all.contains(scratch.features[index].id) {
            if let part = scratch.features[index].container, !all.contains(part) { scratch.features[index].container = nil }
            if let study = scratch.features[index].inStudy, !all.contains(study) { scratch.features[index].inStudy = nil }
        }

        var out = DocumentContents(features: scratch.features.filter { all.contains($0.id) })
        // The values its numbers are worked out from, and the materials
        // of the document's own that it is made of.
        out.values = values
        out.materials = materials
        let copied = out.features.filter { roots.contains($0.id) }.map(\.shortName)
        let names = out.textNames
        var context = [String: String]()
        for feature in out.features where !owned.contains(feature.id) {
            if let said = names.name(of: feature.id) { context[said] = byID[feature.id]?.name ?? feature.name }
        }
        return Clip(text: out.script, copied: copied, context: context)
    }

    /// Adds what `text` holds, a document in Cadmium, after what is here,
    /// under names that are free here, and into the part `part`, where it
    /// stands in the document. Returns the features added.
    ///
    /// `context` is what of it only came along with what was copied, and
    /// is given when the text was copied from this document: each of those
    /// is here already, and what is pasted is made from the ones here. If
    /// any of them has gone since, all of it is pasted.
    @discardableResult
    public mutating func paste(_ text: String, reusing context: [String: String] = [:], into part: UUID? = nil) throws -> Set<UUID> {
        var incoming = try DocumentContents(script: text)
        guard !incoming.features.isEmpty else {
            throw KernelError("There is nothing in that text to paste: no feature of a model.")
        }
        let here = Dictionary(features.map { ($0.name, $0.id) }, uniquingKeysWith: { first, _ in first })
        var reused = [UUID: UUID]()
        var came = 0
        // What a face of one of them is called there, and here.
        var known = [String: String]()
        if !context.isEmpty {
            let names = incoming.textNames
            for feature in incoming.features {
                guard let was = names.name(of: feature.id).flatMap({ context[$0] }) else { continue }
                came += 1
                known[feature.name] = was
                if let id = here[was] { reused[feature.id] = id }
            }
        }
        if !reused.isEmpty, reused.count == came, came < incoming.features.count {
            // What is pasted is under names of its own, so that what it
            // refers to of what is here can go by the names here.
            var apart = [String: String]()
            for index in incoming.features.indices where reused[incoming.features[index].id] == nil {
                let name = incoming.features[index].name
                guard here[name] != nil || known.values.contains(name) else { continue }
                let new = Self.kernelName(incoming.features[index].shortName, taken: Set(here.keys).union(incoming.names).union(apart.values))
                apart[name] = new
                incoming.features[index].name = new
            }
            incoming.follow(renamed: apart.merging(known) { first, _ in first })
            incoming.features.removeAll { reused[$0.id] != nil }
            for index in incoming.features.indices {
                incoming.features[index].replaceInputs { reused[$0] ?? $0 }
                if let container = incoming.features[index].container {
                    incoming.features[index].container = reused[container] ?? container
                }
                if let study = incoming.features[index].inStudy { incoming.features[index].inStudy = reused[study] ?? study }
            }
            // The values are this document's own, as they now are.
            incoming.values = ""
        }
        // Whatever the text says of drawings, exports and the like is a
        // document's, not what was copied out of one.
        let before = Set(features.map(\.id))
        merge(incoming)
        let added = Set(features.map(\.id)).subtracting(before)
        if let part, feature(part)?.isPart == true {
            let loose = Set(features.lazy.filter { added.contains($0.id) && $0.container == nil && !$0.isMate }.map(\.id))
            if canMove(loose, into: part) { move(loose, into: part) }
        }
        return Set(features.map(\.id)).subtracting(before)
    }
}

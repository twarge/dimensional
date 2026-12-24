// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// A face of a solid, said so that it still means the same face after the
/// history before it changes.
///
/// A face is known by the names its history gave it (`Pad.e3`), and a name
/// is not a key: one name is on several faces once its face has been cut in
/// two, repeated by a pattern or given a wall inside by a shell, and one
/// face carries several once faces have grown together. So a reference
/// holds every name the face carried when it was picked, and where those
/// are still not one face, what tells it from the others.
///
/// One name alone and nothing more is what a document written before this
/// holds, and what a script says as `Pad.e3`: every face carrying the name.
public struct FaceReference: Hashable, Sendable {
    /// What tells a face from the others carrying the same names.
    public struct Disambiguator: Hashable, Sendable {
        /// The face the names were first given to, rather than one made
        /// from it since, which carries a name more: a pattern's copy of
        /// it, or the wall of a shell's hollow behind it.
        public var isOriginal = false
        /// Names of faces it meets, for one piece of a face cut in pieces:
        /// the pieces carry the same names and have different neighbors.
        public var beside: [String] = []
        /// About where it was, in its solid's own coordinates: of the faces
        /// still alike after all the rest, the one nearest is meant.
        public var near: SIMD3<Double>?

        public init(isOriginal: Bool = false, beside: [String] = [], near: SIMD3<Double>? = nil) {
            self.isOriginal = isOriginal
            self.beside = beside
            self.near = near
        }

        var isEmpty: Bool { !isOriginal && beside.isEmpty && near == nil }
    }

    /// The names the face carries, all of them, the first being the one it
    /// is called by. Never empty.
    public var names: [String]
    public var disambiguator: Disambiguator?

    public init(_ name: String) {
        names = [name]
    }

    public init(names: [String], disambiguator: Disambiguator? = nil) {
        precondition(!names.isEmpty, "a face reference has a name")
        self.names = names
        self.disambiguator = disambiguator.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The name it is called by.
    public var name: String { names[0] }

    /// One name and nothing else: every face carrying the name.
    public var isPlain: Bool { names.count == 1 && disambiguator == nil }

    /// The name of the feature the face is named after.
    public var source: String { String(name.prefix { $0 != "." }) }

    /// Whether it is called after a binder (`Binder.bound`): a face of the
    /// binder's solid, which is looked for there.
    public var isBound: Bool { name.split(separator: ".").last.map(String.init) == Feature.Binder.face }

    /// What it is called where it is shown.
    public var title: String {
        // Each feature by what it is called, and not the kernel's number for it.
        var text = names.map(Feature.shortFace).joined(separator: " + ")
        if disambiguator?.isOriginal == true { text += " (original)" }
        if let beside = disambiguator?.beside, !beside.isEmpty {
            text += " by " + beside.map(Feature.shortFace).joined(separator: ", ")
        }
        return text
    }

    /// Everything that tells it from another reference, as one string.
    var key: String {
        var text = names.joined(separator: "+")
        guard let disambiguator else { return text }
        if disambiguator.isOriginal { text += "!" }
        if !disambiguator.beside.isEmpty { text += "~" + disambiguator.beside.joined(separator: "+") }
        if let near = disambiguator.near { text += "@\(near.x),\(near.y),\(near.z)" }
        return text
    }

    /// Every name in it: the face's own, and its neighbors'.
    var allNames: [String] { names + (disambiguator?.beside ?? []) }

    /// Every name in it, put through `fix`.
    func mapNames(_ fix: (String) -> String) -> FaceReference {
        var copy = self
        copy.names = names.map(fix)
        copy.disambiguator?.beside = disambiguator?.beside.map(fix) ?? []
        return copy
    }
}

extension FaceReference: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) { self.init(value) }
}

extension FaceReference: Codable {
    private enum CodingKeys: String, CodingKey { case names, original, beside, near }

    /// A name alone is written as the name.
    public init(from decoder: Decoder) throws {
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            self.init(name)
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let names = try container.decode([String].self, forKey: .names)
        guard !names.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .names, in: container, debugDescription: "A face has a name.")
        }
        self.init(names: names, disambiguator: Disambiguator(
            isOriginal: try container.decodeIfPresent(Bool.self, forKey: .original) ?? false,
            beside: try container.decodeIfPresent([String].self, forKey: .beside) ?? [],
            near: try container.decodeIfPresent(SIMD3<Double>.self, forKey: .near)
        ))
    }

    public func encode(to encoder: Encoder) throws {
        if isPlain {
            var container = encoder.singleValueContainer()
            try container.encode(name)
            return
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(names, forKey: .names)
        if disambiguator?.isOriginal == true { try container.encode(true, forKey: .original) }
        if let beside = disambiguator?.beside, !beside.isEmpty { try container.encode(beside, forKey: .beside) }
        try container.encodeIfPresent(disambiguator?.near, forKey: .near)
    }
}

/// What a reference comes to on a solid: the numbers of the faces or edges
/// it means there, as the solid's topology numbers them.
public enum ReferenceResolution: Hashable, Sendable {
    case one(Int)
    /// More than one: the reference no longer says which.
    case many([Int])
    /// None: what it meant is gone, or is called something else.
    case lost

    public init(_ numbers: [Int]) {
        switch numbers.count {
        case 0: self = .lost
        case 1: self = .one(numbers[0])
        default: self = .many(numbers)
        }
    }

    public var numbers: [Int] {
        switch self {
        case let .one(number): [number]
        case let .many(numbers): numbers
        case .lost: []
        }
    }

    public var isLost: Bool { self == .lost }
}

/// How a feature's reference stood when the history was last built, for
/// marking it where it is shown.
public enum ReferenceStatus: Hashable, Sendable {
    case found
    /// It means this many faces or edges, and was made to mean one.
    case many(Int)
    case lost

    public init(_ resolution: ReferenceResolution) {
        switch resolution {
        case .one: self = .found
        case let .many(numbers): self = .many(numbers.count)
        case .lost: self = .lost
        }
    }
}

extension SolidTopology {
    /// The faces `reference` means on this solid. This is the one place a
    /// face reference is turned into faces: everything that takes one — a
    /// shell, a draft, a finish, a decal, a sketch on a face, an extrusion
    /// up to a face, a blend's edges and a drawing's dimensions — asks here.
    ///
    /// They are the faces carrying every name of the reference, narrowed by
    /// what the reference says besides: to the ones carrying the fewest
    /// other names, to the ones beside the neighbors it names, and to the
    /// one nearest where it was. What narrows to nothing is not used, so a
    /// neighbor that has gone leaves the rest to decide.
    public func resolve(_ reference: FaceReference) -> ReferenceResolution {
        let wanted = Set(reference.names)
        var found = faces.indices.filter { wanted.isSubset(of: faces[$0].names) }
        guard !found.isEmpty else { return .lost }
        if let disambiguator = reference.disambiguator {
            if disambiguator.isOriginal, let fewest = found.map({ faces[$0].names.count }).min() {
                found = found.filter { faces[$0].names.count == fewest }
            }
            if found.count > 1, !disambiguator.beside.isEmpty {
                let beside = Set(disambiguator.beside)
                let neighbors = neighborNames(of: found)
                let narrowed = found.filter { beside.isSubset(of: neighbors[$0] ?? []) }
                if !narrowed.isEmpty { found = narrowed }
            }
            if found.count > 1, let near = disambiguator.near {
                let placed = found.compactMap { index in faces[index].at.map { (index, simd_distance($0, near)) } }
                if let nearest = placed.min(by: { $0.1 < $1.1 }) { found = [nearest.0] }
            }
        }
        return ReferenceResolution(found.map { $0 + 1 })
    }

    /// The names on the faces each of `wanted` meets, by its place in `faces`.
    private func neighborNames(of wanted: [Int]) -> [Int: Set<String>] {
        var out = [Int: Set<String>]()
        let wanted = Set(wanted)
        for edge in edges where edge.faces.count == 2 {
            let (a, b) = (edge.faces[0] - 1, edge.faces[1] - 1)
            guard a != b, faces.indices.contains(a), faces.indices.contains(b) else { continue }
            if wanted.contains(a) { out[a, default: []].formUnion(faces[b].names) }
            if wanted.contains(b) { out[b, default: []].formUnion(faces[a].names) }
        }
        return out
    }

    /// Where the faces of an edge reference meet: each pair of faces, one
    /// meant by each side, that share an edge, with the edges they share.
    /// For an edge said by its faces' surfaces rather than the faces
    /// themselves the kernel decides, and this is only where the faces meet.
    public func meetings(of reference: EdgeReference) -> [(a: Int, b: Int, edges: [Int])] {
        let first = Set(resolve(reference.a).numbers), second = Set(resolve(reference.b).numbers)
        guard !first.isEmpty, !second.isEmpty else { return [] }
        var order = [[Int]]()
        var found = [[Int]: [Int]]()
        for (index, edge) in edges.enumerated() where edge.faces.count == 2 && edge.faces[0] != edge.faces[1] {
            var pair = edge.faces
            if first.contains(pair[1]), second.contains(pair[0]), !(first.contains(pair[0]) && second.contains(pair[1])) {
                pair.swapAt(0, 1)
            }
            guard first.contains(pair[0]), second.contains(pair[1]) else { continue }
            if found[pair] == nil { order.append(pair) }
            found[pair, default: []].append(index + 1)
        }
        return order.map { (a: $0[0], b: $0[1], edges: found[$0] ?? []) }
    }

    /// The edges `reference` means on this solid.
    public func resolve(_ reference: EdgeReference) -> ReferenceResolution {
        ReferenceResolution(meetings(of: reference).flatMap(\.edges))
    }

    /// Every edge round the faces `faces` mean here, those between two of
    /// them too, each said by the two faces it lies between with the one
    /// meant first: what a fillet or a chamfer of whole faces takes. A
    /// seam, which joins a face to itself, has nothing to round, and an
    /// edge of a face with no name cannot be said: neither is among them.
    public func edges(round faces: [FaceReference]) -> [EdgeReference] {
        // Each face meant, with the place among `faces` of what means it.
        var meant = [Int: Int]()
        for (place, face) in faces.enumerated() {
            for number in resolve(face).numbers where meant[number] == nil { meant[number] = place }
        }
        guard !meant.isEmpty else { return [] }
        let namer = Namer(self)
        var named = [Int: FaceReference?]()
        func reference(_ number: Int) -> FaceReference? {
            if let known = named[number] { return known }
            let made = self.faces.indices.contains(number - 1) ? namer.reference(to: number - 1) : nil
            named[number] = made
            return made
        }
        var out = [EdgeReference]()
        var seen = Set<EdgeReference>()
        for edge in edges where edge.faces.count == 2 && edge.faces[0] != edge.faces[1] {
            var (first, second) = (edge.faces[0], edge.faces[1])
            guard meant[first] != nil || meant[second] != nil else { continue }
            if (meant[second] ?? .max) < (meant[first] ?? .max) { swap(&first, &second) }
            guard let a = reference(first), let b = reference(second) else { continue }
            let between = EdgeReference(a: a, b: b)
            if seen.insert(between).inserted { out.append(between) }
        }
        return out
    }

    /// The number the kernel takes the face numbered `number` here by.
    public func kernelID(ofFace number: Int) -> Int? {
        faces.indices.contains(number - 1) ? faces[number - 1].id : nil
    }

    /// The face numbered `number`, said so that it can be found again:
    /// every name it carries, and where other faces carry them too, what
    /// tells it from them. Nil for a face with no name.
    public func reference(toFace number: Int) -> FaceReference? {
        faces.indices.contains(number - 1) ? Namer(self).reference(to: number - 1) : nil
    }

    /// Every face and every edge said so that it can be found again, by
    /// its place: what `reference(toFace:)` and `edgeReference` give, for
    /// all of them at once.
    public func references() -> (faces: [FaceReference?], edges: [EdgeReference?]) {
        let namer = Namer(self)
        let named = faces.indices.map(namer.reference(to:))
        let between = edges.map { edge -> EdgeReference? in
            guard edge.faces.count == 2, edge.faces[0] != edge.faces[1],
                  named.indices.contains(edge.faces[0] - 1), named.indices.contains(edge.faces[1] - 1),
                  let a = named[edge.faces[0] - 1], let b = named[edge.faces[1] - 1]
            else { return nil }
            return EdgeReference(a: a, b: b, exact: true)
        }
        return (named, between)
    }

    /// What says which face is which: the faces by each name, and the
    /// names each face is beside, worked out once for the solid.
    private struct Namer {
        let topology: SolidTopology
        var carrying = [String: [Int]]()
        var beside: [Set<String>]

        init(_ topology: SolidTopology) {
            self.topology = topology
            for (index, face) in topology.faces.enumerated() {
                for name in face.names { carrying[name, default: []].append(index) }
            }
            beside = Array(repeating: [], count: topology.faces.count)
            for edge in topology.edges where edge.faces.count == 2 {
                let (a, b) = (edge.faces[0] - 1, edge.faces[1] - 1)
                guard a != b, beside.indices.contains(a), beside.indices.contains(b) else { continue }
                beside[a].formUnion(topology.faces[b].names)
                beside[b].formUnion(topology.faces[a].names)
            }
        }

        func reference(to index: Int) -> FaceReference? {
            let faces = topology.faces
            let names = faces[index].names
            guard let rarest = names.min(by: { (carrying[$0]?.count ?? 0) < (carrying[$1]?.count ?? 0) }) else {
                return nil
            }
            // The faces carrying every name of this one.
            let wanted = Set(names)
            var alike = (carrying[rarest] ?? []).filter { wanted.isSubset(of: faces[$0].names) }
            guard alike.count > 1 else { return FaceReference(names: names) }

            var disambiguator = FaceReference.Disambiguator()
            // One made from it since carries a name more: a pattern's copy,
            // the inside of a wall a shell added.
            let fewest = alike.map { faces[$0].names.count }.min() ?? names.count
            if names.count == fewest {
                let originals = alike.filter { faces[$0].names.count == fewest }
                if originals.count < alike.count {
                    disambiguator.isOriginal = true
                    alike = originals
                }
            }
            if alike.count > 1 {
                // Pieces of one face, or the walls of a hollow: told apart
                // by a neighbor the others do not have, as far as that
                // goes, and by where it is.
                for name in beside[index].sorted() where alike.count > 1 && disambiguator.beside.count < 3 {
                    let narrowed = alike.filter { beside[$0].contains(name) }
                    if narrowed.count < alike.count {
                        disambiguator.beside.append(name)
                        alike = narrowed
                    }
                }
                disambiguator.near = faces[index].at
            }
            return FaceReference(names: names, disambiguator: disambiguator)
        }
    }
}

extension Feature {
    /// An extrusion or a revolution up to a face, which is looked for on the
    /// solid handed to it last.
    var isMeasuredToFace: Bool {
        if case let .extrude(extrude) = kind, case .toFace = extrude.extent { return true }
        if case let .revolve(revolve) = kind, case .face = revolve.upTo { return true }
        if case .unfold = kind { return true }
        return false
    }

    /// The faces it refers to, other than through a blend's edges: a
    /// blend's are the faces it takes whole.
    public var faceReferenceList: [FaceReference] {
        switch kind {
        case let .fillet(blend), let .chamfer(blend): blend.faces
        case let .shell(shell): shell.faces
        case let .defeature(defeature): defeature.faces
        case let .thicken(thicken): thicken.faces
        case let .moveFaces(moveFaces): moveFaces.faces
        case let .fullRound(fullRound): fullRound.faces
        case let .draft(draft): draft.faces
        case let .surface(surface): surface.faces
        case let .thread(thread): [thread.face]
        case let .extrude(extrude):
            if case let .toFace(face) = extrude.extent { [face] } else { [] }
        case let .revolve(revolve):
            if case let .face(face) = revolve.upTo { [face] } else { [] }
        case let .decal(decal): [decal.face]
        case let .heat(heat): heat.faces
        case let .structural(structural): structural.faces
        case let .unfold(unfold): [unfold.face]
        case let .sketch(sketch): sketch.attachment.map { [$0.face] } ?? []
        default: []
        }
    }

    /// The edges it refers to: a fillet's or a chamfer's.
    public var edgeReferenceList: [EdgeReference] {
        switch kind {
        case let .fillet(blend), let .chamfer(blend): blend.edges
        case let .bend(bend): [bend.edge]
        case let .fastener(fastener): fastener.seat.map { [$0.edge] } ?? []
        default: []
        }
    }

    /// How each face and edge it refers to stands on a solid with
    /// `topology`, by the reference's title.
    public func referenceStatuses(on topology: SolidTopology) -> [String: ReferenceStatus] {
        var out = [String: ReferenceStatus]()
        for face in faceReferenceList { out[face.title] = ReferenceStatus(topology.resolve(face)) }
        for edge in edgeReferenceList {
            let meetings = topology.meetings(of: edge)
            if !edge.exact {
                // Wherever the surfaces meet, which only the kernel knows:
                // all that can be said here is whether the faces are there.
                out[edge.title] = topology.resolve(edge.a).isLost || topology.resolve(edge.b).isLost ? .lost : .found
            } else {
                out[edge.title] = meetings.isEmpty ? .lost : meetings.count == 1 ? .found : .many(meetings.count)
            }
        }
        return out
    }

    /// What to say of the references that are now several, where that
    /// changes what the feature does: a shell, a draft, a finish or a
    /// decal over more faces than were picked, a blend along more edges.
    /// An extrusion up to a face and a sketch on one go by the face's
    /// plane, which the pieces of a face share.
    func widened(_ statuses: [String: ReferenceStatus]) -> String? {
        switch kind {
        case .shell, .defeature, .thicken, .moveFaces, .fullRound, .draft, .surface, .decal, .fillet, .chamfer: break
        default: return nil
        }
        var said = [String]()
        for face in faceReferenceList {
            if case let .many(count) = statuses[face.title] { said.append("\(face.title) now matches \(count) faces.") }
        }
        for edge in edgeReferenceList {
            if case let .many(count) = statuses[edge.title] { said.append("\(edge.title) now matches \(count) edges.") }
        }
        var unique = [String]()
        for sentence in said where !unique.contains(sentence) { unique.append(sentence) }
        return unique.isEmpty ? nil : unique.joined(separator: " ")
    }
}

extension Feature.Blend {
    /// The blend as it is built on a solid with `topology`: the faces it
    /// takes whole said as the edges round them there, after the edges it
    /// lists, and no faces left. An edge it lists is not taken twice for
    /// being round one of its faces as well.
    public func resolved(on topology: SolidTopology) -> Feature.Blend {
        guard !faces.isEmpty else { return self }
        var built = self
        built.faces = []
        let listed = Set(edges.flatMap { topology.resolve($0).numbers })
        for edge in topology.edges(round: faces) where !edges.contains(edge) {
            if !listed.isEmpty, Set(topology.resolve(edge).numbers).isSubset(of: listed) { continue }
            built.edges.append(edge)
        }
        return built
    }

    /// Takes `face` whole, and lets go of the edges listed that lie round
    /// it, which the face now says: so a blend made of a face's edges one
    /// by one comes to be of the face. An edge said by its surfaces
    /// (`exact = false`) may run on past the face and is kept, and so is
    /// one a chamfer of two sizes has the face second of, whose first size
    /// would change sides.
    public mutating func take(whole face: FaceReference) {
        guard !faces.contains(face) else { return }
        faces.append(face)
        let isEven = secondSize == nil && angle == nil
        edges.removeAll { $0.exact && ($0.a == face || ($0.b == face && isEven)) }
    }

    /// What the face a fillet or a chamfer puts along each of its edges is
    /// called, after `round_` or `bevel_`: the names of the two faces the
    /// edge lies between, `Pad_e1_Pad_end`, whichever way round they were
    /// said. It does not depend on the edge's place among the others, so
    /// taking an edge out of the blend leaves the rest called what they
    /// were. Edges between faces of the same names, which only a neighbor
    /// or a place tells apart, are numbered among themselves.
    ///
    /// The faces are named here by what their features are called, and
    /// not by which of that name the kernel has each as (`Extrude` for
    /// `Extrude~2`: see NameScopes.swift), so the face is called the same
    /// whatever that number is, which is not kept.
    public var faceKeys: [String] {
        var seen = [String: Int]()
        return edges.map { edge in
            let sides = [edge.a, edge.b].map { $0.names.map(Feature.shortFace).joined(separator: "_") }.sorted()
            let key = String(sides.joined(separator: "_").map { $0.isLetter || $0.isNumber || $0 == "_" ? $0 : "_" })
            seen[key, default: 0] += 1
            return seen[key] == 1 ? key : "\(key)_\(seen[key] ?? 0)"
        }
    }
}

extension DocumentContents {
    /// Follows the faces of fillets and chamfers that a document from
    /// before they were named by their edges refers to by number:
    /// `Fillet.round_1` is the face along the fillet's second edge, which
    /// is now `Fillet.round_Pad_e1_Pad_end`. A number past the blend's last
    /// edge, or of a feature that is no blend, is left as it is written.
    mutating func followBlendNumbers() {
        var edges = [String: [String]]()
        for feature in features {
            switch feature.kind {
            case let .fillet(blend): edges[feature.name + ".round_"] = blend.faceKeys
            case let .chamfer(blend): edges[feature.name + ".bevel_"] = blend.faceKeys
            default: break
            }
        }
        guard !edges.isEmpty else { return }
        func fix(_ name: String) -> String {
            guard let cut = name.lastIndex(of: "_"), let place = Int(name[name.index(after: cut)...]),
                  let keys = edges[String(name[...cut])], keys.indices.contains(place)
            else { return name }
            return String(name[...cut]) + keys[place]
        }
        // One blend's edges may lie on another's faces, so the faces are
        // followed in the order the blends come: an earlier one's names
        // are settled before a later one's are made from them.
        for index in features.indices {
            features[index].mapFaceReferences { $0.mapNames(fix) }
            switch features[index].kind {
            case let .fillet(blend): edges[features[index].name + ".round_"] = blend.faceKeys
            case let .chamfer(blend): edges[features[index].name + ".bevel_"] = blend.faceKeys
            default: break
            }
        }
        for index in drawings.indices {
            for place in drawings[index].dimensions.indices {
                drawings[index].dimensions[place].anchors = drawings[index].dimensions[place].anchors.map { anchor in
                    switch anchor {
                    case let .edge(edge):
                        .edge(EdgeReference(a: edge.a.mapNames(fix), b: edge.b.mapNames(fix), exact: edge.exact))
                    case let .outline(face, part): .outline(face.mapNames(fix), part: part)
                    case let .vertex(vertex): .vertex(vertex.mapNames(fix))
                    default: anchor
                    }
                }
            }
        }
    }
}

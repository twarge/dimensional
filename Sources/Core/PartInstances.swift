// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// What an instance shows, and where.
//
// Nothing here builds anything. An instance names a body, a part or another
// instance; this reads from the history which solids that comes to and
// where each stands, and the evaluator draws the solids it already has
// there. A part shown again brings the instances in it, so one solid can be
// shown any number of times through any number of instances, each showing
// known by the instances it came through.
//
// An instance that a body's features use up, a boolean's tool, is in that
// body (`DocumentContents.bodyMembership`) and is given in the body's
// coordinates: it puts the solid it shows, as that was built, where its
// placement says there. Where the body stands is then nothing to what is
// cut from it, and neither is where the body it shows does.

/// One solid as an instance shows it.
public struct Occurrence: Hashable, Sendable {
    /// The feature whose solid it is.
    public var solid: UUID
    /// Where the coordinates the solid was built in stand in the document.
    public var frame: Placement
    /// The instances it is shown through, outermost first, and then the
    /// solid's feature.
    public var path: [UUID]
    /// For a copy a pattern of bodies places: the move, in the document,
    /// that takes what it is a copy of from where that stands to where
    /// the copy does. It is the pattern's own, and for a copy of a copy
    /// each pattern's, one after the other. What it is a copy of moved,
    /// the copy is that moved the same way, seen from here.
    public var moved = Placement.identity

    /// A name for this one showing, the same whenever it is the same.
    public var id: UUID {
        var bytes = [UInt8](repeating: 0, count: 16)
        for (place, step) in path.enumerated() {
            let raw = withUnsafeBytes(of: step.uuid) { Array($0) }
            // Turned by its place, so that the order tells.
            for index in 0..<16 {
                let turned = raw[(index + place * 5) % 16]
                bytes[index] = bytes[index] &* 31 &+ turned &+ UInt8(truncatingIfNeeded: place)
            }
        }
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}

/// A history read once for what its instances show.
public struct Instances: Sendable {
    private let byID: [UUID: Feature]
    private let frames: [UUID: Placement]
    /// The last feature of the body each feature is in.
    private let tipOf: [UUID: UUID]
    /// Where each body that stands somewhere of its own does, by its last
    /// feature: its solid is built in the body's coordinates, and shown
    /// where the body puts them.
    private let bodyAt: [UUID: Placement]
    /// What something else was built from: in that thing's solid now, and
    /// not beside it.
    private let used: Set<UUID>
    /// What is directly in each part, in the order of the history.
    private let held: [UUID: [UUID]]
    /// Where each part's coordinates stand in the document.
    private let partFrames: [UUID: Placement]
    /// The part each thing is directly in.
    private let holder: [UUID: UUID]

    /// `built`, when given, is the history as the build has it, each
    /// feature with what it found of the model: a pattern of bodies turned
    /// about an axis of a datum or of the model places its copies by that.
    public init(_ document: DocumentContents, built: [Feature]? = nil) {
        byID = Dictionary((built ?? document.features).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        frames = document.frames
        partFrames = document.partFrames
        var tipOf = [UUID: UUID]()
        var bodyAt = [UUID: Placement]()
        for body in document.bodies {
            for id in body.features { tipOf[id] = body.tip }
            if let placed = byID[body.base]?.bodyPlacement, !placed.isIdentity { bodyAt[body.tip] = placed }
        }
        self.tipOf = tipOf
        self.bodyAt = bodyAt
        var used = Set<UUID>()
        for feature in document.features where !feature.isSuppressed {
            for input in feature.inputs { used.insert(input) }
        }
        self.used = used
        var held = [UUID: [UUID]]()
        for (id, part) in document.partOf { held[part, default: []].append(id) }
        holder = document.partOf
        let order = Dictionary(
            document.features.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        self.held = held.mapValues { $0.sorted { order[$0] ?? 0 < order[$1] ?? 0 } }
    }

    /// The solids `instance` shows and where each stands, and what is wrong
    /// with it when something is: what it shows is gone, or is no solid,
    /// or is something the instance is itself in — which would have it
    /// show itself without end, and is refused where it comes round.
    public func occurrences(of instance: Feature) -> (shown: [Occurrence], problem: String?) {
        var found = [Occurrence]()
        var problem: String?
        if instance.placesCopies {
            let pattern = byID[instance.id] ?? instance
            found = repeated(by: pattern, within: [pattern.id], problem: &problem).copies
        } else if case .instance = instance.kind {
            showing(of: instance, within: [], into: &found, problem: &problem)
        }
        return (found, problem)
    }

    /// What `instance` shows, added to `found`. `seen` is what is being
    /// read for what it shows already, an instance or a pattern of bodies
    /// that led here: one of them come round to again would show itself.
    private func showing(
        of instance: Feature, within seen: Set<UUID>, into found: inout [Occurrence], problem: inout String?
    ) {
        guard case let .instance(shown) = instance.kind else { return }
        show(
            shown.of, at: (frames[instance.id] ?? .identity).then(shown.standing { byID[$0] }), through: [instance.id],
            within: seen, into: &found, problem: &problem
        )
    }

    private func show(
        _ id: UUID, at frame: Placement, through path: [UUID], within seen: Set<UUID>,
        into found: inout [Occurrence], problem: inout String?
    ) {
        guard let source = byID[id] else {
            problem = problem ?? "What it shows is missing."
            return
        }
        switch source.kind {
        case .part:
            // The part's own placement and whether it is hidden are
            // the part's; what is in it is shown as the part has it.
            contents(of: id, at: frame, through: path, within: seen, into: &found, problem: &problem)
        case let .instance(inner):
            guard !path.contains(id), !seen.contains(id) else {
                problem = problem ?? "It shows \(source.label), which shows it."
                return
            }
            // Its placement is in place of the inner one's.
            show(inner.of, at: frame, through: path + [id], within: seen, into: &found, problem: &problem)
        case .sketch, .decal, .note, .thermal, .heat, .structural, .source, .detector, .datum, .mate:
            problem = problem ?? "An instance shows a body or a part, and \(source.label) is neither."
        default:
            // A pattern of bodies is shown as what it is of and its
            // copies, where the instance has them: as the part they
            // would be in is.
            if source.placesCopies {
                guard !path.contains(id), !seen.contains(id) else {
                    problem = problem ?? "It shows \(source.label), which shows it."
                    return
                }
                var wrong: String?
                let whole = repeated(by: source, within: seen.union(path).union([id]), problem: &wrong)
                problem = problem ?? wrong.map { "\(source.label): \($0)" }
                let across = frame.then((frames[id] ?? .identity).inverse)
                found += (whole.originals + whole.copies).map {
                    Occurrence(
                        solid: $0.solid, frame: across.then($0.frame), path: path + $0.path,
                        moved: across.then($0.moved).then(across.inverse)
                    )
                }
                return
            }
            // A body is put as it was built, where the instance has
            // it: the instance's placement is in place of the body's
            // own, as it is of a part's, so the one stands where it is
            // put wherever the other goes. Were it put by both, a
            // thing mated to the instance would be chasing whatever
            // moved the body.
            let tip = tipOf[id] ?? id
            found.append(Occurrence(solid: tip, frame: frame, path: path + [tip]))
        }
    }

    /// What is in `part`, the part's coordinates standing at `frame`.
    private func contents(
        of part: UUID, at frame: Placement, through path: [UUID], within seen: Set<UUID>,
        into found: inout [Occurrence], problem: inout String?
    ) {
        for id in held[part] ?? [] {
            guard let member = byID[id], !member.isSuppressed, !member.isHidden else { continue }
            switch member.kind {
            case let .part(inner):
                guard path.count < 64 else { continue }
                contents(
                    of: id, at: frame.then(inner.placement), through: path, within: seen, into: &found,
                    problem: &problem
                )
            case let .instance(inner):
                // One a boolean has used is in the boolean's solid.
                guard !used.contains(id) else { continue }
                guard !path.contains(id), !seen.contains(id) else {
                    problem = problem ?? "It is in what it shows, and would show itself."
                    continue
                }
                show(
                    inner.of, at: frame.then(inner.standing { byID[$0] }), through: path + [id], within: seen,
                    into: &found, problem: &problem
                )
            case .sketch, .decal, .note, .thermal, .heat, .structural, .source, .detector, .datum, .mate:
                continue
            default:
                // The copies a pattern of bodies places there are in the
                // part as its bodies are, and are shown with them: each
                // where the pattern puts it, seen from where the part is
                // shown.
                if member.placesCopies {
                    guard !used.contains(id) else { continue }
                    guard !path.contains(id), !seen.contains(id) else {
                        problem = problem ?? "It is in what it shows, and would show itself."
                        continue
                    }
                    var wrong: String?
                    let copies = repeated(by: member, within: seen.union(path).union([id]), problem: &wrong).copies
                    problem = problem ?? wrong.map { "\(member.label): \($0)" }
                    let across = frame.then((frames[id] ?? .identity).inverse)
                    found += copies.map {
                        Occurrence(
                            solid: $0.solid, frame: across.then($0.frame), path: path + $0.path,
                            moved: across.then($0.moved).then(across.inverse)
                        )
                    }
                    continue
                }
                // A body by its last feature, where nothing else has
                // used it up.
                guard tipOf[id] == id, !used.contains(id) else { continue }
                found.append(Occurrence(solid: id, frame: frame.then(bodyAt[id] ?? .identity), path: path + [id]))
            }
        }
    }

    /// What the patterns of bodies a showing came through call their copy
    /// of it, outermost first: `Row.copy2`, the name the faces of that
    /// copy carry besides their own where its solid is taken to build
    /// with, as a boolean's tool or by a mirror, which is what tells a
    /// copy's face from the face it is a copy of and from the other
    /// copies of it. Empty for a showing that is no pattern's copy.
    public func copyNames(of occurrence: Occurrence) -> [String] {
        var names = [String]()
        for (place, id) in occurrence.path.enumerated().dropLast() {
            guard let pattern = byID[id], pattern.placesCopies, let moves = try? pattern.copyMoves(),
                  let copy = moves.first(where: { Feature.copyMark(id, $0.tag) == occurrence.path[place + 1] })
            else { continue }
            names.append("\(pattern.name).copy\(copy.tag)")
        }
        return names
    }

    /// What a pattern of bodies repeats, each solid of it where it stands
    /// in the document, and what is wrong with it when something is: what
    /// a mirror or a scaled pattern of bodies builds its solid from.
    public func originals(of pattern: Feature) -> (shown: [Occurrence], problem: String?) {
        var problem: String?
        let found = originals(of: byID[pattern.id] ?? pattern, within: [pattern.id], problem: &problem)
        return (problem == nil ? found : [], problem)
    }

    /// What a pattern of bodies repeats, which is what it names as that is
    /// shown: a body as it ends up; every solid an instance shows; every
    /// body, instance and copy in a part; or, of a pattern that places
    /// copies, what that one repeats and every copy it places, so that a
    /// row of a ring is the whole ring again.
    ///
    /// `seen` is what is being read for what it shows already, the pattern
    /// itself among them. With a `problem` there is nothing of it to repeat.
    private func originals(of pattern: Feature, within seen: Set<UUID>, problem: inout String?) -> [Occurrence] {
        guard let named = pattern.repeatedBody else { return [] }
        guard let source = byID[named] else {
            problem = problem ?? "What it repeats is missing."
            return []
        }
        if source.isSuppressed {
            problem = problem ?? "It repeats \(source.label), which is suppressed."
            return []
        }
        var found = [Occurrence]()
        var wrong: String?
        if let refusal = source.whyNotRepeated {
            wrong = refusal
        } else if source.isInstance {
            if seen.contains(named) {
                wrong = "It repeats \(source.label), which shows it."
            } else {
                showing(of: source, within: seen, into: &found, problem: &wrong)
                wrong = wrong.map { "\(source.label): \($0)" }
            }
        } else if source.isPart {
            // As the part stands, with what is in it where the part has it.
            if seen.contains(where: { isInside($0, named) }) {
                wrong = "It is in \(source.label), which it repeats, and would repeat itself."
            } else {
                contents(
                    of: named, at: partFrames[named] ?? .identity, through: [], within: seen, into: &found,
                    problem: &wrong
                )
            }
        } else if source.placesCopies {
            if seen.contains(named) {
                wrong = "It repeats \(source.label), which repeats it."
            } else {
                let inner = repeated(by: source, within: seen.union([named]), problem: &wrong)
                wrong = wrong.map { "\(source.label): \($0)" }
                found = inner.originals + inner.copies
            }
        } else {
            // The body as it ends up, where its own part and placement
            // put it.
            let tip = tipOf[named] ?? named
            found = [Occurrence(solid: tip, frame: frames[tip] ?? .identity, path: [tip])]
        }
        if wrong == nil, found.isEmpty { wrong = "\(source.label) shows no solid to repeat." }
        if let wrong {
            problem = problem ?? wrong
            return []
        }
        return found
    }

    /// Whether `id` is in the part `part`, however far in.
    private func isInside(_ id: UUID, _ part: UUID) -> Bool {
        var at = holder[id]
        var steps = 0
        while let outer = at, steps < 64 {
            if outer == part { return true }
            at = holder[outer]
            steps += 1
        }
        return false
    }

    /// What a linear or a polar pattern of bodies repeats, and the copies
    /// it places, each where it stands in the document: each copy one of
    /// the solids it repeats moved by one of the pattern's moves about
    /// where the pattern is, a showing of its own, known by the pattern,
    /// the copy's place in it, and then what it is a copy of.
    private func repeated(
        by pattern: Feature, within seen: Set<UUID>, problem: inout String?
    ) -> (originals: [Occurrence], copies: [Occurrence]) {
        let moves: [(tag: String, move: Placement)]
        do {
            moves = try pattern.copyMoves()
        } catch {
            problem = problem ?? error.localizedDescription
            return ([], [])
        }
        guard !moves.isEmpty else {
            problem = problem ?? "It makes no copies."
            return ([], [])
        }
        var wrong: String?
        let originals = originals(of: pattern, within: seen, problem: &wrong)
        if let wrong {
            problem = problem ?? wrong
            return ([], [])
        }
        // The move is the pattern's, where the pattern is.
        let at = frames[pattern.id] ?? .identity
        var copies = [Occurrence]()
        for copy in moves {
            let moved = at.then(copy.move).then(at.inverse)
            let mark = Feature.copyMark(pattern.id, copy.tag)
            for original in originals {
                copies.append(Occurrence(
                    solid: original.solid, frame: moved.then(original.frame), path: [pattern.id, mark] + original.path,
                    moved: moved.then(original.moved)
                ))
            }
        }
        return (originals, copies)
    }
}

// MARK: - An instance as a boolean's tool

// What an instance shows can be cut from a solid, joined to it or met with
// it: the boolean is handed the solids the instance shows, each where it
// shows it, and the instance is used up by it as any tool is. The original
// is left as it is. The other way about there is nothing to do: an instance
// has no solid of its own for a boolean to change, so it is never the base.

extension Feature {
    /// Why nothing can be built onto it, where it shows what is built
    /// elsewhere (`showsAgain`) and has no solid of its own to change.
    public var whyNotBase: String? {
        guard showsAgain else { return nil }
        return isInstance
            ? "\(label) is an instance: it shows a solid made elsewhere and has none of its own to change. It can be a tool, not the base."
            : "\(label) shows copies of a body and has no solid of its own to change. It can be a tool, not the base."
    }
}

extension Feature {
    /// Whether a boolean can work with it: a solid, or what shows one again.
    public var canBeCombined: Bool { (startsSolid || showsAgain) && !isEmptyBody }
}

extension Feature.Boolean {
    /// The boolean of the solids picked, in the order of the history: onto
    /// the first that has a solid of its own, with the rest as its tools.
    /// One that is showing comes before one that is hidden, as what is only
    /// there to be a tool often is. Nil where there are not two, or none of
    /// them can be the base.
    public init?(_ operation: BooleanOperation, of picked: [Feature]) {
        let bases = picked.filter { $0.whyNotBase == nil }
        guard picked.count >= 2, let base = bases.first(where: { !$0.isHidden }) ?? bases.first else { return nil }
        self.init(operation: operation, target: base.id, tools: picked.map(\.id).filter { $0 != base.id })
    }

    /// The same solids with one of the tools as the base, and the base a
    /// tool in its place.
    public func based(on tool: UUID) -> Feature.Boolean {
        var changed = self
        changed.target = tool
        changed.tools = tools.map { $0 == tool ? target : $0 }
        return changed
    }
}

extension DocumentContents {
    /// Makes one of a boolean's tools its base, and the base a tool in its
    /// place: cut B from A becomes cut A from B. What was built onto the
    /// boolean stays on it.
    ///
    /// The boolean is then in the other solid's body. Where that solid was
    /// only a piece made in the base's body, the body is the same one the
    /// other way about: it keeps its name, its material and where it
    /// stands, and the old base is the piece made in it.
    public mutating func swapBase(of id: UUID, with tool: UUID) {
        guard let at = features.firstIndex(where: { $0.id == id }), case let .boolean(boolean) = features[at].kind,
              boolean.tools.contains(tool), let made = feature(tool), made.whyNotBase == nil
        else { return }
        let old = body(containing: boolean.target)?.base
        let new = body(containing: tool)?.base
        let isWithin = new.flatMap { bodyMembership[$0] } == old
        features[at].kind = .boolean(boolean.based(on: tool))
        guard isWithin, let old, let new, old != new, let from = features.firstIndex(where: { $0.id == old }),
              let to = features.firstIndex(where: { $0.id == new }) else { return }
        let was = features[from]
        features[to].bodyName = was.bodyName
        features[to].bodyPlacement = was.bodyPlacement
        features[to].bodyValues = was.bodyValues
        // Unless it says for itself what it is made of and how it looks.
        let takesMaterial = features[to].material == nil, takesLook = features[to].look.isEmpty
        if takesMaterial { features[to].material = was.material }
        if takesLook { features[to].look = was.look }
        features[to].container = was.container
        features[to].inBody = nil
        features[from].bodyName = nil
        features[from].bodyPlacement = nil
        features[from].bodyValues = nil
        if takesMaterial { features[from].material = nil }
        if takesLook { features[from].look = BodyLook() }
        features[from].container = nil
        for index in features.indices where features[index].inBody == old { features[index].inBody = new }
        features[from].inBody = new
    }

    /// The bodies a feature that shows them again shows, each by its first
    /// feature: what a boolean that uses it is built after. `byID` and
    /// `held`, what is directly in each part, are the history's.
    func shownBases(of id: UUID, byID: [UUID: Feature], held: [UUID: [UUID]], seen: inout Set<UUID>) -> [UUID] {
        guard seen.insert(id).inserted, let feature = byID[id] else { return [] }
        // A pattern of bodies, of the body it repeats; and of what shows
        // bodies again, or holds them, of each of those.
        if let body = feature.repeatedBody {
            guard let source = byID[body], source.showsAgain || source.isPart else { return [body] }
            return shownBases(of: body, byID: byID, held: held, seen: &seen)
        }
        switch feature.kind {
        case let .instance(instance):
            return shownBases(of: instance.of, byID: byID, held: held, seen: &seen)
        case .part:
            return (held[id] ?? []).flatMap { shownBases(of: $0, byID: byID, held: held, seen: &seen) }
        default:
            return feature.startsSolid ? [id] : []
        }
    }

    /// The instances that are in a body: those one body's features use up.
    public var instancesInBodies: Set<UUID> {
        guard features.contains(where: \.isInstance) else { return [] }
        let membership = bodyMembership
        return Set(features.lazy.filter { feature in
            feature.isInstance && membership[feature.id].map { $0 != feature.id } ?? false
        }.map(\.id))
    }

    /// For each boolean with a tool that shows bodies again, those bodies;
    /// and for each mirror or scaled pattern of what shows bodies again or
    /// holds them, which builds its solid from theirs, those bodies.
    var shownByTools: [UUID: [UUID]] {
        guard features.contains(where: { $0.showsAgain || $0.isPatternOfBodies }) else { return [:] }
        let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var held: [UUID: [UUID]]?
        var found = [UUID: [UUID]]()
        func bases(of id: UUID) -> [UUID] {
            if held == nil {
                var parts = [UUID: [UUID]]()
                for (id, part) in partOf { parts[part, default: []].append(id) }
                held = parts
            }
            var seen = Set<UUID>()
            return shownBases(of: id, byID: byID, held: held ?? [:], seen: &seen)
        }
        for feature in features {
            if let body = feature.repeatedBody, !feature.placesCopies, let source = byID[body],
               source.showsAgain || source.isPart {
                found[feature.id, default: []] += bases(of: body).filter { $0 != feature.id }
            }
            guard case let .boolean(boolean) = feature.kind else { continue }
            for tool in boolean.tools where byID[tool]?.showsAgain == true {
                found[feature.id, default: []] += bases(of: tool)
            }
        }
        return found
    }

    /// Adds an instance of `source` — a feature of a body, a part or an
    /// instance — in the part `source` is in, standing where `placement`
    /// puts it there.
    @discardableResult
    public mutating func instance(of source: UUID, at placement: Placement = .identity) -> Feature? {
        guard let shown = feature(source) else { return nil }
        // A body is known by where it starts, whatever is built on it later,
        // and so is its name: an instance made from the body's row, which
        // is the last thing built on it, is called what the body is and
        // not what that feature is.
        let body = shown.isPart || shown.isInstance ? nil : body(containing: source)
        let base = body?.base ?? source
        let home = partOf[base]
        let label = body?.label ?? shown.bodyName ?? shown.label
        // Of a part or of another instance it is relative: it starts from
        // where that stands and follows it. `placement` is where it is to
        // stand, so what is kept is the move from there to it.
        var instance = Feature.Instance(of: base, placement: placement)
        if instance.canBeRelative({ feature($0) }) {
            instance.isRelative = true
            instance.placement = placement.then(Feature.Instance.own(base) { feature($0) }.inverse)
        }
        let made = add(.instance(instance), named: label)
        features[features.count - 1].container = home
        return features[features.count - 1].id == made.id ? features[features.count - 1] : made
    }
}

// MARK: - Values an instance changes

// An instance may say some values over again for the one showing of what
// it shows: `instance(Fixture, overrides = { `peg diameter` = "10 mm" })`
// is the fixture with a 10 mm peg, there and nowhere else. The solids are
// then not the ones the fixture already has, so they have to be built; and
// rather than teach everything that builds, draws, measures and exports
// about a second kind of solid, the document is written out in full before
// it is built: what the instance shows is copied, hidden, into a part whose
// own values end with the instance's, the copy's numbers are worked out by
// the rules any part's values go by, and the instance is pointed at the
// copy. Nothing of this is kept: the file has the instance and what it says.

/// A document with what its instances change written out, to be built.
public struct Variants: Sendable {
    public var contents: DocumentContents
    /// What is wrong with what an instance says, by the instance.
    public var problems: [UUID: String] = [:]
    /// The part each instance's copy is in, whose scope its values are.
    public var parts: [UUID: UUID] = [:]
}

extension DocumentContents {
    /// A name for the copy of `feature` that `instance` shows, the same
    /// whenever they are the same.
    static func variantID(_ instance: UUID, _ feature: UUID) -> UUID {
        Occurrence(solid: feature, frame: .identity, path: [instance, feature, instance]).id
    }

    /// Whether any instance changes a value of what it shows.
    public var hasVariants: Bool {
        features.contains { feature in
            if case let .instance(instance) = feature.kind { !instance.overrides.isEmpty } else { false }
        }
    }

    /// The document as it is built: as it is, where no instance changes a
    /// value.
    public func withVariants() -> DocumentContents {
        hasVariants ? variants().contents : self
    }

    /// The values `feature` — a part, or a feature of a body — sees, each
    /// with what it comes to there: what an instance of it may change.
    public func valuesSeen(by feature: UUID, in report: ValueReport) -> [(name: String, value: String)] {
        guard let shown = self.feature(feature) else { return [] }
        if shown.isPart, let own = report.scopes[.part(feature)] {
            return own.names.filter { $0.error == nil }.map { ($0.name, $0.value) } + own.inherited.map { ($0.name, $0.value) }
        }
        return valuesOffered(to: feature, in: report)
    }

    /// The document with each instance that changes values pointed at a
    /// copy of what it shows, built with those values.
    public func variants() -> Variants {
        var out = Variants(contents: self)
        var contents = self
        // Each round writes one instance out; a copy may hold another.
        var rounds = 0
        while rounds < 256, let index = contents.features.firstIndex(where: { feature in
            if case let .instance(instance) = feature.kind { !instance.overrides.isEmpty } else { false }
        }) {
            rounds += 1
            let feature = contents.features[index]
            guard case var .instance(instance) = feature.kind else { break }
            let overrides = instance.overrides
            instance.overrides = [:]
            defer { contents.features[index].kind = .instance(instance) }
            guard let source = contents.feature(instance.of) else { continue }

            // An instance of an instance says its values over what that
            // one says, of what that one shows; where it stands is its own.
            if case let .instance(inner) = source.kind {
                guard !inner.overrides.isEmpty || contents.feature(inner.of) != nil, rounds < 200 else { continue }
                instance.of = inner.of
                instance.overrides = inner.overrides.merging(overrides) { _, outer in outer }
                continue
            }

            // Only what is there to be changed: a name nothing defines
            // would be a value nothing reads.
            let seen = Set(contents.valuesSeen(by: source.id, in: contents.valueReport()).map(\.name))
            var lines = [String]()
            for (name, text) in overrides.sorted(by: { $0.key < $1.key }) {
                let asked = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                if seen.contains(asked) {
                    lines.append("\(asked) = \(text.replacingOccurrences(of: "\n", with: " "))")
                } else {
                    out.problems[feature.id] = out.problems[feature.id] ?? "\(source.label) has no value named \(asked)."
                }
            }
            guard !lines.isEmpty else { continue }
            let said = lines.joined(separator: "\n") + "\n"

            // What is copied: a part and all that is in it, or a body with
            // what it was made from where the body is.
            var copied = [UUID]()
            var holder: Feature?
            if source.isPart {
                let members = contents.members(of: source.id)
                copied = [source.id] + contents.features.map(\.id).filter { members.contains($0) }
            } else {
                let partOf = contents.partOf
                let home = partOf[source.id]
                var wanted = Set(contents.body(containing: source.id)?.features ?? [source.id])
                var waiting = Array(wanted)
                while let next = waiting.popLast() {
                    for input in contents.feature(next)?.inputs ?? [] where partOf[input] == home && wanted.insert(input).inserted {
                        waiting.append(input)
                    }
                }
                copied = contents.features.map(\.id).filter { wanted.contains($0) }
                // A part to hold them and their values, where the body is.
                var made = Feature(
                    id: Self.variantID(feature.id, feature.id), name: feature.name + "Values",
                    kind: .part(Feature.Part())
                )
                made.container = home
                holder = made
            }
            // Cut from what it shows, its copy would hold a copy of it, and
            // that one another, without end.
            guard !copied.contains(feature.id) else {
                out.problems[feature.id] = "It is used on \(source.label), which it shows, so it cannot show it with other values."
                continue
            }
            var names = [String: String]()
            for id in copied { names[id.uuidString] = Self.variantID(feature.id, id).uuidString }
            guard var copies = Self.copied(contents.features.filter { copied.contains($0.id) }, renamed: names) else {
                out.problems[feature.id] = "\(source.label) could not be shown with other values."
                continue
            }
            let part: UUID
            if var holder {
                guard case var .part(values) = holder.kind else { continue }
                values.values = said
                holder.kind = .part(values)
                holder.isHidden = true
                for place in copies.indices where copies[place].container == nil || copies[place].container == holder.container {
                    // Under the body, a feature is where its target is.
                    if copies[place].target == nil || copies[place].container != nil { copies[place].container = holder.id }
                }
                part = holder.id
                copies.insert(holder, at: 0)
                instance.of = Self.variantID(feature.id, contents.body(containing: source.id)?.base ?? source.id)
            } else {
                guard case var .part(values) = copies[0].kind else { continue }
                values.values = values.values.isEmpty ? said : values.values + "\n" + said
                copies[0].kind = .part(values)
                copies[0].isHidden = true
                part = copies[0].id
                instance.of = part
            }
            out.parts[feature.id] = part
            contents.features.append(contentsOf: copies)
        }
        // The copies' numbers, by their parts' values.
        let report = contents.resolveValues()
        for (instance, part) in out.parts {
            if let wrong = report.scopes[.part(part)]?.names.first(where: { $0.error != nil }) {
                out.problems[instance] = out.problems[instance] ?? "\(wrong.name): \(wrong.error ?? "")"
            } else if let wrong = report.formulas.first(where: { $0.value.error != nil && $0.value.scope == .part(part) }) {
                out.problems[instance] = out.problems[instance] ?? wrong.value.error
            }
        }
        // The copies are at the end, and a boolean that uses one is built
        // after it.
        let changed = Set(out.parts.keys)
        if contents.features.contains(where: { feature in
            if case let .boolean(boolean) = feature.kind { boolean.tools.contains(where: changed.contains) } else { false }
        }) {
            contents = contents.inBodyOrder()
        }
        out.contents = contents
        return out
    }

    /// `features` again under other names: every mention of one of them,
    /// in any of them, is of its copy, and a mention of anything else is
    /// of that thing still.
    private static func copied(_ features: [Feature], renamed names: [String: String]) -> [Feature]? {
        guard let data = try? JSONEncoder().encode(features), let text = String(data: data, encoding: .utf8) else { return nil }
        let pattern = /[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}/
        let changed = text.replacing(pattern) { match in names[String(match.output).uppercased()] ?? String(match.output) }
        return try? JSONDecoder().decode([Feature].self, from: Data(changed.utf8))
    }
}

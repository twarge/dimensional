// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A mate made from what is picked: a face or an edge of each of two things,
// or of one thing and an origin plane, axis or datum of the part. The kind
// is read from what the two are, the first picked is held to the second, and
// before it is offered it is tried with the mates there are already, so that
// one that cannot be met with them is refused, saying which it would fight.
// Two or three of each picked make as many mates at once: which of the one
// thing's goes to which of the other's, and whether two flat faces touch or
// are level, is whatever turns the thing least from where it stands.
// See docs/design/assembly.md, "The other ways to a mate".

/// One end picked for a mate.
public struct MatePick: Equatable, Sendable {
    /// The thing it is of; nil for the part being worked in, by its origin
    /// or a datum of it.
    public var thing: Thing?
    public var reference: Feature.Mate.Reference
    /// What it is, in coordinates that stand at `frame` in the document.
    public var primitive: DatumPrimitive
    public var frame: Placement
    /// About how big what it is of is.
    public var size: Double

    public init(thing: Thing?, reference: Feature.Mate.Reference, primitive: DatumPrimitive, frame: Placement, size: Double) {
        self.thing = thing
        self.reference = reference
        self.primitive = primitive
        self.frame = frame
        self.size = size
    }

    /// A face of a solid that stands at `frame`, as its landmarks have it:
    /// a flat face by its plane, a round face, a cone or a ring by its axis,
    /// a ball's by its center. Nil for a face no mate holds by, one that is
    /// none of these.
    public static func face(
        _ face: SolidLandmarks.Face, reference: Feature.Mate.Reference, of thing: Thing?, frame: Placement, size: Double
    ) -> MatePick? {
        let primitive: DatumPrimitive
        switch face {
        case let .plane(at, normal): primitive = .plane(origin: at, normal: normal)
        case let .cylinder(at, axis, radius, _): primitive = .cylinder(origin: at, axis: axis, radius: radius, span: nil)
        case let .cone(at, axis, _): primitive = .cylinder(origin: at, axis: axis, radius: 0, span: nil)
        case let .sphere(at, _, _): primitive = .point(at)
        case let .torus(at, axis):
            guard simd_length(axis) > 1e-12 else { return nil }
            primitive = .line(origin: at, direction: simd_normalize(axis), ends: nil)
        case .other: return nil
        }
        return MatePick(thing: thing, reference: reference, primitive: primitive, frame: frame, size: size)
    }

    /// An edge of a solid that stands at `frame`: a straight one by its
    /// line, a round one by its circle. Nil for any other curve.
    public static func edge(
        _ edge: SolidLandmarks.Edge, reference: Feature.Mate.Reference, of thing: Thing?, frame: Placement, size: Double
    ) -> MatePick? {
        let primitive: DatumPrimitive
        switch edge {
        case let .line(from, to):
            guard simd_distance(from, to) > 1e-12 else { return nil }
            primitive = .line(origin: from, direction: simd_normalize(to - from), ends: [from, to])
        case let .circle(at, axis, radius, _):
            let across = abs(axis.x) < 0.9 ? SIMD3<Double>(1, 0, 0) : SIMD3(0, 1, 0)
            let rim = at + simd_normalize(simd_cross(axis, across)) * radius
            primitive = .circle(center: at, axis: axis, radius: radius, start: rim, end: rim)
        case .other:
            return nil
        }
        return MatePick(thing: thing, reference: reference, primitive: primitive, frame: frame, size: size)
    }

    /// A corner of a solid, where it stands in the document.
    public static func corner(_ at: SIMD3<Double>, reference: Feature.Mate.Reference, of thing: Thing?, size: Double) -> MatePick {
        MatePick(thing: thing, reference: reference, primitive: .point(at), frame: .identity, size: size)
    }

    /// An origin plane, axis or point of `thing`, whose coordinates stand at
    /// `frame`; with no thing, of the part being worked in, whose inside
    /// stands there.
    public static func origin(_ origin: Feature.Datum.Origin, of thing: Thing?, frame: Placement) -> MatePick {
        MatePick(
            thing: thing, reference: Feature.Mate.Reference(.origin(origin), of: thing?.id), primitive: origin.primitive,
            frame: frame, size: 0
        )
    }

    /// A datum of the part being worked in, as it was last built; its
    /// geometry is in the coordinates of the part's inside, at `frame`.
    public static func datum(_ id: UUID, geometry: DatumGeometry, frame: Placement) -> MatePick {
        MatePick(
            thing: nil, reference: Feature.Mate.Reference(.datum(id)), primitive: DatumPrimitive(geometry), frame: frame,
            size: geometry.extent / 0.6
        )
    }

    /// Where it is in the document.
    var placed: DatumPrimitive { frame.isIdentity ? primitive : primitive.placed(by: frame) }

    /// A ball's face, which is held by its center.
    var isBall: Bool {
        if case .face = reference.what, case .point = primitive { true } else { false }
    }

    /// A flat face of a solid, and no plane of an origin or a datum.
    var isFlatFace: Bool {
        if case .face = reference.what, case .plane = primitive { true } else { false }
    }

    /// What it is, in a word or two: "a flat face", "an axis".
    var noun: String {
        switch (reference.what, primitive) {
        case (.vertex, _): "a corner"
        case (.face, .plane): "a flat face"
        case (.face, .point): "a ball\u{2019}s face"
        case (.face, _): "a round face"
        case (.edge, .circle): "a round edge"
        case (.edge, _): "a straight edge"
        case (_, .plane): "a plane"
        case (_, .point): "a point"
        default: "an axis"
        }
    }
}

/// The mate two picks make, and how it would stand with the others; or the
/// mates, where two or three of each thing are picked.
public struct MateProposal: Equatable, Sendable {
    /// One mate of those it makes, with its ends.
    public struct Pair: Equatable, Sendable {
        public var mate: Feature.Mate
        public var ends: MateEnds
    }

    /// The first it makes, or the only one.
    public var mate: Feature.Mate
    public var ends: MateEnds
    /// The others made with it, where more than one of each thing is picked.
    public var more: [Pair] = []
    /// The part it goes in: nil for the document.
    public var scope: UUID?
    public var heldLabel: String
    public var targetLabel: String
    /// The mates there are hold the thing so already: this one adds nothing
    /// now, and keeps it so if they change.
    public var isRedundant: Bool
    /// What is left to the held thing once it is kept.
    public var freedom: PlacementFreedom?
    /// Every kind the two could be held by, the one taken first.
    public var kinds: [Feature.Mate.Kind]
    /// Where it makes several: every set of kinds they could be, the one
    /// taken first.
    public var sets: [[Feature.Mate.Kind]] = []

    /// All it makes, in the order they are made.
    public var pairs: [Pair] { [Pair(mate: mate, ends: ends)] + more }

    /// The kinds it makes, as one name: "Touching", "Flush + Touching".
    public var title: String { Feature.Mate.Kind.title(of: pairs.map(\.mate.kind)) }

    /// What the rail says under its tile.
    public var brief: String {
        "\(title) · \(heldLabel) to \(targetLabel)" + (isRedundant ? ", held so already" : "")
    }

    /// What making it is called, as a step.
    public var action: String { "Mate \(heldLabel) to \(targetLabel)" }
}

/// Why two picks make no mate.
public struct MateRefusal: Error, Equatable, Sendable {
    /// A few words, for under the tile.
    public var brief: String
    /// The whole of it.
    public var reason: String
    /// The kinds the two could be held by, the one tried first: none where
    /// no mate is between them.
    public var kinds: [Feature.Mate.Kind] = []
    /// Where several of each are picked, the sets of kinds they could be.
    public var sets: [[Feature.Mate.Kind]] = []

    public init(_ brief: String, _ reason: String, kinds: [Feature.Mate.Kind] = [], sets: [[Feature.Mate.Kind]] = []) {
        self.brief = brief
        self.reason = reason
        self.kinds = kinds
        self.sets = sets
    }
}

extension Feature.Mate.Kind {
    /// Several kinds made at once, as one name: "Flush + Touching".
    public static func title(of kinds: [Feature.Mate.Kind]) -> String {
        kinds.map(\.title).joined(separator: " + ")
    }

    /// Several kinds in the one order a set of them is always said in.
    static func ordered(_ kinds: [Feature.Mate.Kind]) -> [Feature.Mate.Kind] {
        kinds.sorted { (allCases.firstIndex(of: $0) ?? 0) < (allCases.firstIndex(of: $1) ?? 0) }
    }
}

extension MateStanding {
    /// By how far a mate in conflict misses: "2 mm", "3.5°".
    var miss: String? {
        guard case let .conflict(angle, distance) = self else { return nil }
        if distance > 1e-6 {
            return "\(((distance * 100).rounded() / 100).formatted(.number.precision(.fractionLength(0...2)))) mm"
        }
        return "\(((angle * 180 / .pi * 10).rounded() / 10).formatted(.number.precision(.fractionLength(0...1))))°"
    }
}

extension Feature.Mate {
    /// The kinds that hold `own` to `onto`, both where they stand, the one
    /// that what they are calls for first: two flat faces touching, or level
    /// where they already face the same way; two round edges one in the
    /// other; any two axes in line; a corner on what it is put to.
    static func kinds(own: DatumPrimitive, onto: DatumPrimitive) -> [Kind] {
        let holding = Kind.allCases.filter { kind in
            // A width, a mirror and a lock are made from more than these.
            guard !kind.standsAlone else { return false }
            let mate = Feature.Mate(kind: kind, held: Reference(.origin(.origin)), target: Reference(.origin(.origin)))
            guard (try? mate.conditions(own: own, onto: onto, flipped: false)) != nil else { return false }
            // A face's normal along an axis is the axis square to the face,
            // which is no parallel.
            return kind != .parallel || (plane(of: own) == nil) == (plane(of: onto) == nil)
        }
        // A distance and an angle are for the asking, after the kinds that
        // put one thing on another.
        let order: [Kind] = switch (own, onto) {
        case let (.plane(_, a), .plane(_, b)):
            simd_dot(simd_normalize(a), simd_normalize(b)) > 0.5 ? [.flush, .touching, .parallel] : [.touching, .flush, .parallel]
        case (.circle, .circle): [.inserted, .coaxial, .point, .parallel]
        default: [.coaxial, .point, .touching, .flush, .inserted, .parallel]
        }
        return order.filter(holding.contains) + holding.filter { !order.contains($0) }
    }

    /// The kinds that hold one pick to another. A ball is not held to a flat
    /// face of a solid by its center, which would sink it half into the
    /// face: to a plane of an origin or a datum it is.
    static func kinds(holding held: MatePick, to target: MatePick) -> [Kind] {
        let kinds = kinds(own: held.placed, onto: target.placed)
        return held.isBall && target.isFlatFace ? kinds.filter { $0 != .point } : kinds
    }
}

extension DocumentContents {
    /// The mate the two things picked make, of `kind` or of the kind they
    /// call for, in the part `scope`: what is held and what it is held to,
    /// and whether it can be met with the mates there are, by `geometry`,
    /// which is each mate's ends as the model last built has them. Or why
    /// none can be made.
    ///
    /// The first picked is held to the second, unless only the other way
    /// round is a mate: the second is the part's own origin, say, or is held
    /// to the first already, or the first is held where it is by its own
    /// mates and the second is free to follow.
    public func mateProposal(
        between picks: [MatePick], kind asked: Feature.Mate.Kind? = nil, in scope: UUID?, geometry: MateGeometry
    ) -> Result<MateProposal, MateRefusal> {
        mateProposal(between: picks, kinds: asked.map { [$0] }, in: scope, geometry: geometry)
    }

    /// The same, of the kinds `asked`: one kind for two picks, and for two
    /// or three of each thing a set of as many, in any order.
    public func mateProposal(
        between picks: [MatePick], kinds asked: [Feature.Mate.Kind]?, in scope: UUID?, geometry: MateGeometry
    ) -> Result<MateProposal, MateRefusal> {
        if let grouped = groupedMate(between: picks, kinds: asked, in: scope, geometry: geometry) { return grouped }
        guard picks.count > 2 else { return oneMate(between: picks, kind: asked?.first, in: scope, geometry: geometry) }
        // Two flat faces of each can be a width as well as two mates, and
        // are one where the two mates cannot both be met: a tab narrower
        // than its slot.
        let several = severalMates(between: picks, kinds: asked, in: scope, geometry: geometry)
        guard asked == nil, case var .success(width)? = groupedMate(between: picks, kinds: [.width], in: scope, geometry: geometry)
        else { return several }
        switch several {
        case var .success(proposal):
            proposal.sets.append([.width])
            return .success(proposal)
        case let .failure(refusal):
            width.sets = [[.width]] + refusal.sets
            return .success(width)
        }
    }

    /// What a pick is called: the thing it is of, or what of the part
    /// being worked in it is.
    private func mateLabel(_ pick: MatePick, in scope: UUID?, known: Things) -> String {
        if let thing = pick.thing { return known.label(of: thing) }
        let scopeName = scope.flatMap { feature($0)?.label }
        switch pick.reference.what {
        case let .datum(id): return feature(id)?.label ?? "the datum"
        case let .origin(origin): return scopeName.map { "\($0)\u{2019}s \(origin.title)" } ?? "the \(origin.title)"
        default: return scopeName ?? "the document"
        }
    }

    /// A pick in the coordinates the place of what it is of is a move of.
    private func mateEnd(_ pick: MatePick, in scope: UUID?, known: Things) -> DatumPrimitive {
        let into = pick.thing.map(known.standing(of:)) ?? known.interior(of: scope)
        let across = into.inverse.then(pick.frame)
        return across.isIdentity ? pick.primitive : pick.primitive.placed(by: across)
    }

    /// The mate of `kind` that holds them so already, either way round.
    private func keeper(of kind: Feature.Mate.Kind, between a: MatePick, and b: MatePick) -> Feature? {
        features.first { feature in
            guard !feature.isSuppressed, let mate = feature.mate, mate.kind == kind else { return false }
            let ends = Set([mate.held, mate.target])
            return ends.count == 2 && ends == Set([a.reference, b.reference])
        }
    }

    /// Which of what holds `thing` already the mates `ids` of `trial` fight:
    /// each that, taken away, would let them be met.
    private func rivals(
        of ids: [UUID], holding thing: Thing, named heldName: String, in trial: DocumentContents, with tried: MateGeometry
    ) -> [String] {
        let live = Set(features.lazy.filter { ($0.isMate || $0.isSketch) && !$0.isSuppressed }.map(\.id))
        let position = Dictionary(features.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rivals = tried.keys.filter { !ids.contains($0) && live.contains($0) && tried[$0]?.held == thing }
            .sorted { position[$0] ?? 0 < position[$1] ?? 0 }
        let fought = rivals.filter { rival in
            var without = tried
            without[rival] = nil
            let standings = trial.settling(with: without).standings
            return ids.allSatisfy { standings[$0]?.isHolding == true }
        }
        return fought.map { rival in
            self.feature(rival)?.isSketch == true ? "the face \(heldName) is begun on" : self.feature(rival)?.label ?? "a mate"
        }
    }

    private func oneMate(
        between picks: [MatePick], kind asked: Feature.Mate.Kind?, in scope: UUID?, geometry: MateGeometry
    ) -> Result<MateProposal, MateRefusal> {
        let ask = "A mate holds a face or an edge of one thing to one of another, or to an origin plane or axis."
        guard picks.count == 2 else {
            return .failure(MateRefusal("Pick one more", "Pick what to hold it to as well. " + ask))
        }
        let known = things
        let scopeName = scope.flatMap { feature($0)?.label }
        func label(_ pick: MatePick) -> String { mateLabel(pick, in: scope, known: known) }
        let (first, second) = (picks[0], picks[1])
        guard first.thing != nil || second.thing != nil else {
            return .failure(MateRefusal(
                "Neither is of a thing",
                "Both are of \(scopeName ?? "the document") itself. Pick a face or an edge of a body, a part or an instance to hold to it."
            ))
        }
        if let thing = first.thing, thing == second.thing {
            let name = known.label(of: thing)
            return .failure(MateRefusal("Both are of \(name)", "Both are of \(name): a mate holds one thing to another."))
        }

        // Each way round, the way picked first, with the kinds it can be.
        var orders = [(held: MatePick, target: MatePick, kinds: [Feature.Mate.Kind])]()
        for (held, target) in [(first, second), (second, first)] where held.thing != nil {
            orders.append((held, target, Feature.Mate.kinds(holding: held, to: target)))
        }
        var kinds = orders.reduce(into: [Feature.Mate.Kind]()) { all, order in
            all += order.kinds.filter { !all.contains($0) }
        }
        // Any two things can be locked as they stand, for the asking.
        if first.thing != nil, second.thing != nil { kinds.append(.locked) }
        guard let kind = asked ?? kinds.first(where: { !$0.isForTheAsking }) else {
            let ball = [first, second].contains(where: \.isBall) && [first, second].contains(where: \.isFlatFace)
            let asking = kinds.filter(\.isForTheAsking).map(\.title)
            return .failure(MateRefusal(
                "No mate between these",
                "No mate holds \(first.noun) to \(second.noun). "
                    + (ball ? "A ball is held by its center, to another ball\u{2019}s, to a corner or to an axis."
                        : "A face is held to a face, a round face to a flat one, an axis to an axis, a round edge to a round edge, a corner or a ball to a point, an axis or a plane.")
                    + (asking.isEmpty ? "" : " \(ListFormatter.localizedString(byJoining: asking)) can be asked for."),
                kinds: kinds
            ))
        }
        guard kinds.contains(kind) else {
            return .failure(MateRefusal(
                "Not \(kind.title.lowercased())", "\(kind.title) is not between \(first.noun) and \(second.noun).", kinds: kinds
            ))
        }

        // Kept already, either way round.
        if let feature = keeper(of: kind, between: first, and: second) {
            return .failure(MateRefusal("Held so by \(feature.label)", "\(feature.label) holds them so already.", kinds: kinds))
        }

        func own(_ pick: MatePick) -> DatumPrimitive { mateEnd(pick, in: scope, known: known) }

        var refusals = [(refusal: MateRefusal, isRing: Bool)]()
        for (held, target, can) in orders where can.contains(kind) {
            guard let thing = held.thing else { continue }
            let heldName = label(held), targetName = label(target)
            if let other = target.thing, followers(of: thing, with: geometry).contains(other) {
                refusals.append((MateRefusal(
                    "\(targetName) follows \(heldName)",
                    "\(targetName) is held to \(heldName) already, so \(heldName) cannot be held to it: they would hold each other.",
                    kinds: kinds
                ), true))
                continue
            }
            let ends = MateEnds(
                held: thing, target: target.thing, own: own(held), onto: own(target),
                size: held.size > 0 ? held.size : target.size
            )
            var trial = self
            // A distance and an angle begin as the two now stand.
            let made = Feature.Mate(kind: kind, held: held.reference, target: target.reference)
                .asStands(own: held.placed, onto: target.placed)
            let id = trial.add(.mate(made), named: kind.title).id
            trial.features[trial.features.count - 1].container = scope
            var tried = geometry
            tried[id] = ends
            let settled = trial.settling(with: tried)
            let standing = settled.standings[id]
            if standing == .met || standing == .redundant, let mate = trial.feature(id)?.mate {
                return .success(MateProposal(
                    mate: mate, ends: ends, scope: scope, heldLabel: heldName, targetLabel: targetName,
                    isRedundant: standing == .redundant, freedom: settled.freedom[thing], kinds: kinds
                ))
            }
            switch standing {
            case let .conflict(angle, distance)?:
                let names = rivals(of: [id], holding: thing, named: heldName, in: trial, with: tried)
                let miss = MateStanding.conflict(angle: angle, distance: distance).miss ?? ""
                let with = names.isEmpty ? "the mates that hold \(heldName)" : ListFormatter.localizedString(byJoining: names)
                refusals.append((MateRefusal(
                    "Would conflict with \(with)",
                    "\(kind.title) would conflict with \(with), which already \(names.count == 1 ? "holds" : "hold") \(heldName) where it is: it would be \(miss) out.",
                    kinds: kinds
                ), false))
            case .ring?:
                refusals.append((MateRefusal(
                    "\(targetName) follows \(heldName)",
                    "\(targetName) is held to \(heldName) already, so \(heldName) cannot be held to it: they would hold each other.",
                    kinds: kinds
                ), true))
            case let .mismatch(why)?:
                refusals.append((MateRefusal("Not \(kind.title.lowercased())", why, kinds: kinds), false))
            default:
                refusals.append((MateRefusal(
                    "Cannot be tried", "\(heldName) is not a thing of the part being worked in.", kinds: kinds
                ), false))
            }
        }
        // What is wrong the way round that is no ring says the most.
        return .failure(refusals.first { !$0.isRing }?.refusal ?? refusals.first?.refusal
            ?? MateRefusal("Not \(kind.title.lowercased())", "\(kind.title) is not between \(first.noun) and \(second.noun).", kinds: kinds))
    }
}

// MARK: Where it goes

extension DocumentContents {
    /// The part a mate of what is picked goes in: `scope`, the part being
    /// worked in, or a part inside it. While all that is picked is of one
    /// part directly in the scope, the mate is one inside that part, of
    /// the things directly in it: two bodies of a part that is not being
    /// worked in are two things there, and one thing here.
    ///
    /// - Parameters:
    ///   - solids: The feature each face, edge or corner picked is drawn
    ///     for.
    ///   - others: For each origin plane, axis or point picked, the thing
    ///     or the part whose it is; for each datum, the part it is in, nil
    ///     for the document.
    public func mateScope(from scope: UUID?, solids: [UUID], others: [UUID?] = []) -> UUID? {
        guard solids.count + others.count >= 2, !others.contains(nil) else { return scope }
        let known = things
        let picked = solids + others.compactMap { $0 }
        var scope = scope
        for _ in 0...features.count {
            guard let first = known.thing(holding: picked[0], in: scope), case let .part(part) = first,
                  picked.allSatisfy({ known.thing(holding: $0, in: scope) == first }) else { break }
            scope = part
        }
        return scope
    }
}

// MARK: Several at once

/// Every order of `items`, the order given first.
private func arrangements(of items: [Int]) -> [[Int]] {
    guard items.count > 1 else { return [items] }
    return items.indices.flatMap { index -> [[Int]] in
        var rest = items
        let first = rest.remove(at: index)
        return arrangements(of: rest).map { [first] + $0 }
    }
}

/// One of each list, every way, the first of each first.
private func choices<Element>(of lists: [[Element]]) -> [[Element]] {
    lists.reduce([[]]) { made, list in made.flatMap { head in list.map { head + [$0] } } }
}

extension DocumentContents {
    /// The mates that two or three picks of one thing and as many of
    /// another make together: a face of the one to a face of the other, an
    /// axis to an axis. Which goes to which is not said by the picking, and
    /// nor is whether two flat faces touch or are level, so every way is
    /// tried with the thing alone, and the one that turns it least from
    /// where it stands, and then moves it least, is tried with the mates
    /// there are. `asked` is a set of kinds to keep to, in any order.
    private func severalMates(
        between picks: [MatePick], kinds asked: [Feature.Mate.Kind]?, in scope: UUID?, geometry: MateGeometry
    ) -> Result<MateProposal, MateRefusal> {
        typealias Kind = Feature.Mate.Kind
        let known = things
        let scopeName = scope.flatMap { feature($0)?.label } ?? "the document"
        func name(_ side: [MatePick]) -> String { side[0].thing.map(known.label(of:)) ?? scopeName }
        let own = picks.filter { $0.thing == picks[0].thing }
        let other = picks.filter { $0.thing != picks[0].thing }
        guard picks.contains(where: { $0.thing != nil }) else {
            return .failure(MateRefusal(
                "None is of a thing",
                "All are of \(scopeName) itself. Pick faces or edges of a body, a part or an instance to hold to it."
            ))
        }
        guard !other.isEmpty else {
            return .failure(MateRefusal(
                "All are of \(name(own))", "All \(picks.count) are of \(name(own)): a mate holds one thing to another."
            ))
        }
        let sides = Set(picks.map(\.thing)).count
        guard sides == 2 else {
            return .failure(MateRefusal(
                "Of \(sides) things",
                "What is picked is of \(sides) things. Mates made together hold one thing to one other: pick of two."
            ))
        }
        guard own.count == other.count else {
            return .failure(MateRefusal(
                "Pick as many of each",
                "\(own.count) \(own.count == 1 ? "is" : "are") picked of \(name(own)) and \(other.count) of \(name(other)). Each mate holds one of the one\u{2019}s to one of the other\u{2019}s: pick as many of each."
            ))
        }
        guard own.count <= 3 else {
            return .failure(MateRefusal(
                "Three of each at most", "\(own.count) of each are picked. Three mates fix a thing: pick three of each at most."
            ))
        }

        /// One way of holding them: which thing is held, what of it goes
        /// to what, and by which kinds.
        struct Way {
            var order: Int
            var pairs: [(held: MatePick, target: MatePick, kind: Kind)]
            var set: [Kind]
            /// How far it turns the thing, with a little for how far it
            /// moves it.
            var cost: Double
            /// By how much it cannot be met, the thing alone.
            var miss: (angle: Double, distance: Double)?
        }
        let size = picks.map(\.size).max().flatMap { $0 > 0 ? $0 : nil } ?? 100
        var ways = [Way]()
        var ring: MateRefusal?
        for (order, (held, target)) in [(own, other), (other, own)].enumerated() {
            guard let thing = held[0].thing else { continue }
            if let onto = target[0].thing, followers(of: thing, with: geometry).contains(onto) {
                ring = ring ?? MateRefusal(
                    "\(name(target)) follows \(name(held))",
                    "\(name(target)) is held to \(name(held)) already, so \(name(held)) cannot be held to it: they would hold each other."
                )
                continue
            }
            for arrangement in arrangements(of: Array(target.indices)) {
                // Flat on flat, touching or level; anything else, the kind
                // the two call for.
                let could = held.indices.map { index -> [Kind] in
                    let (a, b) = (held[index], target[arrangement[index]])
                    let all = Feature.Mate.kinds(holding: a, to: b)
                    let flat = Feature.Mate.plane(of: a.primitive) != nil && Feature.Mate.plane(of: b.primitive) != nil
                    // Tangent is for one round thing against one flat one,
                    // picked by themselves: among several it would pair
                    // every hole with every face.
                    return flat ? all.filter { $0 == .touching || $0 == .flush }
                        : Array(all.filter { !$0.isForTheAsking }.prefix(1).filter { $0 != .tangent })
                }
                for kinds in choices(of: could) where kinds.count == held.count {
                    var conditions = [PlacementCondition]()
                    var anchor = SIMD3<Double>.zero
                    var anchors = 0.0
                    for (index, kind) in kinds.enumerated() {
                        let (a, b) = (held[index], target[arrangement[index]])
                        let mate = Feature.Mate(kind: kind, held: a.reference, target: b.reference)
                        var flipped = false
                        if kind.takesFlip, let u = mate.direction(of: a.placed), let v = mate.direction(of: b.placed) {
                            flipped = simd_dot(u, v) < 0
                        }
                        for condition in (try? mate.conditions(own: a.placed, onto: b.placed, flipped: flipped)) ?? [] {
                            conditions.append(condition)
                            if let point = condition.ownPoint {
                                anchor += point
                                anchors += 1
                            }
                        }
                    }
                    if anchors > 0 { anchor /= anchors }
                    let solution = PlacementSolver.solve(conditions, anchor: anchor, size: size)
                    let turn = solution.move.rotation
                    var miss: (angle: Double, distance: Double)?
                    if case let .conflict(angle, distance)? = solution.states.first(where: \.isConflict) { miss = (angle, distance) }
                    ways.append(Way(
                        order: order,
                        pairs: held.indices.map { (held[$0], target[arrangement[$0]], kinds[$0]) },
                        set: Kind.ordered(kinds),
                        cost: 2 * atan2(simd_length(turn.imag), abs(turn.real))
                            + 1e-3 * simd_distance(solution.move.place(anchor), anchor) / size,
                        miss: miss
                    ))
                }
            }
        }
        // What can be met first, the first picked held before the other,
        // the least turn first; and what was tried first, of any still level.
        let ranked = ways.enumerated().sorted { a, b in
            let (x, y) = (a.element, b.element)
            if (x.miss == nil) != (y.miss == nil) { return x.miss == nil }
            if x.order != y.order { return x.order < y.order }
            if abs(x.cost - y.cost) > 1e-9 { return x.cost < y.cost }
            return a.offset < b.offset
        }.map(\.element)
        let sets = ranked.reduce(into: [[Kind]]()) { all, way in
            if !all.contains(way.set) { all.append(way.set) }
        }
        guard !ranked.isEmpty else {
            return .failure(ring ?? MateRefusal(
                "No mates between these",
                "What is picked of \(name(own)) has nothing among what is picked of \(name(other)) to be held to, each to one. A face is held to a face, an axis to an axis, a round edge to a round edge, a corner or a ball to a point, an axis or a plane."
            ))
        }
        // Of the kinds asked for, the way that holds each to what the way
        // taken unasked holds it to comes first: asking for other kinds
        // changes the kinds before it changes what goes to what.
        let wanted = asked.map(Kind.ordered)
        func pairing(_ way: Way) -> Set<[Feature.Mate.Reference]> { Set(way.pairs.map { [$0.held.reference, $0.target.reference] }) }
        let usual = pairing(ranked[0])
        let fitting = ranked.filter { wanted == nil || $0.set == wanted }
        let tried = fitting.filter { $0.miss == nil && pairing($0) == usual } + fitting.filter { $0.miss == nil && pairing($0) != usual }
            + fitting.filter { $0.miss != nil }
        guard let nearest = tried.first else {
            let title = Kind.title(of: wanted ?? [])
            return .failure(MateRefusal("Not \(title.lowercased())", "\(title) is not between what is picked.", sets: sets))
        }
        guard nearest.miss == nil else {
            let miss = nearest.miss.flatMap { MateStanding.conflict(angle: $0.angle, distance: $0.distance).miss } ?? ""
            let held = nearest.order == 0 ? own : other, target = nearest.order == 0 ? other : own
            return .failure(MateRefusal(
                "Cannot all be met",
                "What is picked of \(name(held)) does not stand to itself as what is picked of \(name(target)) does: \(Kind.title(of: nearest.set)) would be \(miss) out. Each may still be made alone.",
                sets: sets
            ))
        }

        var refusal: MateRefusal?
        // A few of each way round: the other way is the one that works
        // where the first picked is held where it is already.
        let few = tried.filter { $0.order == 0 }.prefix(4) + tried.filter { $0.order == 1 }.prefix(4)
        for way in few where way.miss == nil {
            guard let thing = way.pairs[0].held.thing else { continue }
            let heldName = name(way.pairs.map(\.held)), targetName = name(way.pairs.map(\.target))
            // In the one order a set of kinds is said in, and those kept
            // already left out.
            let pairs = way.pairs.enumerated().sorted { a, b in
                let (x, y) = (Kind.allCases.firstIndex(of: a.element.kind) ?? 0, Kind.allCases.firstIndex(of: b.element.kind) ?? 0)
                return x != y ? x < y : a.offset < b.offset
            }.map(\.element)
            let keepers = pairs.compactMap { keeper(of: $0.kind, between: $0.held, and: $0.target) }
            let making = pairs.filter { keeper(of: $0.kind, between: $0.held, and: $0.target) == nil }
            guard !making.isEmpty else {
                let names = ListFormatter.localizedString(byJoining: keepers.map(\.label))
                refusal = refusal ?? MateRefusal(
                    "Held so by \(names)", "\(names) \(keepers.count == 1 ? "holds" : "hold") them so already.", sets: sets
                )
                continue
            }
            var trial = self
            var with = geometry
            var made = [(id: UUID, ends: MateEnds)]()
            for pair in making {
                let id = trial.add(
                    .mate(Feature.Mate(kind: pair.kind, held: pair.held.reference, target: pair.target.reference)), named: pair.kind.title
                ).id
                trial.features[trial.features.count - 1].container = scope
                let ends = MateEnds(
                    held: thing, target: pair.target.thing, own: mateEnd(pair.held, in: scope, known: known),
                    onto: mateEnd(pair.target, in: scope, known: known), size: pair.held.size > 0 ? pair.held.size : pair.target.size
                )
                with[id] = ends
                made.append((id, ends))
            }
            let settled = trial.settling(with: with)
            let standings = made.map { settled.standings[$0.id] }
            if standings.allSatisfy({ $0?.isHolding == true }) {
                let all = made.compactMap { one in trial.feature(one.id)?.mate.map { MateProposal.Pair(mate: $0, ends: one.ends) } }
                guard all.count == made.count, let first = all.first else { continue }
                return .success(MateProposal(
                    mate: first.mate, ends: first.ends, more: Array(all.dropFirst()), scope: scope, heldLabel: heldName,
                    targetLabel: targetName, isRedundant: standings.allSatisfy { $0 == .redundant },
                    freedom: settled.freedom[thing], kinds: [], sets: sets
                ))
            }
            guard refusal == nil else { continue }
            let title = Kind.title(of: making.map(\.kind))
            if case let .conflict(angle, distance)?? = standings.first(where: { if case .conflict = $0 { true } else { false } }) {
                let names = rivals(of: made.map(\.id), holding: thing, named: heldName, in: trial, with: with)
                let miss = MateStanding.conflict(angle: angle, distance: distance).miss ?? ""
                let against = names.isEmpty ? "the mates that hold \(heldName)" : ListFormatter.localizedString(byJoining: names)
                refusal = MateRefusal(
                    "Would conflict with \(against)",
                    "\(title) would conflict with \(against), which already \(names.count == 1 ? "holds" : "hold") \(heldName) where it is: it would be \(miss) out.",
                    sets: sets
                )
            } else if case let .mismatch(why)?? = standings.first(where: { if case .mismatch = $0 { true } else { false } }) {
                refusal = MateRefusal("Not \(title.lowercased())", why, sets: sets)
            } else {
                refusal = MateRefusal("Cannot be tried", "\(heldName) is not a thing of the part being worked in.", sets: sets)
            }
        }
        return .failure(refusal ?? ring ?? MateRefusal("Cannot all be met", "What is picked cannot all be held together.", sets: sets))
    }
}

// MARK: A lock, a width, a mirror

extension Feature.Mate {
    /// The same with its distance or its angle, and which way round it
    /// goes, as the two things `ends` is between now stand: what a
    /// distance or an angle made from what is picked, or changed to from
    /// another kind, begins as, so that making it moves nothing.
    public func asStands(between ends: MateEnds, known: Things) -> Feature.Mate {
        let inside = known.interior(of: known.scope(of: ends.held))
        return asStands(
            own: ends.own.placed(by: known.standing(of: ends.held)),
            onto: ends.onto.placed(by: ends.target.map(known.standing(of:)) ?? inside)
        )
    }

    /// The same, of the two as they stand in one set of coordinates.
    func asStands(own: DatumPrimitive, onto: DatumPrimitive) -> Feature.Mate {
        var mate = self
        func whole(_ value: Double) -> Double { (value * 1e6).rounded() / 1e6 }
        switch kind {
        case .distance:
            let (a, b) = (Self.plane(of: own), Self.plane(of: onto))
            mate.isFlipped = nearerFlip(own: own, onto: onto)
            if let a, let b {
                mate.distance = whole(simd_dot(a.at - b.at, b.normal))
            } else if let b, let at = Self.point(of: own) ?? Self.axis(of: own)?.at {
                mate.distance = whole(abs(simd_dot(at - b.at, b.normal)))
            } else if let a, let at = Self.point(of: onto) ?? Self.axis(of: onto)?.at {
                mate.distance = whole(abs(simd_dot(at - a.at, a.normal)))
            } else if let line = Self.axis(of: onto), let at = Self.axis(of: own)?.at ?? Self.point(of: own),
                      Self.axis(of: own) != nil || Self.point(of: onto) == nil {
                let off = at - line.at
                mate.distance = whole(simd_length(off - line.way * simd_dot(off, line.way)))
            } else if let at = Self.point(of: own), let other = Self.point(of: onto) {
                mate.distance = whole(simd_distance(at, other))
            }
        case .angle:
            guard let a = direction(of: own), let b = direction(of: onto) else { break }
            mate.isFlipped = false
            mate.angle = whole(acos(Swift.max(-1, Swift.min(1, simd_dot(a, b)))) * 180 / .pi)
        default:
            break
        }
        return mate
    }
}

extension DocumentContents {
    /// The mate that what is picked makes as a group, where it is one: a
    /// lock of two things, asked for; a width, of one or two picks of one
    /// thing and two flat faces of another; a mirror, of a pick of each of
    /// two things and a plane of neither, the plane picked last. Nil where
    /// what is picked is no such group, or another kind is asked for.
    func groupedMate(
        between picks: [MatePick], kinds asked: [Feature.Mate.Kind]?, in scope: UUID?, geometry: MateGeometry
    ) -> Result<MateProposal, MateRefusal>? {
        typealias Mate = Feature.Mate
        let known = things
        func own(_ pick: MatePick) -> DatumPrimitive { mateEnd(pick, in: scope, known: known) }
        func label(_ pick: MatePick) -> String { mateLabel(pick, in: scope, known: known) }
        func isFlat(_ pick: MatePick) -> Bool { Mate.plane(of: pick.primitive) != nil }
        let size = picks.map(\.size).max() ?? 0

        // What to try, the way picked first: the mate, its ends, and what
        // the two are called.
        var tries = [(mate: Mate, ends: MateEnds, held: String, target: String)]()
        var kinds = [Mate.Kind]()
        switch picks.count {
        case 2 where asked == [.locked]:
            kinds = [.locked]
            for (a, b) in [(picks[0], picks[1]), (picks[1], picks[0])] {
                guard let held = a.thing, let target = b.thing, held != target else { continue }
                tries.append((
                    .locked(held.id, to: target.id),
                    MateEnds(held: held, target: target, own: .point(.zero), onto: .point(.zero), size: size), label(a), label(b)
                ))
            }
        case 3 where asked == nil || asked == [.symmetric]:
            // The plane is the one picked last that is of neither of the
            // other two's things, which are two.
            guard let mirror = picks.indices.reversed().first(where: { index in
                let rest = picks.indices.filter { $0 != index }.map { picks[$0] }
                return isFlat(picks[index]) && rest[0].thing != rest[1].thing && !rest.contains { $0.thing == picks[index].thing }
                    && rest[0].primitive.category == rest[1].primitive.category
            }) else { break }
            kinds = [.symmetric]
            let about = picks[mirror], rest = picks.indices.filter { $0 != mirror }.map { picks[$0] }
            for (a, b) in [(rest[0], rest[1]), (rest[1], rest[0])] {
                guard let held = a.thing else { continue }
                var mate = Mate(kind: .symmetric, held: a.reference, target: b.reference)
                mate.about = about.reference
                tries.append((
                    mate,
                    MateEnds(
                        held: held, target: b.thing, own: own(a), onto: own(b), size: a.size > 0 ? a.size : b.size,
                        about: own(about), aboutThing: about.thing
                    ),
                    label(a), label(b)
                ))
            }
        default:
            break
        }
        if tries.isEmpty, picks.count == 3 || picks.count == 4, asked == [.width] || (asked == nil && picks.count == 3) {
            // Two flat faces of one thing, and one or two of another's.
            let sides = Dictionary(grouping: picks, by: \.thing)
            guard sides.count == 2, let walls = sides.values.first(where: { $0.count == 2 && $0.allSatisfy(isFlat) }),
                  let tab = sides.values.first(where: { $0 != walls }) else { return nil }
            kinds = [.width]
            // Either may be the one held where both are two flat faces.
            for (a, b) in [(tab, walls), (walls, tab)] where b.count == 2 && b.allSatisfy(isFlat) {
                // One face by itself has no middle to be put in the middle.
                guard let held = a[0].thing, a.count == 2 || !isFlat(a[0]) else { continue }
                guard let between = try? Mate.midway(own(b[0]), own(b[1])) else { continue }
                var mate = Mate(kind: .width, held: a[0].reference, target: b[0].reference)
                mate.targetPair = b[1].reference
                var end = own(a[0])
                if a.count == 2 {
                    guard let middle = try? Mate.midway(end, own(a[1])) else { continue }
                    mate.heldPair = a[1].reference
                    end = middle
                }
                tries.append((mate, MateEnds(held: held, target: b[0].thing, own: end, onto: between, size: size), label(a[0]), label(b[0])))
            }
            // The first picked is the one held, where it can be.
            if tries.count == 2, tries[1].ends.held == picks[0].thing { tries.swapAt(0, 1) }
            if tries.isEmpty {
                // Unasked, they may still be mates each to each.
                guard asked == [.width] else { return nil }
                return .failure(MateRefusal(
                    "Not a width", "A width holds two flat faces, a round face or a center between two flat faces that run alongside each other."
                ))
            }
        }
        guard !tries.isEmpty, let kind = kinds.first else { return nil }

        var refusal: MateRefusal?
        for (mate, ends, heldName, targetName) in tries {
            if ends.after.contains(where: followers(of: ends.held, with: geometry).contains) {
                refusal = refusal ?? MateRefusal(
                    "\(targetName) follows \(heldName)",
                    "\(targetName) is held to \(heldName) already, so \(heldName) cannot be held to it: they would hold each other.",
                    kinds: kinds
                )
                continue
            }
            var trial = self
            let id = trial.add(.mate(mate), named: kind.title).id
            trial.features[trial.features.count - 1].container = scope
            var tried = geometry
            tried[id] = ends
            let settled = trial.settling(with: tried)
            let standing = settled.standings[id]
            // A lock is made with how the two stand written in it.
            if standing == .met || standing == .redundant, let made = (kind == .locked ? settled.contents : trial).feature(id)?.mate {
                return .success(MateProposal(
                    mate: made, ends: ends, scope: scope, heldLabel: heldName, targetLabel: targetName,
                    isRedundant: standing == .redundant, freedom: settled.freedom[ends.held], kinds: kinds
                ))
            }
            switch standing {
            case let .conflict(angle, distance)?:
                let names = rivals(of: [id], holding: ends.held, named: heldName, in: trial, with: tried)
                let miss = MateStanding.conflict(angle: angle, distance: distance).miss ?? ""
                let with = names.isEmpty ? "the mates that hold \(heldName)" : ListFormatter.localizedString(byJoining: names)
                refusal = refusal ?? MateRefusal(
                    "Would conflict with \(with)",
                    "\(kind.title) would conflict with \(with), which already \(names.count == 1 ? "holds" : "hold") \(heldName) where it is: it would be \(miss) out.",
                    kinds: kinds
                )
            case let .mismatch(why)?:
                refusal = refusal ?? MateRefusal("Not \(kind.title.lowercased())", why, kinds: kinds)
            default:
                refusal = refusal ?? MateRefusal(
                    "Cannot be tried", "\(heldName) is not a thing of the part being worked in.", kinds: kinds
                )
            }
        }
        return .failure(refusal ?? MateRefusal("Not \(kind.title.lowercased())", "\(kind.title) is not between what is picked.", kinds: kinds))
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// Things that stand somewhere: what a drag on the canvas moves, and what a
// mate holds. A document's solids are in bodies, bodies in parts, parts in
// parts, and any of them may be shown again by an instance; a thing is one
// of those taken at one depth, the depth the part being worked in gives.
// See docs/design/assembly.md.

/// A body, a part or an instance: something directly in a part, or in the
/// document, that stands somewhere of its own there.
public enum Thing: Hashable, Sendable {
    /// A body, by the feature it starts from.
    case body(UUID)
    case part(UUID)
    case instance(UUID)

    /// The feature it is known by: a body's first, or the part or the
    /// instance itself.
    public var id: UUID {
        switch self {
        case let .body(id), let .part(id), let .instance(id): id
        }
    }
}

extension Feature {
    /// Where it stands, for the kinds that stand somewhere of their own:
    /// the placement the inspector shows as Position, Axis and Angle.
    public var movablePlacement: Placement? {
        switch kind {
        case let .box(shape): shape.placement
        case let .cylinder(shape): shape.placement
        case let .sphere(shape): shape.placement
        case let .cone(shape): shape.placement
        case let .torus(shape): shape.placement
        case let .wedge(shape): shape.placement
        case let .ellipsoid(shape): shape.placement
        case let .polyhedron(shape): shape.placement
        case let .lens(shape): shape.placement
        case let .cylinderLens(shape): shape.placement
        case let .move(move): move.placement
        case let .source(source): source.placement
        case let .detector(detector): detector.placement
        case let .part(part): part.placement
        case let .instance(instance): instance.placement
        // On a face or a datum, where it is on that; otherwise its plane.
        case let .sketch(sketch): sketch.attachment?.placement ?? sketch.datum?.placement ?? sketch.plane
        default: nil
        }
    }

    /// Puts it where `placement` says, forgetting any calculation that said
    /// where it was: what was dragged is what it is now.
    public mutating func setMovablePlacement(_ placement: Placement) {
        switch kind {
        case var .box(shape): shape.placement = placement; kind = .box(shape)
        case var .cylinder(shape): shape.placement = placement; kind = .cylinder(shape)
        case var .sphere(shape): shape.placement = placement; kind = .sphere(shape)
        case var .cone(shape): shape.placement = placement; kind = .cone(shape)
        case var .torus(shape): shape.placement = placement; kind = .torus(shape)
        case var .wedge(shape): shape.placement = placement; kind = .wedge(shape)
        case var .ellipsoid(shape): shape.placement = placement; kind = .ellipsoid(shape)
        case var .polyhedron(shape): shape.placement = placement; kind = .polyhedron(shape)
        case var .lens(shape): shape.placement = placement; kind = .lens(shape)
        case var .cylinderLens(shape): shape.placement = placement; kind = .cylinderLens(shape)
        case var .move(move): move.placement = placement; kind = .move(move)
        case var .source(source): source.placement = placement; kind = .source(source)
        case var .detector(detector): detector.placement = placement; kind = .detector(detector)
        case var .part(part): part.placement = placement; kind = .part(part)
        case var .instance(instance): instance.placement = placement; kind = .instance(instance)
        case var .sketch(sketch):
            if sketch.attachment != nil {
                sketch.attachment?.placement = placement
            } else if sketch.datum != nil {
                sketch.datum?.placement = placement
            } else {
                sketch.plane = placement
            }
            kind = .sketch(sketch)
            // The names the inspector's Plane section gives what it says of
            // where the sketch is.
            let names = ["Offset from Face", "Across the Face", "Up the Face", "Turned on the Face", "Offset from Datum"]
                + ["Position X", "Position Y", "Position Z", "Axis X", "Axis Y", "Axis Z", "Angle"].map { "Plane \($0)" }
            for name in names { formulas[Feature.formulaKey(name)] = nil }
            return
        default: return
        }
        for name in ["Position X", "Position Y", "Position Z", "Axis X", "Axis Y", "Axis Z", "Angle"] {
            formulas[Feature.formulaKey("Placement \(name)")] = nil
        }
    }

    /// Whether a body that starts from it is a solid to move about: not a
    /// sketch, a datum or a study, which `bodies` lists as bodies of one
    /// feature, nor a part or an instance, which are things of their own.
    var startsSolid: Bool {
        switch kind {
        case .sketch, .decal, .note, .binder, .datum, .mate, .part, .instance, .thermal, .heat, .structural, .source, .detector:
            false
        default:
            true
        }
    }
}

/// A history read once for the things in it: which thing a feature belongs
/// to at a given depth, and where each stands. Reading it costs a pass over
/// the history, so what asks of many things, or on every move of the
/// pointer, keeps one.
public struct Things: Sendable {
    private let byID: [UUID: Feature]
    private let order: [UUID: Int]
    private let partOf: [UUID: UUID]
    /// The body each feature of a body is in, by the body's first feature.
    private let baseOf: [UUID: UUID]
    /// The bodies that are solids of their own, by their first features: not
    /// those something else was made from.
    private let solids: Set<UUID>
    /// Those of them moved by their first feature's own placement, as the
    /// gizmo moves them: a primitive with nothing built on it and no name
    /// as a body.
    private let ownPlaced: Set<UUID>
    /// The feature each fastener put in a Hole feature's holes, or on a
    /// round edge of another solid, is built on: the Hole, or the feature
    /// the edge's solid is named after.
    private let riding: [UUID: UUID]
    private let frames: [UUID: Placement]
    private let partFrames: [UUID: Placement]
    /// The instances a body uses up, which are in the body and no things
    /// of their own in its part.
    private let usedUp: Set<UUID>

    public init(_ document: DocumentContents) {
        usedUp = document.instancesInBodies
        byID = Dictionary(document.features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        order = Dictionary(document.features.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        partOf = document.partOf
        frames = document.frames
        partFrames = document.partFrames
        var used = Set<UUID>()
        for feature in document.features where !feature.isSuppressed {
            for input in feature.tools { used.insert(input) }
        }
        var baseOf = [UUID: UUID]()
        var solids = Set<UUID>()
        var ownPlaced = Set<UUID>()
        for body in document.bodies {
            // The copies a pattern of bodies places stand where the pattern
            // puts them, and are moved with the body they are copies of.
            guard let base = byID[body.base], base.startsSolid, !base.placesCopies else { continue }
            for id in body.features { baseOf[id] = body.base }
            guard !used.contains(body.tip) else { continue }
            solids.insert(body.base)
            if !body.isShown, base.movablePlacement != nil { ownPlaced.insert(body.base) }
        }
        self.baseOf = baseOf
        self.solids = solids
        self.ownPlaced = ownPlaced
        var riding = [UUID: UUID]()
        var named: [String: UUID]?
        for feature in document.features {
            guard case let .fastener(fastener) = feature.kind, let name = fastener.holes?.hole ?? fastener.seat?.solid
            else { continue }
            if named == nil {
                named = Dictionary(document.features.map { ($0.name, $0.id) }, uniquingKeysWith: { first, _ in first })
            }
            if let on = named?[name] { riding[feature.id] = on }
        }
        self.riding = riding
    }

    /// The part a thing is directly in: nil for the document.
    public func scope(of thing: Thing) -> UUID? { partOf[thing.id] }

    /// The things directly in `scope`, a part or with nil the document, in
    /// the order of the history.
    public func things(in scope: UUID?) -> [Thing] {
        var found = [Thing]()
        for (id, feature) in byID where partOf[id] == scope {
            if feature.isPart {
                found.append(.part(id))
            } else if feature.isInstance {
                if !usedUp.contains(id) { found.append(.instance(id)) }
            } else if solids.contains(id) {
                found.append(.body(id))
            }
        }
        return found.sorted { order[$0.id] ?? 0 < order[$1.id] ?? 0 }
    }

    /// What `owner` is as a thing of its own, whatever part it is in: an
    /// instance or a part as itself, any feature of a body as that body.
    /// Nil for what is no solid, such as a sketch.
    public func thing(of owner: UUID) -> Thing? {
        guard let feature = byID[owner] else { return nil }
        if feature.isInstance { return .instance(owner) }
        if feature.isPart { return .part(owner) }
        return baseOf[owner].map { .body($0) }
    }

    /// The thing directly in `scope` that holds `owner`: itself where it is
    /// directly in the scope, and otherwise the part in the scope that it
    /// is somewhere inside. `owner` is the feature a solid on the canvas is
    /// drawn for: any feature of a body, or the instance that shows it. Nil
    /// where it is not in the scope at all, and for what is no solid.
    public func thing(holding owner: UUID, in scope: UUID?) -> Thing? {
        guard var thing = thing(of: owner) else { return nil }
        // Outward, a part at a time, to the one directly in the scope.
        for _ in 0...byID.count {
            let home = partOf[thing.id]
            if home == scope { return thing }
            guard let home else { return nil }
            thing = .part(home)
        }
        return nil
    }

    /// The thing directly in `scope` that `thing` goes with where it is a
    /// fastener in the holes of a Hole feature, or on a round edge of
    /// another solid: the thing those are of. It is built where they are,
    /// wherever it is itself put, so it moves as that thing does and is
    /// never moved by itself. Nil for anything else.
    public func thing(carrying thing: Thing, in scope: UUID?) -> Thing? {
        guard case let .body(base) = thing, let on = riding[base],
              let carrier = self.thing(holding: on, in: scope), carrier != thing else { return nil }
        return carrier
    }

    /// What the copies a linear or a polar pattern of bodies places go
    /// with when a thing directly in `scope` is moved, `pattern` being the
    /// pattern: the part of the scope that the pattern is somewhere inside,
    /// with which they go as they stand; or, with the pattern directly in
    /// the scope, what it repeats (`isRepeated`): a body, an instance or a
    /// part, or of a pattern of a pattern what the first of them repeats,
    /// each copy then going as that does seen from where the patterns put
    /// the copy. Nil for any other feature, and for a pattern that is not
    /// in the scope.
    public func thing(placing pattern: UUID, in scope: UUID?) -> (thing: Thing, isRepeated: Bool)? {
        guard let feature = byID[pattern], feature.placesCopies, var body = feature.repeatedBody else { return nil }
        if partOf[pattern] == scope {
            // A pattern of a pattern goes with what the first one repeats:
            // a body, or the instance or part that shows what is copied.
            var steps = 0
            while steps < 64, let inner = byID[body], inner.placesCopies, let next = inner.repeatedBody {
                body = next
                steps += 1
            }
            return thing(holding: body, in: scope).map { ($0, true) }
        }
        guard let home = partOf[pattern] else { return nil }
        return thing(holding: home, in: scope).map { ($0, false) }
    }

    /// Every feature whose solid moves when `thing` does: a body's own, and
    /// all that is in a part. An instance is itself: the solids it shows
    /// are not its own.
    public func features(of thing: Thing) -> Set<UUID> {
        switch thing {
        case let .body(base):
            return Set(baseOf.lazy.filter { $0.value == base }.map(\.key))
        case let .instance(id):
            return [id]
        case let .part(part):
            var found: Set<UUID> = [part]
            for id in byID.keys {
                var at = partOf[id]
                var steps = 0
                while let next = at, steps <= byID.count {
                    if next == part {
                        found.insert(id)
                        break
                    }
                    at = partOf[next]
                    steps += 1
                }
            }
            return found
        }
    }

    /// Where it stands in the part it is in.
    public func placement(of thing: Thing) -> Placement {
        guard let feature = byID[thing.id] else { return .identity }
        switch thing {
        case .part:
            return feature.movablePlacement ?? .identity
        case .instance:
            // All told: a relative one's is a move from where what it
            // shows stands.
            guard case let .instance(instance) = feature.kind else { return .identity }
            return instance.standing { byID[$0] }
        case let .body(base):
            return ownPlaced.contains(base) ? feature.movablePlacement ?? .identity : feature.bodyPlacement ?? .identity
        }
    }

    /// Where the coordinates its placement is given in stand in the
    /// document: the part it is in, and for a primitive moved by its own
    /// placement, a place the body may have besides.
    public func frame(of thing: Thing) -> Placement {
        if case let .body(base) = thing, !ownPlaced.contains(base) {
            return partOf[base].flatMap { partFrames[$0] } ?? .identity
        }
        return frames[thing.id] ?? .identity
    }

    /// Where the coordinates of what is directly in `scope` stand in the
    /// document: a part's inside, or for nil the document itself.
    public func interior(of scope: UUID?) -> Placement {
        scope.flatMap { partFrames[$0] } ?? .identity
    }

    /// Where it stands in the document.
    public func standing(of thing: Thing) -> Placement {
        frame(of: thing).then(placement(of: thing))
    }

    /// What it is called: a body's name, or the part's or the instance's
    /// label.
    public func label(of thing: Thing) -> String {
        guard let feature = byID[thing.id] else { return "" }
        if case .body = thing { return feature.bodyName ?? feature.label }
        return feature.label
    }

    /// Whether a body is moved by its first feature's own placement.
    public func movesByOwnPlacement(_ thing: Thing) -> Bool {
        if case let .body(base) = thing { return ownPlaced.contains(base) }
        return true
    }
}

extension DocumentContents {
    /// The document's things, read now.
    public var things: Things { HistoryMemo.made("things", of: features) { Things(self) } }

    /// Puts `thing` where `placement` says, in the part it is in. Nothing
    /// in it is given again: it is drawn where its frame now puts it.
    /// `known` is the things as they were read from this document, where
    /// the caller has them.
    public mutating func place(_ thing: Thing, at placement: Placement, known: Things? = nil) {
        guard let index = features.firstIndex(where: { $0.id == thing.id }) else { return }
        if case var .instance(instance) = features[index].kind, instance.isRelative {
            // What is kept is the move from where what it shows stands.
            instance.placement = placement.then(Feature.Instance.own(instance.of) { feature($0) }.inverse)
            features[index].kind = .instance(instance)
        } else if (known ?? things).movesByOwnPlacement(thing) {
            features[index].setMovablePlacement(placement)
        } else {
            features[index].bodyPlacement = placement.isIdentity ? nil : placement
        }
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// Mates: one thing held to another by something of each, a face on a face,
// a pin in a hole. A mate is a feature that builds nothing, as a datum is.
// It says what is held to what; where the held thing then stands is its own
// placement, which `settle` keeps where its mates put it. See
// docs/design/assembly.md, "Mates" and "Solving, and where the answer is kept".

extension Feature {
    public struct Mate: Codable, Hashable, Sendable {
        public enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
            /// Two flat faces together, face to face.
            case touching
            /// Two flat faces level, facing the same way.
            case flush
            /// Two axes in line.
            case coaxial
            /// Two round edges: axes in line and their planes together.
            case inserted
            /// A round face or edge against a flat one: its axis level
            /// with the face and its side on it. A pin in a slot, a
            /// roller on a table.
            case tangent
            /// A point on a point, an axis or a plane: a corner, a round
            /// edge's center, a ball's.
            case point
            /// Two directions the same.
            case parallel
            /// Two things a set distance apart: two faces, an axis or a
            /// point and a face, two axes, two points, a point and an axis.
            case distance
            /// Two directions at an angle: two faces by the way each
            /// looks, or two axes.
            case angle
            /// A tab between two walls: the middle of its two sides, or
            /// its axis or its center, on the plane midway between the two
            /// faces it is held between.
            case width
            /// Two things the mirror image of each other in a plane: a
            /// face of one where the other's is reflected to, or an axis,
            /// or a point.
            case symmetric
            /// Two things kept as they stand to each other: they move as
            /// one. Its ends are the two things' own origins.
            case locked
            /// One thing, kept where it stands: no mate moves it and no
            /// hand drags it, and what is mated to it goes to it. It is
            /// between nothing: its one end is the thing's own origin.
            case anchored

            public var id: String { rawValue }
            public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
            /// What it is written as in the script: `mateTouching`, and
            /// `anchored`, which is no mate of two things.
            public var scriptName: String { self == .anchored ? "anchored" : "mate" + title }
            /// Whether it is between two things, as every kind is but the
            /// one that keeps a thing where it stands.
            public var isBetweenTwo: Bool { self != .anchored }

            /// Whether it has a distance: a gap between faces, or how far
            /// one is off level with the other.
            public var takesDistance: Bool {
                switch self {
                case .touching, .flush, .inserted, .distance, .width: true
                default: false
                }
            }
            /// What the distance is called, in the inspector and, in small
            /// letters, in the script.
            public var distanceTitle: String {
                switch self {
                case .flush, .width: "Offset"
                case .distance: "Distance"
                default: "Gap"
                }
            }
            /// Whether it has an angle.
            public var takesAngle: Bool { self == .angle }
            /// Whether it can go either way round, or on either side.
            public var takesFlip: Bool {
                switch self {
                case .coaxial, .inserted, .parallel, .tangent, .distance, .angle, .width, .symmetric: true
                default: false
                }
            }
            /// Whether it is made only where it is asked for, and not
            /// offered first for what is picked: it puts nothing on
            /// anything, and keeps the two as they are.
            public var isForTheAsking: Bool { self == .distance || self == .angle || self == .locked }
            /// Whether it is made from more than one thing of each end, or
            /// from the things themselves: no kind to change another to.
            public var standsAlone: Bool { self == .width || self == .symmetric || self == .locked || self == .anchored }

            /// What flipping one of this kind does, for the help of the
            /// switch.
            public var flipHelp: String {
                switch self {
                case .tangent: "Put the round one behind the flat face"
                case .distance: "Put it the same distance the other side, or facing the other way"
                case .angle: "Measure the angle from the other way along"
                case .width: "Turn what is held to face the other wall"
                case .symmetric: "Run the one against the other\u{2019}s image"
                default: "Turn what is held end for end"
                }
            }

            public var symbolName: Symbol {
                switch self {
                case .touching: "square.stack.3d.down.right"
                case .flush: "align.vertical.bottom"
                case .coaxial: "smallcircle.filled.circle"
                case .inserted: "arrow.down.to.line"
                case .tangent: .tangent
                case .point: "smallcircle.circle"
                case .parallel: "equal"
                case .distance: "ruler"
                case .angle: "angle"
                case .width: "arrow.right.and.line.vertical.and.arrow.left"
                case .symmetric: "arrow.left.and.right.righttriangle.left.righttriangle.right"
                case .locked: "lock"
                case .anchored: "pin"
                }
            }
        }

        /// Something of a thing that a mate holds by: a face, an edge or a
        /// corner by its names, a datum, or an origin plane, axis or point.
        public struct Reference: Codable, Hashable, Sendable {
            public var what: Datum.Reference
            /// For an origin plane, axis or point: the thing whose it is, by
            /// the thing's feature. Nil for the origin of the part the mate
            /// is in.
            public var of: UUID?
            /// For a face, an edge or a corner of something an instance
            /// shows: the instance, outermost first.
            public var through: [UUID] = []

            public init(_ what: Datum.Reference, of: UUID? = nil, through: [UUID] = []) {
                self.what = what
                self.of = of
                self.through = through
            }
        }

        public var kind: Kind
        /// On the thing that is held, and on what it is held to.
        public var held: Reference
        public var target: Reference
        /// The gap between faces, or how far one is off level.
        public var distance = 0.0
        /// Whether its direction runs against the other's. Nil until it has
        /// been settled once: then it is whichever way is nearer where the
        /// thing stands, and is written down.
        public var isFlipped: Bool?
        /// The angle between the two directions, in degrees.
        public var angle = 0.0
        /// For a width: the other side of what is held, where it is held
        /// by two, and the other of the two faces it is held between.
        public var heldPair: Reference? {
            get { more.first?.heldPair }
            set { change { $0.heldPair = newValue } }
        }
        public var targetPair: Reference? {
            get { more.first?.targetPair }
            set { change { $0.targetPair = newValue } }
        }
        /// For a symmetric mate: the plane the two are mirror images in.
        public var about: Reference? {
            get { more.first?.about }
            set { change { $0.about = newValue } }
        }
        /// For a lock: where the held thing stands in the coordinates of
        /// where the other does. Nil until it has been settled once: then
        /// it is how the two stood, and is written down.
        public var relative: Placement? {
            get { more.first?.relative }
            set { change { $0.relative = newValue } }
        }

        /// What only a width, a mirror and a lock have.
        private struct More: Codable, Hashable, Sendable {
            var heldPair: Reference?
            var targetPair: Reference?
            var about: Reference?
            var relative: Placement?
        }
        /// Those, kept out of line: none, or one. A mate is one of the
        /// things a feature can be, and a feature is as big as the biggest
        /// of them, so three more references in every mate would be in
        /// every feature, and in every value of one that the reader of a
        /// script has on its stack, which is not a large one.
        private var more: [More] = []
        private mutating func change(_ body: (inout More) -> Void) {
            var all = more.first ?? More()
            body(&all)
            more = all == More() ? [] : [all]
        }

        public init(kind: Kind, held: Reference, target: Reference) {
            self.kind = kind
            self.held = held
            self.target = target
        }

        /// What keeps the things whose features are `held` and `target`
        /// as they stand to each other.
        public static func locked(_ held: UUID, to target: UUID) -> Mate {
            Mate(kind: .locked, held: Reference(.origin(.origin), of: held), target: Reference(.origin(.origin), of: target))
        }

        /// Every reference it has, the held thing's first.
        public var references: [Reference] {
            [held, heldPair, target, targetPair, about].compactMap { $0 }
        }

        /// The same with every reference put through `change`.
        public func mappingReferences(_ change: (Reference) -> Reference) -> Mate {
            var mate = self
            mate.held = change(held)
            mate.target = change(target)
            mate.heldPair = heldPair.map(change)
            mate.targetPair = targetPair.map(change)
            mate.about = about.map(change)
            return mate
        }

        /// What keeps the thing whose feature is `thing` where it stands:
        /// its own origin, held to that of the part it is in.
        public static func anchored(_ thing: UUID) -> Mate {
            Mate(kind: .anchored, held: Reference(.origin(.origin), of: thing), target: Reference(.origin(.origin)))
        }

        /// The datums it is to.
        public var datums: [UUID] {
            references.compactMap { if case let .datum(id) = $0.what { id } else { nil } }
        }

        /// The things it names by themselves and not by a face's name:
        /// those whose origins it uses, and instances. They are not its
        /// inputs, which are what a feature is built from and uses up.
        public var things: [UUID] {
            references.flatMap { ($0.of.map { [$0] } ?? []) + $0.through }
        }

        /// The names of the features whose solids its faces, edges and
        /// corners are on.
        public var sources: [String] {
            references.compactMap(\.what.source)
        }

        /// The two with what each is of swapped: what was held is what the
        /// other is held to.
        public var reversed: Mate {
            var mate = self
            (mate.held, mate.target) = (target, held)
            (mate.heldPair, mate.targetPair) = (targetPair, heldPair)
            mate.relative = relative?.inverse
            return mate
        }
    }

    public var isMate: Bool {
        if case .mate = kind { true } else { false }
    }

    public var mate: Mate? {
        if case let .mate(mate) = kind { mate } else { nil }
    }
}

extension Feature.Mate.Reference {
    /// What it is called where it is shown.
    public func title(label: (UUID) -> String) -> String {
        switch what {
        case let .face(face): face.title
        case let .edge(edge): edge.title
        case let .vertex(vertex): vertex.title
        case let .datum(id): label(id)
        case let .origin(origin): of.map { "\(label($0)) \(origin.title)" } ?? origin.title
        }
    }

    /// The same with the ids it names put through `map`; nil where one of
    /// them has gone.
    func mapping(_ map: (UUID) -> UUID?) -> Feature.Mate.Reference? {
        var mapped = self
        if case let .datum(id) = what {
            guard let to = map(id) else { return nil }
            mapped.what = .datum(to)
        }
        if let of {
            guard let to = map(of) else { return nil }
            mapped.of = to
        }
        var through = [UUID]()
        for id in self.through {
            guard let to = map(id) else { return nil }
            through.append(to)
        }
        mapped.through = through
        return mapped
    }

    /// The same with the features its faces are named after renamed.
    func mappingFaces(_ fix: (FaceReference) -> FaceReference) -> Feature.Mate.Reference {
        var mapped = self
        switch what {
        case let .face(face): mapped.what = .face(fix(face))
        case let .edge(edge): mapped.what = .edge(EdgeReference(a: fix(edge.a), b: fix(edge.b), exact: edge.exact))
        case let .vertex(vertex): mapped.what = .vertex(VertexReference(faces: vertex.faces.map(fix), near: vertex.near))
        case .datum, .origin: break
        }
        return mapped
    }
}

// MARK: What a mate asks

extension Feature.Mate {
    /// A flat face or a plane: a point of it and its normal.
    static func plane(of primitive: DatumPrimitive) -> (at: SIMD3<Double>, normal: SIMD3<Double>)? {
        guard case let .plane(origin, normal) = primitive else { return nil }
        return (origin, simd_normalize(normal))
    }

    /// The axis of a round face or edge, or a straight line: a point of it
    /// and the way it runs.
    static func axis(of primitive: DatumPrimitive) -> (at: SIMD3<Double>, way: SIMD3<Double>)? {
        switch primitive {
        case let .line(origin, direction, _): (origin, simd_normalize(direction))
        case let .circle(center, axis, _, _, _): (center, simd_normalize(axis))
        case let .cylinder(origin, axis, _, _): (origin, simd_normalize(axis))
        default: nil
        }
    }

    /// A round face or edge as what rolls: its axis and how far its side is
    /// from it.
    static func round(of primitive: DatumPrimitive) -> (at: SIMD3<Double>, way: SIMD3<Double>, radius: Double)? {
        switch primitive {
        case let .circle(center, axis, radius, _, _): (center, simd_normalize(axis), radius)
        case let .cylinder(origin, axis, radius, _): (origin, simd_normalize(axis), radius)
        default: nil
        }
    }

    /// The round end and the flat end of a tangent mate, whichever way
    /// about they are held, and where the round one's axis is kept: in the
    /// plane its radius off the flat one, on the side the flat one faces,
    /// or behind it where `flipped`.
    static func tangency(
        own: DatumPrimitive, onto: DatumPrimitive, flipped: Bool
    ) -> (round: (at: SIMD3<Double>, way: SIMD3<Double>, radius: Double), normal: SIMD3<Double>, level: SIMD3<Double>, ownIsRound: Bool)? {
        let side = flipped ? -1.0 : 1.0
        if let round = round(of: own), let flat = plane(of: onto) {
            return (round, flat.normal, flat.at + flat.normal * (side * round.radius), true)
        }
        if let flat = plane(of: own), let round = round(of: onto) {
            return (round, flat.normal, flat.at + flat.normal * (side * round.radius), false)
        }
        return nil
    }

    /// A corner, a ball's center, or the center of a round edge.
    static func point(of primitive: DatumPrimitive) -> SIMD3<Double>? {
        switch primitive {
        case let .point(point): point
        case let .circle(center, _, _, _, _): center
        default: nil
        }
    }

    /// The direction a mate of this kind turns `primitive` by: a face's
    /// normal, an axis's way. Nil where the kind turns nothing by it.
    func direction(of primitive: DatumPrimitive) -> SIMD3<Double>? {
        switch kind {
        case .touching, .flush: Self.plane(of: primitive)?.normal
        case .coaxial, .inserted: Self.axis(of: primitive)?.way
        case .parallel, .angle, .distance, .width, .symmetric:
            Self.plane(of: primitive)?.normal ?? Self.axis(of: primitive)?.way
        // A tangent mate turns its round end to lie across the flat one's
        // normal, which is no one direction along another.
        case .point, .anchored, .tangent, .locked: nil
        }
    }

    /// Which way round it goes, or on which side, where that has not been
    /// said: as the two now lie. `own` is the held thing's as it stands,
    /// in the coordinates `onto` is in. Nil for a kind that goes one way
    /// only, or where how the two lie says nothing of it.
    func nearerFlip(own: DatumPrimitive, onto: DatumPrimitive) -> Bool? {
        guard kind.takesFlip else { return nil }
        switch kind {
        case .distance:
            let (a, b) = (Self.plane(of: own), Self.plane(of: onto))
            // Two faces: whether they look the same way. A face and what
            // is off it: whether that is behind the face.
            if let a, let b { return simd_dot(a.normal, b.normal) > 0 }
            if let b, let at = Self.axis(of: own)?.at ?? Self.point(of: own) { return simd_dot(at - b.at, b.normal) < 0 }
            if let a, let at = Self.axis(of: onto)?.at ?? Self.point(of: onto) { return simd_dot(at - a.at, a.normal) < 0 }
            if let a = Self.axis(of: own), let b = Self.axis(of: onto) { return simd_dot(a.way, b.way) < 0 }
            return nil
        case .angle:
            guard let a = direction(of: own), let b = direction(of: onto) else { return nil }
            // Against the other where that is the lesser turn: where they
            // are more than square and the angle less, or the reverse.
            return (simd_dot(a, b) < 0) != (angle > 90)
        case .symmetric:
            guard Self.plane(of: own) == nil, let a = Self.axis(of: own), let b = Self.axis(of: onto) else { return nil }
            return simd_dot(a.way, b.way) < 0
        default:
            guard let a = direction(of: own), let b = direction(of: onto) else { return nil }
            return simd_dot(a, b) < 0
        }
    }

    /// The plane midway between two flat faces of one thing, looking the
    /// way the first does: what a width mate holds, and holds to. Throws
    /// where they are not two flat faces that run alongside each other.
    static func midway(_ first: DatumPrimitive, _ second: DatumPrimitive) throws -> DatumPrimitive {
        guard let a = plane(of: first), let b = plane(of: second) else {
            throw KernelError("Width is between two flat faces or planes of each thing.")
        }
        guard abs(simd_dot(a.normal, b.normal)) > 1 - 1e-9 else {
            throw KernelError("The two faces a width is between have to run alongside each other.")
        }
        return .plane(origin: a.at + a.normal * (simd_dot(b.at - a.at, a.normal) / 2), normal: a.normal)
    }

    /// What it asks of the held thing's place: `own` is of the held thing,
    /// in the coordinates the thing's place is a move of, and `onto` is
    /// what it is held to, where that now stands. `flipped` is which way
    /// round a kind that can go either way goes. Throws where the two are
    /// not what the kind is between.
    public func conditions(own: DatumPrimitive, onto: DatumPrimitive, flipped: Bool) throws -> [PlacementCondition] {
        switch kind {
        case .touching, .flush:
            guard let a = Self.plane(of: own), let b = Self.plane(of: onto) else {
                throw KernelError("\(kind.title) is between two flat faces or planes.")
            }
            let facing = kind == .touching ? -b.normal : b.normal
            return [
                .direction(own: a.normal, onto: facing),
                .pointOnPlane(own: a.at, at: b.at + b.normal * distance, normal: b.normal),
            ]
        case .coaxial:
            guard let a = Self.axis(of: own), let b = Self.axis(of: onto) else {
                throw KernelError("Coaxial is between two axes: round faces, round edges or straight edges.")
            }
            return [.direction(own: a.way, onto: flipped ? -b.way : b.way), .pointOnLine(own: a.at, at: b.at, way: b.way)]
        case .inserted:
            guard case let .circle(center, axis, _, _, _) = own, case let .circle(onto, along, _, _, _) = onto else {
                throw KernelError("Inserted is between two round edges.")
            }
            let way = simd_normalize(along)
            return [
                .direction(own: simd_normalize(axis), onto: flipped ? -way : way),
                .pointOnPoint(own: center, at: onto + way * distance),
            ]
        case .tangent:
            guard let found = Self.tangency(own: own, onto: onto, flipped: flipped) else {
                throw KernelError("Tangent is between a round face or edge and a flat face or plane.")
            }
            // The round one's axis lies level with the flat one, a radius
            // off it. Held by its flat end, the thing has that plane pass
            // through the other's axis.
            if found.ownIsRound {
                return [
                    .directionAcross(own: found.round.way, normal: found.normal),
                    .pointOnPlane(own: found.round.at, at: found.level, normal: found.normal),
                ]
            }
            return [
                .directionAcross(own: found.normal, normal: found.round.way),
                .planeOnPoint(own: found.level, normal: found.normal, at: found.round.at),
            ]
        case .point:
            guard let point = Self.point(of: own) else { throw KernelError("Point holds a corner, a ball's center or a round edge's center.") }
            // A round edge is its center; a round face or a straight edge
            // its line.
            if let other = Self.point(of: onto) { return [.pointOnPoint(own: point, at: other)] }
            if let plane = Self.plane(of: onto) { return [.pointOnPlane(own: point, at: plane.at, normal: plane.normal)] }
            if let line = Self.axis(of: onto) { return [.pointOnLine(own: point, at: line.at, way: line.way)] }
            throw KernelError("Point holds a corner to a point, an axis or a plane.")
        case .parallel:
            guard let a = direction(of: own), let b = direction(of: onto) else {
                throw KernelError("Parallel is between two directions: faces, edges or axes.")
            }
            return [.direction(own: a, onto: flipped ? -b : b)]
        case .distance:
            return try spacing(own: own, onto: onto, flipped: flipped)
        case .angle:
            guard let a = direction(of: own), let b = direction(of: onto), (Self.plane(of: own) == nil) == (Self.plane(of: onto) == nil)
            else { throw KernelError("Angle is between two directions: two faces, or two edges or axes.") }
            let to = flipped ? -b : b, turn = angle * .pi / 180
            // At nothing and at a half turn it is one direction along
            // another, which is said so: an angle leaves a turn about the
            // other that those do not have.
            if abs(sin(turn)) < 1e-9 { return [.direction(own: a, onto: cos(turn) > 0 ? to : -to)] }
            return [.directionAtAngle(own: a, onto: to, angle: turn)]
        case .width:
            // `onto` is the plane midway between the two walls, and `own`
            // the plane midway between the tab's sides, or what is held
            // by itself: an axis, which lies in the plane, or a center.
            guard let b = Self.plane(of: onto) else { throw KernelError("Width holds between two flat faces or planes.") }
            let at = b.at + b.normal * distance
            if let a = Self.plane(of: own) {
                return [.direction(own: a.normal, onto: flipped ? -b.normal : b.normal), .pointOnPlane(own: a.at, at: at, normal: b.normal)]
            }
            if case .circle = own, let center = Self.point(of: own) { return [.pointOnPlane(own: center, at: at, normal: b.normal)] }
            if let a = Self.axis(of: own) {
                return [.directionAcross(own: a.way, normal: b.normal), .pointOnPlane(own: a.at, at: at, normal: b.normal)]
            }
            if let point = Self.point(of: own) { return [.pointOnPlane(own: point, at: at, normal: b.normal)] }
            throw KernelError("Width holds two flat faces, a round face or a center between two flat faces.")
        case .symmetric:
            // `onto` is the other's as the plane reflects it: the held
            // thing's is brought to where that is.
            if let a = Self.plane(of: own), let b = Self.plane(of: onto) {
                return [.direction(own: a.normal, onto: b.normal), .pointOnPlane(own: a.at, at: b.at, normal: b.normal)]
            }
            if case let .point(a) = own, case let .point(b) = onto { return [.pointOnPoint(own: a, at: b)] }
            if case let .circle(center, axis, _, _, _) = own, case let .circle(other, along, _, _, _) = onto {
                let way = simd_normalize(along)
                return [.direction(own: simd_normalize(axis), onto: flipped ? -way : way), .pointOnPoint(own: center, at: other)]
            }
            if let a = Self.axis(of: own), let b = Self.axis(of: onto), Self.plane(of: own) == nil, Self.plane(of: onto) == nil {
                return [.direction(own: a.way, onto: flipped ? -b.way : b.way), .pointOnLine(own: a.at, at: b.at, way: b.way)]
            }
            throw KernelError("Symmetric is between two of a kind: two flat faces, two axes, two round edges or two points.")
        case .locked:
            // It asks nothing of a face or an edge: the thing stands to
            // the other as it stood (`Feature.Mate.lock`).
            throw KernelError("Locked keeps two things as they stand to each other.")
        case .anchored:
            // It asks nothing of where one thing is by another: the thing
            // stays where it stands (`PlacementCondition.fixed`).
            throw KernelError("Anchored keeps one thing where it stands.")
        }
    }

    /// What a distance asks: see `Kind.distance`. Between two faces it is
    /// how far the held one is in front of the other, the two facing each
    /// other, or looking the same way if `flipped`; of an axis or a point
    /// and a face, how far in front of the face, or behind it if
    /// `flipped`; of two axes, how far apart they run side by side, the
    /// same way or, `flipped`, against each other; of two points, or a
    /// point and an axis, how far apart. A round edge is its axis beside
    /// another axis, and its center otherwise.
    private func spacing(own: DatumPrimitive, onto: DatumPrimitive, flipped: Bool) throws -> [PlacementCondition] {
        let (a, b) = (Self.plane(of: own), Self.plane(of: onto))
        if let a, let b {
            return [
                .direction(own: a.normal, onto: flipped ? b.normal : -b.normal),
                .pointOnPlane(own: a.at, at: b.at + b.normal * distance, normal: b.normal),
            ]
        }
        let side = flipped ? -distance : distance
        func isRoundEdge(_ primitive: DatumPrimitive) -> Bool {
            if case .circle = primitive { true } else { false }
        }
        if let b {
            let level = b.at + b.normal * side
            if !isRoundEdge(own), let line = Self.axis(of: own) {
                return [.directionAcross(own: line.way, normal: b.normal), .pointOnPlane(own: line.at, at: level, normal: b.normal)]
            }
            if let point = Self.point(of: own) { return [.pointOnPlane(own: point, at: level, normal: b.normal)] }
        }
        if let a {
            let level = a.at + a.normal * side
            if !isRoundEdge(onto), let line = Self.axis(of: onto) {
                return [.directionAcross(own: a.normal, normal: line.way), .planeOnPoint(own: level, normal: a.normal, at: line.at)]
            }
            if let point = Self.point(of: onto) { return [.planeOnPoint(own: level, normal: a.normal, at: point)] }
        }
        if a == nil, b == nil {
            let far = abs(distance)
            if let one = Self.axis(of: own), let other = Self.axis(of: onto) {
                let along = PlacementCondition.direction(own: one.way, onto: flipped ? -other.way : other.way)
                // No way apart, they are one line.
                return far < 1e-9 ? [along, .pointOnLine(own: one.at, at: other.at, way: other.way)]
                    : [along, .pointBesideLine(own: one.at, at: other.at, way: other.way, distance: far)]
            }
            if let point = Self.point(of: own) {
                if let other = Self.point(of: onto) {
                    return far < 1e-9 ? [.pointOnPoint(own: point, at: other)] : [.pointFromPoint(own: point, at: other, distance: far)]
                }
                if let line = Self.axis(of: onto) {
                    return far < 1e-9 ? [.pointOnLine(own: point, at: line.at, way: line.way)]
                        : [.pointBesideLine(own: point, at: line.at, way: line.way, distance: far)]
                }
            }
        }
        throw KernelError("Distance is between two flat faces, a face and an axis or a point, two axes, two points, or a point and an axis.")
    }

    /// What a lock asks of the held thing: to stand at `relative` in the
    /// coordinates `other` is where the other thing stands in.
    static func lock(_ relative: Placement, to other: Placement = .identity) -> [PlacementCondition] {
        PlacementCondition.fixed(at: other.then(relative))
    }

    /// The same mate said from its other end, where it can be: what was
    /// held is what the other is held to, and it asks the same of the two.
    /// `flipped` is which way round it goes. Nil for a point held to a
    /// plane or a line, which has no other way of being said, and for what
    /// is not between two things.
    func turnedAbout(own: DatumPrimitive, onto: DatumPrimitive, flipped: Bool) -> Feature.Mate? {
        var turned = reversed
        switch kind {
        // Tangent is on the side its flat end faces whichever end holds.
        case .touching, .coaxial, .parallel, .tangent:
            break
        case .flush:
            turned.distance = -distance
        case .inserted:
            // Along the other's axis, which runs with this one or against.
            turned.distance = flipped ? distance : -distance
        case .point:
            guard Self.point(of: own) != nil, Self.point(of: onto) != nil else { return nil }
        case .distance:
            // Two faces that look the same way: the other is behind by as
            // much as this one is in front.
            if Self.plane(of: own) != nil, Self.plane(of: onto) != nil {
                if flipped { turned.distance = -distance }
            } else if (try? turned.conditions(own: onto, onto: own, flipped: flipped)) == nil {
                return nil
            }
        case .angle, .symmetric, .locked:
            break
        case .width:
            // Only where what is held is held by two faces, as what it is
            // held between is. Off the middle by as much the other way,
            // along the other's own.
            guard Self.plane(of: own) != nil else { return nil }
            turned.distance = flipped ? distance : -distance
        case .anchored:
            return nil
        }
        return turned
    }
}

extension PlacementCondition {
    /// What keeps a thing where `placement` has it: two of its directions
    /// and its origin.
    static func fixed(at placement: Placement) -> [PlacementCondition] {
        [
            .direction(own: SIMD3(1, 0, 0), onto: placement.xAxis),
            .direction(own: SIMD3(0, 1, 0), onto: placement.yAxis),
            .pointOnPoint(own: .zero, at: placement.position),
        ]
    }
}

extension MateEnds {
    /// The two ends the other way about: see `Feature.Mate.turnedAbout`.
    /// Nil where the mate holds to the part itself, which is no thing to be
    /// held, and where what would then be held has the mirror's plane.
    var turnedAbout: MateEnds? {
        // Nor is a thing mirrored in a plane of its own.
        guard let target, aboutThing != target else { return nil }
        return MateEnds(held: target, target: held, own: onto, onto: own, size: size, about: about, aboutThing: aboutThing)
    }
}

extension Feature.Mate {
    /// The kinds that can be between what this one is between: what the
    /// inspector offers to change it to.
    public func kinds(between ends: MateEnds) -> [Kind] {
        // One made from more than a face of each is that and no other.
        guard !kind.standsAlone else { return [kind] }
        return Kind.allCases.filter { kind in
            guard kind.isBetweenTwo, !kind.standsAlone else { return false }
            var other = self
            other.kind = kind
            return (try? other.conditions(own: ends.own, onto: ends.onto, flipped: false)) != nil
        }
    }
}

// MARK: Where its ends were found

/// A mate's two ends as the model last built has them: the thing each is
/// of, and what each is, in that thing's own coordinates, so that it stays
/// true wherever the thing is moved to.
public struct MateEnds: Equatable, Sendable {
    /// The thing that is held.
    public var held: Thing
    /// What it is held to: nil for the part the mate is in itself, by its
    /// origin or a datum of it.
    public var target: Thing?
    /// What of the held thing, in the coordinates its place is a move of.
    public var own: DatumPrimitive
    /// What of the other, in the coordinates its place is a move of; of
    /// the part itself, in the part's.
    public var onto: DatumPrimitive
    /// About how big the held thing is.
    public var size: Double
    /// For a symmetric mate: the plane the two are mirror images in, in the
    /// coordinates of the thing it is of, or of the part itself.
    public var about: DatumPrimitive?
    /// The thing that plane is of: nil for the part's own, or one of a
    /// datum of it.
    public var aboutThing: Thing?

    public init(
        held: Thing, target: Thing?, own: DatumPrimitive, onto: DatumPrimitive, size: Double,
        about: DatumPrimitive? = nil, aboutThing: Thing? = nil
    ) {
        self.held = held
        self.target = target
        self.own = own
        self.onto = onto
        self.size = size
        self.about = about
        self.aboutThing = aboutThing
    }

    /// The things the held one is put after: what it is held to, and what
    /// the plane it is mirrored in is of.
    var after: [Thing] { [target, aboutThing].compactMap { $0 } }
}

extension DatumPrimitive {
    /// The same as a mirror in the plane through `at` across `normal`
    /// shows it.
    func reflected(at: SIMD3<Double>, normal: SIMD3<Double>) -> DatumPrimitive {
        let n = simd_normalize(normal)
        func point(_ p: SIMD3<Double>) -> SIMD3<Double> { p - n * (2 * simd_dot(p - at, n)) }
        func way(_ v: SIMD3<Double>) -> SIMD3<Double> { v - n * (2 * simd_dot(v, n)) }
        switch self {
        case let .plane(origin, normal): return .plane(origin: point(origin), normal: way(normal))
        case let .line(origin, direction, ends): return .line(origin: point(origin), direction: way(direction), ends: ends?.map(point))
        case let .circle(center, axis, radius, start, end):
            return .circle(center: point(center), axis: way(axis), radius: radius, start: point(start), end: point(end))
        case let .cylinder(origin, axis, radius, span): return .cylinder(origin: point(origin), axis: way(axis), radius: radius, span: span)
        case let .curve(points): return .curve(points.map(point))
        case let .point(p): return .point(point(p))
        }
    }
}

/// Every mate's ends, by the mate's feature. And, by the sketch a body is
/// first made from, where that sketch is on a face of something else, the
/// body's seat (`Feature.Mate.seat`): `onto` is the face's plane, and
/// `own` the body's origin dropped onto it as the body was built, a point.
public typealias MateGeometry = [UUID: MateEnds]

extension Feature.Mate {
    /// What a body begun on a face of something else is held by: its
    /// origin in the face's plane. No feature says it; the sketch on the
    /// face does, by being what the body is first made from.
    ///
    /// The sketch lies on the face wherever the body's origin is, at the
    /// origin dropped onto the face, so sliding the origin square to the
    /// face moves nothing built from the sketch. Kept there, the body's
    /// place says where the body is: its origin planes, and whatever is
    /// drawn on them, are at its foot and not at its part's origin.
    static let seat = Feature.Mate(kind: .point, held: Reference(.origin(.origin)), target: Reference(.origin(.xy)))
}

extension Feature.Mate.Reference {
    /// Whether it is an origin plane, axis or point: of where a thing
    /// stands, and not of what was built of it.
    var isOrigin: Bool {
        if case .origin = what { true } else { false }
    }
}

/// The bodies begun on faces, and where what was built of each stands.
///
/// A mate's ends are kept in a thing's own coordinates, so that they are
/// good wherever the thing is moved to. Of a seated body that is not so
/// for a slide square to its face: its origin goes, and what was built of
/// it stays on the face. So what was built of one is taken to stand where
/// its origin does, less how far the origin has come off the face since it
/// was built.
struct Seats {
    var of = [Thing: MateEnds]()

    /// The face a seated thing is on, in the coordinates the thing's
    /// placement is a move of.
    private func plane(_ seat: MateEnds, in things: Things, depth: Int) -> (at: SIMD3<Double>, normal: SIMD3<Double>)? {
        guard case let .plane(origin, normal) = seat.onto else { return nil }
        let onto = seat.target.map { built($0, in: things, depth: depth + 1) }
            ?? things.interior(of: things.scope(of: seat.held))
        let across = things.frame(of: seat.held).inverse.then(onto)
        return (across.place(origin), simd_normalize(across.rotation.act(normal)))
    }

    /// From where a seated thing would stand at `placed` to where what was
    /// built of it then is, in the thing's own coordinates.
    func slip(of seat: MateEnds, at placed: Placement, in things: Things, depth: Int = 0) -> Placement {
        guard case let .point(foot) = seat.own, let plane = plane(seat, in: things, depth: depth) else { return .identity }
        let height = simd_dot(plane.normal, placed.position - plane.at)
        return Placement(position: placed.rotation.inverse.act(-plane.normal * height) - foot)
    }

    /// Where what was built of `thing` stands in the document.
    func built(_ thing: Thing, in things: Things, depth: Int = 0) -> Placement {
        let whole = things.standing(of: thing)
        guard depth < 16, let seat = of[thing] else { return whole }
        return whole.then(slip(of: seat, at: things.placement(of: thing), in: things, depth: depth))
    }
}

/// How a mate stands once the things have been settled.
public enum MateStanding: Equatable, Sendable {
    /// Met, and it took some freedom to meet.
    case met
    /// Met already by the others.
    case redundant
    /// Cannot be met with the others: by how far it misses, in radians and
    /// in the document's units.
    case conflict(angle: Double, distance: Double)
    /// It would hold a thing to something that is held, in the end, to the
    /// thing itself.
    case ring
    /// Its two ends are not what its kind is between.
    case mismatch(String)

    public var isHolding: Bool { self == .met || self == .redundant }

    /// What is wrong, said for the list; nil where nothing is.
    public var problem: String? {
        switch self {
        case .met, .redundant:
            return nil
        case let .conflict(angle, distance):
            if distance > 1e-6 {
                let out = (distance * 100).rounded() / 100
                return "It cannot be met with the mates before it: \(out.formatted(.number.precision(.fractionLength(0...2)))) mm out."
            }
            let out = (angle * 180 / .pi * 10).rounded() / 10
            return "It cannot be met with the mates before it: \(out.formatted(.number.precision(.fractionLength(0...1))))° out."
        case .ring:
            return "It would hold a thing to something that is held to that thing."
        case let .mismatch(why):
            return why
        }
    }
}

/// What settling a document found: the document with held things moved,
/// how each mate stands, and what each held thing can still do.
public struct Settlement: Sendable {
    public var contents: DocumentContents
    public var standings: [UUID: MateStanding] = [:]
    public var freedom: [Thing: PlacementFreedom] = [:]
    /// The things it moved, and the mates whose way round it decided.
    public var moved: Set<Thing> = []
    public var decided: Set<UUID> = []

    public var changed: Bool { !moved.isEmpty || !decided.isEmpty }
}

extension DocumentContents {
    /// How far a held thing may be from where its mates put it and be left
    /// alone: more than a placement loses by being written to a millionth
    /// and read back, and far less than anything that shows.
    static let settleSlack = (distance: 4e-6, angle: 2e-7)

    /// The mates in it whose ends are known, as they hold: by the thing
    /// each holds, in the order of the history.
    private func holders(
        with geometry: MateGeometry, known: Things
    ) -> (order: [Thing], held: [Thing: [(id: UUID, mate: Feature.Mate, ends: MateEnds)]], seats: Set<UUID>) {
        let partOf = self.partOf
        var order = [Thing]()
        var held = [Thing: [(id: UUID, mate: Feature.Mate, ends: MateEnds)]]()
        // The seats first and then the mates: a body begun on a face is
        // on it, and a mate that would have its origin anywhere else is
        // the one that cannot be met.
        var seats = Set<UUID>()
        // What is anchored is held by nothing else: a mate that would hold
        // it to a thing that is free holds that thing to it instead.
        var anchored = Set<Thing>()
        for feature in features where !feature.isSuppressed {
            if feature.mate?.kind == .anchored, let ends = geometry[feature.id] { anchored.insert(ends.held) }
        }
        for feature in features.filter(\.isSketch) + features.filter(\.isMate) where !feature.isSuppressed {
            guard var ends = geometry[feature.id] else { continue }
            var mate: Feature.Mate
            if case let .mate(said) = feature.kind {
                mate = said
            } else {
                // Still what its body is first made from.
                guard self.feature(ends.held.id)?.inputs.first == feature.id else { continue }
                mate = .seat
                seats.insert(feature.id)
            }
            // Still two things beside one another in the mate's own part:
            // one moved to another part since is let go of until a build
            // says where its ends now are.
            let scope = partOf[feature.id]
            guard self.feature(ends.held.id) != nil, known.scope(of: ends.held) == scope else { continue }
            if let target = ends.target {
                guard self.feature(target.id) != nil, known.scope(of: target) == scope, target != ends.held else { continue }
            }
            if mate.kind.isBetweenTwo, !seats.contains(feature.id), anchored.contains(ends.held),
               let target = ends.target, !anchored.contains(target) {
                var flipped = mate.isFlipped ?? false
                if mate.isFlipped == nil, let nearer = mate.nearerFlip(
                    own: ends.own.placed(by: known.standing(of: ends.held)), onto: ends.onto.placed(by: known.standing(of: target))
                ) {
                    flipped = nearer
                }
                if let turned = mate.turnedAbout(own: ends.own, onto: ends.onto, flipped: flipped), let about = ends.turnedAbout {
                    (mate, ends) = (turned, about)
                }
            }
            if held[ends.held] == nil { order.append(ends.held) }
            held[ends.held, default: []].append((feature.id, mate, ends))
        }
        return (order, held, seats)
    }

    /// The document with every held thing where its mates put it.
    ///
    /// Things are taken each after everything it is held to. Each is put as
    /// near where it stands as its mates allow (`PlacementSolver`), and
    /// where it stands is kept as its own placement, so that nothing else
    /// need know of mates. A thing whose mates are met where it stands, to
    /// within what a saved number loses, is not touched.
    ///
    /// - Parameters:
    ///   - since: The document before the edit that made this one. A held
    ///     thing the edit left alone is first carried along with the first
    ///     thing it is held to, if the edit moved that: a lid that can
    ///     slide on a base goes with the base and does not slide back.
    ///   - geometry: Each mate's ends as the model last built has them.
    public func settling(since: DocumentContents? = nil, with geometry: MateGeometry) -> Settlement {
        var settlement = Settlement(contents: self)
        guard !geometry.isEmpty else { return settlement }
        var known = things
        let before = since?.things
        let (order, holders, seats) = holders(with: geometry, known: known)
        guard !order.isEmpty else { return settlement }
        var seated = Seats()
        for (thing, list) in holders {
            if let seat = list.first(where: { seats.contains($0.id) }) { seated.of[thing] = seat.ends }
        }

        // Each after what it is held to. Where that cannot be, the latest
        // mate that holds one of those left to another of them closes a
        // ring, and is left out.
        var held = holders
        var waiting = order
        var taken = [Thing]()
        let position = Dictionary(features.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        while !waiting.isEmpty {
            let pending = Set(waiting)
            if let next = waiting.firstIndex(where: { thing in
                !(held[thing] ?? []).contains { $0.ends.after.contains(where: pending.contains) }
            }) {
                taken.append(waiting.remove(at: next))
                continue
            }
            var closing: (thing: Thing, index: Int, at: Int)?
            for thing in waiting {
                for (index, holder) in (held[thing] ?? []).enumerated()
                where holder.ends.after.contains(where: pending.contains) {
                    let at = position[holder.id] ?? 0
                    if closing == nil || at > closing!.at { closing = (thing, index, at) }
                }
            }
            guard let closing else { break }
            let left = held[closing.thing]![closing.index].id
            if !seats.contains(left) { settlement.standings[left] = .ring }
            held[closing.thing]!.remove(at: closing.index)
        }

        for thing in taken {
            guard var mates = held[thing], !mates.isEmpty else { continue }
            // What anchors it before anything else that holds it: it stays,
            // and a mate that would have it elsewhere cannot be met.
            mates = mates.filter { $0.mate.kind == .anchored } + mates.filter { $0.mate.kind != .anchored }
            let stood = known.placement(of: thing)
            // The coordinates its placement is a move in, to which what it
            // is held to is brought.
            let frame = known.frame(of: thing)
            let inside = known.interior(of: known.scope(of: thing))
            var seed = stood
            // Carried along with what it is held to first, if this edit
            // moved that and left this alone.
            if let before, let since, since.feature(thing.id) != nil, before.placement(of: thing) == stood,
               let first = mates.first?.ends.target, since.feature(first.id) != nil {
                let was = before.frame(of: thing).inverse.then(seated.built(first, in: before))
                let now = frame.inverse.then(seated.built(first, in: known))
                if was != now { seed = now.then(was.inverse).then(stood) }
            }
            // Of a body begun on a face, what is put is what was built of
            // it, which its mates are of and which cannot leave the face;
            // its origin is then on the face under it.
            let seat = seated.of[thing]
            var foot: SIMD3<Double>?
            if let seat, case let .point(point) = seat.own {
                foot = point
                seed = seed.then(seated.slip(of: seat, at: seed, in: known))
            }

            var conditions = [PlacementCondition]()
            var spans = [(id: UUID, range: Range<Int>)]()
            var anchor = SIMD3<Double>.zero
            var anchors = 0
            var size = 0.0
            for (id, mate, ends) in mates {
                if mate.kind == .anchored {
                    let asked = PlacementCondition.fixed(at: seed)
                    spans.append((id, conditions.count..<conditions.count + asked.count))
                    conditions += asked
                    continue
                }
                if mate.kind == .locked {
                    guard let target = ends.target else {
                        settlement.standings[id] = .mismatch("Locked keeps two things as they stand to each other.")
                        continue
                    }
                    // As the two stand, the first time, and from then on
                    // as that was written down.
                    let across = frame.inverse.then(known.standing(of: target))
                    let relative = mate.relative ?? across.inverse.then(seed)
                    if mate.relative == nil {
                        settlement.decided.insert(id)
                        // Read the other way about, because what it holds
                        // is anchored, it is written the way it was made.
                        let asMade = self.feature(id)?.mate?.held == mate.held
                        settlement.contents.setMateRelative(asMade ? relative : relative.inverse, of: id)
                    }
                    let asked = Feature.Mate.lock(relative, to: across)
                    spans.append((id, conditions.count..<conditions.count + asked.count))
                    conditions += asked
                    size = Swift.max(size, ends.size)
                    continue
                }
                // What it is held to: an origin where the other stands,
                // a face where what was built of the other is.
                let other = ends.target.map { target in
                    !seats.contains(id) && mate.target.isOrigin ? known.standing(of: target) : seated.built(target, in: known)
                }
                let across = frame.inverse.then(other ?? inside)
                var onto = across.isIdentity ? ends.onto : ends.onto.placed(by: across)
                if mate.kind == .symmetric {
                    // The other's as the plane shows it, wherever the
                    // thing the plane is of now stands.
                    let mirror = ends.aboutThing.map { of in
                        mate.about?.isOrigin == true ? known.standing(of: of) : seated.built(of, in: known)
                    }
                    guard let plane = ends.about.flatMap({ Feature.Mate.plane(of: $0.placed(by: frame.inverse.then(mirror ?? inside))) }) else {
                        settlement.standings[id] = .mismatch("Symmetric is about a flat face or a plane.")
                        continue
                    }
                    onto = onto.reflected(at: plane.at, normal: plane.normal)
                }
                // Its own origin is that far from what was built of it.
                var ends = ends
                if let foot, !seats.contains(id), mate.held.isOrigin { ends.own = ends.own.placed(by: Placement(position: foot)) }
                // Which way round, where it has not been said: the way
                // that is nearer where the thing stands.
                var flipped = mate.isFlipped ?? false
                if mate.isFlipped == nil, let nearer = mate.nearerFlip(own: ends.own.placed(by: seed), onto: onto) {
                    flipped = nearer
                    settlement.decided.insert(id)
                    settlement.contents.setMateFlipped(flipped, of: id)
                }
                do {
                    let asked = try mate.conditions(own: ends.own, onto: onto, flipped: flipped)
                    spans.append((id, conditions.count..<conditions.count + asked.count))
                    conditions += asked
                    for condition in asked {
                        if let point = condition.ownPoint {
                            anchor += point
                            anchors += 1
                        }
                    }
                    size = Swift.max(size, ends.size)
                } catch {
                    settlement.standings[id] = .mismatch(error.localizedDescription)
                }
            }
            guard !conditions.isEmpty else { continue }
            if anchors > 0 { anchor /= Double(anchors) }
            let solution = PlacementSolver.solve(conditions, from: seed, anchor: anchor, size: size > 0 ? size : 100)
            // A seat has no standing to tell: it is where the body is.
            for (id, range) in spans where !seats.contains(id) {
                let states = solution.states[range]
                if let conflict = states.first(where: \.isConflict), case let .conflict(angle, distance) = conflict {
                    settlement.standings[id] = .conflict(angle: angle, distance: distance)
                } else {
                    settlement.standings[id] = states.contains(.met) ? .met : .redundant
                }
            }
            settlement.freedom[thing] = solution.freedom

            let to = foot.map { solution.move.then(Placement(position: $0)) } ?? solution.move
            let turned = PlacementSolver.angle(to.rotation.act(SIMD3(1, 0, 0)), stood.rotation.act(SIMD3(1, 0, 0)))
                + PlacementSolver.angle(to.rotation.act(SIMD3(0, 1, 0)), stood.rotation.act(SIMD3(0, 1, 0)))
            // How far the far side of it would go, as well as its origin.
            let reach = simd_distance(to.position, stood.position) + turned * (size > 0 ? size : 100)
            guard reach > Self.settleSlack.distance || turned > Self.settleSlack.angle else { continue }
            settlement.contents.place(thing, at: to, known: known)
            settlement.moved.insert(thing)
            known = settlement.contents.things
        }
        return settlement
    }

    /// Puts every held thing where its mates put it: see `settling`.
    @discardableResult
    public mutating func settle(since: DocumentContents? = nil, with geometry: MateGeometry) -> Settlement {
        let settlement = settling(since: since, with: geometry)
        if settlement.changed { self = settlement.contents }
        return settlement
    }

    /// Writes down how the two things a lock keeps stand to each other.
    mutating func setMateRelative(_ relative: Placement, of id: UUID) {
        guard let index = features.firstIndex(where: { $0.id == id }), case var .mate(mate) = features[index].kind else { return }
        mate.relative = relative
        features[index].kind = .mate(mate)
    }

    /// Writes down which way round a mate goes.
    mutating func setMateFlipped(_ flipped: Bool, of id: UUID) {
        guard let index = features.firstIndex(where: { $0.id == id }), case var .mate(mate) = features[index].kind else { return }
        mate.isFlipped = flipped
        features[index].kind = .mate(mate)
    }

    /// What the mates that hold `thing` ask of a move of it in the document
    /// from where it stands, and the face it was begun on, if it was begun
    /// on one: what a drag of it is kept to. Of the mates, only those that
    /// hold as it stands, by `standings`; which way round each goes is as
    /// written, or as it stands. Anchored, it is kept where it is.
    public func kept(of thing: Thing, with geometry: MateGeometry, standings: [UUID: MateStanding]) -> [PlacementCondition] {
        let known = things
        let stood = known.standing(of: thing)
        let inside = known.interior(of: known.scope(of: thing))
        var conditions = [PlacementCondition]()
        // A body begun on a face stays on it, as `settling` would put it
        // back there: its origin slid square to the face moves nothing
        // that is built, so it goes only over the face.
        if let seat = seat(of: thing, with: geometry), let ends = geometry[seat.sketch],
           feature(seat.sketch)?.isSuppressed == false,
           case let .plane(origin, normal) = ends.onto {
            let onto = ends.target.map { known.standing(of: $0) } ?? inside
            let at = onto.place(origin)
            conditions.append(.pointOnPlane(own: at, at: at, normal: onto.rotation.act(normal)))
        }
        for feature in features where !feature.isSuppressed {
            guard case let .mate(mate) = feature.kind, let ends = geometry[feature.id], ends.held == thing,
                  standings[feature.id]?.isHolding == true else { continue }
            if let target = ends.target, self.feature(target.id) == nil { continue }
            // Anchored, it does not move at all.
            if mate.kind == .anchored {
                conditions = PlacementCondition.fixed(at: .identity) + conditions
                continue
            }
            // Locked to what stays where it is, neither does it move.
            if mate.kind == .locked {
                conditions = PlacementCondition.fixed(at: .identity) + conditions
                continue
            }
            let own = ends.own.placed(by: stood)
            var onto = ends.onto.placed(by: ends.target.map { known.standing(of: $0) } ?? inside)
            if mate.kind == .symmetric {
                guard let plane = ends.about.flatMap({ about in
                    Feature.Mate.plane(of: about.placed(by: ends.aboutThing.map { known.standing(of: $0) } ?? inside))
                }) else { continue }
                onto = onto.reflected(at: plane.at, normal: plane.normal)
            }
            let flipped = mate.isFlipped ?? mate.nearerFlip(own: own, onto: onto) ?? false
            conditions += (try? mate.conditions(own: own, onto: onto, flipped: flipped)) ?? []
        }
        return conditions
    }

    /// The mates that hold `thing`, and those that hold something to it, in
    /// the order of the history: by what `geometry` says each is between.
    public func mates(of thing: Thing, with geometry: MateGeometry) -> (holding: [UUID], held: [UUID]) {
        var holding = [UUID](), held = [UUID]()
        for feature in features where feature.isMate {
            guard let ends = geometry[feature.id] else { continue }
            if ends.held == thing { holding.append(feature.id) }
            if ends.target == thing { held.append(feature.id) }
        }
        return (holding, held)
    }

    /// The sketch that seats `thing`, a body begun on a face of something
    /// else, and what that face is of: nil for the part's own, and for a
    /// thing that is on no face.
    public func seat(of thing: Thing, with geometry: MateGeometry) -> (sketch: UUID, on: Thing?)? {
        guard case .body = thing, let first = feature(thing.id)?.inputs.first, feature(first)?.isSketch == true,
              let ends = geometry[first], ends.held == thing else { return nil }
        return (first, ends.target)
    }

    /// The things of `scope` that are anchored, and by what.
    public func anchors(in scope: UUID?) -> [Thing: UUID] {
        let known = things
        let partOf = self.partOf
        var found = [Thing: UUID]()
        for feature in features where !feature.isSuppressed && partOf[feature.id] == scope {
            guard let mate = feature.mate, mate.kind == .anchored, let of = mate.held.of, let thing = known.thing(of: of),
                  known.scope(of: thing) == scope, found[thing] == nil else { continue }
            found[thing] = feature.id
        }
        return found
    }

    /// Anchors the first thing of `scope`, if the part has no mate yet:
    /// asked before its first is made, so that what is then mated has
    /// something that stays put to go to. Whoever would have it free
    /// deletes the anchor. Returns the anchor, where it made one, and its
    /// ends, for a settling before the next build has found them.
    @discardableResult
    public mutating func anchorFirst(in scope: UUID?) -> (feature: Feature, ends: MateEnds)? {
        let partOf = self.partOf
        guard !features.contains(where: { $0.isMate && partOf[$0.id] == scope }) else { return nil }
        guard let first = things.things(in: scope).first else { return nil }
        return anchor(first, in: scope)
    }

    /// Anchors `thing`, which is directly in `scope`.
    @discardableResult
    public mutating func anchor(_ thing: Thing, in scope: UUID?) -> (feature: Feature, ends: MateEnds) {
        let feature = add(.mate(.anchored(thing.id)), named: Feature.Mate.Kind.anchored.title)
        features[features.count - 1].container = scope
        return (feature, MateEnds(held: thing, target: nil, own: .point(.zero), onto: .point(.zero), size: 0))
    }

    /// Every thing that goes where `thing` goes because it is held to it,
    /// or to something that is, and so on.
    public func followers(of thing: Thing, with geometry: MateGeometry) -> Set<Thing> {
        var found = Set<Thing>()
        var frontier = [thing]
        // A body begun on a face of it goes with it too.
        let live = Set(features.lazy.filter { ($0.isMate || $0.isSketch) && !$0.isSuppressed }.map(\.id))
        while let next = frontier.popLast() {
            for (id, ends) in geometry where live.contains(id) && ends.target == next && ends.held != thing {
                if found.insert(ends.held).inserted { frontier.append(ends.held) }
            }
        }
        return found
    }
}

// MARK: Built and settled

/// A document built with its held things where their mates put them.
public struct SettledBuild: Sendable {
    /// The document, with what the mates moved where they moved it, and
    /// which way round a mate goes written where it was left open.
    public var contents: DocumentContents
    /// `contents` as built.
    public var evaluation: Evaluation
    /// The things the mates moved from where the document had them.
    public var moved: Set<Thing>
    /// False where every build moved what the one before put right, and
    /// it was given up on (`DocumentContents.unsettledMates`): `contents`
    /// is then as it was last built.
    public var isSettled: Bool
}

extension DocumentContents {
    /// How many builds running may each move what the one before put
    /// right before a history that never settles is given up on.
    public static let settleRounds = 4
    /// What is said of a history that never settles.
    public static let unsettledMates = "The mates do not settle: something they place is built from where it stands."
}

extension Evaluator {
    /// Builds `document` with every held thing where its mates put it, as
    /// a window comes to show it: built, the held things moved to where
    /// the mates as that build found them have them (`settling`), and
    /// built again, until nothing moves. A document's text says where a
    /// held thing starts, which need only be near; this is where it is.
    /// What has no window builds through here, so that what it draws,
    /// measures and exports is what a window shows.
    ///
    /// Studies solved in the build are solved once where there are mates,
    /// of the model as it comes to rest, and not of each place the things
    /// were on the way.
    public func evaluate(
        settling document: DocumentContents, fileName: String = "", solving: StudySolving = .inBuild
    ) -> SettledBuild {
        var contents = document
        let waits = solving == .inBuild && contents.features.contains(where: \.isStudyHead)
            && contents.features.contains(where: \.isMate)
        let onTheWay = waits ? StudySolving.apart : solving
        var evaluation = evaluate(contents, fileName: fileName, solving: onTheWay)
        var moved = Set<Thing>()
        var isSettled = true
        var rounds = 0
        while !evaluation.mates.isEmpty {
            let settled = contents.settling(with: evaluation.mates)
            guard settled.changed else { break }
            guard rounds < DocumentContents.settleRounds else {
                isSettled = false
                break
            }
            rounds += 1
            contents = settled.contents
            moved.formUnion(settled.moved)
            evaluation = evaluate(contents, fileName: fileName, solving: onTheWay)
        }
        if waits { evaluation = evaluate(contents, fileName: fileName, solving: solving) }
        return SettledBuild(contents: contents, evaluation: evaluation, moved: moved, isSettled: isSettled)
    }
}

extension PlacementCondition {
    /// The point of the thing it is about, where it is about one.
    var ownPoint: SIMD3<Double>? {
        switch self {
        case .direction, .directionAcross, .directionAtAngle: nil
        case let .pointOnPlane(own, _, _), let .pointOnLine(own, _, _), let .pointOnPoint(own, _): own
        case let .planeOnPoint(own, _, _): own
        case let .pointFromPoint(own, _, _), let .pointBesideLine(own, _, _, _): own
        }
    }
}

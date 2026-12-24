// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// Reference geometry: planes, axes and points that are in the history but
// make no solid, for sketches to lie on and features to turn about. What a
// datum is through or along is not chosen: it is read off what its
// references are, as docs/design/datums.md sets out.

extension Feature {
    public struct Datum: Codable, Hashable, Sendable {
        public enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
            case plane, axis, point

            public var id: String { rawValue }
            public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        }

        /// The part's origin planes, axes and point.
        public enum Origin: String, Codable, CaseIterable, Sendable {
            case xy = "XY", xz = "XZ", yz = "YZ", x = "X", y = "Y", z = "Z", origin = "ORIGIN"

            public var title: String { self == .origin ? "Origin" : rawValue + (rawValue.count == 2 ? " Plane" : " Axis") }

            var primitive: DatumPrimitive {
                switch self {
                case .xy: .plane(origin: .zero, normal: SIMD3(0, 0, 1))
                case .xz: .plane(origin: .zero, normal: SIMD3(0, -1, 0))
                case .yz: .plane(origin: .zero, normal: SIMD3(1, 0, 0))
                case .x: .line(origin: .zero, direction: SIMD3(1, 0, 0), ends: nil)
                case .y: .line(origin: .zero, direction: SIMD3(0, 1, 0), ends: nil)
                case .z: .line(origin: .zero, direction: SIMD3(0, 0, 1), ends: nil)
                case .origin: .point(.zero)
                }
            }
        }

        /// Something of the model, or another datum, that a datum is made
        /// from: each said by names, as everything that refers to the model
        /// is, so that it means the same after an edit upstream.
        public enum Reference: Codable, Hashable, Sendable {
            case face(FaceReference)
            case edge(EdgeReference)
            case vertex(VertexReference)
            case datum(UUID)
            case origin(Origin)

            /// The feature whose solid it is looked for on, by name.
            public var source: String? {
                switch self {
                case let .face(face): face.source
                case let .edge(edge): edge.a.source
                case let .vertex(vertex): vertex.faces.first?.source
                case .datum, .origin: nil
                }
            }
        }

        /// How it is made from its references.
        public enum Method: String, Codable, CaseIterable, Sendable {
            // Planes
            case offset, angle, threePoints, normal, midplane, tangent, lineAndPoint, parallel
            // Axes
            case twoPoints, edge, circleAxis, cylinderAxis, intersection, normalAxis
            // Points
            case vertex, midpoint, center, crossing, nearest, projection

            public var title: String {
                switch self {
                case .offset: "Offset"
                case .angle: "At an Angle"
                case .threePoints: "Through Three Points"
                case .normal: "Normal to Curve"
                case .midplane: "Midplane"
                case .tangent: "Tangent to Cylinder"
                case .lineAndPoint: "Through Line and Point"
                case .parallel: "Parallel Through Point"
                case .twoPoints: "Through Two Points"
                case .edge: "Along Edge"
                case .circleAxis: "Axis of Circle"
                case .cylinderAxis: "Axis of Cylinder"
                case .intersection: "Intersection of Planes"
                case .normalAxis: "Normal to Plane"
                case .vertex: "Vertex"
                case .midpoint: "Midpoint"
                case .center: "Center"
                case .crossing: "Edge and Plane"
                case .nearest: "Nearest Between Lines"
                case .projection: "Projected Point"
                }
            }

            /// Whether its offset means anything.
            public var takesOffset: Bool {
                switch self {
                case .offset, .threePoints, .normal, .midplane, .lineAndPoint, .parallel, .angle, .tangent: true
                default: false
                }
            }

            public var takesAngle: Bool { self == .angle || self == .tangent }
        }

        public var kind: Kind
        public var references: [Reference]
        /// Planes: how far it is moved along its normal once placed.
        public var offset = 0.0
        /// Degrees: about the line of a plane at an angle, or round the
        /// cylinder of a tangent one.
        public var angle = 0.0
        /// A plane's normal, or an axis, turned round.
        public var isFlipped = false
        /// How it is made, where its references allow more than one way and
        /// the first is not wanted; nil for the first.
        public var method: Method?
        /// How large a plane is drawn, or how long an axis, from its
        /// center; nil for as large as what it refers to.
        public var size: Double?
        /// Where it was found the last time the history was built. Not
        /// saved: it is worked out again from the references every time.
        public var found: DatumGeometry?

        public init(kind: Kind, references: [Reference]) {
            self.kind = kind
            self.references = references
        }

        private enum CodingKeys: String, CodingKey { case kind, references, offset, angle, isFlipped, method, size }

        /// The datums it is made from.
        public var datums: [UUID] {
            references.compactMap { if case let .datum(id) = $0 { id } else { nil } }
        }
    }

    /// A sketch's plane on a datum plane: the datum, and where the sketch
    /// is in the datum's frame.
    public struct DatumAttachment: Codable, Hashable, Sendable {
        public var datum: UUID
        public var placement = Placement.identity
        /// Whether it is on the other side of the plane, as a sketch on a
        /// face can be (`Feature.Sketch.Attachment.isFlipped`).
        public var isFlipped = false

        public init(datum: UUID, offset: Double = 0) {
            self.datum = datum
            placement.position.z = offset
        }

        public var offset: Double {
            get { placement.position.z }
            set { placement.position.z = newValue }
        }
    }

    public var isDatum: Bool {
        if case .datum = kind { true } else { false }
    }

    public var datum: Datum? {
        if case let .datum(datum) = kind { datum } else { nil }
    }

    /// The datums it uses: those a datum is made from, a sketch lies on, or
    /// a feature takes its plane, axis or direction from. They are among
    /// its inputs, and are not used up by it.
    public var datumInputs: [UUID] {
        switch kind {
        case let .datum(datum): datum.datums
        case let .sketch(sketch): sketch.datum.map { [$0.datum] } ?? []
        case let .extrude(extrude):
            [extrude.directionDatum, extrude.startDatum, extrude.endDatum, extrude.behindDatum].compactMap { $0 }
        case let .revolve(revolve): revolve.axis.datum.map { [$0] } ?? []
        case let .helix(helix): helix.axis.datum.map { [$0] } ?? []
        case let .mirror(mirror): mirror.planeDatum.map { [$0] } ?? []
        case let .mirrored(mirrored): mirrored.planeDatum.map { [$0] } ?? []
        case let .linearPattern(pattern): [pattern.first.directionDatum, pattern.second?.directionDatum].compactMap { $0 }
        case let .polarPattern(pattern): pattern.axisDatum.map { [$0] } ?? []
        // A mate to a datum is to wherever the datum is.
        case let .mate(mate): mate.datums
        default: []
        }
    }

    /// Puts its datum inputs through `map`, or lets go of those `map`
    /// gives nil for: what it took from them it keeps as the numbers it
    /// was last given (see `letGoOfDatums`).
    mutating func mapDatumInputs(_ map: (UUID) -> UUID?) {
        switch kind {
        case var .datum(datum):
            datum.references = datum.references.compactMap { reference in
                guard case let .datum(id) = reference else { return reference }
                return map(id).map(Datum.Reference.datum)
            }
            kind = .datum(datum)
        case var .sketch(sketch):
            if let on = sketch.datum {
                if let id = map(on.datum) { sketch.datum?.datum = id } else { sketch.datum = nil }
            }
            kind = .sketch(sketch)
        case var .extrude(extrude):
            extrude.directionDatum = extrude.directionDatum.flatMap(map)
            extrude.startDatum = extrude.startDatum.flatMap(map)
            extrude.endDatum = extrude.endDatum.flatMap(map)
            extrude.behindDatum = extrude.behindDatum.flatMap(map)
            kind = .extrude(extrude)
        case var .revolve(revolve):
            if let id = revolve.axis.datum { revolve.axis = map(id).map { .datum($0) } ?? .sketchY }
            kind = .revolve(revolve)
        case var .helix(helix):
            if let id = helix.axis.datum { helix.axis = map(id).map { .datum($0) } ?? .sketchY }
            kind = .helix(helix)
        case var .mirror(mirror):
            mirror.planeDatum = mirror.planeDatum.flatMap(map)
            kind = .mirror(mirror)
        case var .mirrored(mirrored):
            mirrored.planeDatum = mirrored.planeDatum.flatMap(map)
            kind = .mirrored(mirrored)
        case var .linearPattern(pattern):
            pattern.first.directionDatum = pattern.first.directionDatum.flatMap(map)
            if var second = pattern.second {
                second.directionDatum = second.directionDatum.flatMap(map)
                pattern.second = second
            }
            kind = .linearPattern(pattern)
        case var .polarPattern(pattern):
            pattern.axisDatum = pattern.axisDatum.flatMap(map)
            kind = .polarPattern(pattern)
        case var .mate(mate):
            // One whose datum has gone keeps its name for it, and is lost:
            // a mate is nothing without both its ends.
            for end in [\Feature.Mate.held, \Feature.Mate.target] {
                if case let .datum(id) = mate[keyPath: end].what, let to = map(id) { mate[keyPath: end].what = .datum(to) }
            }
            kind = .mate(mate)
        default:
            break
        }
    }

    /// What it takes from the datums `found` has resolved, written into its
    /// own numbers: a sketch's plane, a mirror's plane, an axis. A datum it
    /// names that is not in `found` throws, naming it by `label`.
    func takingDatums(_ found: [UUID: DatumGeometry], label: (UUID) -> String) throws -> Feature {
        func geometry(_ id: UUID, _ kinds: Set<Datum.Kind>, as what: String) throws -> DatumGeometry {
            guard let geometry = found[id] else { throw KernelError("\(label(id)) did not build.") }
            guard kinds.contains(geometry.kind) else { throw KernelError("\(label(id)) is not \(what).") }
            return geometry
        }
        var copy = self
        switch kind {
        case var .sketch(sketch):
            guard let on = sketch.datum else { return self }
            sketch.plane = try geometry(on.datum, [.plane], as: "a plane").frame.then(on.within)
            copy.kind = .sketch(sketch)
        case var .extrude(extrude):
            guard extrude.directionDatum != nil || extrude.startDatum != nil || extrude.endDatum != nil
                || extrude.behindDatum != nil
            else { return self }
            if let id = extrude.directionDatum {
                extrude.direction = try geometry(id, [.axis, .plane], as: "an axis or a plane").direction
            }
            if let id = extrude.startDatum {
                let plane = try geometry(id, [.plane], as: "a plane")
                extrude.startPlane = Extrude.StartPlane(origin: plane.frame.position, normal: plane.direction)
            }
            if let id = extrude.endDatum {
                let plane = try geometry(id, [.plane], as: "a plane")
                extrude.endPlane = Extrude.StartPlane(origin: plane.frame.position, normal: plane.direction)
            }
            if let id = extrude.behindDatum {
                let plane = try geometry(id, [.plane], as: "a plane")
                extrude.behindPlane = Extrude.StartPlane(origin: plane.frame.position, normal: plane.direction)
            }
            copy.kind = .extrude(extrude)
        case var .revolve(revolve):
            guard let id = revolve.axis.datum else { return self }
            let axis = try geometry(id, [.axis], as: "an axis")
            revolve.axis = .line(origin: axis.frame.position, direction: axis.direction)
            copy.kind = .revolve(revolve)
        case var .helix(helix):
            guard let id = helix.axis.datum else { return self }
            let axis = try geometry(id, [.axis], as: "an axis")
            helix.axis = .line(origin: axis.frame.position, direction: axis.direction)
            copy.kind = .helix(helix)
        case var .mirror(mirror):
            guard let id = mirror.planeDatum else { return self }
            let plane = try geometry(id, [.plane], as: "a plane")
            (mirror.origin, mirror.normal) = (plane.frame.position, plane.direction)
            copy.kind = .mirror(mirror)
        case var .mirrored(mirrored):
            guard let id = mirrored.planeDatum else { return self }
            let plane = try geometry(id, [.plane], as: "a plane")
            (mirrored.origin, mirrored.normal) = (plane.frame.position, plane.direction)
            copy.kind = .mirrored(mirrored)
        case var .linearPattern(pattern):
            if let id = pattern.first.directionDatum {
                pattern.first.direction = try geometry(id, [.axis, .plane], as: "an axis or a plane").direction
            }
            if let id = pattern.second?.directionDatum {
                pattern.second?.direction = try geometry(id, [.axis, .plane], as: "an axis or a plane").direction
            }
            copy.kind = .linearPattern(pattern)
        case var .polarPattern(pattern):
            guard let id = pattern.axisDatum else { return self }
            let axis = try geometry(id, [.axis], as: "an axis")
            pattern.take(AxisLine(origin: axis.frame.position, direction: axis.direction))
            copy.kind = .polarPattern(pattern)
        default:
            return self
        }
        return copy
    }
}

extension Feature.Revolve.Axis {
    /// The datum axis it is, when it is one.
    public var datum: UUID? {
        if case let .datum(id) = self { id } else { nil }
    }
}

/// Where a datum is: a plane, an axis or a point, in its part's
/// coordinates, with how it is drawn.
public struct DatumGeometry: Codable, Hashable, Sendable {
    public var kind: Feature.Datum.Kind
    /// A plane's frame, its Z the normal and its X and Y as a sketch on it
    /// has them; an axis's, at a point of it, its Z along it; a point's,
    /// at it.
    public var frame: Placement
    /// What it is drawn about: a plane's square and an axis's line are
    /// centered here.
    public var center: SIMD3<Double>
    /// Half the side of a plane's square, half an axis's length, a point's
    /// mark.
    public var extent: Double

    public init(kind: Feature.Datum.Kind, frame: Placement, center: SIMD3<Double>, extent: Double) {
        self.kind = kind
        self.frame = frame
        self.center = center
        self.extent = extent
    }

    /// A plane's normal, or the way an axis runs.
    public var direction: SIMD3<Double> { frame.zAxis }

    /// The same, `placement` applied: brought into another part's coordinates.
    public func placed(by placement: Placement) -> DatumGeometry {
        DatumGeometry(kind: kind, frame: placement.then(frame), center: placement.place(center), extent: extent)
    }
}

/// What a reference comes to once it is found: the shape a datum is made from.
public enum DatumPrimitive: Hashable, Sendable {
    case plane(origin: SIMD3<Double>, normal: SIMD3<Double>)
    /// A straight line, with its ends where it has them (an edge, two points).
    case line(origin: SIMD3<Double>, direction: SIMD3<Double>, ends: [SIMD3<Double>]?)
    case circle(center: SIMD3<Double>, axis: SIMD3<Double>, radius: Double, start: SIMD3<Double>, end: SIMD3<Double>)
    /// A round face: its axis, its radius, and how far along the axis it
    /// runs from `origin`, where that is known.
    case cylinder(origin: SIMD3<Double>, axis: SIMD3<Double>, radius: Double, span: ClosedRange<Double>?)
    case curve([SIMD3<Double>])
    case point(SIMD3<Double>)

    enum Category: Int, Comparable {
        case plane, line, circle, cylinder, curve, point
        static func < (a: Category, b: Category) -> Bool { a.rawValue < b.rawValue }
    }

    var category: Category {
        switch self {
        case .plane: .plane
        case .line: .line
        case .circle: .circle
        case .cylinder: .cylinder
        case .curve: .curve
        case .point: .point
        }
    }

    /// The same in another part's coordinates.
    func placed(by placement: Placement) -> DatumPrimitive {
        let turn = placement.rotation
        switch self {
        case let .plane(origin, normal): return .plane(origin: placement.place(origin), normal: turn.act(normal))
        case let .line(origin, direction, ends):
            return .line(origin: placement.place(origin), direction: turn.act(direction), ends: ends?.map(placement.place))
        case let .circle(center, axis, radius, start, end):
            return .circle(
                center: placement.place(center), axis: turn.act(axis), radius: radius,
                start: placement.place(start), end: placement.place(end)
            )
        case let .cylinder(origin, axis, radius, span):
            return .cylinder(origin: placement.place(origin), axis: turn.act(axis), radius: radius, span: span)
        case let .curve(points): return .curve(points.map(placement.place))
        case let .point(point): return .point(placement.place(point))
        }
    }

    /// The datum's geometry, as a datum of another made from it sees it.
    init(_ geometry: DatumGeometry) {
        switch geometry.kind {
        case .plane: self = .plane(origin: geometry.center, normal: geometry.direction)
        case .axis:
            let ends = [geometry.center - geometry.direction * geometry.extent, geometry.center + geometry.direction * geometry.extent]
            self = .line(origin: geometry.center, direction: geometry.direction, ends: ends)
        case .point: self = .point(geometry.frame.position)
        }
    }

    /// From an edge as the kernel describes it.
    init(_ curve: Kernel.EdgeCurve) {
        switch curve {
        case let .line(start, end):
            self = .line(origin: start, direction: simd_normalize(end - start), ends: [start, end])
        case let .circle(center, axis, radius, start, end):
            self = .circle(center: center, axis: simd_normalize(axis), radius: radius, start: start, end: end)
        case let .other(points):
            self = .curve(points)
        }
    }

    /// Points along it, for walking an edge: a circle's every few degrees.
    var polyline: [SIMD3<Double>] {
        switch self {
        case let .line(origin, direction, ends): return ends ?? [origin - direction * 1e6, origin + direction * 1e6]
        case let .circle(center, axis, radius, start, end):
            let sweep = DatumPrimitive.sweep(center: center, axis: axis, start: start, end: end)
            let from = simd_normalize(start - center)
            let steps = max(8, Int(sweep / (.pi / 36)))
            return (0...steps).map { step in
                center + simd_quatd(angle: sweep * Double(step) / Double(steps), axis: axis).act(from) * radius
            }
        case let .curve(points): return points
        default: return []
        }
    }

    /// How far a circle turns from `start` to `end`, counter-clockwise
    /// about `axis`: a whole turn where they are the same.
    static func sweep(center: SIMD3<Double>, axis: SIMD3<Double>, start: SIMD3<Double>, end: SIMD3<Double>) -> Double {
        let a = simd_normalize(start - center), b = simd_normalize(end - center)
        if simd_distance(start, end) < 1e-9 { return 2 * .pi }
        var angle = atan2(simd_dot(simd_cross(a, b), axis), simd_dot(a, b))
        if angle <= 0 { angle += 2 * .pi }
        return angle
    }
}

extension Feature.Datum {
    /// The ways a datum of `kind` can be made from references that are
    /// `primitives`, the first of them the one it is made by unless it
    /// says otherwise. None where they make no such datum.
    public static func methods(_ kind: Kind, for primitives: [DatumPrimitive]) -> [Method] {
        let has = primitives.map(\.category).sorted()
        typealias C = DatumPrimitive.Category
        let curve: Set<C> = [.line, .circle, .curve]
        switch kind {
        case .plane:
            switch has {
            case [.plane]: return [.offset]
            case [.line]: return [.angle, .normal]
            case [.circle]: return [.normal, .offset]
            case [.curve]: return [.normal]
            case [.cylinder]: return [.tangent]
            case [.plane, .line]: return [.angle]
            case [.point, .point, .point]: return [.threePoints]
            case [.line, .point]: return [.lineAndPoint, .normal]
            case [.circle, .point], [.curve, .point]: return [.normal]
            case [.plane, .plane]: return [.midplane]
            case [.cylinder, .point]: return [.tangent]
            case [.plane, .point]: return [.parallel]
            default: return []
            }
        case .axis:
            switch has {
            case [.point, .point]: return [.twoPoints]
            case [.line]: return [.edge]
            case [.circle]: return [.circleAxis]
            case [.cylinder]: return [.cylinderAxis]
            case [.plane, .plane]: return [.intersection]
            case [.plane, .point]: return [.normalAxis]
            default: return []
            }
        case .point:
            switch has {
            case [.point]: return [.vertex]
            case [.line], [.curve]: return [.midpoint]
            case [.circle]: return [.center, .midpoint]
            case [.cylinder]: return [.center]
            case [.line, .line]: return [.nearest]
            case [.plane, .point], [.line, .point]: return [.projection]
            default:
                if has.count == 2, has[0] == .plane, curve.contains(has[1]) { return [.crossing] }
                return []
            }
        }
    }

    /// The method it is made by from `primitives`: the one it says, where
    /// that is one of the ways they allow, or else the first of them.
    public func method(for primitives: [DatumPrimitive]) -> Method? {
        let allowed = Self.methods(kind, for: primitives)
        if let method, allowed.contains(method) { return method }
        return allowed.first
    }

    /// What its references not being enough for any datum of its kind is
    /// said as.
    static func noMethod(_ kind: Kind, _ primitives: [DatumPrimitive]) -> String {
        let named = primitives.map { primitive -> String in
            switch primitive.category {
            case .plane: "a plane"
            case .line: "a straight edge"
            case .circle: "a round edge"
            case .cylinder: "a round face"
            case .curve: "a curved edge"
            case .point: "a point"
            }
        }
        let list = named.isEmpty ? "nothing" : named.joined(separator: ", ")
        switch kind {
        case .plane:
            return "A plane cannot be made from \(list). Pick a face or plane, a face and an edge, three points, an edge and a point, two planes, or a round face."
        case .axis:
            return "An axis cannot be made from \(list). Pick an edge, a round face, two points, two planes, or a plane and a point."
        case .point:
            return "A point cannot be made from \(list). Pick a corner, an edge, a round face, an edge and a plane, or two edges."
        }
    }

    /// Where it is, made from `primitives` (its references found, in its
    /// part's coordinates). `scale` is about how large what it refers to
    /// is, which it is drawn as large as unless it has a size.
    public func geometry(from primitives: [DatumPrimitive], scale: Double) throws -> DatumGeometry {
        guard let method = method(for: primitives) else { throw KernelError(Self.noMethod(kind, primitives)) }
        let scale = scale > 1e-9 ? scale : 50
        func first<T>(_ pick: (DatumPrimitive) -> T?) -> T? { primitives.lazy.compactMap(pick).first }
        func all<T>(_ pick: (DatumPrimitive) -> T?) -> [T] { primitives.compactMap(pick) }
        let planes = all { if case let .plane(o, n) = $0 { (o, simd_normalize(n)) } else { nil } }
        let points = all { if case let .point(p) = $0 { p } else { nil } }
        let lines = all { if case let .line(o, d, e) = $0 { (o, simd_normalize(d), e) } else { nil } }

        switch kind {
        case .plane:
            var normal: SIMD3<Double>
            var center: SIMD3<Double>
            var extent = scale * 0.6
            switch method {
            case .offset:
                if let (o, n) = planes.first {
                    (center, normal) = (o, n)
                } else if case let .circle(c, axis, radius, _, _)? = primitives.first {
                    (center, normal, extent) = (c, simd_normalize(axis), radius * 1.4)
                } else {
                    throw KernelError(Self.noMethod(kind, primitives))
                }
            case .parallel:
                (normal, center) = (planes[0].1, points[0])
            case .angle:
                let (o, d, ends) = lines[0]
                var base: SIMD3<Double>
                if let (_, n) = planes.first {
                    base = n - simd_dot(n, d) * d
                    guard simd_length(base) > 1e-9 else {
                        throw KernelError("The edge is square to the plane, so no angle from the plane turns about it.")
                    }
                } else {
                    // The axis of the part it is most square to, made square to it.
                    let axes = [SIMD3<Double>(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)]
                    let least = axes.min { abs(simd_dot($0, d)) < abs(simd_dot($1, d)) } ?? SIMD3(1, 0, 0)
                    base = least - simd_dot(least, d) * d
                }
                base = simd_normalize(base)
                normal = simd_quatd(angle: angle * .pi / 180, axis: d).act(base)
                center = ends.map { ($0[0] + $0[1]) / 2 } ?? o
                if let ends { extent = max(extent, simd_distance(ends[0], ends[1]) * 0.6) }
            case .threePoints:
                let (a, b, c) = (points[0], points[1], points[2])
                let cross = simd_cross(b - a, c - a)
                guard simd_length(cross) > 1e-9 * max(1, simd_length(b - a) * simd_length(c - a)) else {
                    throw KernelError("The three points are in a line, so no one plane goes through them.")
                }
                normal = simd_normalize(cross)
                center = (a + b + c) / 3
                extent = max([simd_distance(a, center), simd_distance(b, center), simd_distance(c, center)].max() ?? 0, 1) * 1.3
            case .normal:
                let curve = primitives.first { [.line, .circle, .curve].contains($0.category) }!
                (center, normal) = try Self.tangent(of: curve, near: points.first)
            case .midplane:
                let (o1, n1) = planes[0], (o2, n2) = planes[1]
                let c = simd_dot(n1, n2)
                if abs(c) > 1 - 1e-9 {
                    normal = n1
                    center = (o1 + o2) / 2
                } else {
                    // Bisecting them where they meet: square to the one
                    // facing away from the other.
                    normal = simd_normalize(n1 - n2)
                    let line = try Self.meeting(o1, n1, o2, n2)
                    let mid = (o1 + o2) / 2
                    center = line.origin + simd_dot(mid - line.origin, line.direction) * line.direction
                }
            case .tangent:
                guard case let .cylinder(o, axis, radius, span)? = primitives.first(where: { $0.category == .cylinder }) else {
                    throw KernelError(Self.noMethod(kind, primitives))
                }
                let d = simd_normalize(axis)
                var radial: SIMD3<Double>
                if let p = points.first {
                    radial = (p - o) - simd_dot(p - o, d) * d
                    guard simd_length(radial) > 1e-9 else { throw KernelError("The point is on the cylinder's axis.") }
                    radial = simd_normalize(radial)
                } else {
                    radial = simd_quatd(angle: angle * .pi / 180, axis: d).act(Placement.sketchPlane(through: o, normal: d).xAxis)
                }
                normal = radial
                let middle = span.map { ($0.lowerBound + $0.upperBound) / 2 } ?? 0
                center = o + d * middle + radial * radius
                if let span { extent = max(radius, (span.upperBound - span.lowerBound) * 0.6) }
            case .lineAndPoint:
                let (o, d, ends) = lines[0]
                let p = points[0]
                let cross = simd_cross(d, p - o)
                guard simd_length(cross) > 1e-9 else { throw KernelError("The point is on the line, so no one plane goes through both.") }
                normal = simd_normalize(cross)
                center = ((ends.map { ($0[0] + $0[1]) / 2 } ?? o) + p) / 2
            default:
                throw KernelError(Self.noMethod(kind, primitives))
            }
            if isFlipped { normal = -normal }
            if method.takesOffset { center += normal * offset }
            let frame = Placement.sketchPlane(through: center, normal: normal)
            return DatumGeometry(kind: .plane, frame: frame, center: center, extent: size ?? extent)

        case .axis:
            var origin: SIMD3<Double>
            var direction: SIMD3<Double>
            var extent = scale * 0.6
            switch method {
            case .twoPoints:
                let (a, b) = (points[0], points[1])
                guard simd_distance(a, b) > 1e-9 else { throw KernelError("The two points are in one place.") }
                origin = (a + b) / 2
                direction = simd_normalize(b - a)
                extent = simd_distance(a, b) * 0.6
            case .edge:
                let (o, d, ends) = lines[0]
                origin = ends.map { ($0[0] + $0[1]) / 2 } ?? o
                direction = d
                if let ends { extent = simd_distance(ends[0], ends[1]) * 0.6 }
            case .circleAxis:
                guard case let .circle(c, axis, radius, _, _)? = primitives.first else { throw KernelError(Self.noMethod(kind, primitives)) }
                (origin, direction, extent) = (c, simd_normalize(axis), radius * 1.5)
            case .cylinderAxis:
                guard case let .cylinder(o, axis, radius, span)? = primitives.first else { throw KernelError(Self.noMethod(kind, primitives)) }
                direction = simd_normalize(axis)
                if let span {
                    origin = o + direction * (span.lowerBound + span.upperBound) / 2
                    extent = max(radius, (span.upperBound - span.lowerBound) * 0.6)
                } else {
                    origin = o
                    extent = radius * 2
                }
            case .intersection:
                let line = try Self.meeting(planes[0].0, planes[0].1, planes[1].0, planes[1].1)
                direction = line.direction
                let mid = (planes[0].0 + planes[1].0) / 2
                origin = line.origin + simd_dot(mid - line.origin, direction) * direction
            case .normalAxis:
                (origin, direction) = (points[0], planes[0].1)
            default:
                throw KernelError(Self.noMethod(kind, primitives))
            }
            if isFlipped { direction = -direction }
            var frame = Placement.sketchPlane(through: origin, normal: direction)
            frame.position = origin
            return DatumGeometry(kind: .axis, frame: frame, center: origin, extent: size ?? extent)

        case .point:
            var point: SIMD3<Double>
            switch method {
            case .vertex:
                point = points[0]
            case .midpoint:
                switch primitives[0] {
                case let .line(o, _, ends):
                    point = ends.map { ($0[0] + $0[1]) / 2 } ?? o
                case let .circle(c, axis, radius, start, end):
                    let sweep = DatumPrimitive.sweep(center: c, axis: axis, start: start, end: end)
                    point = c + simd_quatd(angle: sweep / 2, axis: simd_normalize(axis)).act(simd_normalize(start - c)) * radius
                default:
                    point = Self.halfway(primitives[0].polyline)
                }
            case .center:
                switch primitives[0] {
                case let .circle(c, _, _, _, _): point = c
                case let .cylinder(o, axis, _, span):
                    point = o + simd_normalize(axis) * (span.map { ($0.lowerBound + $0.upperBound) / 2 } ?? 0)
                default: throw KernelError(Self.noMethod(kind, primitives))
                }
            case .crossing:
                let (o, n) = planes[0]
                let edge = primitives.first { [.line, .circle, .curve].contains($0.category) }!
                if case let .line(lo, d, nil) = edge {
                    let along = simd_dot(n, d)
                    guard abs(along) > 1e-12 else { throw KernelError("The line runs along the plane and never meets it.") }
                    point = lo + d * (simd_dot(n, o - lo) / along)
                } else {
                    let path = edge.polyline
                    var met: SIMD3<Double>?
                    for (a, b) in zip(path, path.dropFirst()) {
                        let (sa, sb) = (simd_dot(a - o, n), simd_dot(b - o, n))
                        if abs(sa) < 1e-12 { met = a; break }
                        if sa * sb < 0 { met = a + (b - a) * (sa / (sa - sb)); break }
                    }
                    if met == nil, let last = path.last, abs(simd_dot(last - o, n)) < 1e-9 { met = last }
                    guard let met else { throw KernelError("The edge does not meet the plane.") }
                    point = met
                }
            case .nearest:
                let (o1, d1, _) = lines[0], (o2, d2, _) = lines[1]
                let w = o1 - o2
                let b = simd_dot(d1, d2), d = simd_dot(d1, w), e = simd_dot(d2, w)
                let denominator = 1 - b * b
                guard denominator > 1e-12 else { throw KernelError("The lines are parallel, so no one point is nearest both.") }
                let s = (b * e - d) / denominator, t = (e - b * d) / denominator
                point = ((o1 + d1 * s) + (o2 + d2 * t)) / 2
            case .projection:
                let p = points[0]
                if let (o, n) = planes.first {
                    point = p - simd_dot(p - o, n) * n
                } else {
                    let (o, d, _) = lines[0]
                    point = o + simd_dot(p - o, d) * d
                }
            default:
                throw KernelError(Self.noMethod(kind, primitives))
            }
            return DatumGeometry(kind: .point, frame: Placement(position: point), center: point, extent: size ?? scale * 0.015)
        }
    }

    /// The line two planes meet along.
    static func meeting(
        _ o1: SIMD3<Double>, _ n1: SIMD3<Double>, _ o2: SIMD3<Double>, _ n2: SIMD3<Double>
    ) throws -> (origin: SIMD3<Double>, direction: SIMD3<Double>) {
        let cross = simd_cross(n1, n2)
        guard simd_length(cross) > 1e-9 else { throw KernelError("The planes are parallel and never meet.") }
        let c = simd_dot(n1, n2), h1 = simd_dot(n1, o1), h2 = simd_dot(n2, o2)
        let origin = ((h1 - h2 * c) * n1 + (h2 - h1 * c) * n2) / (1 - c * c)
        return (origin, simd_normalize(cross))
    }

    /// A point of `curve` and the way it runs there: at the point of it
    /// nearest `near`, or else at the middle of a straight edge and the
    /// start of any other.
    static func tangent(of curve: DatumPrimitive, near: SIMD3<Double>?) throws -> (at: SIMD3<Double>, direction: SIMD3<Double>) {
        switch curve {
        case let .line(o, d, ends):
            let d = simd_normalize(d)
            guard let near else { return (ends.map { ($0[0] + $0[1]) / 2 } ?? o, d) }
            return (o + simd_dot(near - o, d) * d, d)
        case let .circle(c, axis, radius, start, _):
            let axis = simd_normalize(axis)
            var radial = simd_normalize(start - c)
            if let near {
                let off = (near - c) - simd_dot(near - c, axis) * axis
                guard simd_length(off) > 1e-9 else { throw KernelError("The point is on the circle's axis, as near every point of it.") }
                radial = simd_normalize(off)
            }
            return (c + radial * radius, simd_normalize(simd_cross(axis, radial)))
        case let .curve(points):
            guard points.count >= 2 else { throw KernelError("The edge has no length.") }
            var index = 0
            if let near {
                index = points.indices.min { simd_distance(points[$0], near) < simd_distance(points[$1], near) } ?? 0
            }
            let a = points[max(index - 1, 0)], b = points[min(index + 1, points.count - 1)]
            return (points[index], simd_normalize(b - a))
        default:
            throw KernelError("A plane normal to a curve needs an edge.")
        }
    }

    /// The point halfway along a path, by length.
    static func halfway(_ path: [SIMD3<Double>]) -> SIMD3<Double> {
        guard path.count > 1 else { return path.first ?? .zero }
        let lengths = zip(path, path.dropFirst()).map { simd_distance($0, $1) }
        var left = lengths.reduce(0, +) / 2
        for (index, length) in lengths.enumerated() {
            if left <= length, length > 0 { return path[index] + (path[index + 1] - path[index]) * (left / length) }
            left -= length
        }
        return path[path.count - 1]
    }

    /// What it is called in the list where it has its default label: the
    /// method its references give.
    public var symbolName: Symbol {
        switch kind {
        case .plane: "square.on.square.dashed"
        case .axis: "line.diagonal"
        case .point: "smallcircle.filled.circle"
        }
    }

    /// What each reference is called where it is shown.
    public func title(of reference: Reference, label: (UUID) -> String) -> String {
        switch reference {
        case let .face(face): face.title
        case let .edge(edge): edge.title
        case let .vertex(vertex): vertex.title
        case let .datum(id): label(id)
        case let .origin(origin): origin.title
        }
    }
}

extension DocumentContents {
    /// Lets the features that use the datums `ids` go of them, ahead of
    /// the datums being deleted: a sketch stays on the plane it was last
    /// given, a mirror or an axis keeps the numbers it was last given. A
    /// datum made from one of them is taken with them, and what uses it
    /// let go of in turn. Gives every datum that goes.
    @discardableResult
    mutating func letGoOfDatums(_ ids: Set<UUID>) -> Set<UUID> {
        var going = ids.filter { feature($0)?.isDatum == true }
        guard !going.isEmpty else { return [] }
        for feature in features where feature.isDatum && feature.datumInputs.contains(where: going.contains) {
            going.insert(feature.id)
        }
        for index in features.indices where !going.contains(features[index].id) {
            features[index].mapDatumInputs { going.contains($0) ? nil : $0 }
        }
        return going
    }
}

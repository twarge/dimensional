// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalKernel
import Foundation
import simd

/// What is measured in the model: one or two picks, each a face, an edge, a
/// corner or a whole solid, and what can be said of them alone or of the
/// two together. The kernel says what each pick is and how near the two
/// come, from the exact geometry (Kernel/src/measuring.rs); the rest is
/// worked out here from that.
public struct ModelMeasurement: Equatable, Sendable {
    /// What one picked thing is, where it stands in the document.
    public enum Entity: Equatable, Sendable {
        case plane(origin: SIMD3<Double>, normal: SIMD3<Double>, area: Double, centroid: SIMD3<Double>)
        case cylinder(origin: SIMD3<Double>, axis: SIMD3<Double>, radius: Double, area: Double, centroid: SIMD3<Double>)
        case sphere(center: SIMD3<Double>, radius: Double, area: Double, centroid: SIMD3<Double>)
        /// A cone's or a torus's face, or any other surface: its axis where
        /// it has one.
        case surface(kind: String, axis: SIMD3<Double>?, origin: SIMD3<Double>?, area: Double, centroid: SIMD3<Double>)
        case line(start: SIMD3<Double>, end: SIMD3<Double>)
        case arc(center: SIMD3<Double>, axis: SIMD3<Double>, radius: Double, length: Double,
                 start: SIMD3<Double>, end: SIMD3<Double>, middle: SIMD3<Double>, isFull: Bool)
        case curve(length: Double, start: SIMD3<Double>?, end: SIMD3<Double>?, middle: SIMD3<Double>?)
        case vertex(SIMD3<Double>)
        case body(volume: Double, area: Double, center: SIMD3<Double>)

        /// The center it is measured from, center to center: a circle's, a
        /// ball's, a solid's center of mass. A cylinder's is on its axis,
        /// level with the middle of its face.
        public var center: SIMD3<Double>? {
            switch self {
            case let .arc(center, _, _, _, _, _, _, _): center
            case let .sphere(center, _, _, _): center
            case let .cylinder(origin, axis, _, _, centroid):
                origin + axis * simd_dot(centroid - origin, axis)
            case let .vertex(at): at
            case let .body(_, _, center): center
            default: nil
            }
        }

        /// The direction of a straight edge, or of the axis of a round face
        /// or edge.
        var direction: SIMD3<Double>? {
            switch self {
            case let .line(start, end):
                let d = end - start
                return simd_length(d) > 0 ? simd_normalize(d) : nil
            case let .cylinder(_, axis, _, _, _), let .arc(_, axis, _, _, _, _, _, _): return axis
            default: return nil
            }
        }

        /// A point on it, for where its label goes.
        public var anchor: SIMD3<Double> {
            switch self {
            case let .plane(_, _, _, c), let .cylinder(_, _, _, _, c), let .sphere(_, _, _, c),
                 let .surface(_, _, _, _, c): c
            case let .line(start, end): (start + end) / 2
            case let .arc(_, _, _, _, _, _, middle, _): middle
            case let .curve(_, start, _, middle): middle ?? start ?? .zero
            case let .vertex(at): at
            case let .body(_, _, center): center
            }
        }

        public var title: String {
            switch self {
            case .plane: "Flat face"
            case .cylinder: "Cylindrical face"
            case .sphere: "Spherical face"
            case let .surface(kind, _, _, _, _): kind == "other" ? "Face" : kind.capitalized + " face"
            case .line: "Straight edge"
            case let .arc(_, _, _, _, _, _, _, isFull): isFull ? "Circle" : "Arc"
            case .curve: "Edge"
            case .vertex: "Corner"
            case .body: "Solid"
            }
        }
    }

    /// One thing said of the picks: a length, an angle, an area.
    public struct Row: Equatable, Sendable, Identifiable {
        public enum Kind: Equatable, Sendable { case length, angle, area, volume, count, point, direction }
        public var title: String
        public var kind: Kind
        public var value: Double = 0
        public var vector: SIMD3<Double> = .zero
        public var id: String { title }
    }

    /// What is drawn on the canvas: a dimension line between two points
    /// and its label, or a single point marked.
    public struct Line: Equatable, Sendable {
        public var from: SIMD3<Double>
        public var to: SIMD3<Double>
        public var label: String
        /// Between two picks, rather than across one: drawn with its ends
        /// numbered and its run along each axis.
        public var isBetween = false
    }

    /// Each pick, as the list of what is in it.
    public var picks: [[Entity]]
    /// For two picks: how near they come, and the point of each where.
    public var closest: (distance: Double, a: SIMD3<Double>, b: SIMD3<Double>)?

    public static func == (lhs: ModelMeasurement, rhs: ModelMeasurement) -> Bool {
        lhs.picks == rhs.picks && lhs.closest?.distance == rhs.closest?.distance
            && lhs.closest?.a == rhs.closest?.a && lhs.closest?.b == rhs.closest?.b
    }

    public init(picks: [[Entity]], closest: (distance: Double, a: SIMD3<Double>, b: SIMD3<Double>)? = nil) {
        self.picks = picks
        self.closest = closest
    }

    /// The one entity of each pick that is only one thing: what an angle
    /// or a center distance is asked of.
    private var single: [Entity] { picks.compactMap { $0.count == 1 ? $0[0] : nil } }

    /// What is said of the picks, the most telling first.
    public var rows: [Row] {
        var rows = [Row]()
        if let closest {
            rows.append(Row(title: "Distance", kind: .length, value: closest.distance))
            let d = closest.b - closest.a
            rows.append(Row(title: "ΔX", kind: .length, value: abs(d.x)))
            rows.append(Row(title: "ΔY", kind: .length, value: abs(d.y)))
            rows.append(Row(title: "ΔZ", kind: .length, value: abs(d.z)))
            let pair = single
            if pair.count == 2 {
                rows += Self.between(pair[0], pair[1])
            }
        } else if picks.count == 1 {
            let entities = picks[0]
            if entities.count == 1 {
                rows += Self.alone(entities[0])
            } else {
                // Several of one pick: the sum of what adds up.
                let lengths = entities.compactMap(\.length)
                let areas = entities.compactMap(\.area)
                if lengths.count == entities.count {
                    rows.append(Row(title: "Total length", kind: .length, value: lengths.reduce(0, +)))
                }
                if areas.count == entities.count {
                    rows.append(Row(title: "Total area", kind: .area, value: areas.reduce(0, +)))
                }
                rows.append(Row(title: "Picked", kind: .count, value: Double(entities.count)))
            }
        }
        return rows
    }

    /// What two things are to each other, beyond how near they come.
    static func between(_ a: Entity, _ b: Entity) -> [Row] {
        var rows = [Row]()
        // Two flat faces facing the same way, or opposite ways: how far
        // apart their planes are.
        if case let .plane(oa, na, _, _) = a, case let .plane(ob, nb, _, _) = b {
            let cos = simd_dot(na, nb)
            if abs(cos) > 1 - 1e-9 {
                rows.append(Row(title: "Between planes", kind: .length, value: abs(simd_dot(ob - oa, na))))
            } else {
                rows.append(Row(title: "Angle", kind: .angle, value: Self.degrees(acos(min(max(cos, -1), 1)))))
            }
        } else if let da = a.direction, let db = b.direction {
            // Two straight edges or axes: the angle between the lines.
            let cos = abs(simd_dot(da, db))
            let angle = Self.degrees(acos(min(cos, 1)))
            rows.append(Row(title: "Angle", kind: .angle, value: angle))
            if cos > 1 - 1e-9, let pa = a.axisPoint, let pb = b.axisPoint {
                let d = pb - pa
                rows.append(Row(title: a.isRound && b.isRound ? "Axis to axis" : "Between lines",
                                kind: .length, value: simd_length(d - da * simd_dot(d, da))))
            }
        } else if let line = a.direction ?? b.direction,
                  let normal = a.normal ?? b.normal {
            // A line and a plane: the angle the line makes with the plane.
            let sin = abs(simd_dot(line, normal))
            rows.append(Row(title: "Angle to face", kind: .angle, value: Self.degrees(asin(min(sin, 1)))))
        }
        if let ca = a.center, let cb = b.center {
            let d = cb - ca
            rows.append(Row(title: "Center to center", kind: .length, value: simd_length(d)))
        }
        return rows
    }

    /// What one thing is alone.
    static func alone(_ entity: Entity) -> [Row] {
        switch entity {
        case let .plane(_, normal, area, _):
            return [Row(title: "Area", kind: .area, value: area), Row(title: "Normal", kind: .direction, vector: normal)]
        case let .cylinder(origin, axis, radius, area, centroid):
            return [
                Row(title: "Radius", kind: .length, value: radius),
                Row(title: "Diameter", kind: .length, value: radius * 2),
                Row(title: "Area", kind: .area, value: area),
                Row(title: "Axis", kind: .direction, vector: axis),
                Row(title: "Axis through", kind: .point, vector: origin + axis * simd_dot(centroid - origin, axis)),
            ]
        case let .sphere(center, radius, area, _):
            return [
                Row(title: "Radius", kind: .length, value: radius),
                Row(title: "Diameter", kind: .length, value: radius * 2),
                Row(title: "Area", kind: .area, value: area),
                Row(title: "Center", kind: .point, vector: center),
            ]
        case let .surface(_, axis, _, area, _):
            var rows = [Row(title: "Area", kind: .area, value: area)]
            if let axis { rows.append(Row(title: "Axis", kind: .direction, vector: axis)) }
            return rows
        case let .line(start, end):
            let d = end - start
            return [
                Row(title: "Length", kind: .length, value: simd_length(d)),
                Row(title: "ΔX", kind: .length, value: abs(d.x)),
                Row(title: "ΔY", kind: .length, value: abs(d.y)),
                Row(title: "ΔZ", kind: .length, value: abs(d.z)),
            ]
        case let .arc(center, axis, radius, length, _, _, _, isFull):
            var rows = [
                Row(title: "Radius", kind: .length, value: radius),
                Row(title: "Diameter", kind: .length, value: radius * 2),
            ]
            rows.append(Row(title: isFull ? "Circumference" : "Arc length", kind: .length, value: length))
            if !isFull { rows.append(Row(title: "Arc angle", kind: .angle, value: Self.degrees(length / radius))) }
            rows.append(Row(title: "Center", kind: .point, vector: center))
            rows.append(Row(title: "Axis", kind: .direction, vector: axis))
            return rows
        case let .curve(length, _, _, _):
            return [Row(title: "Length", kind: .length, value: length)]
        case let .vertex(at):
            return [Row(title: "Position", kind: .point, vector: at)]
        case let .body(volume, area, center):
            return [
                Row(title: "Volume", kind: .volume, value: volume),
                Row(title: "Area", kind: .area, value: area),
                Row(title: "Center of mass", kind: .point, vector: center),
            ]
        }
    }

    static func degrees(_ radians: Double) -> Double { radians * 180 / .pi }

    /// What is drawn on the canvas, labeled in `unit`.
    public func line(unit: LengthUnit) -> Line? {
        if let closest {
            return Line(from: closest.a, to: closest.b, label: unit.format(length: closest.distance), isBetween: true)
        }
        guard picks.count == 1, picks[0].count == 1 else { return nil }
        switch picks[0][0] {
        case let .line(start, end):
            return Line(from: start, to: end, label: unit.format(length: simd_distance(start, end)))
        case let .arc(center, _, radius, _, _, _, middle, isFull):
            return Line(from: center, to: middle, label: (isFull ? "⌀" + unit.format(length: radius * 2) : "R" + unit.format(length: radius)))
        case let .cylinder(origin, axis, radius, _, centroid):
            let onAxis = origin + axis * simd_dot(centroid - origin, axis)
            let out = centroid - onAxis
            let to = simd_length(out) > 1e-12 ? onAxis + simd_normalize(out) * radius : centroid
            return Line(from: onAxis, to: to, label: "⌀" + unit.format(length: radius * 2))
        case let .sphere(center, radius, _, centroid):
            let out = centroid - center
            let to = simd_length(out) > 1e-12 ? center + simd_normalize(out) * radius : centroid
            return Line(from: center, to: to, label: "S⌀" + unit.format(length: radius * 2))
        case let .curve(length, start?, end?, _):
            return Line(from: start, to: end, label: unit.format(length: length))
        default:
            return nil
        }
    }

    /// One row as text, in `unit`.
    public static func value(of row: Row, unit: LengthUnit) -> String {
        switch row.kind {
        case .length: unit.format(length: row.value)
        case .angle: LengthUnit.number(row.value, digits: 3) + "°"
        case .area: unit.format(area: row.value)
        case .volume: unit.format(volume: row.value)
        case .count: String(Int(row.value))
        case .point:
            "(" + [row.vector.x, row.vector.y, row.vector.z].map { LengthUnit.number(unit.length($0), digits: 4) }
                .joined(separator: ", ") + ") " + unit.symbol
        case .direction:
            "(" + [row.vector.x, row.vector.y, row.vector.z].map { LengthUnit.number($0, digits: 4) }
                .joined(separator: ", ") + ")"
        }
    }

    /// A title for what is measured: "Flat face to Circle".
    public var title: String {
        picks.map { $0.count == 1 ? $0[0].title : "\($0.count) items" }.joined(separator: " to ")
    }

    /// Everything said, as lines of text to copy.
    public func text(unit: LengthUnit) -> String {
        ([title] + rows.map { "\($0.title): \(Self.value(of: $0, unit: unit))" }).joined(separator: "\n")
    }
}

extension ModelMeasurement.Entity {
    var length: Double? {
        switch self {
        case let .line(start, end): simd_distance(start, end)
        case let .arc(_, _, _, length, _, _, _, _), let .curve(length, _, _, _): length
        default: nil
        }
    }

    var area: Double? {
        switch self {
        case let .plane(_, _, area, _), let .cylinder(_, _, _, area, _), let .sphere(_, _, area, _),
             let .surface(_, _, _, area, _): area
        default: nil
        }
    }

    var normal: SIMD3<Double>? {
        if case let .plane(_, normal, _, _) = self { normal } else { nil }
    }

    /// A point on its line or axis.
    var axisPoint: SIMD3<Double>? {
        switch self {
        case let .line(start, _): start
        case let .cylinder(origin, _, _, _, _): origin
        case let .arc(center, _, _, _, _, _, _, _): center
        default: nil
        }
    }

    var isRound: Bool {
        switch self {
        case .cylinder, .arc: true
        default: false
        }
    }
}

/// One pick to measure: of the solid at `solid` in the list passed with
/// it, the faces, edges and corners by the kernel's numbers for them, or
/// all of it, standing where `placement` puts it.
public struct MeasurePick: Equatable, Sendable {
    public var solid: Int
    public var faces: [Int] = []
    public var edges: [Int] = []
    public var vertices: [Int] = []
    public var whole = false
    public var placement: Placement?

    public init(solid: Int, faces: [Int] = [], edges: [Int] = [], vertices: [Int] = [], whole: Bool = false, placement: Placement? = nil) {
        self.solid = solid
        self.faces = faces
        self.edges = edges
        self.vertices = vertices
        self.whole = whole
        self.placement = placement
    }
}

extension Kernel {
    /// What one or two picks are and, for two, how near they come.
    public static func measure(_ picks: [MeasurePick], of solids: [KernelSolid]) throws -> ModelMeasurement {
        let encoded: [[String: Any]] = picks.map { pick in
            var out: [String: Any] = [
                "solid": pick.solid, "faces": pick.faces, "edges": pick.edges,
                "vertices": pick.vertices, "whole": pick.whole,
            ]
            if let placement = pick.placement, !placement.isIdentity {
                let rotation = simd_double3x3(placement.rotation)
                // The kernel takes rows; simd holds columns.
                out["rows"] = (0..<3).map { row in (0..<3).map { rotation[$0][row] } }
                out["t"] = placement.position.array
            }
            return out
        }
        var error: UnsafeMutablePointer<CChar>?
        let pointers: [OpaquePointer?] = solids.map { $0.pointer }
        let result = pointers.withUnsafeBufferPointer { buffer in
            dm_measure(buffer.baseAddress, solids.count, encode(["picks": encoded]), &error)
        }
        guard let result else {
            let message = error.map { String(cString: $0) } ?? "the picks could not be measured"
            if let error { dm_string_free(error) }
            throw KernelError(message)
        }
        let text = String(cString: result)
        dm_string_free(result)
        return try decodeMeasurement(Data(text.utf8))
    }

    static func decodeMeasurement(_ data: Data) throws -> ModelMeasurement {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let picks = object["picks"] as? [[[String: Any]]]
        else { throw KernelError("the kernel's measurement could not be read") }
        func point(_ value: Any?) -> SIMD3<Double>? {
            guard let row = value as? [Double], row.count == 3 else { return nil }
            return SIMD3(row[0], row[1], row[2])
        }
        func entity(_ e: [String: Any]) -> ModelMeasurement.Entity? {
            let area = e["area"] as? Double ?? 0
            let centroid = point(e["centroid"]) ?? .zero
            switch e["kind"] as? String {
            case "face":
                switch e["surface"] as? String {
                case "plane":
                    guard let o = point(e["origin"]), let n = point(e["normal"]) else { return nil }
                    return .plane(origin: o, normal: n, area: area, centroid: centroid)
                case "cylinder":
                    guard let o = point(e["origin"]), let a = point(e["axis"]), let r = e["radius"] as? Double else { return nil }
                    return .cylinder(origin: o, axis: a, radius: r, area: area, centroid: centroid)
                case "sphere":
                    guard let o = point(e["origin"]), let r = e["radius"] as? Double else { return nil }
                    return .sphere(center: o, radius: r, area: area, centroid: centroid)
                case let kind:
                    return .surface(kind: kind ?? "other", axis: point(e["axis"]), origin: point(e["origin"]), area: area, centroid: centroid)
                }
            case "edge":
                let length = e["length"] as? Double ?? 0
                switch e["curve"] as? String {
                case "line":
                    guard let s = point(e["start"]), let t = point(e["end"]) else { return nil }
                    return .line(start: s, end: t)
                case "circle":
                    guard let c = point(e["center"]), let a = point(e["axis"]), let r = e["radius"] as? Double,
                          let s = point(e["start"]), let t = point(e["end"]), let m = point(e["middle"]) else { return nil }
                    return .arc(center: c, axis: a, radius: r, length: length, start: s, end: t, middle: m,
                                isFull: e["full"] as? Bool ?? false)
                default:
                    return .curve(length: length, start: point(e["start"]), end: point(e["end"]), middle: point(e["middle"]))
                }
            case "vertex":
                return point(e["at"]).map { .vertex($0) }
            case "body":
                guard let c = point(e["center"]) else { return nil }
                return .body(volume: e["volume"] as? Double ?? 0, area: area, center: c)
            default:
                return nil
            }
        }
        var measurement = ModelMeasurement(picks: picks.map { $0.compactMap(entity) })
        if let closest = object["closest"] as? [String: Any], let d = closest["distance"] as? Double,
           let a = point(closest["a"]), let b = point(closest["b"]) {
            measurement.closest = (d, a, b)
        }
        return measurement
    }
}

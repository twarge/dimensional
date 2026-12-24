// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// The closed regions of a sketch: the pieces of the plane its curves fence
// off, as other CAD tools offer them to extrude one at a time.
// Curves that cross are cut where they cross, so two overlapping circles are
// three regions; a loop inside a region, touching nothing of it, is a hole
// in it and a region of its own again. A curve that bounds nothing (a stub,
// a line ending in the air) is left out.
//
// A region is known by the curves that bound it on the outside, by their
// names, and the side of each it lies on (`SketchRegionID`), not by a number: so it is still the
// same region when other curves are added, moved or taken away, as long as
// its own outline is. One whose outline has changed is matched to the region
// most like it (`SketchRegions.resolve`).

/// A region of a sketch, by the curves round its outside: each by its name
/// and whether the region lies on its left, going the way the curve runs
/// (a line from its start to its end, an arc the way it sweeps, a circle or
/// an ellipse counter-clockwise). Written `[e1, e2, right(e5)]`: on the left
/// of e1 and e2 and on the right of e5. Two regions with the same outline
/// curves and sides, which happens only rarely, are told apart by an
/// ordinal, from left to right and then bottom to top, written last:
/// `[e1, e2, 2]`.
public struct SketchRegionID: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    public struct Side: Hashable, Codable, Sendable, Comparable {
        /// The piece's name, `e3` or `rim`.
        public var name: String
        public var isLeft: Bool

        public init(_ name: String, isLeft: Bool) {
            self.name = name
            self.isLeft = isLeft
        }

        public static func < (a: Side, b: Side) -> Bool {
            a.name != b.name ? a.name < b.name : (a.isLeft ? 0 : 1) < (b.isLeft ? 0 : 1)
        }

        /// As it is written: `e3`, or `right(e3)`.
        public var description: String { isLeft ? name : "right(\(name))" }
    }

    /// Sorted, each once.
    public private(set) var sides: [Side]
    /// From 1; more than 1 only for a region whose sides another's are too.
    public var ordinal: Int

    public init(sides: some Sequence<Side>, ordinal: Int = 1) {
        self.sides = Array(Set(sides)).sorted()
        self.ordinal = ordinal
    }

    /// As it is written: `[e1, e2, right(e5)]`, and `[e1, e2, 2]` for the
    /// second of two alike.
    public var description: String {
        "[" + (sides.map(\.description) + (ordinal > 1 ? ["\(ordinal)"] : [])).joined(separator: ", ") + "]"
    }

    /// The names of the curves round it.
    public var names: Set<String> { Set(sides.map(\.name)) }

    public static func < (a: SketchRegionID, b: SketchRegionID) -> Bool {
        a.sides != b.sides ? a.sides.lexicographicallyPrecedes(b.sides) : a.ordinal < b.ordinal
    }

    /// How alike two outlines are, from 0 to 1: the sides they share, of
    /// all either has.
    func likeness(to other: SketchRegionID) -> Double {
        let a = Set(sides), b = Set(other.sides)
        let all = a.union(b).count
        return all == 0 ? 0 : Double(a.intersection(b).count) / Double(all)
    }
}

/// The closed regions of a sketch, worked out from its profile curves.
public struct SketchRegions: Sendable {
    /// One region: an outline and the holes in it, each a closed polygon in
    /// the sketch's coordinates, close enough to the curves to draw and to
    /// point at.
    public struct Region: Identifiable, Hashable, Sendable {
        public var id: SketchRegionID
        /// Counter-clockwise.
        public var outline: [SIMD2<Double>]
        /// Clockwise.
        public var holes: [[SIMD2<Double>]]
        /// Its area, holes taken out.
        public var area: Double

        /// Whether a point is in it: inside its outline and in none of its
        /// holes.
        public func contains(_ point: SIMD2<Double>) -> Bool {
            SketchRegions.contains(outline, point) && !holes.contains { SketchRegions.contains($0, point) }
        }

        /// Its middle, by area: where a label for it goes, roughly.
        public var centroid: SIMD2<Double> {
            var sum = SIMD2<Double>.zero
            var weight = 0.0
            for polygon in [outline] + holes {
                for i in polygon.indices {
                    let a = polygon[i], b = polygon[(i + 1) % polygon.count]
                    let cross = a.x * b.y - b.x * a.y
                    sum += (a + b) * cross
                    weight += cross
                }
            }
            guard abs(weight) > 1e-18 else { return outline.reduce(.zero, +) / Double(max(outline.count, 1)) }
            return sum / (3 * weight)
        }
    }

    public private(set) var regions: [Region] = []

    // The arrangement the regions were found in, kept to give the kernel
    // the pieces of curve round any choice of them.
    private var curves: [Curve] = []
    private var pieces: [Piece] = []
    /// For each half of a piece (2 × piece, then + 1 for the way back), the
    /// region on its left, if any.
    private var faceOnLeft: [Int?] = []

    /// How near two points have to be to be one: the kernel's, which closes
    /// a sketch's outlines to a tenth of a micron after joining corners a
    /// tenth of a millimeter apart.
    static let join = 1e-4

    public init(_ sketch: Feature.Sketch) {
        self.init(segments: sketch.segments)
    }

    public init(segments: [SketchSegment]) {
        curves = segments.compactMap(Curve.init)
        guard !curves.isEmpty else { return }
        build()
    }

    public var isEmpty: Bool { regions.isEmpty }

    /// The region a point is in, if any.
    public func region(at point: SIMD2<Double>) -> Region? {
        regions.first { $0.contains(point) }
    }

    public func region(_ id: SketchRegionID) -> Region? {
        regions.first { $0.id == id }
    }

    /// The regions that are those named now: the same outline where there
    /// is one, and otherwise the region most like it, sharing at least half
    /// of its sides between them, and not one already taken. Nil in place of
    /// a name no region answers to any more.
    public func resolve(_ ids: [SketchRegionID]) -> [Region?] {
        var taken = Set<SketchRegionID>()
        var out = [Region?](repeating: nil, count: ids.count)
        // Exact first, so a region still there is not taken by another's
        // nearest match.
        for (i, id) in ids.enumerated() {
            if let found = region(id), !taken.contains(found.id) {
                out[i] = found
                taken.insert(found.id)
            }
        }
        for (i, id) in ids.enumerated() where out[i] == nil {
            let best = regions
                .filter { !taken.contains($0.id) }
                .map { (region: $0, likeness: $0.id.likeness(to: id)) }
                .filter { $0.likeness >= 0.5 }
                .max { a, b in
                    a.likeness != b.likeness
                        ? a.likeness < b.likeness
                        : abs(a.region.id.ordinal - id.ordinal) > abs(b.region.id.ordinal - id.ordinal)
                }
            if let best {
                out[i] = best.region
                taken.insert(best.region.id)
            }
        }
        return out
    }

    /// What the kernel sweeps for these regions: the pieces of curve round
    /// them taken together, each under the name of the curve it is a piece
    /// of, so the faces swept from it are named as they would be from the
    /// whole curve. A curve between two of them is left out, and the two are
    /// one. Throws when one of them is no longer in the sketch.
    public func kernelSegments(for ids: [SketchRegionID]) throws -> [[String: Any]] {
        let found = resolve(ids)
        if let missing = found.firstIndex(where: { $0 == nil }) {
            throw KernelError("Its region \(ids[missing]) is no longer in the sketch: choose its regions again.")
        }
        let chosen = Set(found.compactMap { $0.flatMap { region in regions.firstIndex { $0.id == region.id } } })
        var out: [[String: Any]] = []
        for (index, piece) in pieces.enumerated() {
            let left = faceOnLeft[2 * index], right = faceOnLeft[2 * index + 1]
            let inLeft = left.map(chosen.contains) ?? false, inRight = right.map(chosen.contains) ?? false
            guard inLeft != inRight else { continue }
            out.append(kernel(piece))
        }
        guard !out.isEmpty else { throw KernelError("Its regions enclose nothing.") }
        return out
    }

    // MARK: Curves

    /// A curve of the sketch, with a parameter from 0 to 1 along it.
    struct Curve: Sendable {
        var segment: SketchSegment
        /// Points along it, at parameters evenly spaced from 0 to 1.
        var samples: [SIMD2<Double>]
        var isClosed: Bool

        init?(_ segment: SketchSegment) {
            self.segment = segment
            switch segment.shape {
            case let .line(from, to):
                guard simd_distance(from, to) > SketchRegions.join else { return nil }
                isClosed = false
                samples = [from, to]
            case let .arc(_, radius, _, sweep):
                guard radius > 0, abs(sweep) > 1e-9 else { return nil }
                isClosed = abs(sweep) >= 2 * .pi - 1e-9
                samples = []
                let steps = max(8, Int((abs(sweep) / (.pi / 90)).rounded(.up)))
                samples = (0...steps).map { point(at: Double($0) / Double(steps)) }
            case let .circle(_, radius):
                guard radius > 0 else { return nil }
                isClosed = true
                samples = []
                samples = (0...180).map { point(at: Double($0) / 180) }
            case let .ellipse(_, major, minor, _):
                guard major > 0, minor > 0 else { return nil }
                isClosed = true
                samples = []
                samples = (0...180).map { point(at: Double($0) / 180) }
            case .spline, .bspline:
                samples = segment.polyline()
                guard samples.count >= 2 else { return nil }
                isClosed = simd_distance(samples[0], samples[samples.count - 1]) <= SketchRegions.join
            }
        }

        /// The point at a parameter; for a closed curve one past 1 comes
        /// round again.
        func point(at t: Double) -> SIMD2<Double> {
            switch segment.shape {
            case let .line(from, to):
                return from + (to - from) * t
            case let .arc(center, radius, start, sweep):
                let angle = start + sweep * t
                return center + radius * SIMD2(cos(angle), sin(angle))
            case let .circle(center, radius):
                let angle = 2 * Double.pi * t
                return center + radius * SIMD2(cos(angle), sin(angle))
            case let .ellipse(center, major, minor, rotation):
                let angle = 2 * Double.pi * t
                let m = SIMD2(cos(rotation), sin(rotation)), n = SIMD2(-m.y, m.x)
                return center + major * cos(angle) * m + minor * sin(angle) * n
            case .spline, .bspline:
                var t = t
                if isClosed, t > 1 { t -= t.rounded(.down) }
                let span = Double(samples.count - 1)
                let at = min(max(t, 0), 1) * span
                let i = min(Int(at), samples.count - 2)
                return samples[i] + (samples[i + 1] - samples[i]) * (at - Double(i))
            }
        }

        /// Whether points along it are worked out from its formula rather
        /// than from straight runs between its samples.
        var isAnalytic: Bool {
            switch segment.shape {
            case .spline, .bspline: false
            default: true
            }
        }
    }

    /// A stretch of a curve between two of the places it is cut, from `t0`
    /// to `t1` (past 1 for a closed curve, round through its start), between
    /// two vertices.
    struct Piece: Sendable {
        var curve: Int
        var t0: Double
        var t1: Double
        var start = 0
        var end = 0
        var polyline: [SIMD2<Double>] = []
        /// The whole of its curve, which goes to the kernel as it is.
        var isWhole: Bool
    }

    // MARK: Building

    private mutating func build() {
        let scale = curves.reduce(into: (low: SIMD2(repeating: Double.infinity), high: SIMD2(repeating: -Double.infinity))) {
            for p in $1.samples {
                $0.low = simd_min($0.low, p)
                $0.high = simd_max($0.high, p)
            }
        }
        let size = max(simd_distance(scale.low, scale.high), 1e-6)

        // Where each curve is cut: where it crosses another or meets
        // itself, and where another's end touches it.
        var cuts = [[Double]](repeating: [], count: curves.count)
        let boxes = curves.map(Self.box)
        for i in curves.indices {
            for j in curves.indices where j > i {
                guard Self.overlaps(boxes[i], boxes[j]) else { continue }
                for (ti, tj) in crossings(i, j) {
                    cuts[i].append(ti)
                    cuts[j].append(tj)
                }
            }
        }
        for i in curves.indices where !curves[i].isClosed {
            for end in [0.0, 1.0] {
                let at = curves[i].point(at: end)
                for j in curves.indices where j != i {
                    guard Self.within(boxes[j], at, Self.join) else { continue }
                    if let t = nearest(on: j, to: at), simd_distance(curves[j].point(at: t), at) <= Self.join {
                        cuts[j].append(t)
                    }
                }
            }
        }

        // The pieces between the cuts.
        var pieces: [Piece] = []
        for (index, curve) in curves.enumerated() {
            var ts = cuts[index].map { curve.isClosed ? $0 - $0.rounded(.down) : min(max($0, 0), 1) }.sorted()
            // Cuts at the same place are one.
            var merged: [Double] = []
            for t in ts where merged.last.map({ simd_distance(curve.point(at: $0), curve.point(at: t)) > Self.join }) ?? true {
                merged.append(t)
            }
            if curve.isClosed, merged.count > 1,
               simd_distance(curve.point(at: merged[0]), curve.point(at: merged[merged.count - 1])) <= Self.join {
                merged.removeLast()
            }
            ts = merged
            if curve.isClosed {
                if ts.isEmpty {
                    pieces.append(Piece(curve: index, t0: 0, t1: 1, isWhole: true))
                } else if ts.count == 1 {
                    pieces.append(Piece(curve: index, t0: ts[0], t1: ts[0] + 1, isWhole: ts[0] == 0))
                } else {
                    for k in ts.indices {
                        let next = k + 1 < ts.count ? ts[k + 1] : ts[0] + 1
                        pieces.append(Piece(curve: index, t0: ts[k], t1: next, isWhole: false))
                    }
                }
            } else {
                let stops = ([0.0] + ts.filter {
                    simd_distance(curve.point(at: $0), curve.point(at: 0)) > Self.join
                        && simd_distance(curve.point(at: $0), curve.point(at: 1)) > Self.join
                } + [1.0])
                for k in 0..<(stops.count - 1) {
                    pieces.append(Piece(curve: index, t0: stops[k], t1: stops[k + 1], isWhole: stops.count == 2))
                }
            }
        }

        // Their vertices: ends that meet are one. Found by the square of a
        // grid as wide as they may be apart that each is in, and those round.
        var vertices: [SIMD2<Double>] = []
        var grid: [SIMD2<Int>: [Int]] = [:]
        func cell(_ p: SIMD2<Double>) -> SIMD2<Int> {
            SIMD2(Int((p.x / Self.join).rounded(.down)), Int((p.y / Self.join).rounded(.down)))
        }
        func vertex(_ p: SIMD2<Double>) -> Int {
            let home = cell(p)
            for dx in -1...1 {
                for dy in -1...1 {
                    for index in grid[home &+ SIMD2(dx, dy)] ?? [] where simd_distance(vertices[index], p) <= Self.join {
                        return index
                    }
                }
            }
            vertices.append(p)
            grid[home, default: []].append(vertices.count - 1)
            return vertices.count - 1
        }
        for k in pieces.indices {
            let curve = curves[pieces[k].curve]
            pieces[k].start = vertex(curve.point(at: pieces[k].t0))
            pieces[k].end = vertex(curve.point(at: pieces[k].t1))
            pieces[k].polyline = Self.polyline(of: curve, from: pieces[k].t0, to: pieces[k].t1)
        }
        // Too short to be anything, unless a whole loop.
        pieces.removeAll { piece in
            piece.start == piece.end && Self.length(piece.polyline) < 4 * Self.join
        }
        // The same stretch twice — a curve drawn over another — is once.
        var unique: [Piece] = []
        var between: [SIMD2<Int>: [Int]] = [:]
        for piece in pieces {
            let ends = SIMD2(min(piece.start, piece.end), max(piece.start, piece.end))
            let middle = curves[piece.curve].point(at: (piece.t0 + piece.t1) / 2)
            let twice = (between[ends] ?? []).contains { Self.distance(from: middle, to: unique[$0].polyline) <= Self.join }
            if !twice {
                between[ends, default: []].append(unique.count)
                unique.append(piece)
            }
        }
        pieces = unique

        // What bounds nothing goes: a piece with an end that meets no other.
        while true {
            var degree = [Int](repeating: 0, count: vertices.count)
            for piece in pieces {
                degree[piece.start] += 1
                degree[piece.end] += 1
            }
            let before = pieces.count
            pieces.removeAll { degree[$0.start] < 2 || degree[$0.end] < 2 }
            if pieces.count == before { break }
        }
        self.pieces = pieces
        guard !pieces.isEmpty else { return }

        // The faces: each half of a piece, going round with the face on its
        // left, turns at the vertex it reaches onto the next half clockwise
        // from the way back.
        let reach = size * 1e-3
        func leaving(_ half: Int) -> (vertex: Int, angle: Double) {
            let piece = pieces[half / 2]
            let curve = curves[piece.curve]
            let length = max(Self.length(piece.polyline), 1e-12)
            let step = (piece.t1 - piece.t0) * min(reach / length, 0.25)
            let (from, toward) = half % 2 == 0
                ? (curve.point(at: piece.t0), curve.point(at: piece.t0 + step))
                : (curve.point(at: piece.t1), curve.point(at: piece.t1 - step))
            let d = toward - from
            return (half % 2 == 0 ? piece.start : piece.end, atan2(d.y, d.x))
        }
        var around = [[Int]](repeating: [], count: vertices.count)
        var angles = [Double](repeating: 0, count: pieces.count * 2)
        for half in 0..<(pieces.count * 2) {
            let (at, angle) = leaving(half)
            around[at].append(half)
            angles[half] = angle
        }
        for v in around.indices { around[v].sort { angles[$0] < angles[$1] } }
        var next = [Int](repeating: 0, count: pieces.count * 2)
        for half in 0..<(pieces.count * 2) {
            let back = half ^ 1
            let at = half % 2 == 0 ? pieces[half / 2].end : pieces[half / 2].start
            let list = around[at]
            let k = list.firstIndex(of: back)!
            next[half] = list[(k - 1 + list.count) % list.count]
        }

        // Each cycle of halves, its polygon and area.
        var cycleOf = [Int](repeating: -1, count: pieces.count * 2)
        var cycles: [[Int]] = []
        for first in 0..<(pieces.count * 2) where cycleOf[first] < 0 {
            var cycle: [Int] = []
            var half = first
            while cycleOf[half] < 0 {
                cycleOf[half] = cycles.count
                cycle.append(half)
                half = next[half]
            }
            cycles.append(cycle)
        }
        let polygons: [[SIMD2<Double>]] = cycles.map { cycle in
            var points: [SIMD2<Double>] = []
            for half in cycle {
                let line = pieces[half / 2].polyline
                points += (half % 2 == 0 ? line : line.reversed()).dropLast()
            }
            return points
        }
        let areas = polygons.map(Self.area)

        // Which pieces hang together.
        var parent = Array(vertices.indices)
        func root(_ v: Int) -> Int {
            var v = v
            while parent[v] != v { parent[v] = parent[parent[v]]; v = parent[v] }
            return v
        }
        for piece in pieces { parent[root(piece.start)] = root(piece.end) }
        let component = cycles.map { root(pieces[$0[0] / 2].start) }

        // A face goes round counter-clockwise; the rest go round the outside
        // of a group of pieces, which is a hole in the face of another group
        // it lies in, the smallest, or in none.
        let tiny = size * size * 1e-12
        let faces = cycles.indices.filter { areas[$0] > tiny }
        var holeIn = [Int: Int]()
        for c in cycles.indices where areas[c] <= tiny {
            guard let point = polygons[c].first else { continue }
            let around = faces
                .filter { component[$0] != component[c] && Self.contains(polygons[$0], point) }
                .min { areas[$0] < areas[$1] }
            if let around { holeIn[c] = around }
        }

        // Named by their outlines.
        var found: [Region] = []
        var faceOfCycle = [Int: Int]()
        for c in faces {
            let sides = cycles[c].map { half in
                SketchRegionID.Side(curves[pieces[half / 2].curve].segment.name, isLeft: half % 2 == 0)
            }
            let holes = holeIn.filter { $0.value == c }.keys.sorted().map { polygons[$0] }
            faceOfCycle[c] = found.count
            found.append(Region(
                id: SketchRegionID(sides: sides),
                outline: polygons[c], holes: holes,
                area: areas[c] + holes.map(Self.area).reduce(0, +)
            ))
        }
        // Alike in name, they are told apart left to right, bottom to top.
        let alike = Dictionary(grouping: found.indices) { found[$0].id.sides }
        for (_, group) in alike where group.count > 1 {
            let ordered = group.sorted { a, b in
                let p = found[a].centroid, q = found[b].centroid
                return abs(p.x - q.x) > Self.join ? p.x < q.x : p.y < q.y
            }
            for (k, index) in ordered.enumerated() { found[index].id.ordinal = k + 1 }
        }
        regions = found
        faceOnLeft = (0..<(pieces.count * 2)).map { half in
            let c = cycleOf[half]
            if let face = faceOfCycle[c] { return face }
            return holeIn[c].flatMap { faceOfCycle[$0] }
        }
    }

    /// Where two curves cross: the parameters on each.
    private func crossings(_ i: Int, _ j: Int) -> [(Double, Double)] {
        let a = curves[i], b = curves[j]
        if let exact = Self.exactCrossings(a, b) { return exact }
        var out: [(Double, Double)] = []
        let na = a.samples.count - 1, nb = b.samples.count - 1
        for p in 0..<na {
            let p0 = a.samples[p], p1 = a.samples[p + 1]
            let low = simd_min(p0, p1) - Self.join, high = simd_max(p0, p1) + Self.join
            for q in 0..<nb {
                let q0 = b.samples[q], q1 = b.samples[q + 1]
                if max(q0.x, q1.x) < low.x || min(q0.x, q1.x) > high.x
                    || max(q0.y, q1.y) < low.y || min(q0.y, q1.y) > high.y { continue }
                guard let (s, u) = Self.meet(p0, p1, q0, q1) else { continue }
                var ta = (Double(p) + s) / Double(na), tb = (Double(q) + u) / Double(nb)
                (ta, tb) = refine(a, ta, b, tb)
                if !out.contains(where: {
                    simd_distance(a.point(at: $0.0), a.point(at: ta)) <= Self.join
                }) {
                    out.append((ta, tb))
                }
            }
        }
        return out
    }

    /// A line or a round curve (an arc or a circle): what crosses another
    /// such in closed form.
    private enum Simple {
        case line(SIMD2<Double>, SIMD2<Double>)
        case round(center: SIMD2<Double>, radius: Double, start: Double, sweep: Double)

        init?(_ curve: Curve) {
            switch curve.segment.shape {
            case let .line(from, to): self = .line(from, to)
            case let .arc(center, radius, start, sweep): self = .round(center: center, radius: radius, start: start, sweep: sweep)
            case let .circle(center, radius): self = .round(center: center, radius: radius, start: 0, sweep: 2 * .pi)
            default: return nil
            }
        }

        /// The parameter of a point on it, if the point is within it, its
        /// ends taken a tolerance further.
        func parameter(of p: SIMD2<Double>) -> Double? {
            switch self {
            case let .line(a, b):
                let d = b - a
                let length = simd_length(d)
                let t = simd_dot(p - a, d) / (length * length)
                let slack = SketchRegions.join / length
                return t >= -slack && t <= 1 + slack ? min(max(t, 0), 1) : nil
            case let .round(center, radius, start, sweep):
                let angle = atan2(p.y - center.y, p.x - center.x)
                if abs(sweep) >= 2 * .pi - 1e-9 {
                    var t = (angle - start) / (2 * .pi) * (sweep > 0 ? 1 : -1)
                    t -= t.rounded(.down)
                    return t
                }
                let turn = 2 * Double.pi
                var along = (sweep > 0 ? angle - start : start - angle).truncatingRemainder(dividingBy: turn)
                if along < 0 { along += turn }
                let slack = SketchRegions.join / radius
                if along <= abs(sweep) + slack { return min(along / abs(sweep), 1) }
                if along >= turn - slack { return 0 }
                return nil
            }
        }
    }

    /// Where two lines or round curves cross, worked out in closed form;
    /// nil when either is some other curve.
    private static func exactCrossings(_ a: Curve, _ b: Curve) -> [(Double, Double)]? {
        guard let sa = Simple(a), let sb = Simple(b) else { return nil }
        var points: [SIMD2<Double>] = []
        switch (sa, sb) {
        case let (.line(p0, p1), .line(q0, q1)):
            guard let (s, _) = meet(p0, p1, q0, q1) else { return [] }
            points = [p0 + (p1 - p0) * s]
        case let (.line(p0, p1), .round(c, r, _, _)), let (.round(c, r, _, _), .line(p0, p1)):
            let d = p1 - p0, f = p0 - c
            let qa = simd_dot(d, d), qb = 2 * simd_dot(f, d), qc = simd_dot(f, f) - r * r
            var disc = qb * qb - 4 * qa * qc
            // Touching within the tolerance is meeting at one point.
            let touch = 4 * qa * (2 * r * join + join * join)
            if disc < 0, disc > -touch { disc = 0 }
            guard disc >= 0 else { return [] }
            let root = disc.squareRoot()
            for t in Set([(-qb - root) / (2 * qa), (-qb + root) / (2 * qa)]) { points.append(p0 + d * t) }
        case let (.round(c0, r0, _, _), .round(c1, r1, _, _)):
            let d = simd_distance(c0, c1)
            guard d > 1e-12 else { return [] }
            guard d <= r0 + r1 + join, d >= abs(r0 - r1) - join else { return [] }
            let along = (d * d + r0 * r0 - r1 * r1) / (2 * d)
            let h = max(r0 * r0 - along * along, 0).squareRoot()
            let u = (c1 - c0) / d, n = SIMD2(-u.y, u.x)
            let middle = c0 + u * along
            points = h < join ? [middle] : [middle + n * h, middle - n * h]
        }
        var out: [(Double, Double)] = []
        for point in points {
            guard let ta = sa.parameter(of: point), let tb = sb.parameter(of: point) else { continue }
            if !out.contains(where: { simd_distance(a.point(at: $0.0), point) <= join }) { out.append((ta, tb)) }
        }
        return out
    }

    /// Where two straight runs meet, as fractions along each; ends count.
    private static func meet(
        _ p0: SIMD2<Double>, _ p1: SIMD2<Double>, _ q0: SIMD2<Double>, _ q1: SIMD2<Double>
    ) -> (Double, Double)? {
        let r = p1 - p0, w = q1 - q0
        let denominator = r.x * w.y - r.y * w.x
        let scale = simd_length(r) * simd_length(w)
        guard abs(denominator) > 1e-12 * max(scale, 1e-30) else { return nil }
        let d = q0 - p0
        let s = (d.x * w.y - d.y * w.x) / denominator
        let u = (d.x * r.y - d.y * r.x) / denominator
        let es = Self.join / max(simd_length(r), 1e-30), eu = Self.join / max(simd_length(w), 1e-30)
        guard s >= -es, s <= 1 + es, u >= -eu, u <= 1 + eu else { return nil }
        return (min(max(s, 0), 1), min(max(u, 0), 1))
    }

    /// A crossing found between samples, made exact on curves with a
    /// formula by Newton's method.
    private func refine(_ a: Curve, _ ta: Double, _ b: Curve, _ tb: Double) -> (Double, Double) {
        guard a.isAnalytic || b.isAnalytic else { return (ta, tb) }
        var s = ta, u = tb
        let h = 1e-7
        for _ in 0..<12 {
            let f = a.point(at: s) - b.point(at: u)
            if simd_length(f) < 1e-12 { break }
            let ds = (a.point(at: s + h) - a.point(at: s - h)) / (2 * h)
            let du = -(b.point(at: u + h) - b.point(at: u - h)) / (2 * h)
            let det = ds.x * du.y - ds.y * du.x
            guard abs(det) > 1e-14 else { return (ta, tb) }
            s -= (f.x * du.y - f.y * du.x) / det
            u -= (ds.x * f.y - ds.y * f.x) / det
        }
        let inRange = { (curve: Curve, t: Double) in curve.isClosed || (t >= -1e-9 && t <= 1 + 1e-9) }
        guard inRange(a, s), inRange(b, u),
              simd_distance(a.point(at: s), b.point(at: u)) < 1e-9,
              simd_distance(a.point(at: s), a.point(at: ta)) < 10 * Self.join + 1e-3 * Self.length(a.samples)
        else { return (ta, tb) }
        let wrap = { (curve: Curve, t: Double) in curve.isClosed ? t - t.rounded(.down) : min(max(t, 0), 1) }
        return (wrap(a, s), wrap(b, u))
    }

    /// The parameter of the point of a curve nearest a point.
    private func nearest(on index: Int, to point: SIMD2<Double>) -> Double? {
        let curve = curves[index]
        let n = curve.samples.count - 1
        var best: (t: Double, distance: Double)?
        for k in 0..<n {
            let a = curve.samples[k], b = curve.samples[k + 1]
            let d = b - a
            let along = simd_length_squared(d) > 0 ? min(max(simd_dot(point - a, d) / simd_length_squared(d), 0), 1) : 0
            let distance = simd_distance(a + d * along, point)
            if best == nil || distance < best!.distance { best = ((Double(k) + along) / Double(n), distance) }
        }
        guard var t = best?.t else { return nil }
        guard curve.isAnalytic else { return t }
        // Onto the curve itself.
        let h = 1e-7
        for _ in 0..<8 {
            let p = curve.point(at: t)
            let d1 = (curve.point(at: t + h) - curve.point(at: t - h)) / (2 * h)
            let d2 = (curve.point(at: t + h) - 2 * p + curve.point(at: t - h)) / (h * h)
            let g = simd_dot(p - point, d1)
            let gg = simd_dot(d1, d1) + simd_dot(p - point, d2)
            guard abs(gg) > 1e-18 else { break }
            t -= g / gg
        }
        return curve.isClosed ? t - t.rounded(.down) : min(max(t, 0), 1)
    }

    // MARK: To the kernel

    private func kernel(_ piece: Piece) -> [String: Any] {
        let curve = curves[piece.curve]
        if piece.isWhole { return curve.segment.kernel }
        let name = curve.segment.name
        let (t0, t1) = (piece.t0, piece.t1)
        switch curve.segment.shape {
        case .line:
            return ["t": "line", "a": curve.point(at: t0).array, "b": curve.point(at: t1).array, "n": name]
        case let .arc(center, radius, start, sweep):
            return ["t": "arc", "c": center.array, "r": radius, "start": start + sweep * t0, "sweep": sweep * (t1 - t0), "n": name]
        case let .circle(center, radius):
            return ["t": "arc", "c": center.array, "r": radius, "start": 2 * .pi * t0, "sweep": 2 * .pi * (t1 - t0), "n": name]
        case let .ellipse(center, major, minor, rotation):
            return [
                "t": "ellipse", "c": center.array, "major": major, "minor": minor, "rotation": rotation,
                "start": 2 * .pi * t0, "sweep": 2 * .pi * (t1 - t0), "n": name,
            ]
        case .spline, .bspline:
            // A piece of a free curve goes as the smooth curve through
            // points along it: within its samples of the curve, not exact.
            let line = piece.polyline
            let count = min(line.count, 32)
            let points = (0..<count).map { line[Int((Double($0) / Double(count - 1) * Double(line.count - 1)).rounded())] }
            return ["t": "spline", "p": points.map(\.array), "closed": false, "n": name]
        }
    }

    // MARK: Geometry

    private static func polyline(of curve: Curve, from t0: Double, to t1: Double) -> [SIMD2<Double>] {
        let n = curve.samples.count - 1
        var points = [curve.point(at: t0)]
        var k = Int((t0 * Double(n)).rounded(.down)) + 1
        while Double(k) / Double(n) < t1 - 1e-12 {
            points.append(curve.point(at: Double(k) / Double(n)))
            k += 1
        }
        points.append(curve.point(at: t1))
        return points
    }

    static func area(_ polygon: [SIMD2<Double>]) -> Double {
        guard polygon.count > 2 else { return 0 }
        var sum = 0.0
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            sum += a.x * b.y - b.x * a.y
        }
        return sum / 2
    }

    static func length(_ line: [SIMD2<Double>]) -> Double {
        zip(line, line.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) }
    }

    static func distance(from point: SIMD2<Double>, to line: [SIMD2<Double>]) -> Double {
        guard line.count > 1 else { return line.first.map { simd_distance($0, point) } ?? .infinity }
        return zip(line, line.dropFirst()).map { a, b in
            let d = b - a
            let along = simd_length_squared(d) > 0 ? min(max(simd_dot(point - a, d) / simd_length_squared(d), 0), 1) : 0
            return simd_distance(a + d * along, point)
        }.min()!
    }

    static func contains(_ polygon: [SIMD2<Double>], _ p: SIMD2<Double>) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    private static func box(_ curve: Curve) -> (SIMD2<Double>, SIMD2<Double>) {
        curve.samples.reduce((SIMD2(repeating: .infinity), SIMD2(repeating: -.infinity))) {
            (simd_min($0.0, $1), simd_max($0.1, $1))
        }
    }

    private static func overlaps(_ a: (SIMD2<Double>, SIMD2<Double>), _ b: (SIMD2<Double>, SIMD2<Double>)) -> Bool {
        !(a.1.x + join < b.0.x || b.1.x + join < a.0.x || a.1.y + join < b.0.y || b.1.y + join < a.0.y)
    }

    private static func within(_ box: (SIMD2<Double>, SIMD2<Double>), _ p: SIMD2<Double>, _ margin: Double) -> Bool {
        p.x >= box.0.x - margin && p.x <= box.1.x + margin && p.y >= box.0.y - margin && p.y <= box.1.y + margin
    }
}

extension Feature.Sketch {
    /// Its closed regions.
    public var regions: SketchRegions { SketchRegions(self) }

    /// What the kernel sweeps: the whole sketch, or where regions are
    /// chosen, those of it.
    func kernelSegments(regions ids: [SketchRegionID]) throws -> [[String: Any]] {
        guard !ids.isEmpty else { return segments.map(\.kernel) }
        return try regions.kernelSegments(for: ids)
    }
}

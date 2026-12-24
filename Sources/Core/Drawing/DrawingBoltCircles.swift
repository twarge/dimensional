// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// Bolt circles on a drawing that dimensions itself.
//
// Holes set round a center by a circular pattern were meant as a bolt
// circle, and a drawing says them as one: the circle through their centers
// drawn as a center line, each hole marked along the line out from the
// middle and not across and up the sheet, and the holes' callout saying how
// they are set on it, as ASME Y14.5 writes it and SolidWorks draws it:
//
//     6× ⌀6.6 THRU
//     EQUALLY SPACED ON A
//     ⌀50 BC
//
// The intent is read from the history, and never guessed from where holes
// happen to be: a Circular Pattern in the sketch the holes are swept or
// drilled from (SketchPattern.swift), or a Polar Pattern of the pocket or
// the Hole that made them. Holes that merely lie on a circle, drawn one by
// one, are placed as any others are.
//
// A pattern that goes all the way round at even angles is "equally
// spaced"; one that stops short says the angle from each hole to the next;
// one at uneven angles says only the circle. What the callout says is not
// said again: the size that puts the first hole as far out as the circle
// is round is given by the circle's diameter.

/// Holes a circular pattern set round a center, where they are drawn.
public struct BoltCircle: Hashable, Sendable {
    /// How its holes are shared out round it.
    public enum Spacing: Hashable, Sendable {
        /// Evenly, all the way round.
        case equal
        /// Evenly over part of a turn: degrees from each to the next.
        case stepped(degrees: Double)
        case uneven
    }

    /// The same for as long as the history says the same: `bolts/p0` for a
    /// sketch's pattern, `ring` for a Polar Pattern.
    public var id: String
    /// A place on the line the holes are set round, and the unit way that
    /// line runs: the way the holes are drilled, or against it.
    public var center: SIMD3<Double>
    public var axis: SIMD3<Double>
    /// From that line out to each hole's own.
    public var radius: Double
    /// A place on each hole's axis, in the order they go round.
    public var holes: [SIMD3<Double>]
    public var spacing: Spacing

    public var diameter: Double { radius * 2 }

    /// Holes at `holes` set round the line through `center` along `axis`;
    /// nil for fewer than two, or where they are not all as far out.
    public init?(id: String, center: SIMD3<Double>, axis: SIMD3<Double>, holes: [SIMD3<Double>]) {
        let size = simd_length(axis)
        guard holes.count >= 2, size > 1e-12 else { return nil }
        let axis = axis / size
        func out(_ hole: SIMD3<Double>) -> SIMD3<Double> {
            let off = hole - center
            return off - axis * simd_dot(off, axis)
        }
        let radius = simd_length(out(holes[0]))
        guard radius > 1e-6, holes.allSatisfy({ abs(simd_length(out($0)) - radius) < 1e-6 }) else { return nil }
        // How far round each is from the first, and so their order.
        let across = out(holes[0]) / radius, up = simd_cross(axis, across)
        let turns = holes.map { hole -> Double in
            let way = out(hole)
            let turn = atan2(simd_dot(way, up), simd_dot(way, across))
            return turn < -1e-9 ? turn + 2 * .pi : Swift.max(turn, 0)
        }
        var order = turns.indices.sorted { turns[$0] < turns[$1] }
        // The gap after each, the last one's back round to the first.
        var gaps = order.indices.map { index -> Double in
            index + 1 < order.count ? turns[order[index + 1]] - turns[order[index]] : 2 * .pi - turns[order[index]]
        }
        guard gaps.allSatisfy({ $0 > 1e-6 }) else { return nil }
        let close = 1e-6
        if gaps.allSatisfy({ abs($0 - 2 * .pi / Double(gaps.count)) < close }) {
            spacing = .equal
        } else {
            // From the hole after the widest gap, round to the one before it.
            let widest = gaps.indices.max { gaps[$0] < gaps[$1] } ?? 0
            let start = (widest + 1) % order.count
            order = Array(order[start...] + order[..<start])
            gaps = Array(gaps[start...] + gaps[..<start])
            gaps.removeLast()
            if let first = gaps.first, gaps.allSatisfy({ abs($0 - first) < close }) {
                spacing = .stepped(degrees: first * 180 / .pi)
            } else {
                spacing = .uneven
            }
        }
        self.id = id
        self.center = center
        self.axis = axis
        self.radius = radius
        self.holes = order.map { holes[$0] }
    }

    /// The same circle put elsewhere in the model.
    public func placed(by placement: Placement) -> BoltCircle {
        var moved = self
        moved.center = placement.place(center)
        moved.axis = placement.rotation.act(axis)
        moved.holes = holes.map(placement.place)
        return moved
    }

    /// How far apart two places are, seen along the axis.
    private func apart(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        let off = a - b
        return simd_length(off - axis * simd_dot(off, axis))
    }

    /// Whether `spec` is one of its holes: drilled along its axis, at one
    /// of its places.
    public func holds(_ spec: HoleSpec) -> Bool {
        abs(simd_dot(spec.way, axis)) > 1 - 1e-6 && holes.contains { apart($0, spec.origin) < 1e-3 }
    }

    /// Whether there is a hole of `specs` at every one of its places: what
    /// makes it a bolt circle and not a ring of pins.
    public func isDrilled(in specs: [HoleSpec]) -> Bool {
        let along = specs.filter { abs(simd_dot($0.way, axis)) > 1 - 1e-6 }
        return holes.allSatisfy { hole in along.contains { apart(hole, $0.origin) < 1e-3 } }
    }

    /// Whether `driver` is the size that puts one of its holes as far out
    /// from the middle as it is round: what its diameter says already.
    public func gives(_ driver: DrawingDriver) -> Bool {
        guard case let .length(along) = driver.measure, driver.ends.count == 2, abs(simd_dot(along, axis)) < 1e-6 else {
            return false
        }
        for (middle, rim) in [(driver.ends[0], driver.ends[1]), (driver.ends[1], driver.ends[0])] {
            guard apart(middle.at, center) < 1e-6, let hole = holes.first(where: { apart($0, rim.at) < 1e-6 }) else { continue }
            // Measured straight out, and not across or up to where it is.
            let off = hole - center
            let out = off - axis * simd_dot(off, axis)
            if abs(abs(simd_dot(out, along)) - radius) < 1e-6 { return true }
        }
        return false
    }

    /// The lines a callout of all its holes says after the hole's own:
    /// "EQUALLY SPACED ON A" over "⌀50 BC". `size` writes a length as the
    /// drawing writes it, and `angle` an angle in degrees.
    public func callout(
        size: (Double) -> String = Drawing.lengthText, angle: (Double) -> String = Drawing.lengthText
    ) -> [String] {
        let circle = "⌀" + size(diameter) + " BC"
        switch spacing {
        case .equal: return ["EQUALLY SPACED ON A", circle]
        case let .stepped(degrees): return [angle(degrees) + "° APART ON A", circle]
        case .uneven: return ["ON A " + circle]
        }
    }
}

// MARK: Reading the bolt circles from the history

extension DocumentContents {
    /// The bolt circles of the body that `id` is the end of, or a feature
    /// of: the holes its sketches' Circular Patterns and its Polar Patterns
    /// set round a center, as the history before `id` has them. `planes`,
    /// `sketches` and `frames` are as `drawingDrivers` takes them, and
    /// `datums` is where each datum was found, in its own part's
    /// coordinates: what a pattern about a datum axis turns about.
    ///
    /// Whether anything was drilled where they say is for whoever has the
    /// solid to tell (`BoltCircle.isDrilled`): a pattern of bosses reads
    /// the same here.
    public func boltCircles(
        of id: UUID, planes: [UUID: Placement] = [:], sketches: [UUID: Feature.Sketch] = [:],
        frames: [UUID: Placement]? = nil, datums: [UUID: DatumGeometry] = [:]
    ) -> [BoltCircle] {
        var visited = Set<UUID>()
        return boltCircles(
            of: id, planes: planes, sketches: sketches, frames: frames ?? self.frames, datums: datums, visited: &visited
        )
    }

    private func boltCircles(
        of id: UUID, planes: [UUID: Placement], sketches: [UUID: Feature.Sketch], frames: [UUID: Placement],
        datums: [UUID: DatumGeometry], visited: inout Set<UUID>
    ) -> [BoltCircle] {
        guard let body = bodies.first(where: { $0.features.contains(id) }),
              let last = body.features.firstIndex(of: id), visited.insert(id).inserted
        else { return [] }
        let chain = body.features[...last].compactMap { feature($0) }.filter { !$0.isSuppressed }
        /// A sketch where the body is drawn: as it was solved, and its plane.
        func drawn(_ id: UUID) -> Drawn? {
            guard let drawn = feature(id), case let .sketch(kept) = drawn.kind else { return nil }
            let sketch = sketches[id] ?? kept
            return Drawn(feature: drawn, sketch: sketch, plane: (frames[id] ?? .identity).then(planes[id] ?? sketch.plane))
        }
        var found = [BoltCircle]()
        var read = Set<UUID>()
        for feature in chain {
            switch feature.kind {
            case let .extrude(extrude):
                guard read.insert(extrude.sketch).inserted, let profile = drawn(extrude.sketch) else { continue }
                found += Self.boltCircles(in: profile, points: false)
            case let .hole(hole):
                // A Hole drills at its sketch's points as at its circles.
                guard read.insert(hole.sketch).inserted, let marks = drawn(hole.sketch) else { continue }
                found += Self.boltCircles(in: marks, points: true)
            case let .polarPattern(pattern) where !pattern.isWholeSolid:
                found += boltCircles(of: pattern, feature, frames: frames, datums: datums, drawn: drawn)
            case let .boolean(boolean):
                // What is joined to it or cut from it has a history of its own.
                for tool in boolean.tools {
                    found += boltCircles(
                        of: tool, planes: planes, sketches: sketches, frames: frames, datums: datums, visited: &visited
                    )
                }
            default:
                continue
            }
        }
        return found
    }

    /// Holes as far out from a center and as big as one another, gathered
    /// as they are found.
    private struct Ring {
        var radius: Double
        var size: Double
        var holes: [SIMD3<Double>]

        static func add(_ hole: SIMD3<Double>, radius: Double, size: Double, to rings: inout [Ring]) {
            guard radius > 1e-6 else { return }
            if let index = rings.firstIndex(where: { abs($0.radius - radius) < 1e-6 && abs($0.size - size) < 1e-6 }) {
                if !rings[index].holes.contains(where: { simd_distance($0, hole) < 1e-6 }) { rings[index].holes.append(hole) }
            } else {
                rings.append(Ring(radius: radius, size: size, holes: [hole]))
            }
        }

        /// The bolt circles of `rings`, the first called `id` and the rest
        /// numbered after it.
        static func circles(_ rings: [Ring], id: String, center: SIMD3<Double>, axis: SIMD3<Double>) -> [BoltCircle] {
            var found = [BoltCircle]()
            for ring in rings {
                let name = found.isEmpty ? id : "\(id)/\(found.count + 1)"
                if let circle = BoltCircle(id: name, center: center, axis: axis, holes: ring.holes) { found.append(circle) }
            }
            return found
        }
    }

    /// The circles, and where `points` the points, that the Circular
    /// Patterns of a sketch set round their centers: each pattern's
    /// sources and its copies, where the sketch was solved to.
    static func boltCircles(in drawn: Drawn, points: Bool) -> [BoltCircle] {
        let sketch = drawn.sketch, geometry = sketch.geometry
        func model(_ point: SIMD2<Double>) -> SIMD3<Double> { drawn.plane.place(SIMD3(point.x, point.y, 0)) }
        var found = [BoltCircle]()
        for pattern in sketch.patterns {
            guard case let .circular(circular) = pattern.kind else { continue }
            let center: SIMD2<Double>
            switch circular.center {
            case .origin:
                center = .zero
            case let .point(tag, point):
                guard let at = geometry.first(where: { $0.tag == tag })?.location(of: point) else { continue }
                center = at
            }
            let sources = Set(sketch.pieces(repeatedBy: pattern.id))
            var rings = [Ring]()
            for piece in geometry where !piece.isConstruction {
                guard sources.contains(piece.tag) || piece.copy?.pattern == pattern.id else { continue }
                let at: SIMD2<Double>, size: Double
                switch piece.kind {
                case .circle: (at, size) = (piece.center, piece.radius)
                case .point where points: (at, size) = (piece.start, 0)
                default: continue
                }
                Ring.add(model(at), radius: simd_distance(at, center), size: size, to: &rings)
            }
            found += Ring.circles(
                rings, id: "\(drawn.feature.name)/\(pattern.name)", center: model(center), axis: drawn.plane.zAxis
            )
        }
        return found
    }

    /// The holes a Polar Pattern sets round its axis: the circles of each
    /// pocket it repeats and the marks of each Hole, at every angle it
    /// makes a copy at.
    private func boltCircles(
        of pattern: Feature.PolarPattern, _ feature: Feature, frames: [UUID: Placement], datums: [UUID: DatumGeometry],
        drawn: (UUID) -> Drawn?
    ) -> [BoltCircle] {
        // The line it turns about, where the body is drawn.
        var origin = pattern.origin, way = pattern.axis
        var frame = frames[feature.id] ?? .identity
        if let datum = pattern.axisDatum {
            guard let found = datums[datum], found.kind == .axis else { return [] }
            (origin, way) = (found.frame.position, found.direction)
            frame = frames[datum] ?? .identity
        }
        guard simd_length(way) > 1e-12, pattern.count > 1 else { return [] }
        let center = frame.place(origin), axis = simd_normalize(frame.rotation.act(way))
        // How far round each copy is from the original.
        var turns = [0.0]
        for step in 0..<(pattern.count - 1) {
            let gap = pattern.angles.flatMap { $0.indices.contains(step) ? $0[step] : nil } ?? pattern.step
            turns.append(turns[step] + gap * .pi / 180)
        }
        var rings = [Ring]()
        for source in pattern.sources {
            guard let made = self.feature(source), !made.isSuppressed else { continue }
            let sketch: UUID, drilled: Double?
            switch made.kind {
            case let .extrude(extrude): (sketch, drilled) = (extrude.sketch, nil)
            case let .hole(hole): (sketch, drilled) = (hole.sketch, hole.diameter / 2)
            default: continue
            }
            // Only holes along the axis go round it as holes.
            guard let marks = drawn(sketch), abs(simd_dot(marks.plane.zAxis, axis)) > 1 - 1e-9 else { continue }
            for piece in marks.sketch.geometry where !piece.isConstruction {
                let flat: SIMD2<Double>
                switch piece.kind {
                case .circle: flat = piece.center
                case .point where drilled != nil: flat = piece.start
                default: continue
                }
                let off = marks.plane.place(SIMD3(flat.x, flat.y, 0)) - center
                let radius = simd_length(off - axis * simd_dot(off, axis))
                for turn in turns {
                    Ring.add(
                        center + simd_quatd(angle: turn, axis: axis).act(off), radius: radius,
                        size: drilled ?? piece.radius, to: &rings
                    )
                }
            }
        }
        return Ring.circles(rings, id: feature.name, center: center, axis: axis)
    }
}

// MARK: Bolt circles on a view

extension DrawingGeometry {
    /// A bolt circle as a view looks along it.
    struct SeenBoltCircle {
        var circle: BoltCircle
        var center: SIMD2<Double>
        var radius: Double
        /// Where each hole is, and how far its widest circle reaches.
        var holes: [(at: SIMD2<Double>, reach: Double)]
    }

    /// The bolt circles of every body drawn, in the order of the bodies.
    public var allBoltCircles: [BoltCircle] { boltCircles.flatMap { $0 } }

    /// Which of `allBoltCircles` `spec` is a hole of, the one of the most
    /// holes where a pattern of a pattern makes it one of two.
    func boltCircleIndex(of spec: HoleSpec) -> Int? {
        var best: (index: Int, count: Int)?
        for (index, circle) in allBoltCircles.enumerated() where circle.holds(spec) && circle.holes.count > best?.count ?? 0 {
            best = (index, circle.holes.count)
        }
        return best?.index
    }

    /// The bolt circle a hole's callout says: the one `spec` is on, where
    /// the callout speaks for every one of its holes.
    func boltCircle(of spec: HoleSpec, count: Int) -> BoltCircle? {
        guard let index = boltCircleIndex(of: spec) else { return nil }
        let circle = allBoltCircles[index]
        return circle.holes.count == count ? circle : nil
    }

    /// The bolt circles `view` looks along and sees every hole of as a
    /// whole circle, each circle once.
    func boltCircles(seenOn view: Drawing.View) -> [SeenBoltCircle] {
        guard !view.isIsometric, !allBoltCircles.isEmpty else { return [] }
        let frame = frame(of: view)
        let size = views[view.id].map { simd_reduce_max($0.high - $0.low) } ?? 1
        let slack = Swift.max(1e-3, size * 1e-4)
        let circles = (shapes[view.id] ?? []).filter { $0.isWholeCircle && !$0.isHidden }
        func flat(_ point: SIMD3<Double>) -> SIMD2<Double> {
            let projected = frame.project(point, from: origin)
            return SIMD2(projected.x, projected.y)
        }
        var found = [SeenBoltCircle]()
        for circle in allBoltCircles where abs(simd_dot(circle.axis, frame.toward)) > 1 - 1e-6 {
            let center = flat(circle.center)
            guard !found.contains(where: { simd_distance($0.center, center) <= slack && abs($0.radius - circle.radius) <= slack })
            else { continue }
            var holes = [(at: SIMD2<Double>, reach: Double)]()
            for hole in circle.holes {
                let at = flat(hole)
                var reach = 0.0
                for shape in circles {
                    guard case let .circle(middle, radius, _, _) = shape.form, simd_distance(middle, at) <= slack else { continue }
                    reach = Swift.max(reach, radius)
                }
                // One not seen, and the circle is not all there to draw.
                guard reach > 0 else { break }
                holes.append((at, reach))
            }
            guard holes.count == circle.holes.count else { continue }
            found.append(SeenBoltCircle(circle: circle, center: center, radius: circle.radius, holes: holes))
        }
        return found
    }
}

// MARK: Drawing a bolt circle

extension Drawing {
    /// Draws the bolt circles `view` looks along: the circle through the
    /// holes as a center line, a long dash and a short one by turns, with a
    /// short dash across each hole's center; each hole's center line along
    /// the way out from the middle, reaching past its rim; and a small
    /// cross at the middle, where no circle there has a center mark of its
    /// own. Gives where the holes it marked are on the view, as the model
    /// has them, so that they are not marked again across and up the sheet.
    func drawBoltCircles(
        on view: View, in geometry: DrawingGeometry, broken maps: [BreakMap], into out: inout SheetDrawing
    ) -> [SIMD2<Double>] {
        let scale = self.scale(of: view)
        let size = geometry.views[view.id].map { simd_reduce_max($0.high - $0.low) } ?? 1
        let slack = Swift.max(1e-3, size * 1e-4)
        func stroke(_ points: [SIMD2<Double>]) {
            out.strokes.append(.init(points: points, weight: .thin, view: view.id, layer: .center))
        }
        // A center line's dashes on the sheet: half the short one that
        // crosses a center, the gap either side of it, and about how long
        // the long ones are.
        let half = 1.2, gap = 1.0, long = 8.0
        var marked = [SIMD2<Double>]()
        for seen in geometry.boltCircles(seenOn: view) {
            // One a break goes through is not a circle on the sheet.
            let isBroken = maps.contains { map in
                map.cuts.contains { $0.a < seen.center[map.axis] + seen.radius && $0.b > seen.center[map.axis] - seen.radius }
            }
            guard !isBroken, let moved = maps.forward(seen.center) else { continue }
            let middle = view.position + moved * scale
            let round = seen.radius * scale
            guard round > 1e-6 else { continue }
            /// The circle from one angle round to another, as a stroke.
            func arc(_ from: Double, _ to: Double) {
                let steps = Swift.max(1, Int(((to - from) / (.pi / 90)).rounded(.up)))
                stroke((0...steps).map { step in
                    let turn = from + (to - from) * Double(step) / Double(steps)
                    return middle + SIMD2(cos(turn), sin(turn)) * round
                })
            }
            // Where each hole is round it, in order.
            let turns = seen.holes.map { atan2($0.at.y - seen.center.y, $0.at.x - seen.center.x) }.sorted()
            for (index, turn) in turns.enumerated() {
                let next = index + 1 < turns.count ? turns[index + 1] : turns[0] + 2 * .pi
                // Along the circle from this hole to the next, in
                // millimeters on the sheet.
                let length = (next - turn) * round
                func along(_ from: Double, _ to: Double) { arc(turn + from / round, turn + to / round) }
                guard length > 2 * (half + gap) + 1 else {
                    // No room for dashes: the circle itself.
                    along(0, length)
                    continue
                }
                // The short dash across this hole's center, the half of it
                // on this side, and the half of the next one's on this.
                along(0, half)
                along(length - half, length)
                // Between them long dashes, a short one between each two.
                let room = length - 2 * (half + gap)
                let short = 2 * half, pitch = short + 2 * gap
                let count = Swift.max(1, Int(((room + pitch) / (long + pitch)).rounded()))
                let dash = (room - Double(count - 1) * pitch) / Double(count)
                var at = half + gap
                for number in 0..<count {
                    along(at, at + dash)
                    at += dash + gap
                    if number + 1 < count {
                        along(at, at + short)
                        at += short + gap
                    }
                }
            }
            // Each hole's own line, out from the middle: a short dash
            // across its center and, past a gap, on beyond its rim.
            for hole in seen.holes {
                guard let place = maps.forward(hole.at) else { continue }
                marked.append(hole.at)
                let at = view.position + place * scale
                let ray = simd_normalize(at - middle)
                guard ray.x.isFinite else { continue }
                let reach = hole.reach * scale + 2
                stroke([at - ray * half, at + ray * half])
                guard reach > half + gap + 1 else { continue }
                for side in [-1.0, 1.0] { stroke([at + ray * side * (half + gap), at + ray * side * reach]) }
            }
            // The middle: a small cross, unless a circle about it is marked.
            let isMarked = (geometry.shapes[view.id] ?? []).contains { shape in
                guard shape.isWholeCircle, !shape.isHidden, case let .circle(center, _, _, _) = shape.form else { return false }
                return simd_distance(center, seen.center) <= slack
            }
            if !isMarked {
                for way in [SIMD2<Double>(1, 0), SIMD2(0, 1)] { stroke([middle - way * half, middle + way * half]) }
            }
        }
        return marked
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// Holes called out on a drawing that dimensions itself.
//
// Each hole the bodies drawn have (`HoleSpec`, found from their faces) is
// called out once, with the others alike, on the view that looks into it
// and sees its mouth as a whole circle: "4× ⌀6.6 THRU" over "⌴ ⌀11 ↧6.8",
// on a leader to the rim of one of them. How many is how many alike that
// view shows, however they were made: a pattern, a sketch of four circles,
// four holes cut one by one. The same hole drilled from the far side, or
// along another axis, is another callout on its own view.
//
// What a callout gives is given: its circles are not sized again as
// diameters, on this view or as rims seen edge on from another, and the
// history's numbers it says — a Hole's diameter, a pocket's circle and its
// depth — are not placed again as dimensions of their own. Where a hole is
// placed is still the history's, or its lines', to give.
//
// A hole no view looks into is called out on a section cut through its
// axis, pointing at its side; one neither shows is left to the lines.
//
// Holes a circular pattern set round a center are called out as a bolt
// circle, apart from any others of their size: see DrawingBoltCircles.swift.

extension DrawingGeometry {
    /// What the model says a hole's size may be out by: the tolerance of
    /// the hole feature's own diameter, or of the circle of a sketch it
    /// was cut from (one on its axis, of its size).
    func tolerance(of spec: HoleSpec) -> Drawing.Dimension.Tolerance? {
        let makers = Set(spec.faces.compactMap { $0.split(separator: ".").first.map(String.init) })
        let radius = spec.diameter / 2
        let slack = 1e-6 * Swift.max(1, radius)
        return allSizes.first { driver in
            guard driver.tolerance != nil else { return false }
            if makers.contains(where: { driver.id == "\($0)/diameter" }) { return true }
            guard case let .radial(axis, size, _) = driver.measure, let center = driver.ends.first?.at,
                  simd_length(axis) > 0
            else { return false }
            return abs(abs(simd_dot(simd_normalize(axis), spec.way)) - 1) < 1e-6 && abs(size - radius) < slack
                && simd_length(simd_cross(center - spec.origin, spec.way)) < slack
        }?.tolerance?.stated
    }

    /// The hole a dimension calls out on `view`: the one whose mouth, or
    /// another of its circles, is the circle measured.
    func hole(measured measure: DimensionMeasure, on view: Drawing.View) -> HoleSpec? {
        let frame = frame(of: view)
        let size = views[view.id].map { simd_reduce_max($0.high - $0.low) } ?? 1
        let slack = Swift.max(1e-3, size * 1e-4)
        switch measure {
        case let .radial(center, radius, _, _, _, _):
            for spec in holes.joined() where abs(abs(simd_dot(spec.way, frame.toward)) - 1) < 1e-6 {
                let at = frame.project(spec.origin, from: origin)
                guard simd_distance(SIMD2(at.x, at.y), center) <= slack,
                      spec.circles.contains(where: { abs($0 / 2 - radius) <= slack })
                else { continue }
                return spec
            }
        case let .linear(axis, from, to):
            // A section's two sides of the bore, seen across it.
            for spec in holes.joined() where abs(simd_dot(spec.way, frame.toward)) < 1e-6 {
                let at = frame.project(spec.origin, from: origin)
                let middle = (from.at + to.at) / 2
                let way = SIMD2(simd_dot(spec.way, frame.right), simd_dot(spec.way, frame.up))
                guard abs(way[axis]) < 1e-6, abs(middle - SIMD2(at.x, at.y)[axis]) <= slack,
                      spec.circles.contains(where: { abs($0 - abs(to.at - from.at)) <= slack })
                else { continue }
                return spec
            }
        default:
            break
        }
        return nil
    }
}

extension Drawing {
    /// The lines of a hole dimension's callout, the count on the first;
    /// nil where it calls out no hole the model has.
    func callout(of dimension: Dimension, _ measure: DimensionMeasure, on view: View, in geometry: DrawingGeometry) -> [String]? {
        // A threaded shaft's diameter says its thread (ThreadFeature.swift).
        if let shaft = shaftCallout(of: dimension, measure, on: view, in: geometry) { return shaft }
        guard dimension.kind == .hole, let spec = geometry.hole(measured: measure, on: view) else { return nil }
        var fit = dimension.fit
        if let tolerance = dimension.tolerance {
            let said = tolerance.upper == tolerance.lower
                ? "±\(figures.length(tolerance.upper))"
                : "+\(figures.length(tolerance.upper))/−\(figures.length(tolerance.lower))"
            fit = fit.isEmpty ? said : said + " " + fit
        }
        var lines = spec.callout(count: dimension.count, figures: figures, fit: fit)
        // And how they are set on their bolt circle, where it speaks for
        // every hole of one (DrawingBoltCircles.swift).
        if let circle = geometry.boltCircle(of: spec, count: dimension.count) {
            lines += circle.callout(size: figures.length, angle: figures.angle)
        }
        return lines
    }

    /// The sizes that callout says, each on the line of it where it is
    /// said: none where it calls out no hole the model has.
    func calloutFigures(
        of dimension: Dimension, _ measure: DimensionMeasure, on view: View, in geometry: DrawingGeometry
    ) -> [CalloutFigure] {
        guard dimension.kind == .hole, let spec = geometry.hole(measured: measure, on: view) else { return [] }
        var found = spec.calloutFigures(size: figures.length, angle: figures.angle)
        if let circle = geometry.boltCircle(of: spec, count: dimension.count) {
            // Its diameter is on the last line of what is said of it.
            let lines = spec.callout(count: dimension.count, figures: figures).count
                + circle.callout(size: figures.length, angle: figures.angle).count
            found.append(CalloutFigure(
                part: .boltCircle, value: circle.diameter, line: lines - 1, mark: "⌀", text: figures.length(circle.diameter)
            ))
        }
        return found
    }

    /// How far apart the lines of a callout stand, baseline to baseline.
    static var calloutStep: Double { figureHeight * 1.7 }

    /// Calls out the holes of the bodies drawn on the views of `ids`, each
    /// group alike once: see the top of this file. What the callouts give
    /// goes into `given`, in the words `dimensionAutomatically` keeps it in.
    /// Gives how many it made.
    mutating func calloutHoles(
        in geometry: DrawingGeometry, among every: [View], on ids: Set<UUID>, given: inout Set<String>
    ) -> Int {
        func grain(_ value: Double) -> Int64 { Int64((value * 1e3).rounded()) }
        // The views that can look into a hole: plain views, not a detail,
        // a section or one drawn at a slant; then the sections.
        let looking = every.filter { view in
            !view.isIsometric && view.detail == nil && view.section == nil && geometry.views[view.id]?.isEmpty == false
        }
        let cutting = every.filter { view in
            !view.isIsometric && view.detail == nil && (view.section?.tilt ?? 1) == 0 && geometry.views[view.id]?.isEmpty == false
        }
        struct Group {
            var view: UUID
            var spec: HoleSpec
            var members: [(spec: HoleSpec, shape: ViewShape)]
            /// The bolt circle they are on, of `geometry.allBoltCircles`.
            var circle: Int?
        }
        // The holes of one bolt circle are called out together, apart from
        // others of their size: what is said of them is said of them all.
        let circles = geometry.allBoltCircles
        var groups = [Group]()
        var index = [String: Int]()
        var called = Set<Int>()
        let specs = geometry.holes.joined().map { $0 }
        for (number, spec) in specs.enumerated() {
            for view in looking {
                let frame = geometry.frame(of: view)
                let facing = simd_dot(spec.way, frame.toward)
                // Looked into from its mouth, or from either end where it
                // reads the same.
                guard abs(abs(facing) - 1) < 1e-6, facing < 0 || spec.isSymmetric else { continue }
                let size = geometry.views[view.id].map { simd_reduce_max($0.high - $0.low) } ?? 1
                let slack = Swift.max(1e-3, size * 1e-4)
                let at = geometry.frame(of: view).project(spec.origin, from: geometry.origin)
                let middle = SIMD2(at.x, at.y)
                let rim = spec.mouthDiameter / 2
                let seen = (geometry.shapes[view.id] ?? []).first { shape in
                    guard shape.isWholeCircle, !shape.isHidden, !shape.isEcho,
                          case let .circle(center, radius, _, _) = shape.form
                    else { return false }
                    return simd_distance(center, middle) <= slack && abs(radius - rim) <= slack
                }
                guard let seen else { continue }
                let circle = geometry.boltCircleIndex(of: spec)
                let key = "\(view.id)|\(spec.key)|\(circle.map { "\($0)" } ?? "")"
                if let found = index[key] {
                    groups[found].members.append((spec, seen))
                } else {
                    index[key] = groups.count
                    groups.append(Group(view: view.id, spec: spec, members: [(spec, seen)], circle: circle))
                }
                called.insert(number)
                break
            }
        }
        var made = 0
        // Each is known by what cut it, so that it keeps its id while the
        // hole changes; by its size too where one cut made holes of two.
        var named = Set<String>()
        func driver(_ spec: HoleSpec, on view: UUID, circle: Int? = nil) -> String {
            let makers = Set(spec.faces.compactMap { $0.split(separator: ".").first.map(String.init) }).sorted()
            var name = "hole:" + (makers.isEmpty ? spec.key : makers.joined(separator: "+"))
            // And by the bolt circle it is on, apart from the cut's others.
            if let circle { name += "@" + circles[circle].id }
            return named.insert("\(view)|\(name)").inserted ? name : name + "|" + spec.key
        }
        for group in groups where ids.contains(group.view) {
            guard let view = self.view(group.view) else { continue }
            // The one named, if any is; and of those the one highest and
            // farthest right, where its callout is most likely to be clear.
            let best = group.members.max { first, second in
                let a = (first.shape.reference != nil ? 1 : 0, first.shape.high.x + first.shape.high.y)
                let b = (second.shape.reference != nil ? 1 : 0, second.shape.high.x + second.shape.high.y)
                return a < b
            }
            guard let best else { continue }
            var dimension = Dimension(
                name: freeDimensionName("hole"), kind: .hole, view: view.id,
                anchors: [geometry.anchor(of: best.shape, on: view)], count: group.members.count
            )
            // Only a callout of the whole circle says the circle.
            let circle = group.circle.flatMap { circles[$0].holes.count == group.members.count ? $0 : nil }
            dimension.driver = driver(group.spec, on: view.id, circle: circle)
            dimension.tolerance = geometry.tolerance(of: group.spec)
            dimensions.append(dimension)
            made += 1
        }
        // What a bolt circle's diameter says is not given again, on this
        // view or another: the size that puts a hole as far out from the
        // middle as the circle is round.
        for group in groups {
            guard let circle = group.circle, circles[circle].holes.count == group.members.count else { continue }
            for driver in geometry.allDrivers where circles[circle].gives(driver) {
                given.insert(Self.givenKey(of: driver, grain: grain))
            }
        }
        // A hole no view looks into, on a section through its axis.
        for (number, spec) in specs.enumerated() where !called.contains(number) {
            for view in cutting where view.section != nil && ids.contains(view.id) {
                let frame = geometry.frame(of: view)
                guard abs(simd_dot(spec.way, frame.toward)) < 1e-6 else { continue }
                let at = frame.project(spec.origin, from: geometry.origin)
                // The section's plane must hold the axis.
                guard let section = view.section else { continue }
                let plane = section.plane
                var place = SIMD3<Double>.zero
                place[plane.axis.index] = plane.position
                let normal = section.normal(seenThrough: frame)
                guard abs(simd_dot(spec.origin - place, normal)) < 1e-6 else { continue }
                // Its sides are cut lines, no edges, so it is called out
                // between two places on them, either side of the axis in the
                // plane, a radius below where the bore begins. A hole the
                // view does not reach is not on it.
                let size = geometry.views[view.id].map { simd_reduce_max($0.high - $0.low) } ?? 1
                let slack = Swift.max(1e-3, size * 1e-4)
                guard let shown = geometry.views[view.id], shown.low.x - slack <= at.x, at.x <= shown.high.x + slack,
                      shown.low.y - slack <= at.y, at.y <= shown.high.y + slack
                else { continue }
                let side = simd_normalize(simd_cross(spec.way, normal))
                let r = spec.diameter / 2
                var down = spec.boreStart + r
                if let depth = spec.depth { down = Swift.min(down, (spec.boreStart + depth) / 2) }
                let middle = spec.origin + spec.way * down
                var dimension = Dimension(
                    name: freeDimensionName("hole"), kind: .hole, view: view.id,
                    anchors: [.point(middle - side * r), .point(middle + side * r)]
                )
                dimension.driver = driver(spec, on: view.id) + "|\(number)"
                dimension.tolerance = geometry.tolerance(of: spec)
                dimensions.append(dimension)
                called.insert(number)
                made += 1
                break
            }
        }
        // What every hole called out gives: its circles, the rims they are
        // seen edge on, how wide each is across, and how deep it goes.
        for (number, spec) in specs.enumerated() where called.contains(number) {
            guard let index = (0..<3).first(where: { abs(spec.way[$0]) > 1 - 1e-6 }) else { continue }
            let others = (0..<3).filter { $0 != index }
            for diameter in spec.circles + [spec.diameter] {
                let radius = diameter / 2
                given.insert("o\(others[0])\(others[1]):\(grain(spec.origin[others[0]])):\(grain(spec.origin[others[1]])):\(grain(radius))")
                for other in others {
                    let middle = spec.origin[other]
                    given.insert("d\(other):\(grain(middle)):\(grain(diameter))")
                    given.insert("l\(other):\(grain(middle - radius)):\(grain(middle + radius))")
                }
            }
            let top = spec.origin[index]
            var depths = [Double]()
            switch spec.mouth {
            case let .counterbore(_, depth) where spec.isSpotface:
                // Its depth is from the spotface's seat.
                if let below = spec.depth { depths.append(depth + below) }
            case let .counterbore(_, depth), let .counterdrill(_, depth, _):
                depths.append(depth)
                if let depth = spec.depth { depths.append(depth) }
            default:
                if let depth = spec.depth { depths.append(depth) }
            }
            if let depth = spec.thread?.depth { depths.append(depth) }
            for depth in depths {
                let a = grain(top), b = grain(top + spec.way[index] * depth)
                given.insert("l\(index):\(Swift.min(a, b)):\(Swift.max(a, b))")
            }
        }
        return made
    }
}

extension Drawing {
    /// A hole's callout on the sheet: a leader from the figures to the rim
    /// of the circle it calls out, pointing at its center, or in a section
    /// to the nearer side of the bore, with a short level line the lines
    /// of the callout stand at the end of, one under another.
    func drawCallout(
        _ lines: [String], saying parts: [CalloutFigure] = [], _ dimension: Dimension, _ measure: DimensionMeasure,
        on view: View, broken maps: [BreakMap], into out: inout SheetDrawing
    ) {
        let scale = self.scale(of: view)
        let id = dimension.id
        let height = Self.figureHeight
        func place(_ point: SIMD2<Double>) -> SIMD2<Double> { view.position + maps.clamped(point) * scale }
        var label = view.position + dimension.labelOffset
        let target: SIMD2<Double>
        switch measure {
        case let .radial(center, radius, _, _, _, _):
            let middle = place(center), reach = radius * scale
            var ray = label - middle
            let distance = simd_length(ray)
            ray = distance > 1e-6 ? ray / distance : SIMD2(0.5.squareRoot(), 0.5.squareRoot())
            // The figures always stand outside the circle.
            if distance < reach + 3 { label = middle + ray * (reach + 7) }
            target = middle + ray * reach
        case let .linear(axis, from, to):
            func spot(_ end: DimensionMeasure.End) -> SIMD2<Double> {
                var point = SIMD2<Double>.zero
                point[axis] = end.at
                point[1 - axis] = (end.low + end.high) / 2
                return place(point)
            }
            let a = spot(from), b = spot(to)
            target = simd_distance(a, label) <= simd_distance(b, label) ? a : b
            if simd_distance(target, label) < 3 { label = target + SIMD2(7, 7) }
        default:
            return
        }
        let way = simd_normalize(target - label)
        out.strokes.append(.init(points: [label, target], weight: .dimension, view: id))
        if way.x.isFinite {
            let back = target - way * Self.arrow, side = SIMD2(-way.y, way.x) * 0.5
            out.fills.append(.init(points: [target, back + side, back - side], view: id))
        }
        let side: Double = label.x >= target.x ? 1 : -1
        out.strokes.append(.init(points: [label, label + SIMD2(side * 2, 0)], weight: .dimension, view: id))
        let start = label + SIMD2(side * 3, -height / 2)
        var widest = 0.0
        for (index, line) in lines.enumerated() {
            out.labels.append(.init(
                text: line, position: start - SIMD2(0, Self.calloutStep * Double(index)), height: height,
                anchor: side > 0 ? .start : .end, view: id
            ))
            widest = Swift.max(widest, SheetDrawing.width(of: line, height: height))
        }
        // Where each size it says stands on its line: after its mark, as
        // wide as its figures.
        for part in parts where lines.indices.contains(part.line) {
            let line = lines[part.line]
            guard let range = line.range(of: part.mark + part.text) else { continue }
            let before = SheetDrawing.width(of: String(line[..<range.lowerBound]) + part.mark, height: height)
            let wide = SheetDrawing.width(of: part.text, height: height)
            let left = start.x - (side > 0 ? 0 : SheetDrawing.width(of: line, height: height)) + before
            let base = start.y - Self.calloutStep * Double(part.line)
            out.figures[id, default: []].append(.init(
                part: part.part, extent: .init(low: SIMD2(left - 0.5, base - 1), high: SIMD2(left + wide + 0.5, base + height + 1))
            ))
        }
        let near = label + SIMD2(side * 2, height / 2 + 1)
        let far = label + SIMD2(side * (4 + widest), -height / 2 - 1 - Self.calloutStep * Double(lines.count - 1))
        out.dimensions[id] = .init(low: simd_min(near, far), high: simd_max(near, far))
    }
}

extension Drawing {
    /// The thin lines a cosmetic thread is drawn with, ISO 6410's: looked
    /// into, three quarters of a circle at its major diameter about the tap
    /// drill's, open at the top right; seen from the side, a line along each
    /// side at the major diameter as deep as the thread goes, thin in a
    /// section through its axis and hidden behind the hole's wall otherwise.
    func drawThreads(_ geometry: DrawingGeometry, into out: inout SheetDrawing) {
        drawShaftThreads(geometry, into: &out)
        let threaded = geometry.holes.joined().filter { $0.thread != nil }
        guard !threaded.isEmpty else { return }
        for view in views where !view.isIsometric && view.detail == nil && geometry.views[view.id]?.isEmpty == false {
            let frame = geometry.frame(of: view)
            let scale = self.scale(of: view)
            let maps = breakMaps(of: view, in: geometry)
            let size = geometry.views[view.id].map { simd_reduce_max($0.high - $0.low) } ?? 1
            let slack = Swift.max(1e-3, size * 1e-4)
            let circles = (geometry.shapes[view.id] ?? []).filter { $0.isWholeCircle && !$0.isHidden }
            for spec in threaded {
                guard let thread = spec.thread, let major = thread.standard?.diameter, major > spec.diameter else { continue }
                let projected = frame.project(spec.origin, from: geometry.origin)
                let at = SIMD2(projected.x, projected.y)
                let facing = simd_dot(spec.way, frame.toward)
                if abs(abs(facing) - 1) < 1e-6 {
                    // Looked into: only where the drill's circle is seen.
                    guard facing < 0 || spec.isSymmetric,
                          circles.contains(where: { shape in
                              guard case let .circle(center, radius, _, _) = shape.form else { return false }
                              return simd_distance(center, at) <= slack && abs(radius - spec.diameter / 2) <= slack
                          }),
                          let center = maps.forward(at)
                    else { continue }
                    let middle = view.position + center * scale
                    let radius = major / 2 * scale
                    let steps = 36
                    let arc = (0...steps).map { step in
                        let turn = (0.5 + 1.5 * Double(step) / Double(steps)) * .pi
                        return middle + SIMD2(cos(turn), sin(turn)) * radius
                    }
                    out.strokes.append(.init(points: arc, weight: .thin, view: view.id, layer: .visible))
                } else if abs(facing) < 1e-6 {
                    // From the side: along the thread, from where the bore
                    // begins as far as it goes, or right through.
                    var floor = 0.0
                    if spec.isSpotface, case let .counterbore(_, depth) = spec.mouth { floor = depth }
                    guard let length = thread.depth ?? spec.reach.map({ $0 + floor }), length > spec.boreStart else { continue }
                    let way = SIMD2(simd_dot(spec.way, frame.right), simd_dot(spec.way, frame.up))
                    let across = SIMD2(-way.y, way.x)
                    var cut = false
                    if let section = view.section {
                        let plane = section.plane
                        var place = SIMD3<Double>.zero
                        place[plane.axis.index] = plane.position
                        let normal = section.normal(seenThrough: frame)
                        // A section shows only what is beyond its plane, away
                        // from whoever looks at it.
                        let off = simd_dot(spec.origin - place, normal) * (simd_dot(normal, frame.toward) > 0 ? 1 : -1)
                        if abs(off) < 1e-6 { cut = true } else if off > 0 { continue }
                    }
                    for side in [-1.0, 1.0] {
                        let from = at + across * side * major / 2 + way * spec.boreStart
                        let to = at + across * side * major / 2 + way * length
                        guard let a = maps.forward(from), let b = maps.forward(to) else { continue }
                        out.strokes.append(.init(
                            points: [view.position + a * scale, view.position + b * scale],
                            weight: cut ? .thin : .hidden, view: view.id
                        ))
                    }
                }
            }
        }
    }
}

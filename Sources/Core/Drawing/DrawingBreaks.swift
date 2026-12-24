// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// Broken views: a long part drawn short, a stretch of it left out and the
// pieces either side closed up, with a break line at each side of the gap.
//
// A break changes nothing of what a view's lines are, only where they go on
// the sheet. The lines are worked out from the model whole, as every view's
// are (`DrawingGeometry`), and are cut and moved together as the sheet is
// drawn: what was in a stretch that is left out is dropped, and what is past
// it moves back by as much as was left out, less the gap. Nothing has to be
// worked out again when a break is put in or moved, and the slow part of a
// drawing keeps what it had.
//
// It comes to the same as cutting the solid and drawing what is left. A
// break's ends stand square to the sheet, so the line of sight runs along
// them: a point outside a stretch left out is hidden, or not, by what is in
// front of it at the same place along the stretch, which is never what was
// left out.
//
// What is measured on a broken view is measured on the model whole, and so
// is the model's own length; only where it is drawn goes through the break.

extension Drawing {
    /// Whether a break along `axis` can shorten `view`: one whose sheet
    /// shows the axis across it or up it. Not an isometric view, which
    /// shows nothing square on, nor a sloped section, whose sheet is turned
    /// off the model's axes, nor a detail, which is broken as its parent is.
    public func canBreak(_ view: View, along axis: SectionPlane.Axis) -> Bool {
        // A flat pattern is of the part laid flat, along no axis of the model.
        guard !view.isIsometric, view.detail == nil, view.flat == nil, (view.section?.tilt ?? 0) == 0 else { return false }
        let frame = frame(of: view)
        return abs(frame.right[axis.index]) > 1 - 1e-9 || abs(frame.up[axis.index]) > 1 - 1e-9
    }

    /// The axes a break of `view` can run along.
    public func breakAxes(of view: UUID?) -> [SectionPlane.Axis] {
        guard let view = self.view(view) else { return [] }
        return SectionPlane.Axis.allCases.filter { canBreak(view, along: $0) }
    }

    /// The views a break along `axis` drawn on `view` shortens unless told
    /// otherwise: that one, and every other that shows the axis and is in
    /// line with it, so that they stay in line. Front's column and row, the
    /// view a section was cut on and the sections cut on any of them.
    public func breakViews(from view: UUID, along axis: SectionPlane.Axis) -> [UUID] {
        guard let start = self.view(view), canBreak(start, along: axis) else { return [] }
        // Views in line with one another: the standard projections are all
        // laid out about Front, and a section is in line with what it was
        // cut on.
        func family(_ view: View) -> UUID {
            if let parent = view.section.flatMap({ self.view($0.parent) }) { return family(parent) }
            return view.projection == nil ? view.id : (self.view(showing: .front)?.id ?? view.id)
        }
        let home = family(start)
        return views.filter { $0.id == view || (family($0) == home && canBreak($0, along: axis)) }.map(\.id)
    }

    /// Adds a break along `axis` from `from` to `to` in the model, to the
    /// views `breakViews(from:along:)` gives. Nil where `view` cannot be
    /// broken along it, or the stretch is empty.
    @discardableResult
    public mutating func addBreak(
        on view: UUID, along axis: SectionPlane.Axis, from: Double, to: Double, style: Break.Style = .curve
    ) -> Break? {
        let shortened = breakViews(from: view, along: axis)
        guard !shortened.isEmpty, abs(to - from) > 1e-9 else { return nil }
        let made = Break(axis: axis, from: from, to: to, views: shortened, style: style)
        breaks.append(made)
        return made
    }

    /// Changes the breaks with `change`, and moves the figures of the
    /// dimensions on the views that changed with them, so that each stays
    /// by the part where it was.
    public mutating func changeBreaks(in geometry: DrawingGeometry, _ change: (inout Drawing) -> Void) {
        let old = self
        change(&self)
        keepLabels(from: old, in: geometry)
    }

    /// Moves the figures of the dimensions on each view whose breaks are
    /// not what they were in `old`: back through the old breaks to where
    /// they were by the part whole, and forward through the new. A figure
    /// is placed on the sheet, and would otherwise stay where it was while
    /// the part moved under it.
    public mutating func keepLabels(from old: Drawing, in geometry: DrawingGeometry) {
        for index in dimensions.indices {
            guard let view = view(dimensions[index].view), let before = old.view(view.id) else { continue }
            let was = old.breakMaps(of: before, in: geometry), now = breakMaps(of: view, in: geometry)
            guard was != now else { continue }
            let whole = was.unbroken(dimensions[index].labelOffset / old.scale(of: before))
            dimensions[index].labelOffset = now.clamped(whole) * scale(of: view)
        }
    }

    /// Where a place of `view`'s own millimeters, of the view whole, is
    /// on the sheet, its breaks taken into account: one they leave out at
    /// the nearer end of its stretch.
    public func onSheet(_ point: SIMD2<Double>, of view: View, in geometry: DrawingGeometry) -> SIMD2<Double> {
        view.position + breakMaps(of: view, in: geometry).clamped(point) * scale(of: view)
    }

    /// The place of `view`'s own millimeters, of the view whole, that a
    /// point of the sheet is at; nil in the gap of a break, where nothing
    /// of the view is.
    public func inView(_ point: SIMD2<Double>, of view: View, in geometry: DrawingGeometry) -> SIMD2<Double>? {
        breakMaps(of: view, in: geometry).backward((point - view.position) / scale(of: view))
    }

    /// The same, a point in a gap taken to the nearer end of its stretch.
    public func inViewNearest(_ point: SIMD2<Double>, of view: View, in geometry: DrawingGeometry) -> SIMD2<Double> {
        breakMaps(of: view, in: geometry).unbroken((point - view.position) / scale(of: view))
    }

    /// The way along the model's axis that a way across `view`'s sheet
    /// runs: 1 or -1, or 0 where the sheet does not show the axis that way.
    public func sense(of axis: SectionPlane.Axis, across sheet: Int, on view: View) -> Double {
        let frame = frame(of: view)
        let way = (sheet == 0 ? frame.right : frame.up)[axis.index]
        return abs(way) > 1 - 1e-9 ? (way > 0 ? 1 : -1) : 0
    }

    /// A new break across `view` along `axis`: in the longest stretch where
    /// the part is the same all along, so that nothing it shows is left
    /// out; or, where it is nowhere plain for long, the middle third of
    /// what is drawn that way, to be moved where it is wanted.
    @discardableResult
    public mutating func addBreak(on view: UUID, along axis: SectionPlane.Axis, in geometry: DrawingGeometry) -> Break? {
        let low = geometry.low[axis.index], high = geometry.high[axis.index]
        guard high > low else { return nil }
        let third = (high - low) / 3
        var stretch = (low + third)...(high - third)
        if let plain = plainStretch(of: view, along: axis, in: geometry), plain.upperBound - plain.lowerBound >= (high - low) / 10 {
            stretch = plain
        }
        var made: Break?
        changeBreaks(in: geometry) { drawing in
            made = drawing.addBreak(on: view, along: axis, from: stretch.lowerBound, to: stretch.upperBound)
        }
        return made
    }

    /// The longest stretch along `axis` where nothing the views a break of
    /// `view` would shorten show begins, ends or turns: a bar the same all
    /// along, which can be left out without leaving out anything drawn. A
    /// tenth of it is kept at either end, so that the break lines stand
    /// clear of what is either side. In the model; nil where there is no
    /// stretch at all.
    public func plainStretch(
        of view: UUID, along axis: SectionPlane.Axis, in geometry: DrawingGeometry
    ) -> ClosedRange<Double>? {
        let index = axis.index
        let low = geometry.low[index], high = geometry.high[index]
        guard high > low else { return nil }
        var stops = [low, high]
        for id in breakViews(from: view, along: axis) {
            guard let shown = self.view(id), let projected = geometry.views[id] else { continue }
            let frame = frame(of: shown)
            let sheet = abs(frame.right[index]) > 1 - 1e-9 ? 0 : 1
            let sign = (sheet == 0 ? frame.right : frame.up)[index]
            func model(_ point: SIMD2<Double>) -> Double { geometry.origin[index] + point[sheet] * sign }
            for line in projected.lines {
                for point in line.points { stops.append(model(point)) }
            }
            for outline in projected.cuts {
                for segment in outline { stops.append(model(segment.from)); stops.append(model(segment.to)) }
            }
        }
        let sorted = stops.map { Swift.min(Swift.max($0, low), high) }.sorted()
        var best: (Double, Double)?
        for (a, b) in zip(sorted, sorted.dropFirst()) where b - a > (best.map { $0.1 - $0.0 } ?? 1e-6) {
            best = (a, b)
        }
        guard let (a, b) = best else { return nil }
        let margin = (b - a) / 10
        return (a + margin)...(b - margin)
    }

    /// How far a box of `extents` reaches seen by `view`, along X, Y and Z,
    /// less what its breaks leave out: the room it takes on the sheet, in
    /// the model's millimeters. As it is where it has no breaks, or is not
    /// there yet.
    public func shownExtents(of view: View?, extents: SIMD3<Double>) -> SIMD3<Double> {
        guard let view else { return extents }
        var out = extents
        let gap = breakGap / scale(of: view)
        for axis in SectionPlane.Axis.allCases {
            let mine = breaks.filter { $0.axis == axis && $0.views.contains(view.id) && canBreak(view, along: axis) }
                .sorted { $0.from < $1.from }
            guard !mine.isEmpty else { continue }
            // Overlapping breaks leave out what they cover once.
            var stretches = [(Double, Double)]()
            for item in mine {
                if let last = stretches.last, item.from <= last.1 {
                    stretches[stretches.count - 1].1 = Swift.max(last.1, item.to)
                } else {
                    stretches.append((item.from, item.to))
                }
            }
            let removed = stretches.reduce(0) { $0 + Swift.min($1.1 - $1.0, extents[axis.index]) - gap }
            out[axis.index] = Swift.max(extents[axis.index] - Swift.max(removed, 0), gap)
        }
        return out
    }

    /// Breaks `view` along `axis` so that the drawing fits its sheet at the
    /// largest standard scale it can: in its longest plain stretch, leaving
    /// out no more than it has to, the views put back about Front at that
    /// scale. An isometric view keeps the size it had, being a picture of
    /// the part that no break shortens. The scale it is now at; nil, with
    /// nothing changed, where no larger scale fits however much is left out.
    @discardableResult
    public mutating func breakToFit(
        _ view: UUID, along axis: SectionPlane.Axis, in geometry: DrawingGeometry
    ) -> Double? {
        guard let stretch = plainStretch(of: view, along: axis, in: geometry) else { return nil }
        let extents = geometry.extents
        var base = self
        // What it made before along that axis, it makes again.
        base.breaks.removeAll { $0.axis == axis && $0.views.contains(view) }
        for index in base.views.indices where base.views[index].isIsometric && base.views[index].scale == nil {
            base.views[index].scale = scale
        }
        let middle = (stretch.lowerBound + stretch.upperBound) / 2
        let most = stretch.upperBound - stretch.lowerBound
        func trial(at target: Double, leavingOut length: Double) -> Drawing {
            var out = base
            if length > 1e-6 {
                out.addBreak(on: view, along: axis, from: middle - length / 2, to: middle + length / 2)
            }
            let grow = target / out.scale
            let anchor = out.view(showing: .front)?.position ?? out.sheet.extent / 2
            out.scale = target
            // The scale it is broken to fit is its own: one worked out
            // for the whole length would undo the break.
            out.scalesToFit = false
            out.rearrange(extents: extents, picture: geometry.picture(of: out))
            // A section or a detail keeps its place among them.
            for index in out.views.indices where out.views[index].projection == nil {
                out.views[index].position = anchor + (out.views[index].position - anchor) * grow
            }
            return out
        }
        for target in Self.standardScales where target > scale * (1 + 1e-9) {
            guard trial(at: target, leavingOut: most).fitsSheet(extents: extents) else { continue }
            // As little as fits, to the next whole millimeter.
            var fits = most, fails = 0.0
            if trial(at: target, leavingOut: 0).fitsSheet(extents: extents) { fits = 0 }
            while fits - fails > 0.5 {
                let between = (fits + fails) / 2
                if trial(at: target, leavingOut: between).fitsSheet(extents: extents) { fits = between } else { fails = between }
            }
            let length = fits < 1e-6 ? 0 : Swift.min(fits.rounded(.up), most)
            let made = trial(at: target, leavingOut: length)
            let old = self
            self = made
            keepLabels(from: old, in: geometry)
            return target
        }
        return nil
    }

    /// Whether every view, with room about it for its dimensions, is inside
    /// the frame, clear of the title block and of every other view.
    func fitsSheet(extents: SIMD3<Double>) -> Bool {
        // Room beside each view for a row of dimensions.
        let around = 8.0
        let rooms = views.map { view in
            let room = room(of: view, extents: extents)
            return SheetDrawing.Extent(low: room.low - around, high: room.high + around)
        }
        let inside = SheetDrawing.Extent(
            low: SIMD2(repeating: DrawingSheet.margin), high: sheet.extent - SIMD2(repeating: DrawingSheet.margin)
        )
        let block = SheetDrawing.Extent(
            low: SIMD2(inside.high.x - Self.titleBlockWidth, inside.low.y),
            high: SIMD2(inside.high.x, inside.low.y + titleBlockHeight)
        )
        func overlap(_ a: SheetDrawing.Extent, _ b: SheetDrawing.Extent) -> Bool {
            a.low.x < b.high.x && b.low.x < a.high.x && a.low.y < b.high.y && b.low.y < a.high.y
        }
        for (index, room) in rooms.enumerated() {
            guard room.low.x >= inside.low.x, room.low.y >= inside.low.y,
                  room.high.x <= inside.high.x, room.high.y <= inside.high.y, !overlap(room, block)
            else { return false }
            for other in rooms[(index + 1)...] where overlap(room, other) { return false }
        }
        return true
    }

    public func breakItem(_ id: UUID?) -> Break? {
        guard let id else { return nil }
        return breaks.first { $0.id == id }
    }

    /// How the breaks that list `view` move its lines on the sheet: one map
    /// for each way across it that is broken. Empty for a view no break
    /// shortens. A detail is broken as the view it is drawn from is, and
    /// so has none of its own: what it is cut from is broken already.
    public func breakMaps(of view: View, in geometry: DrawingGeometry) -> [BreakMap] {
        let mine = breaks.filter { $0.views.contains(view.id) && canBreak(view, along: $0.axis) }
        guard !mine.isEmpty, geometry.low.x <= geometry.high.x else { return [] }
        let frame = frame(of: view)
        let gap = breakGap / scale(of: view)
        var maps = [BreakMap]()
        for sheet in 0..<2 {
            var cuts = [BreakMap.Cut]()
            var low = 0.0, high = 0.0
            for item in mine {
                let across = sheet == 0 ? frame.right : frame.up
                let sign = across[item.axis.index]
                guard abs(sign) > 1 - 1e-9 else { continue }
                // The model's place along the axis as a place across the
                // view: from the point the views share, the way the sheet
                // runs.
                func local(_ value: Double) -> Double { (value - geometry.origin[item.axis.index]) * sign }
                low = Swift.min(local(geometry.low[item.axis.index]), local(geometry.high[item.axis.index]))
                high = Swift.max(local(geometry.low[item.axis.index]), local(geometry.high[item.axis.index]))
                var a = Swift.min(local(item.from), local(item.to)), b = Swift.max(local(item.from), local(item.to))
                // Only what is there to leave out.
                a = Swift.max(a, low)
                b = Swift.min(b, high)
                guard b - a > 1e-9 else { continue }
                cuts.append(.init(a: a, b: b, style: item.style, id: item.id))
            }
            guard !cuts.isEmpty else { continue }
            maps.append(BreakMap(axis: sheet, cuts: cuts, gap: gap, low: low, high: high))
        }
        return maps
    }
}

/// Where the lines of a view broken one way across it go: across the
/// sheet (`axis` 0) or up it (1), in the view's own millimeters from the
/// point the views share.
public struct BreakMap: Sendable, Equatable {
    /// A stretch left out, from `a` to `b` along the way the map runs.
    public struct Cut: Sendable, Equatable {
        public var a: Double
        public var b: Double
        public var style: Drawing.Break.Style
        /// The break it is of, or one of the breaks where several overlap.
        public var id: UUID
    }

    public var axis: Int
    /// In order, none overlapping another.
    public private(set) var cuts: [Cut]
    /// How far apart the pieces either side of a cut are left.
    public var gap: Double
    /// How much the pieces are moved, all alike, so that the middle of what
    /// is left is where the middle of the whole was: a view stays where it
    /// is put, and views broken alike stay in line with one another.
    public private(set) var shift: Double

    /// `low` and `high` are how far the whole drawing reaches the way the
    /// map runs, which is what the shortened views are put in the middle
    /// of: the same for every view, so that views in line stay in line.
    public init(axis: Int, cuts: [Cut], gap: Double, low: Double, high: Double) {
        self.axis = axis
        self.gap = gap
        var merged = [Cut]()
        for cut in cuts.sorted(by: { $0.a < $1.a }) {
            if let last = merged.last, cut.a <= last.b + 1e-9 {
                merged[merged.count - 1].b = Swift.max(last.b, cut.b)
            } else {
                merged.append(cut)
            }
        }
        self.cuts = merged
        // What is left reaches from `low` moved by nothing to `high` moved
        // back by all that was left out: half of that, the other way, puts
        // its middle back.
        shift = -merged.reduce(0) { $0 + ($1.b - $1.a - gap) } / 2
    }

    /// Whether a place along the map is in a stretch left out.
    public func isLeftOut(_ value: Double) -> Bool {
        cuts.contains { value > $0.a + 1e-9 && value < $0.b - 1e-9 }
    }

    /// Where a place along the map goes, or nil where it is left out. Each
    /// end of a cut is on the piece on its own side.
    public func forward(_ value: Double) -> Double? {
        var removed = 0.0
        for cut in cuts {
            if value >= cut.b - 1e-9 {
                removed += cut.b - cut.a - gap
            } else if value > cut.a + 1e-9 {
                return nil
            }
        }
        return value - removed - shift
    }

    /// Where a place along the map goes, and one that is left out at the
    /// nearer end of its cut.
    public func clamped(_ value: Double) -> Double {
        if let found = forward(value) { return found }
        for cut in cuts where value > cut.a && value < cut.b {
            return forward(value - cut.a < cut.b - value ? cut.a : cut.b) ?? value
        }
        return value
    }

    /// The place along the map that goes to `value`, or nil where that is
    /// in a gap between pieces.
    public func backward(_ value: Double) -> Double? {
        var removed = 0.0
        let at = value + shift
        for cut in cuts {
            // Where the piece before the cut ends, before the move.
            let end = cut.a - removed
            if at <= end + 1e-9 { return at + removed }
            // In the gap.
            if at < end + gap - 1e-9 { return nil }
            removed += cut.b - cut.a - gap
        }
        return at + removed
    }

    /// The place along the map that goes to `value`, and for a place in a
    /// gap the end of the cut on its nearer side: where a dimension's
    /// figures came from, whatever they stood on.
    public func unbroken(_ value: Double) -> Double {
        var removed = 0.0
        let at = value + shift
        for cut in cuts {
            let end = cut.a - removed
            if at <= end + 1e-9 { return at + removed }
            if at < end + gap - 1e-9 { return at < end + gap / 2 ? cut.a : cut.b }
            removed += cut.b - cut.a - gap
        }
        return at + removed
    }

    /// Where on the map, after the move, the two lines of each cut stand.
    public var lines: [(cut: Cut, low: Double, high: Double)] {
        cuts.compactMap { cut in
            guard let low = forward(cut.a), let high = forward(cut.b) else { return nil }
            return (cut, low, high)
        }
    }
}

extension Array where Element == BreakMap {
    /// Where a point of the view goes, or nil where it is left out.
    public func forward(_ point: SIMD2<Double>) -> SIMD2<Double>? {
        var out = point
        for map in self {
            guard let moved = map.forward(point[map.axis]) else { return nil }
            out[map.axis] = moved
        }
        return out
    }

    /// Where a point goes, one that is left out brought to the nearer end
    /// of its stretch.
    public func clamped(_ point: SIMD2<Double>) -> SIMD2<Double> {
        var out = point
        for map in self { out[map.axis] = map.clamped(point[map.axis]) }
        return out
    }

    /// The point of the view that goes to `point`, or nil in a gap.
    public func backward(_ point: SIMD2<Double>) -> SIMD2<Double>? {
        var out = point
        for map in self {
            guard let found = map.backward(point[map.axis]) else { return nil }
            out[map.axis] = found
        }
        return out
    }

    /// The point of the view that goes to `point`, one in a gap at the
    /// nearer end of its cut.
    public func unbroken(_ point: SIMD2<Double>) -> SIMD2<Double> {
        var out = point
        for map in self { out[map.axis] = map.unbroken(point[map.axis]) }
        return out
    }

    func isLeftOut(_ point: SIMD2<Double>) -> Bool {
        contains { $0.isLeftOut(point[$0.axis]) }
    }

    /// The pieces of a line through `points` that are not left out, each
    /// a line of its own, and where they go. A piece ends exactly at the
    /// end of a cut, so that it goes with its own side.
    public func cut(_ points: [SIMD2<Double>]) -> [[SIMD2<Double>]] {
        guard points.count >= 2 else { return [] }
        var runs = [[SIMD2<Double>]]()
        var run = [SIMD2<Double>]()
        func finish() {
            if run.count >= 2 { runs.append(run) }
            run = []
        }
        for index in 0..<(points.count - 1) {
            let from = points[index], to = points[index + 1]
            // Where the segment crosses the end of a cut, each a place
            // along it and which way and where it crosses.
            var stops: [(t: Double, axis: Int, at: Double)] = [(0, -1, 0), (1, -1, 0)]
            for map in self {
                let start = from[map.axis], end = to[map.axis]
                guard abs(end - start) > 1e-12 else { continue }
                for cut in map.cuts {
                    for at in [cut.a, cut.b] {
                        let t = (at - start) / (end - start)
                        if t > 1e-12, t < 1 - 1e-12 { stops.append((t, map.axis, at)) }
                    }
                }
            }
            stops.sort { $0.t < $1.t }
            func point(_ stop: (t: Double, axis: Int, at: Double)) -> SIMD2<Double> {
                var found = from + (to - from) * stop.t
                // Exactly on the end, not a hair inside it.
                if stop.axis >= 0 { found[stop.axis] = stop.at }
                return stop.t == 0 ? from : stop.t == 1 ? to : found
            }
            for (first, second) in zip(stops, stops.dropFirst()) where second.t - first.t > 1e-12 {
                let middle = from + (to - from) * ((first.t + second.t) / 2)
                if isLeftOut(middle) {
                    finish()
                    continue
                }
                let start = point(first)
                if run.isEmpty { run.append(start) } else if simd_distance(run[run.count - 1], start) > 1e-9 {
                    finish()
                    run.append(start)
                }
                run.append(point(second))
            }
        }
        finish()
        return runs.map { run in run.map { clamped($0) } }
    }

    /// The outline of what a section's plane cut, as loose pieces, with
    /// what is left out taken away and the outline closed again along the
    /// ends of each cut, and moved: still a closed outline, which is what
    /// hatching needs to tell inside from out.
    func cut(outline: [ProjectedSegment]) -> [ProjectedSegment] {
        var out = [ProjectedSegment]()
        for piece in outline {
            for run in cut([piece.from, piece.to]) {
                for (from, to) in zip(run, run.dropFirst()) { out.append(ProjectedSegment(from: from, to: to)) }
            }
        }
        // Along each end of each cut, the outline crosses it an even number
        // of times, and between alternate crossings is inside: the same
        // rule the hatching itself goes by.
        for map in self {
            let other = 1 - map.axis
            for cut in map.cuts {
                for at in [cut.a, cut.b] {
                    var crossings = [Double]()
                    for piece in outline {
                        let start = piece.from[map.axis], end = piece.to[map.axis]
                        guard start != end else { continue }
                        // Half open, so that a corner on the line is
                        // crossed once and not twice.
                        guard Swift.min(start, end) <= at, at < Swift.max(start, end) else { continue }
                        let t = (at - start) / (end - start)
                        crossings.append(piece.from[other] + (piece.to[other] - piece.from[other]) * t)
                    }
                    crossings.sort()
                    for pair in stride(from: 0, to: crossings.count - 1, by: 2) {
                        var from = SIMD2<Double>.zero, to = SIMD2<Double>.zero
                        from[map.axis] = at
                        to[map.axis] = at
                        from[other] = crossings[pair]
                        to[other] = crossings[pair + 1]
                        for run in self.cut([from, to]) {
                            for (a, b) in zip(run, run.dropFirst()) { out.append(ProjectedSegment(from: a, to: b)) }
                        }
                    }
                }
            }
        }
        return out
    }
}

extension ProjectedView {
    /// Each line that ends square at a break, taken on or back along its
    /// way to end on the break line itself, and each outline of what a
    /// section cut closed along the break line rather than straight: so
    /// that what is drawn of the part stops where its break line is.
    mutating func end(on strokes: [Drawing.BreakStroke]) {
        guard !strokes.isEmpty else { return }
        // The break line a point ends square at, if any.
        func stroke(at point: SIMD2<Double>) -> Drawing.BreakStroke? {
            strokes.first { abs(point[$0.axis] - $0.place) < 1e-7 }
        }
        // Where a line ending at `end`, coming from `before`, meets its
        // break line: the end itself where it runs along it.
        func met(_ end: SIMD2<Double>, from before: SIMD2<Double>, on stroke: Drawing.BreakStroke) -> SIMD2<Double> {
            let other = 1 - stroke.axis
            let way = end - before
            guard abs(way[stroke.axis]) > 1e-9 else { return end }
            // Along the line, the place across where the break line is as
            // far off its place as the line has come: a few steps settle it.
            var point = end
            for _ in 0..<8 {
                let target = stroke.place + stroke.offset(at: point[other])
                let t = (target - end[stroke.axis]) / way[stroke.axis]
                point = end + way * t
            }
            // Never back past where it came from.
            return simd_dot(point - before, way) > 0 ? point : end
        }
        for index in lines.indices {
            var points = lines[index].points
            guard points.count >= 2 else { continue }
            if let at = stroke(at: points[points.count - 1]) {
                points[points.count - 1] = met(points[points.count - 1], from: points[points.count - 2], on: at)
            }
            if let at = stroke(at: points[0]) {
                points[0] = met(points[0], from: points[1], on: at)
            }
            lines[index].points = points
        }
        for index in cuts.indices {
            var moved = [(was: SIMD2<Double>, now: SIMD2<Double>)]()
            var outline = [ProjectedSegment]()
            var closing = [ProjectedSegment]()
            for segment in cuts[index] {
                let fromAt = stroke(at: segment.from), toAt = stroke(at: segment.to)
                if let fromAt, let toAt, fromAt.place == toAt.place, fromAt.axis == toAt.axis {
                    closing.append(segment)
                    continue
                }
                var piece = segment
                if let toAt {
                    piece.to = met(segment.to, from: segment.from, on: toAt)
                    moved.append((segment.to, piece.to))
                }
                if let fromAt {
                    piece.from = met(segment.from, from: segment.to, on: fromAt)
                    moved.append((segment.from, piece.from))
                }
                outline.append(piece)
            }
            // Closed along the break line between where the outline now
            // meets it.
            for segment in closing {
                guard let at = stroke(at: segment.from) else { continue }
                let other = 1 - at.axis
                func onLine(_ point: SIMD2<Double>) -> SIMD2<Double> {
                    if let found = moved.first(where: { simd_distance($0.was, point) < 1e-6 }) { return found.now }
                    var out = point
                    out[at.axis] = at.place + at.offset(at: point[other])
                    return out
                }
                let from = onLine(segment.from), to = onLine(segment.to)
                let low = Swift.min(from[other], to[other]), high = Swift.max(from[other], to[other])
                var path = at.points.filter { $0[other] > low && $0[other] < high }
                if (path.first?[other] ?? 0) > (path.last?[other] ?? 0) { path.reverse() }
                if from[other] > to[other] { path.reverse() }
                let all = [from] + path + [to]
                for (a, b) in zip(all, all.dropFirst()) { outline.append(ProjectedSegment(from: a, to: b)) }
            }
            cuts[index] = outline
        }
    }

    /// The view as `maps` break it: what is left out dropped, and the rest
    /// moved up to close the gaps. The view unchanged where there are none.
    public func broken(by maps: [BreakMap]) -> ProjectedView {
        guard !maps.isEmpty, !isEmpty else { return self }
        var out = ProjectedView()
        for line in lines {
            for run in maps.cut(line.points) {
                var piece = line
                piece.points = run
                out.lines.append(piece)
            }
        }
        out.cuts = cuts.map { maps.cut(outline: $0) }
        out.decals = Self.cut(decals, by: maps)
        // The part behind the lines is cut as a decal is. Its ends are
        // square where the lines' are drawn to their break lines.
        out.shading = Self.cut(shading, by: maps)
        out.low = maps.clamped(low)
        out.high = maps.clamped(high)
        return out
    }

    /// Pictures as `maps` break them. A picture across a gap is drawn in
    /// pieces, one either side, each the whole picture moved as its side
    /// is and shown only on that side: what was in the stretch left out is
    /// not seen.
    private static func cut(_ pictures: [ProjectedDecal], by maps: [BreakMap]) -> [ProjectedDecal] {
        var pieces = pictures
        for map in maps {
            pieces = pieces.flatMap { decal -> [ProjectedDecal] in
                let a = map.axis
                var low = Swift.min(decal.low[a], decal.high[a]), high = Swift.max(decal.low[a], decal.high[a])
                if let clip = decal.clip {
                    low = Swift.max(low, clip.low[a])
                    high = Swift.min(high, clip.high[a])
                }
                // What of it is on each side of the stretches left out.
                var kept = [(Double, Double)]()
                var from = low
                for cut in map.cuts where cut.b > from && cut.a < high {
                    if cut.a > from { kept.append((from, cut.a)) }
                    from = cut.b
                }
                if from < high { kept.append((from, high)) }
                let whole = kept.count == 1 && kept[0].0 <= low && kept[0].1 >= high
                return kept.compactMap { piece in
                    guard piece.1 - piece.0 > 1e-9, let moved = map.forward((piece.0 + piece.1) / 2) else { return nil }
                    let shift = moved - (piece.0 + piece.1) / 2
                    var out = decal
                    out.low[a] += shift
                    out.high[a] += shift
                    if !whole || decal.clip != nil {
                        var clip = decal.clip ?? (
                            low: simd_min(decal.low, decal.high), high: simd_max(decal.low, decal.high)
                        )
                        // Moved with it the other way too, where an earlier
                        // map moved it.
                        clip.low[a] = piece.0 + shift
                        clip.high[a] = piece.1 + shift
                        out.clip = clip
                    }
                    return out
                }
            }
        }
        return pieces
    }
}

extension Drawing {
    /// What `view` shows as its breaks leave it, its break lines among its
    /// lines: what is drawn of it, and what a detail of it is cut from.
    /// What it shows whole, where no break shortens it.
    public func shown(_ view: View, in geometry: DrawingGeometry) -> ProjectedView? {
        guard let projected = geometry.views[view.id] else { return nil }
        let maps = breakMaps(of: view, in: geometry)
        guard !maps.isEmpty, !projected.isEmpty else { return projected }
        var out = projected.broken(by: maps)
        let scale = self.scale(of: view)
        let strokes = Self.breakLines(of: projected, maps: maps, scale: scale, gap: breakGap / scale)
        // The part ends on its break lines, and not square short of them
        // or past them.
        out.end(on: strokes)
        for stroke in strokes {
            out.lines.append(ProjectedLine(points: stroke.points, kind: .breakLine, isHidden: false, source: 0, edge: 0))
        }
        return out
    }

    /// What the breaks of `view` are, as text: what a detail of it depends
    /// on besides its lines.
    func breakKey(of view: View) -> String {
        breaks.filter { $0.views.contains(view.id) }
            .map { "|\($0.axis.rawValue):\($0.from):\($0.to):\($0.style.rawValue)" }.joined()
            + (breaks.contains { $0.views.contains(view.id) } ? "|\(breakGap)" : "")
    }
}

// MARK: Break lines

extension Drawing {
    /// How far a break line reaches past what it crosses, on the sheet: a
    /// curve well past, the part's outline ending where it meets it.
    static func breakOverrun(of style: Break.Style) -> Double {
        style == .curve ? 4 : 2
    }

    /// A break line in a view: one side of a gap, `place` being where it
    /// stands along the way `axis` runs, its points in the view's own
    /// millimeters after the break.
    struct BreakStroke {
        var axis: Int
        var place: Double
        var points: [SIMD2<Double>]

        /// How far the line is off `place` at `across`, the other way:
        /// none past its ends.
        func offset(at across: Double) -> Double {
            let other = 1 - axis
            guard let first = points.first, let last = points.last else { return 0 }
            let low = Swift.min(first[other], last[other]), high = Swift.max(first[other], last[other])
            guard across > low, across < high else { return 0 }
            for (a, b) in zip(points, points.dropFirst()) {
                let start = a[other], end = b[other]
                guard Swift.min(start, end) <= across, across <= Swift.max(start, end), start != end else { continue }
                let t = (across - start) / (end - start)
                return a[axis] + (b[axis] - a[axis]) * t - place
            }
            return 0
        }
    }

    /// The break lines of a view broken by `maps`, as strokes in the view's
    /// own millimeters after the break: one at each side of each gap,
    /// across as much of the part as is there, `projected` being the view
    /// unbroken.
    static func breakLines(
        of projected: ProjectedView, maps: [BreakMap], scale: Double, gap: Double
    ) -> [BreakStroke] {
        var strokes = [BreakStroke]()
        for map in maps {
            let other = 1 - map.axis
            let others = maps.filter { $0.axis == other }
            for line in map.lines {
                for (at, place) in [(line.cut.a, line.low), (line.cut.b, line.high)] {
                    // How far the part reaches across the line here: where
                    // its seen lines cross it, or the whole view where
                    // none does.
                    var low = Double.greatestFiniteMagnitude, high = -low
                    for drawn in projected.lines where !drawn.isHidden {
                        for (from, to) in zip(drawn.points, drawn.points.dropFirst()) {
                            let start = from[map.axis], end = to[map.axis]
                            guard Swift.min(start, end) <= at + 1e-9, Swift.max(start, end) >= at - 1e-9 else { continue }
                            let across: [Double] = abs(end - start) < 1e-12
                                ? [from[other], to[other]]
                                : [from[other] + (to[other] - from[other]) * (at - start) / (end - start)]
                            for value in across {
                                low = Swift.min(low, value)
                                high = Swift.max(high, value)
                            }
                        }
                    }
                    if low > high {
                        low = projected.low[other]
                        high = projected.high[other]
                    }
                    if let map = others.first {
                        low = map.clamped(low)
                        high = map.clamped(high)
                    }
                    let overrun = breakOverrun(of: line.cut.style) / scale
                    let points = breakLine(
                        from: low - overrun, to: high + overrun, style: line.cut.style, scale: scale, gap: gap,
                        seed: line.cut.id
                    )
                    strokes.append(BreakStroke(axis: map.axis, place: place, points: points.map { point in
                        var out = SIMD2<Double>.zero
                        out[map.axis] = place + point.x
                        out[other] = point.y
                        return out
                    }))
                }
            }
        }
        return strokes
    }

    /// How tall the two small S's are that a dimension's line is broken
    /// by where it crosses a break, and how far apart, on the sheet.
    static let breakMarkHeight = 4.0
    static let breakMarkGap = 1.5

    /// The two of them, as a view's break lines are drawn: each a gentle S
    /// standing across the line, from `-height / 2` to `height / 2` along
    /// y, either side of the middle along x, the line between them gone.
    static func breakMarks() -> [[SIMD2<Double>]] {
        let half = breakMarkHeight / 2
        let one = breakLine(from: -half, to: half, style: .curve, scale: 1, gap: breakMarkGap, seed: UUID())
        return [-breakMarkGap / 2, breakMarkGap / 2].map { side in one.map { SIMD2(side + $0.x, $0.y) } }
    }

    /// How far either side of its middle the pair reaches along the line.
    static var breakMarkReach: Double {
        breakMarkGap / 2 + (breakMarks().first?.map { abs($0.x + breakMarkGap / 2) }.max() ?? 0)
    }

    /// One break line, running from `from` to `to` along y with x the way
    /// across it, in a view's millimeters at `scale`; `gap` is how far it
    /// is from its fellow, in the same millimeters.
    static func breakLine(
        from: Double, to: Double, style: Break.Style, scale: Double, gap: Double, seed: UUID
    ) -> [SIMD2<Double>] {
        let length = to - from
        guard length > 0 else { return [] }
        let mm = 1 / scale
        switch style {
        case .straight:
            return [SIMD2(0, from), SIMD2(0, to)]
        case .curve:
            // A gentle S: one cubic from end to end, out one way and back
            // the other, turning in the middle. Shallow on a long line, and
            // never so deep that it reaches far into the gap.
            let reach = Swift.min(length * 0.24, gap * 2)
            let steps = Swift.max(16, Swift.min(200, Int(length / (0.5 * mm))))
            return (0...steps).map { step in
                let t = Double(step) / Double(steps), u = 1 - t
                let x = 3 * u * u * t * reach - 3 * u * t * t * reach
                return SIMD2(x, from + length * t)
            }
        case .zigzag:
            let middle = (from + to) / 2
            let rise = Swift.min(3.5 * mm, length / 3) / 2, side = Swift.min(2 * mm, gap * 0.4)
            return [
                SIMD2(0, from), SIMD2(0, middle - rise), SIMD2(side, middle - rise / 3),
                SIMD2(-side, middle + rise / 3), SIMD2(0, middle + rise), SIMD2(0, to),
            ]
        case .smallZigzag:
            let step = 3 * mm, side = Swift.min(1 * mm, gap * 0.25)
            let count = Swift.max(2, Int((length / step).rounded()))
            var points = [SIMD2(0, from)]
            for index in 0..<count {
                let y = from + length * (Double(index) + 0.5) / Double(count)
                points.append(SIMD2(index % 2 == 0 ? side : -side, y))
            }
            points.append(SIMD2(0, to))
            return points
        case .jagged:
            // Freehand, but the same every time it is drawn: from the
            // break's own id.
            var state = withUnsafeBytes(of: seed.uuid) { bytes in
                bytes.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1)) &* 1099511628211 }
            }
            func next() -> Double {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return Double(state >> 11) / Double(1 << 53)
            }
            let step = 1.5 * mm, side = Swift.min(0.8 * mm, gap * 0.25)
            let count = Swift.max(3, Int((length / step).rounded()))
            var points = [SIMD2(0, from)]
            for index in 1..<count {
                points.append(SIMD2((next() * 2 - 1) * side, from + length * Double(index) / Double(count)))
            }
            points.append(SIMD2(0, to))
            return points
        }
    }
}

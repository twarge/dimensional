// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// Detail views: a circle on a view, lettered, and what is inside it drawn
// again larger somewhere else on the sheet, "A / SCALE 4:1" under it.
//
// A detail is cut from its parent's lines and not projected afresh: what
// the parent shows inside the circle, moved so that the circle's middle is
// the detail's own, and cut off at the circle. It is the parent's lines at
// another scale, so it shows what the parent shows, hidden lines, a cut and
// all, and costs nothing to make again at every step of a drag.

extension ProjectedView {
    /// What `parent` shows within `radius` of `center`, both in the
    /// parent's own millimeters, with `center` moved to the middle.
    ///
    /// A section's cuts are kept whole, only moved: they are what is
    /// hatched, and hatching needs a closed outline to tell inside from
    /// out. The hatching is cut off at the circle once it is drawn.
    static func detail(of parent: ProjectedView, around center: SIMD2<Double>, radius: Double) -> ProjectedView {
        var out = ProjectedView()
        for line in parent.lines {
            for run in Drawing.clip(line.points, to: center, radius: radius) {
                var piece = line
                piece.points = run.map { $0 - center }
                out.lines.append(piece)
            }
        }
        out.cuts = parent.cuts.map { cut in cut.map { ProjectedSegment(from: $0.from - center, to: $0.to - center) } }
        // The part behind the lines, where the parent has it: the same
        // picture moved, and shown only inside the circle.
        out.shading = parent.shading.map { picture in
            var moved = picture
            moved.low -= center
            moved.high -= center
            moved.clip = picture.clip.map { (low: $0.low - center, high: $0.high - center) }
            moved.round = (center: .zero, radius: radius)
            return moved
        }
        out.low = SIMD2(repeating: -radius)
        out.high = SIMD2(repeating: radius)
        return out
    }
}

extension Drawing {
    /// The pieces of a line through `points` that lie within `radius` of
    /// `center`, each a line of its own, in order along it.
    public static func clip(_ points: [SIMD2<Double>], to center: SIMD2<Double>, radius: Double) -> [[SIMD2<Double>]] {
        guard points.count >= 2, radius > 0 else { return [] }
        var runs = [[SIMD2<Double>]]()
        var run = [SIMD2<Double>]()
        func finish() {
            if run.count >= 2 { runs.append(run) }
            run = []
        }
        for index in 0..<(points.count - 1) {
            let from = points[index], to = points[index + 1]
            let way = to - from, offset = from - center
            let a = simd_dot(way, way)
            // How far along the segment it is inside the circle, from what
            // to what: where the line through it crosses the circle.
            var enter = 0.0, leave = 1.0
            if a < 1e-24 {
                guard simd_length(offset) <= radius else { finish(); continue }
            } else {
                let b = 2 * simd_dot(way, offset), c = simd_dot(offset, offset) - radius * radius
                let discriminant = b * b - 4 * a * c
                guard discriminant > 0 else { finish(); continue }
                let root = discriminant.squareRoot()
                enter = Swift.max(0, (-b - root) / (2 * a))
                leave = Swift.min(1, (-b + root) / (2 * a))
                guard leave > enter else { finish(); continue }
            }
            let start = from + way * enter, end = from + way * leave
            // Carried on from the segment before where it is still inside.
            if enter > 0 || run.isEmpty {
                finish()
                run.append(start)
            }
            run.append(end)
            if leave < 1 { finish() }
        }
        finish()
        return runs
    }

    /// The pieces of a straight line within `radius` of `center`: what is
    /// left of a hatching line in a detail.
    static func clip(_ segment: ProjectedSegment, to center: SIMD2<Double>, radius: Double) -> ProjectedSegment? {
        guard let run = clip([segment.from, segment.to], to: center, radius: radius).first else { return nil }
        return ProjectedSegment(from: run[0], to: run[run.count - 1])
    }

    /// Where a detail's circle has its middle on the parent's own lines,
    /// in the parent's millimeters from its middle.
    public func detailCenter(_ detail: View.Detail, in geometry: DrawingGeometry) -> SIMD2<Double> {
        guard let parent = view(detail.parent) else { return .zero }
        let flat = frame(of: parent).project(detail.center, from: geometry.origin)
        // Where the parent's breaks have moved that place to; one in a
        // stretch they leave out, to the nearer end of it.
        return breakMaps(of: parent, in: geometry).clamped(SIMD2(flat.x, flat.y))
    }

    /// The place in the model a point of the sheet is on `parent`, at the
    /// depth of the middle of what is drawn: where a detail's circle is
    /// put, from where it was pressed.
    public func modelPoint(at point: SIMD2<Double>, on parent: View, in geometry: DrawingGeometry) -> SIMD3<Double> {
        // Through the parent's breaks to the view whole.
        let local = inViewNearest(point, of: parent, in: geometry)
        let frame = frame(of: parent)
        return geometry.origin + frame.right * local.x + frame.up * local.y
    }

    /// Where a detail's circle is on the sheet, on its parent: its middle,
    /// and how far it reaches there.
    public func detailCircle(of view: View, in geometry: DrawingGeometry) -> (center: SIMD2<Double>, radius: Double)? {
        guard let detail = view.detail, let parent = self.view(detail.parent) else { return nil }
        let scale = self.scale(of: parent)
        return (parent.position + detailCenter(detail, in: geometry) * scale, detail.radius * scale)
    }

    /// The points round a circle, enough to look round at any size.
    static func circle(_ center: SIMD2<Double>, _ radius: Double) -> [SIMD2<Double>] {
        let steps = Swift.max(48, Swift.min(360, Int(radius * 4)))
        return (0...steps).map { step in
            let turn = Double(step) / Double(steps) * 2 * .pi
            return center + SIMD2(cos(turn), sin(turn)) * radius
        }
    }

    /// The circle a detail is drawn from, on the view it is drawn from: a
    /// thin chain line, and a leader out from it at the top right to the
    /// detail's letter, its arrow on the circle.
    func detailMark(of view: View, in geometry: DrawingGeometry, into out: inout SheetDrawing) {
        guard let detail = view.detail, let (center, radius) = detailCircle(of: view, in: geometry) else { return }
        out.strokes.append(SheetDrawing.Stroke(points: Self.circle(center, radius), weight: .cutting, view: detail.parent))
        let outward = simd_normalize(SIMD2<Double>(1, 1))
        let tip = center + outward * radius
        let tail = tip + outward * 9
        out.strokes.append(SheetDrawing.Stroke(points: [tail, tip + outward * 2.5], weight: .thin, view: detail.parent))
        let side = SIMD2(-outward.y, outward.x)
        out.fills.append(SheetDrawing.Fill(
            points: [tip, tip + outward * 3.2 + side * 0.9, tip + outward * 3.2 - side * 0.9], view: detail.parent
        ))
        out.labels.append(SheetDrawing.Label(
            text: view.name, position: tail + SIMD2(1.2, 0.6), height: Drawing.figureHeight, view: detail.parent
        ))
    }

    /// A detail's own circle, round what it shows, and under it its letter
    /// and its scale.
    func detailFrame(of view: View, scale: Double, into out: inout SheetDrawing) -> SheetDrawing.Extent {
        let radius = (view.detail?.radius ?? 0) * scale
        out.strokes.append(SheetDrawing.Stroke(points: Self.circle(view.position, radius), weight: .thin, view: view.id))
        let first = view.position.y - radius - 4 - Drawing.figureHeight
        let second = first - Drawing.figureHeight * 1.6
        out.labels.append(SheetDrawing.Label(
            text: view.name, position: SIMD2(view.position.x, first), height: Drawing.figureHeight, anchor: .middle,
            view: view.id
        ))
        out.labels.append(SheetDrawing.Label(
            text: "SCALE \(Self.scaleText(scale))", position: SIMD2(view.position.x, second),
            height: Drawing.figureHeight, anchor: .middle, view: view.id
        ))
        return SheetDrawing.Extent(
            low: view.position - SIMD2(radius, radius + 5 + Drawing.figureHeight * 2.6),
            high: view.position + SIMD2(repeating: radius)
        )
    }

    /// Adds a detail of `parent` about `center`, a place on the sheet on
    /// the parent, reaching to `radius` on the sheet, at the scale
    /// `detailScale(of:radius:)` gives; put to the right of the views there
    /// are, level with the circle, or below them where there is no room on
    /// the right.
    @discardableResult
    public mutating func addDetail(
        of parent: UUID, at center: SIMD2<Double>, radius: Double, in geometry: DrawingGeometry
    ) -> View? {
        guard let parentView = view(parent) else { return nil }
        let inModel = radius / scale(of: parentView)
        guard let added = addDetail(of: parent, center: modelPoint(at: center, on: parentView, in: geometry), radius: inModel),
              let index = views.firstIndex(where: { $0.id == added.id })
        else { return nil }
        let sheet = rendered(geometry)
        let others = views.dropLast().compactMap { sheet.extents[$0.id] ?? room(of: $0, extents: geometry.extents) }
        let half = inModel * scale(of: added)
        // Room under it for its letter and scale.
        let below = 5 + Drawing.figureHeight * 2.6
        let level = others.filter { $0.low.y < center.y + half && $0.high.y > center.y - half - below }
        let right = (level.map(\.high.x).max() ?? center.x) + Self.gap + half
        let inside = SIMD2(repeating: DrawingSheet.margin + 5)
        if right + half <= self.sheet.extent.x - inside.x {
            let y = Swift.min(Swift.max(center.y, inside.y + half + below), self.sheet.extent.y - inside.y - half)
            views[index].position = SIMD2(right, y)
        } else {
            let y = (others.map(\.low.y).min() ?? center.y) - Self.gap - half
            views[index].position = SIMD2(
                Swift.min(Swift.max(center.x, inside.x + half), self.sheet.extent.x - inside.x - half),
                Swift.max(y, inside.y + half + below)
            )
        }
        return views[index]
    }
}

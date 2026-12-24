// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// Choosing which closed regions of a sketch an extrusion uses, by pointing
// at them: while a sketch is selected, or an extrusion of one is in hand,
// the region under the pointer lights up and a click takes it, alone, or
// with those already taken when Shift is down. Nothing taken is the whole
// sketch, as it always was, so nothing has to be chosen first.

/// The regions of a selected sketch picked on the canvas.
struct RegionPick: Equatable {
    var sketch: UUID
    var regions: [SketchRegionID]
}

extension DocumentSession {
    /// The sketch whose regions the pointer chooses among now, and its plane
    /// as it stands in the document: the one an extrusion in hand is of, or
    /// the one sketch selected, when nothing else has the pointer.
    func regionSketch() -> (id: UUID, sketch: Feature.Sketch, plane: Placement)? {
        guard editing == nil, planePick == nil, !holdsGizmo, decalHold == nil else { return nil }
        let contents = tool?.base ?? current
        let id: UUID
        if let tool, case let .extrude(extrude) = tool.feature.kind {
            id = extrude.sketch
        } else {
            // One drawn: a sketch something has swept whole is not on the
            // canvas to point at.
            guard selection.count == 1, subSelection.isEmpty, let only = selection.first,
                  state(of: only)?.isConsumed != true else { return nil }
            id = only
        }
        guard let feature = contents.feature(id), case let .sketch(sketch) = feature.kind,
              !sketch.segments.isEmpty else { return nil }
        return (id, sketch, contents.frame(of: id).then(plane(of: sketch, id: id)))
    }

    /// What the region overlay shows: the sketch on offer and the regions
    /// chosen of it, or with an extrusion, revolution, helix or sweep
    /// selected, the regions of its sketch it uses, to see and not to pick.
    func regionDisplay() -> (id: UUID, sketch: Feature.Sketch, plane: Placement, chosen: [SketchRegionID])? {
        if let on = regionSketch() { return (on.id, on.sketch, on.plane, chosenRegions) }
        let contents = current
        guard editing == nil, planePick == nil, selection.count == 1,
              let profile = contents.feature(selection.first)?.profile, !profile.regions.isEmpty,
              case let .sketch(sketch)? = contents.feature(profile.sketch)?.kind else { return nil }
        return (profile.sketch, sketch, contents.frame(of: profile.sketch).then(plane(of: sketch, id: profile.sketch)), profile.regions)
    }

    /// A sketch's regions, worked out again only when its curves change.
    func regions(of id: UUID, _ sketch: Feature.Sketch) -> SketchRegions {
        let segments = sketch.segments
        if let cached = regionCache[id], cached.segments == segments { return cached.regions }
        let regions = SketchRegions(segments: segments)
        regionCache[id] = (segments, regions)
        return regions
    }

    /// The regions chosen of the sketch on offer: the extrusion's, or those
    /// picked of the selected sketch.
    var chosenRegions: [SketchRegionID] {
        if let tool { return tool.regions }
        guard let regionPick, selection == [regionPick.sketch] else { return [] }
        return regionPick.regions
    }

    /// The regions picked of a sketch, for a feature about to be made of it.
    func pickedRegions(of sketch: UUID) -> [SketchRegionID] {
        regionPick?.sketch == sketch ? regionPick?.regions ?? [] : []
    }

    /// The region of the sketch on offer under a point on screen.
    func region(at point: CGPoint, in size: CGSize) -> SketchRegionID? {
        guard let (id, sketch, placement) = regionSketch() else { return nil }
        let plane = SketchPlane(
            origin: SIMD3<Float>(placement.position),
            xAxis: SIMD3<Float>(placement.xAxis), yAxis: SIMD3<Float>(placement.yAxis)
        )
        let ray = viewpoint.ray(through: point, in: size, model: model)
        guard let at = plane.project(ray) else { return nil }
        return regions(of: id, sketch).region(at: at)?.id
    }

    func regionHover(at point: CGPoint?, in size: CGSize) {
        let hovered = point.flatMap { point -> SketchRegionID? in
            // The arrow's head is the arrow's.
            if isOnToolHandle(point, in: size) { return nil }
            return region(at: point, in: size)
        }
        if hoveredRegion != hovered { hoveredRegion = hovered }
    }

    /// A click on the canvas: on a region of the sketch on offer, it takes
    /// that region alone, or adds it to those taken, or with Shift down
    /// takes it out again if it was taken. True when the click was a
    /// region's; a click beside them lets go of those picked of a selected
    /// sketch, and goes on to select as any click does.
    func regionClick(at point: CGPoint, in size: CGSize, extending: Bool) -> Bool {
        if isOnToolHandle(point, in: size) { return false }
        guard let (id, sketch, _) = regionSketch() else { return false }
        guard let picked = region(at: point, in: size) else {
            if tool == nil, !extending { regionPick = nil }
            return false
        }
        var chosen = chosenRegions
        if extending {
            if let index = chosen.firstIndex(of: picked) { chosen.remove(at: index) } else { chosen.append(picked) }
        } else {
            chosen = chosen == [picked] ? [] : [picked]
        }
        if tool != nil {
            let regions = regions(of: id, sketch)
            updateTool { tool in
                tool.regions = chosen
                tool.regionCount = regions.regions.count
                if let anchor = Self.middle(of: sketch, regions: chosen, in: regions) {
                    tool.anchor = tool.plane.place(SIMD3(anchor.x, anchor.y, 0))
                }
            }
        } else {
            regionPick = chosen.isEmpty ? nil : RegionPick(sketch: id, regions: chosen)
        }
        return true
    }

    /// The middle of what is swept: the regions chosen, or the whole sketch.
    static func middle(
        of sketch: Feature.Sketch, regions chosen: [SketchRegionID], in regions: SketchRegions
    ) -> SIMD2<Double>? {
        let points: [SIMD2<Double>] = chosen.isEmpty
            ? sketch.segments.flatMap { $0.polyline() }
            : regions.resolve(chosen).compactMap { $0 }.flatMap(\.outline)
        guard let first = points.first else { return nil }
        let (low, high) = points.reduce((first, first)) { (simd_min($0.0, $1), simd_max($0.1, $1)) }
        return (low + high) / 2
    }

    /// "Whole Sketch", "1 of 3 Regions".
    static func regionsTitle(chosen: Int, of count: Int) -> String {
        chosen == 0 ? "Whole Sketch" : "\(chosen) of \(count) Region\(count == 1 ? "" : "s")"
    }
}

/// The regions of the sketch on offer, over the canvas: the one under the
/// pointer lit, those chosen filled, and while an extrusion is in hand the
/// outline of every one, since the sketch itself has gone into the solid.
struct RegionOverlay: View {
    var regions: SketchRegions
    var plane: Placement
    var chosen: [SketchRegionID]
    var hovered: SketchRegionID?
    var outlinesAll: Bool
    var viewpoint: Viewpoint
    var model: DimensionalModel

    var body: some View {
        Canvas { context, size in
            let projection = viewpoint.screenProjection(in: size, model: model)
            func path(_ region: SketchRegions.Region) -> Path? {
                var path = Path()
                for polygon in [region.outline] + region.holes {
                    let points = polygon.compactMap { p in
                        projection.project(SIMD3<Float>(plane.place(SIMD3(p.x, p.y, 0))))
                            .map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
                    }
                    guard points.count == polygon.count, points.count > 2 else { return nil }
                    path.addLines(points)
                    path.closeSubpath()
                }
                return path
            }
            let chosenNow = Set(regions.resolve(chosen).compactMap { $0?.id })
            for region in regions.regions {
                let isChosen = chosenNow.contains(region.id), isHovered = region.id == hovered
                guard isChosen || isHovered || outlinesAll, let shape = path(region) else { continue }
                if isChosen {
                    context.fill(shape, with: .color(.accentColor.opacity(isHovered ? 0.45 : 0.32)), style: FillStyle(eoFill: true))
                } else if isHovered {
                    context.fill(shape, with: .color(.accentColor.opacity(0.16)), style: FillStyle(eoFill: true))
                }
                context.stroke(
                    shape, with: .color(.accentColor.opacity(isChosen || isHovered ? 0.9 : 0.35)),
                    lineWidth: isHovered ? 2 : 1
                )
            }
        }
        .allowsHitTesting(false)
    }
}

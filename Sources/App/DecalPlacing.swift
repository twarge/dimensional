// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// Placing a decal by hand. Clicked, it is selected like anything else; and
// selected, it wears an outline with a handle at each corner and a knob
// above its top edge. Its picture drags it across its face, a corner sizes
// it and the knob turns it. What the pointer's line of sight makes of the
// decal is Core's (`DecalDrag`); here the line is found, the history as it
// would be is shown while the button is down, and the release puts it in
// the document as one step.

/// A decal held by the pointer, between the press and the release.
struct DecalHold {
    /// The decal's feature.
    var id: UUID
    /// The history as it was, to go back to on Escape and to change on
    /// release.
    var base: DocumentContents
    var drag: DecalDrag
    /// The decal as the pointer has it now.
    var now: DecalPlacement
}

extension ScreenProjection {
    /// Where a point of a face lands on screen, if the face looks toward
    /// the eye there; nil for one turned away, which a solid hides.
    func seen(_ position: SIMD3<Double>, _ normal: SIMD3<Double>) -> SIMD2<Float>? {
        let point = SIMD3<Float>(position)
        guard simd_dot(ray(toward: point).direction, SIMD3<Float>(normal)) < -0.02 else { return nil }
        return project(point)
    }

    /// How many points on screen one of the model's units is, at a point of
    /// the model.
    func pointsPerUnit(at point: SIMD3<Float>) -> Float {
        if let half = orthographicHalfHeight { return size.y / (2 * max(half, 1e-9)) }
        return size.y / (2 * max(simd_dot(point - eye, forward), 1e-6) * perspectiveHalf)
    }
}

extension DocumentSession {
    /// How near a corner or the knob, in points, a press has to be to take
    /// hold of it.
    static let decalReach: CGFloat = 11
    /// How far above its top edge a decal's knob is, in points.
    static let decalStem: CGFloat = 26
    /// How near the middle of its face, in points, a decal being moved
    /// stops on it.
    static let decalSnap: CGFloat = 7

    /// Whether the canvas is drawing decals at all. Asked of the look and
    /// not the viewpoint: the window asks this, and would otherwise be made
    /// again at every step of a turn.
    var showsDecals: Bool {
        guard !look.showsFinishes else { return false }
        return look.drawStyle == .visualized || (look.drawStyle == .shaded && look.lines.decals)
    }

    /// The decal that is selected, alone, and drawn: the one that wears the
    /// handles. While it is held, as the pointer has it.
    var placedDecal: (id: UUID, placement: DecalPlacement)? {
        guard editing == nil, tool == nil, planePick == nil, showsDecals,
              selection.count == 1, let id = selection.first
        else { return nil }
        if let hold = decalHold, hold.id == id { return (id, hold.now) }
        for part in model.parts {
            if let patch = part.decals.first(where: { $0.id == id }) { return (id, patch.placement) }
        }
        return nil
    }

    /// A decal's handles for a view: how long the knob's stem is in the
    /// model's units, and how many points one of those units is there.
    func decalHandles(
        of placement: DecalPlacement, in projection: ScreenProjection
    ) -> (stem: Double, pointsPerUnit: Double) {
        let middle = placement.point(at: placement.offset)
        let scale = Double(projection.pointsPerUnit(at: SIMD3<Float>(middle)))
        return (Double(Self.decalStem) / scale, scale)
    }

    /// What of the selected decal is under a point on screen.
    private func decalHandle(at point: CGPoint, in size: CGSize) -> DecalPlacement.Handle? {
        guard let (id, placement) = placedDecal else { return nil }
        let projection = viewpoint.screenProjection(in: size, model: model)
        if let handle = placement.handle(
            under: SIMD2(Float(point.x), Float(point.y)), reach: Float(Self.decalReach),
            stem: decalHandles(of: placement, in: projection).stem, project: projection.seen
        ) { return handle }
        return model.decal(hitBy: viewpoint.ray(through: point, in: size, model: model)) == id ? .body : nil
    }

    /// A click on the canvas. True when it was on a decal, which is then
    /// what is selected; anywhere else the click is the solid's as before.
    func decalClick(at point: CGPoint, in size: CGSize) -> Bool {
        guard editing == nil, tool == nil, planePick == nil, showsDecals else { return false }
        // On a handle of the one already selected, which stays selected.
        if decalHandle(at: point, in: size) != nil { return true }
        guard let id = model.decal(hitBy: viewpoint.ray(through: point, in: size, model: model)) else { return false }
        subSelection = []
        selection = [id]
        return true
    }

    /// The button went down on the canvas. True when it took hold of the
    /// selected decal, which makes the drag that follows the decal's rather
    /// than the lasso's.
    func decalPress(at point: CGPoint, in size: CGSize, contents: DocumentContents) -> Bool {
        decalHold = nil
        guard let (id, placement) = placedDecal, let handle = decalHandle(at: point, in: size),
              contents.feature(id)?.isDecal == true,
              let place = placement.frame.place(under: viewpoint.ray(through: point, in: size, model: model))
        else { return false }
        decalHold = DecalHold(id: id, base: contents, drag: DecalDrag(handle, of: placement, at: place), now: placement)
        return true
    }

    /// The history with the held decal as the pointer has it.
    private func contents(of hold: DecalHold) -> DocumentContents {
        var contents = hold.base
        guard let index = contents.features.firstIndex(where: { $0.id == hold.id }),
              case var .decal(decal) = contents.features[index].kind
        else { return contents }
        decal.offset = hold.now.offset
        decal.width = hold.now.width
        decal.rotation = hold.now.rotation
        contents.features[index].kind = .decal(decal)
        return contents
    }

    /// The pointer moved with a decal held. `snaps` is off while the key
    /// that lets it go anywhere is down.
    func decalDrag(to point: CGPoint, in size: CGSize, ended: Bool, snaps: Bool) {
        guard var hold = decalHold else { return }
        // Off its face's sheet the pointer says nothing, and the decal
        // waits where it was.
        if let place = hold.now.frame.place(under: viewpoint.ray(through: point, in: size, model: model)) {
            let projection = viewpoint.screenProjection(in: size, model: model)
            let scale = decalHandles(of: hold.drag.start, in: projection).pointsPerUnit
            let moved = hold.drag.moved(to: place, snaps: snaps, reach: Double(Self.decalSnap) / scale)
            if moved != hold.now {
                // Stopping on the middle of the face, across or up, is felt.
                if snaps, (moved.offset.x == 0 && hold.now.offset.x != 0)
                    || (moved.offset.y == 0 && hold.now.offset.y != 0) { Haptics.alignment() }
                // And so is coming square to the face, among the steps of
                // a turn.
                if snaps, moved.rotation != hold.now.rotation, moved.rotation.truncatingRemainder(dividingBy: 90) == 0 {
                    Haptics.detent()
                }
                hold.now = moved
                preview(contents(of: hold))
            }
            decalHold = hold
        }
        guard ended else { return }
        decalHold = nil
        guard hold.now != hold.drag.start else { return }
        let changed = contents(of: hold)
        let action = switch hold.drag.handle {
        case .body: "Move Decal"
        case .corner: "Resize Decal"
        case .turn: "Rotate Decal"
        }
        var took = false
        commit?(action) { document in
            // Only in the history the drag started from.
            guard document == hold.base else { return }
            document = changed
            took = true
        }
        if !took { preview(hold.base) }
    }

    /// Escape with a decal held: it goes back to where it was, and the rest
    /// of the drag moves nothing. True when there was one.
    func cancelDecalDrag() -> Bool {
        guard let hold = decalHold else { return false }
        decalHold = nil
        if hold.now != hold.drag.start { preview(hold.base) }
        return true
    }
}

/// The selected decal's outline, with a handle at each corner to size it by
/// and a knob above it to turn it by, drawn over the canvas.
struct DecalHandles: View {
    var session: DocumentSession
    var placement: DecalPlacement
    var viewpoint: Viewpoint
    var isHeld: Bool

    private static let tint = Color(red: 0.25, green: 0.45, blue: 1)

    var body: some View {
        GeometryReader { geometry in
            let projection = viewpoint.screenProjection(in: geometry.size, model: session.model)
            let stem = session.decalHandles(of: placement, in: projection).stem
            let outline = placement.outline().map { seen($0.position, $0.normal, projection) }
            let corners = placement.corners.map { seen(placement.frame.point(at: $0), projection) }
            let top = seen(placement.frame.point(at: placement.turnHandle(stem: 0)), projection)
            let knob = seen(placement.frame.point(at: placement.turnHandle(stem: stem)), projection)
            if outline.contains(where: { $0 != nil }) {
                ZStack {
                    // What of its edge is on the side of the solid that is seen.
                    Path { path in
                        for (index, point) in outline.enumerated() {
                            guard let point, let next = outline[(index + 1) % outline.count] else { continue }
                            path.move(to: point)
                            path.addLine(to: next)
                        }
                    }
                    .stroke(Self.tint, style: StrokeStyle(lineWidth: isHeld ? 2 : 1.5, lineCap: .round))
                    if let top, let knob {
                        Path { path in
                            path.move(to: top)
                            path.addLine(to: knob)
                        }
                        .stroke(Self.tint, lineWidth: 1)
                        Circle()
                            .fill(.white)
                            .overlay(Circle().stroke(Self.tint, lineWidth: 1.5))
                            .frame(width: 10, height: 10)
                            .position(knob)
                    }
                    ForEach(Array(corners.enumerated()), id: \.offset) { _, corner in
                        if let corner {
                            Rectangle()
                                .fill(.white)
                                .overlay(Rectangle().stroke(Self.tint, lineWidth: 1.5))
                                .frame(width: 8, height: 8)
                                .position(corner)
                        }
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func seen(
        _ point: (position: SIMD3<Double>, normal: SIMD3<Double>), _ projection: ScreenProjection
    ) -> CGPoint? {
        seen(point.position, point.normal, projection)
    }

    private func seen(_ position: SIMD3<Double>, _ normal: SIMD3<Double>, _ projection: ScreenProjection) -> CGPoint? {
        projection.seen(position, normal).map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
    }
}

extension DocumentView {
    /// Whether the key that lets a held decal go anywhere — Command — is
    /// down: no stopping on the middle of the face, on tenths or on steps
    /// of fifteen degrees.
    static var dragsFreely: Bool {
        #if os(macOS)
        NSEvent.modifierFlags.contains(.command)
        #else
        false
        #endif
    }
}

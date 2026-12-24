// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// Sizing a fillet or a chamfer by hand. Select one and an arrow stands
// halfway across one of its rounded or beveled faces, pointing into the
// solid (round a circle, on the side turned to the eye):
// drag it in and the blend grows, back out and it shrinks, the face keeping
// under the arrow as it goes (exactly so on a square edge). While the button
// is down the history is shown as it would be and the size is written beside
// the arrow; the release puts it in the document as one step, as the
// inspector's Radius or Distance would. The arrow is the canvas's own (see
// `CanvasHandles`), drawn over the model as the extrusion's is.

/// The arrow on the one fillet or chamfer selected.
struct BlendArrow: Equatable {
    var id: UUID
    /// Where it stands on the blend's face, and which way is into the solid,
    /// in the document.
    var anchor: SIMD3<Double>
    var axis: SIMD3<Double>
    /// The radius or distance it is set to.
    var size: Double
    var isFillet: Bool

    /// How much the size grows for each millimeter the arrow is pulled in:
    /// what keeps the face under the arrow on a square edge, where the middle
    /// of a round sinks √2 − 1 of its radius and the middle of a bevel half
    /// of √2 times its distance.
    var sizePerMillimeter: Double { isFillet ? 1 / (2.0.squareRoot() - 1) : 2.0.squareRoot() }
}

/// The arrow held by the pointer, between the press and the release.
struct BlendHold {
    var start: BlendArrow
    /// The history the drag started from.
    var base: DocumentContents
    /// How far along the arrow the press took hold of it.
    var grip: Double
    /// How far in it has been pulled since, and the size that makes.
    var along = 0.0
    var size: Double
}

extension DocumentSession {
    /// The arrow on the one fillet or chamfer selected, while the solid it
    /// made is drawn and nothing else has the canvas.
    func blendArrow(in contents: DocumentContents) -> BlendArrow? {
        // A body picked whole is the body, not the fillet it ends in.
        guard editing == nil, !hasTool, planePick == nil, placedDecal == nil,
              selection.count == 1, let id = selection.first, !bodySelection.contains(id),
              let feature = contents.feature(id), !feature.isSuppressed
        else { return nil }
        if let hold = blendHold, hold.start.id == id {
            var held = hold.start
            held.anchor += held.axis * hold.along
            held.size = hold.size
            return held
        }
        let blend: Feature.Blend
        let isFillet: Bool
        switch feature.kind {
        case let .fillet(made): blend = made; isFillet = true
        case let .chamfer(made): blend = made; isFillet = false
        default: return nil
        }
        // Its own faces are called after it: "Fillet.round_…", "Chamfer.bevel_…".
        let prefix = "\(feature.name).\(isFillet ? "round" : "bevel")_"
        guard let part = evaluation.partID(of: id), let topology = evaluation.partSources[part]?.topology,
              let mesh = model.parts.first(where: { $0.id == part })?.mesh
        else { return nil }
        // The face whose name comes first, which is the same face however
        // big the blend is made, where the order of the faces may not be.
        let named = topology.faces.enumerated().compactMap { index, face in
            face.names.filter { $0.hasPrefix(prefix) }.min().map { (name: $0, number: UInt32(index + 1)) }
        }
        guard let number = named.min(by: { $0.name < $1.name })?.number else { return nil }
        // Its triangles, and the middle of the face, each weighed by its
        // area so that how finely it was cut up does not lean it.
        var triangles = [(corners: [SIMD3<Double>], normals: [SIMD3<Double>])]()
        var middle = SIMD3<Double>.zero, area = 0.0
        for at in stride(from: 0, to: mesh.indices.count - 2, by: 3) {
            let vertices = (0..<3).map { mesh.vertices[Int(mesh.indices[at + $0])] }
            guard vertices.allSatisfy({ $0.faceID == number }) else { continue }
            let corners = vertices.map { SIMD3<Double>($0.position) }
            let twice = simd_length(simd_cross(corners[1] - corners[0], corners[2] - corners[0]))
            guard twice > 0 else { continue }
            triangles.append((corners, vertices.map { SIMD3<Double>($0.normal) }))
            middle += (corners[0] + corners[1] + corners[2]) / 3 * twice
            area += twice
        }
        guard area > 0 else { return nil }
        middle /= area
        // On the face itself, which the middle of a round is not: the point
        // of it nearest the middle, which on a round or a bevel along an edge
        // is halfway across it. Round a circle every point of it is about as
        // near, and the one turned most toward the eye is taken.
        let found = triangles.map { triangle in
            let (point, weights) = Self.nearest(to: middle, on: triangle.corners)
            let normal = triangle.normals[0] * weights.x + triangle.normals[1] * weights.y + triangle.normals[2] * weights.z
            return (point: point, normal: normal, distance: simd_distance(point, middle))
        }
        guard let nearest = found.map(\.distance).min() else { return nil }
        let toEye = SIMD3<Double>(viewpoint.direction)
        guard let chosen = found.filter({ $0.distance <= nearest * 1.03 + 1e-6 && simd_length($0.normal) > 1e-9 })
            .max(by: { simd_dot(simd_normalize($0.normal), toEye) < simd_dot(simd_normalize($1.normal), toEye) })
        else { return nil }
        // Round a circle that point is at one side of the face, nearest the
        // circle's middle: halfway across is found from the face about it,
        // which reaches both sides once the blend's size is taken in.
        var anchor = chosen.point, normal = chosen.normal
        let points = mesh.vertices.filter { $0.faceID == number }.map { SIMD3<Double>($0.position) }
        let largest = ([blend.size, blend.secondSize ?? 0, blend.endSize ?? 0, blend.endSecondSize ?? 0]
            + (blend.sizes ?? [])).max() ?? blend.size
        for _ in 0..<3 {
            let near = points.filter { simd_distance($0, anchor) <= 2.5 * largest }
            guard near.count >= 3 else { break }
            let local = near.reduce(.zero, +) / Double(near.count)
            guard let best = triangles.map({ triangle -> (point: SIMD3<Double>, normal: SIMD3<Double>, distance: Double) in
                let (point, weights) = Self.nearest(to: local, on: triangle.corners)
                let normal = triangle.normals[0] * weights.x + triangle.normals[1] * weights.y + triangle.normals[2] * weights.z
                return (point, normal, simd_distance(point, local))
            }).min(by: { $0.distance < $1.distance }), simd_length(best.normal) > 1e-9 else { break }
            anchor = best.point
            normal = best.normal
        }
        let axis = -simd_normalize(normal)
        return BlendArrow(id: id, anchor: anchor, axis: axis, size: blend.size, isFillet: isFillet)
    }

    /// The point of a triangle nearest `p`, and how much of each corner it
    /// is made of (Ericson, Real-Time Collision Detection, 5.1.5).
    private static func nearest(to p: SIMD3<Double>, on t: [SIMD3<Double>]) -> (SIMD3<Double>, SIMD3<Double>) {
        let a = t[0], b = t[1], c = t[2]
        let ab = b - a, ac = c - a, ap = p - a
        let d1 = simd_dot(ab, ap), d2 = simd_dot(ac, ap)
        if d1 <= 0, d2 <= 0 { return (a, SIMD3(1, 0, 0)) }
        let bp = p - b
        let d3 = simd_dot(ab, bp), d4 = simd_dot(ac, bp)
        if d3 >= 0, d4 <= d3 { return (b, SIMD3(0, 1, 0)) }
        let vc = d1 * d4 - d3 * d2
        if vc <= 0, d1 >= 0, d3 <= 0 {
            let v = d1 / (d1 - d3)
            return (a + ab * v, SIMD3(1 - v, v, 0))
        }
        let cp = p - c
        let d5 = simd_dot(ab, cp), d6 = simd_dot(ac, cp)
        if d6 >= 0, d5 <= d6 { return (c, SIMD3(0, 0, 1)) }
        let vb = d5 * d2 - d1 * d6
        if vb <= 0, d2 >= 0, d6 <= 0 {
            let w = d2 / (d2 - d6)
            return (a + ac * w, SIMD3(1 - w, 0, w))
        }
        let va = d3 * d6 - d5 * d4
        if va <= 0, d4 - d3 >= 0, d5 - d6 >= 0 {
            let w = (d4 - d3) / ((d4 - d3) + (d5 - d6))
            return (b + (c - b) * w, SIMD3(0, 1 - w, w))
        }
        let denominator = 1 / (va + vb + vc)
        let v = vb * denominator, w = vc * denominator
        return (a + ab * v + ac * w, SIMD3(1 - v - w, v, w))
    }

    /// Whether a click is on the arrow, which keeps the blend selected.
    func blendClick(at point: CGPoint, in size: CGSize, contents: DocumentContents) -> Bool {
        guard let arrow = blendArrow(in: contents),
              let at = viewpoint.project(SIMD3<Float>(arrow.anchor), in: size, model: model)
        else { return false }
        return hypot(at.x - point.x, at.y - point.y) <= Self.handleReach
    }

    /// The button went down on the canvas. True when it took hold of the
    /// arrow, which makes the drag that follows a change of size rather than
    /// an orbit or a lasso.
    func blendPress(at point: CGPoint, in size: CGSize, contents: DocumentContents) -> Bool {
        blendHold = nil
        guard blendClick(at: point, in: size, contents: contents), let arrow = blendArrow(in: contents),
              let grip = distance(along: arrow, under: point, in: size)
        else { return false }
        blendHold = BlendHold(start: arrow, base: contents, grip: grip, size: arrow.size)
        return true
    }

    /// The pointer moved with the arrow held. `snaps` is off while the key
    /// that lets it go anywhere is down.
    func blendDrag(to point: CGPoint, in size: CGSize, ended: Bool, snaps: Bool = true) {
        guard var hold = blendHold else { return }
        if let at = distance(along: hold.start, under: point, in: size) {
            let start = hold.start
            // To a tenth of a millimeter, so the numbers that come out are
            // ones to read, and never down to nothing.
            let least = 0.1
            let raw = start.size + (at - hold.grip) * start.sizePerMillimeter
            var grown = (raw * 10).rounded() / 10
            var isFelt = false
            if snaps {
                // Onto a round number from near one, which is felt.
                let perPoint = unitsPerPoint(at: start.anchor, in: size) * start.sizePerMillimeter
                let pulled = DragSteps.caught(raw, from: hold.size, unitsPerPoint: perPoint, fine: least)
                grown = pulled.value
                isFelt = pulled.landed && grown > least
            }
            grown = max(least, grown)
            // And so is the least it goes to, on coming to it.
            if snaps, grown == least, hold.size != least { isFelt = true }
            if isFelt { Haptics.detent() }
            hold.along = (grown - start.size) / start.sizePerMillimeter
            let changed = grown != hold.size
            hold.size = grown
            blendHold = hold
            if changed { preview(contents(of: hold)) }
        }
        guard ended else { return }
        blendHold = nil
        guard hold.size != hold.start.size else { return }
        let changed = contents(of: hold)
        var took = false
        commit?(hold.start.isFillet ? "Fillet Radius" : "Chamfer Distance") { document in
            // Only in the history the drag started from.
            guard document == hold.base else { return }
            document = changed
            took = true
        }
        if !took { preview(hold.base) }
    }

    /// Escape with the arrow held: the size goes back, and the rest of the
    /// drag changes nothing. True when it was held.
    func cancelBlendDrag() -> Bool {
        guard let hold = blendHold else { return false }
        blendHold = nil
        if hold.size != hold.start.size { preview(hold.base) }
        return true
    }

    /// The history with the blend at the held size: every size it has grown
    /// in step, so that a chamfer's two distances or a round's radius at each
    /// end keep to one another.
    private func contents(of hold: BlendHold) -> DocumentContents {
        var contents = hold.base
        guard let index = contents.features.firstIndex(where: { $0.id == hold.start.id }) else { return contents }
        let ratio = hold.start.size > 0 ? hold.size / hold.start.size : 1
        func grown(_ blend: Feature.Blend) -> Feature.Blend {
            var blend = blend
            blend.size = hold.size
            blend.secondSize = blend.secondSize.map { $0 * ratio }
            blend.sizes = blend.sizes?.map { $0 * ratio }
            blend.endSize = blend.endSize.map { $0 * ratio }
            blend.endSecondSize = blend.endSecondSize.map { $0 * ratio }
            return blend
        }
        var feature = contents.features[index]
        switch feature.kind {
        case let .fillet(blend): feature.kind = .fillet(grown(blend))
        case let .chamfer(blend): feature.kind = .chamfer(grown(blend))
        default: return contents
        }
        // What was dragged is what it is now: no calculation says otherwise.
        let size = hold.start.isFillet ? "Radius" : "Length"
        for name in [size, "End \(size)", "Second Length", "End Second Length"] {
            feature.formulas[Feature.formulaKey(name)] = nil
        }
        contents.features[index] = feature
        return contents
    }

    /// How far along the arrow's line, from where it stands, the point under
    /// the pointer is: where the line comes nearest the pointer's ray.
    private func distance(along arrow: BlendArrow, under point: CGPoint, in size: CGSize) -> Double? {
        let ray = viewpoint.ray(through: point, in: size, model: model)
        let origin = SIMD3<Double>(ray.origin), sight = simd_normalize(SIMD3<Double>(ray.direction))
        let across = simd_dot(arrow.axis, sight)
        let denominator = 1 - across * across
        // Seen end on, the arrow says nothing of how far.
        guard denominator > 0.02 else { return nil }
        let offset = arrow.anchor - origin
        return (across * simd_dot(sight, offset) - simd_dot(arrow.axis, offset)) / denominator
    }
}

/// The size the arrow sets, beside it while it is held.
struct BlendReadout: View {
    var arrow: BlendArrow
    var viewpoint: Viewpoint
    var model: DimensionalModel
    @Environment(\.lengthUnit) private var lengthUnit

    var body: some View {
        GeometryReader { geometry in
            let projection = viewpoint.screenProjection(in: geometry.size, model: model)
            if let at = projection.project(SIMD3<Float>(arrow.anchor)) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text((arrow.isFillet ? "R " : "") + LengthUnit.number(lengthUnit.length(arrow.size), digits: max(2, lengthUnit.usualPlaces)))
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    Text(lengthUnit.symbol).font(.system(size: 9, weight: .semibold))
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(HandleColor.swiftUI(HandleColor.lit), lineWidth: 2.5)
                )
                .fixedSize()
                .position(x: CGFloat(at.x) + 34, y: CGFloat(at.y) + 22)
            }
        }
        .allowsHitTesting(false)
    }
}

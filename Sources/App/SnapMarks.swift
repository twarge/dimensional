// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import simd
import SwiftUI

// What a thing in hand is lined up with, drawn over the canvas while it is
// held (BodyDrag.swift, Snapping.swift): a center line through holes in
// line, a dot on corners together, and a pill by the pointer that says it
// in words. The faces themselves are lit by the canvas, as picked ones are.
// See docs/design/assembly.md, "What a snap looks like".

extension DocumentSession {
    /// What the thing in hand is lined up with, in words: "On Base · level
    /// · hole in line". Nil while it is lined up with nothing.
    var snapWords: String? {
        guard let hold = snapHold, !hold.snaps.isEmpty else { return nil }
        var words = [String]()
        for snap in hold.snaps {
            let said: String
            switch snap.kind {
            case .touching:
                // The first says what it is on; after that the kind is enough.
                let name = evaluation.featureIDs[snap.fixed.part]
                    .flatMap { hold.known.thing(holding: $0, in: hold.scope) }.map { hold.known.label(of: $0) }
                said = words.isEmpty ? "On \(name ?? "Face")" : "against \(name ?? "a face")"
            case .flush:
                said = snap.moving.isDatum
                    ? (words.isEmpty ? "Origins Level" : "origins level") : (words.isEmpty ? "Level" : "level")
            case .coaxial:
                if snap.moving.isDatum {
                    said = words.isEmpty ? "Axes in Line" : "axes in line"
                } else if case .axis = snap.fixed.shape {
                    said = words.isEmpty ? "In Line" : "hole in line"
                } else {
                    said = words.isEmpty ? "Along Edge" : "along edge"
                }
            case .point:
                said = snap.moving.isDatum
                    ? (words.isEmpty ? "On Origin" : "on origin") : (words.isEmpty ? "On Corner" : "corner")
            case .square:
                said = words.isEmpty ? "Squared" : "squared"
            }
            // Each said once, however many there are of it.
            if !words.contains(where: { $0.lowercased() == said.lowercased() }) { words.append(said) }
        }
        return words.joined(separator: " · ")
    }
}

/// The marks of the snaps in force, and the pill that names them.
struct SnapMarks: View {
    var hold: ThingHold
    var words: String?
    var viewpoint: Viewpoint
    var model: DimensionalModel
    /// How much further down the pill is, to be clear of another by the
    /// pointer: the gizmo's, which says how far its handle has gone.
    var wordsBelow: CGFloat = 0

    var body: some View {
        GeometryReader { geometry in
            let projection = viewpoint.screenProjection(in: geometry.size, model: model)
            ZStack {
                ForEach(Array(hold.snaps.enumerated()), id: \.offset) { _, snap in
                    mark(snap, projection)
                }
                if let words, let at = Self.seen(hold.delta.place(hold.grip), projection) {
                    Text(words)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(HandleColor.swiftUI(HandleColor.lit), lineWidth: 2)
                        )
                        .fixedSize()
                        // By its corner, so that however much it says it
                        // starts beside the pointer and not over it.
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .offset(x: at.x + 16, y: at.y + 16 + wordsBelow)
                }
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func mark(_ snap: Snap, _ projection: ScreenProjection) -> some View {
        let accent = HandleColor.swiftUI(HandleColor.lit)
        switch (snap.kind, snap.fixed.shape) {
        case let (.coaxial, .axis(at, way, _, _)):
            // A center line through both: from the hole's own point to
            // the far side of the thing in hand, and a little past each.
            let middle = simd_dot(hold.delta.place(hold.center) - at, way)
            let past = max(hold.size * 0.25, 1e-6)
            let from = at + way * (min(0, middle - hold.size) - past), to = at + way * (max(0, middle + hold.size) + past)
            if let a = Self.seen(from, projection), let b = Self.seen(to, projection) {
                Path { $0.move(to: a); $0.addLine(to: b) }
                    .stroke(accent, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [8, 3, 2, 3]))
            }
        case let (.coaxial, .line(from, to)):
            if let a = Self.seen(from, projection), let b = Self.seen(to, projection) {
                Path { $0.move(to: a); $0.addLine(to: b) }
                    .stroke(accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
        case let (.flush, .plane(at, normal)) where snap.fixed.isDatum:
            // An origin plane has no face to light: a square of it, about
            // where the thing is.
            let middle = hold.delta.place(hold.center)
            let foot = middle - normal * simd_dot(middle - at, normal)
            let (u, v) = Self.across(normal)
            let half = hold.size * 0.9
            let corners = [foot + (u + v) * half, foot + (u - v) * half, foot - (u + v) * half, foot - (u - v) * half]
                .compactMap { Self.seen($0, projection) }
            if corners.count == 4 {
                Path { $0.addLines(corners); $0.closeSubpath() }.fill(accent.opacity(0.08))
                Path { $0.addLines(corners); $0.closeSubpath() }
                    .stroke(accent, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [6, 4]))
            }
        case let (.point, .point(at)):
            if let p = Self.seen(at, projection) {
                Circle().fill(.white).frame(width: 9, height: 9).position(p)
                Circle().stroke(accent, lineWidth: 2.5).frame(width: 9, height: 9).position(p)
            }
        default:
            EmptyView()
        }
    }

    /// Two directions square to `normal` and to one another.
    private static func across(_ normal: SIMD3<Double>) -> (SIMD3<Double>, SIMD3<Double>) {
        let aside = abs(normal.z) < 0.9 ? SIMD3<Double>(0, 0, 1) : SIMD3(1, 0, 0)
        let u = simd_normalize(simd_cross(normal, aside))
        return (u, simd_cross(normal, u))
    }

    private static func seen(_ q: SIMD3<Double>, _ projection: ScreenProjection) -> CGPoint? {
        projection.project(SIMD3<Float>(q)).map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
    }
}

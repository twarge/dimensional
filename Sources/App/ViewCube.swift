// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

/// A small cube in the corner that turns with the model and says which way
/// up it is. Its edges and corners are cut back into faces of their own, so
/// there are twenty-six places to click: six faces named for the views that
/// look at them, twelve edges for the views between two, and eight corners
/// for the views between three. The corners are cut deeper than the edges,
/// into hexagons that leave each face an octagon, so a corner is as easy to
/// hit as a face. The three axes run out from its far corner.
struct ViewCube: View {
    var viewpoint: Viewpoint
    /// Called with the way a clicked facet faces, for the view to look from
    /// there (`Turntable.turned(toLookFrom:)`).
    var onPick: (SIMD3<Float>) -> Void

    @State private var hovered: Int?
    @Environment(\.colorScheme) private var scheme

    private static let side: CGFloat = 136
    /// Half a cube edge, in points.
    private static let half: CGFloat = 26
    /// How far the edges are cut back, and the corners, as a part of half an
    /// edge: the corners past where the edges' cuts meet (1.5 times theirs).
    private static let edgeCut: Float = 0.22
    private static let cornerCut: Float = 0.7

    /// One flat piece of the cube: a face, a cut edge or a cut corner.
    private struct Facet {
        /// Which way it faces; each part is -1, 0 or 1.
        var toward: SIMD3<Float>
        /// Its outline, for a cube of unit half-edge.
        var outline: [SIMD3<Float>]
        /// A face's name, and which way the name's top points.
        var title: String?
        var up = SIMD3<Float>(0, 0, 1)

        var normal: SIMD3<Float> { simd_normalize(toward) }
    }

    private static let facets: [Facet] = {
        let named: [(ViewPreset, SIMD3<Float>, SIMD3<Float>)] = [
            (.front, SIMD3(0, -1, 0), SIMD3(0, 0, 1)),
            (.rear, SIMD3(0, 1, 0), SIMD3(0, 0, 1)),
            (.right, SIMD3(1, 0, 0), SIMD3(0, 0, 1)),
            (.left, SIMD3(-1, 0, 0), SIMD3(0, 0, 1)),
            (.top, SIMD3(0, 0, 1), SIMD3(0, 1, 0)),
            (.bottom, SIMD3(0, 0, -1), SIMD3(0, -1, 0)),
        ]
        var all = named.map { Facet(toward: $1, outline: [], title: $0.title, up: $2) }
        let units = [SIMD3<Float>(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)]
        // An edge joins two faces.
        for along in 0..<3 {
            let first = units[(along + 1) % 3], second = units[(along + 2) % 3]
            for a in [Float(-1), 1] {
                for b in [Float(-1), 1] {
                    all.append(Facet(toward: first * a + second * b, outline: []))
                }
            }
        }
        // A corner joins three.
        for x in [Float(-1), 1] {
            for y in [Float(-1), 1] {
                for z in [Float(-1), 1] {
                    all.append(Facet(toward: SIMD3(x, y, z), outline: []))
                }
            }
        }
        let towards = all.map(\.toward)
        for index in all.indices {
            all[index].outline = outline(of: all[index].toward, cutBy: towards)
        }
        return all
    }()

    /// How far out the plane of a facet facing `toward` lies: a point `p` of
    /// the cube has `dot(p, toward)` no more than this, for a cube of unit
    /// half-edge.
    private static func reach(_ toward: SIMD3<Float>) -> Float {
        switch simd_reduce_add(abs(toward)) {
        case 1: 1
        case 2: 2 - edgeCut
        default: 3 - cornerCut
        }
    }

    /// The outline of the facet facing `toward`: its plane, cut back by the
    /// planes of all the others. The cube is the space inside every plane,
    /// so what is left of each is the facet.
    private static func outline(of toward: SIMD3<Float>, cutBy others: [SIMD3<Float>]) -> [SIMD3<Float>] {
        let normal = simd_normalize(toward)
        let across = simd_normalize(simd_cross(normal, abs(normal.z) < 0.9 ? SIMD3(0, 0, 1) : SIMD3(0, 1, 0)))
        let up = simd_cross(normal, across)
        let center = toward * (reach(toward) / simd_length_squared(toward))
        // A square in the plane, larger than the cube, to cut down.
        let square: [(Float, Float)] = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
        var outline = square.map { center + (across * $0.0 + up * $0.1) * 4 }
        for other in others where other != toward {
            let limit = reach(other)
            var kept = [SIMD3<Float>]()
            for (index, point) in outline.enumerated() {
                let next = outline[(index + 1) % outline.count]
                let here = simd_dot(point, other) - limit, there = simd_dot(next, other) - limit
                if here <= 1e-5 { kept.append(point) }
                if (here < -1e-5 && there > 1e-5) || (here > 1e-5 && there < -1e-5) {
                    kept.append(point + (next - point) * (here / (here - there)))
                }
            }
            outline = kept
        }
        return outline
    }

    /// The camera's right and up, as the canvas has them.
    private var basis: (right: SIMD3<Float>, up: SIMD3<Float>, toward: SIMD3<Float>) {
        viewpoint.turntable.screenAxes
    }

    /// A direction in the model as a step on screen, y down, for a cube of
    /// unit half-edge.
    private func flat(_ vector: SIMD3<Float>) -> CGVector {
        let basis = basis
        return CGVector(dx: CGFloat(simd_dot(vector, basis.right)), dy: -CGFloat(simd_dot(vector, basis.up)))
    }

    private func place(_ point: SIMD3<Float>) -> CGPoint {
        let step = flat(point)
        // A little low and right of center, leaving room for the Z axis.
        return CGPoint(x: Self.side / 2 + 3 + step.dx * Self.half, y: Self.side / 2 + 3 + step.dy * Self.half)
    }

    private func path(of facet: Facet) -> Path {
        var path = Path()
        path.addLines(facet.outline.map(place))
        path.closeSubpath()
        return path
    }

    /// The facets that face the eye. The cube is convex, so none of them
    /// hides another and the order does not matter.
    private var visible: [Int] {
        let toward = basis.toward
        return Self.facets.indices.filter { simd_dot(Self.facets[$0].normal, toward) > 0.02 }
    }

    private func facet(at point: CGPoint) -> Int? {
        visible.first { path(of: Self.facets[$0]).contains(point) }
    }

    var body: some View {
        let palette = CanvasPalette(scheme)
        Canvas { context, _ in
            let toward = basis.toward
            // The axes stand a little clear of the corner furthest left,
            // front and down, each running beside one of its edges. One on
            // the far side of the cube is drawn before it, to be hidden by
            // it; one on the near side after.
            let origin = SIMD3<Float>(repeating: -1.28)
            let axes: [(SIMD3<Float>, Color, String)] = [
                (SIMD3(1, 0, 0), palette.cubeAxes[0], "X"),
                (SIMD3(0, 1, 0), palette.cubeAxes[1], "Y"),
                (SIMD3(0, 0, 1), palette.cubeAxes[2], "Z"),
            ]
            let length: Float = 2.6
            @MainActor func draw(near: Bool) {
                for (axis, color, name) in axes
                where (simd_dot(origin + axis * (length / 2), toward) > 0) == near {
                    var line = Path()
                    line.move(to: place(origin))
                    line.addLine(to: place(origin + axis * length))
                    context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    // Seen end on, its name would sit on top of the others.
                    guard abs(simd_dot(axis, toward)) < 0.95 else { continue }
                    context.draw(
                        Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(color),
                        at: place(origin + axis * (length + 0.32))
                    )
                }
            }
            draw(near: false)

            for index in visible {
                let facet = Self.facets[index]
                let path = path(of: facet)
                // Lighter the more squarely it faces the eye, and the cuts
                // a shade off the faces so they read as bevels.
                let facing = Double(simd_dot(facet.normal, toward))
                let base = facet.title == nil ? palette.cubeBevel : palette.cubeFace
                let white = hovered == index ? palette.cubeHovered : base + palette.cubeFacing * facing
                context.fill(path, with: .color(Color(white: white)))
                context.stroke(
                    path, with: .color(Color(white: palette.cubeEdge)), style: StrokeStyle(lineWidth: 1, lineJoin: .round)
                )

                guard let title = facet.title else { continue }
                // The name lies in the face: one affine map takes flat text
                // to the face as it is seen.
                let across = flat(simd_cross(facet.up, facet.toward))
                let up = flat(facet.up)
                let center = place(facet.toward)
                var label = context
                label.concatenate(CGAffineTransform(
                    a: across.dx, b: across.dy, c: -up.dx, d: -up.dy, tx: center.x, ty: center.y
                ))
                label.draw(
                    Text(title).font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color(white: hovered == index ? palette.cubeNameHovered : palette.cubeName)),
                    at: .zero
                )
            }
            draw(near: true)
        }
        .frame(width: Self.side, height: Self.side)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case let .active(point): hovered = facet(at: point)
            case .ended: hovered = nil
            }
        }
        .onTapGesture { point in
            if let index = facet(at: point) {
                onPick(Self.facets[index].toward)
            }
        }
        .help("Click a face, edge or corner to look at it. Drag the cube to move it.")
        .accessibilityLabel("View cube")
    }
}

extension Preference {
    /// Whether the view cube stands over the canvas: View ▸ View Cube.
    static let showsViewCube = "showsViewCube"
    /// The standard view Home turns to, by `ViewPreset`'s name: chosen in
    /// Home's menu on the right rail, and Dimetric until another is.
    static let homeView = "homeView"
}

/// Where the view cube stands over the canvas: in the top right corner
/// until it is dragged somewhere else, and then there, in every window and
/// the next time the app opens. It is kept as how far it is from that
/// corner, so it stays by the corner as the window changes size, and it is
/// always wholly inside the canvas: dragged back into the corner, it is
/// home again.
struct MovedFromCorner: ViewModifier {
    @AppStorage(Preference.viewCubeLeft) private var left = 0.0
    @AppStorage(Preference.viewCubeDown) private var down = 0.0
    /// How far the drag under way has taken it.
    @GestureState private var dragged = CGSize.zero
    /// The room it has, and its own size.
    @State private var room = CGSize.zero
    @State private var size = CGSize.zero

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
            .offset(kept(dragged))
            // A click on a face still turns the view to it; a drag moves
            // the cube. Measured in the window, which does not move with it.
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .global)
                    .updating($dragged) { drag, dragged, _ in dragged = drag.translation }
                    .onEnded { drag in
                        let offset = kept(drag.translation)
                        left = -offset.width
                        down = offset.height
                    }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .onGeometryChange(for: CGSize.self, of: \.size) { room = $0 }
    }

    /// Where it is from the corner, moved by `drag`, and brought back
    /// inside the room if that would take it out.
    private func kept(_ drag: CGSize) -> CGSize {
        let offset = CGSize(width: -left + drag.width, height: down + drag.height)
        // Until the room is known, where it was put.
        guard room.width > 0, room.height > 0 else { return offset }
        return CGSize(
            width: min(0, max(size.width - room.width, offset.width)),
            height: max(0, min(room.height - size.height, offset.height))
        )
    }
}

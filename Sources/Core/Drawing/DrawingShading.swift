// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// Shaded views. A view of a drawing is lines; shaded, it has the part
// behind them as well: each solid's faces in their own color, lit from
// over the viewer's left shoulder, as a picture the lines are drawn over.
//
// The picture is made here, by the means a decal's is (`DrawingDecals`):
// the triangles of what is drawn, as the view sees them, gone over a pixel
// at a time and the nearest kept. So it is the same picture in the window,
// the PDF and the SVG, it needs no graphics card, and it is made with the
// view's lines, away from the main thread, and kept for as long as they are.
//
// It is a wash and not a rendering. A drawing is read by its lines and its
// figures, so the color is laid on thinly: the darkest face of a black
// part still leaves a black line standing on it. Nothing is smoothed at the
// picture's edge either, since the part's outline is drawn over it and is
// wider than a pixel is.

enum DrawingShading {
    /// The most pixels along the longer side of a view's picture. Shading
    /// turns slowly across a face, and every sharp change in it lies under
    /// a line, so it need not be as fine as the lines are.
    static let largestSide = 1536

    /// The way to the light, across the view, up it and towards the
    /// viewer: from above and to the left, as a technical illustration is
    /// lit, so that of a block seen cornerwise the top is the lightest
    /// face, the left the next and the right the darkest.
    static let light = simd_normalize(SIMD3<Float>(-0.35, 0.55, 0.76))

    /// How bright a face turned from the light is, of one that faces it.
    static let ambient: Float = 0.55

    /// How much of the lit color is laid on the paper; the rest is the
    /// paper's white.
    static let strength: Float = 0.6

    /// The solids of `sources` as the view through `frame` shows them, as
    /// one picture, clear wherever none of them is. `origin` is the point
    /// of the model that lands on the view's own origin. Cut at `section`,
    /// it is of what the plane left, the cut faces in each solid's color.
    /// Nothing, where there is nothing to see.
    static func project(
        _ sources: [DrawingSource], frame: DrawingFrame, origin: SIMD3<Double>, section: SectionPlane? = nil
    ) -> [ProjectedDecal] {
        // What there is to draw, and the one color it is drawn in where
        // that is not its own: a cut face is made without one.
        var meshes = [(mesh: DimensionalMesh, color: SIMD3<Float>?)]()
        for source in sources {
            guard let section else {
                meshes.append((source.mesh, nil))
                continue
            }
            let body = HiddenLine.cut(source, by: section)
            meshes.append((body.mesh, nil))
            if let cap = body.cap { meshes.append((cap, source.mesh.vertices.first?.color)) }
        }

        let right = SIMD3<Float>(frame.right), up = SIMD3<Float>(frame.up)
        let toward = SIMD3<Float>(simd_normalize(frame.toward))
        let center = SIMD3<Float>(origin)
        // Every corner on the view: across, up, and how near the viewer.
        var low = SIMD2<Float>(repeating: .greatestFiniteMagnitude), high = -low
        let seen: [[SIMD3<Float>]] = meshes.map { item in
            let points = item.mesh.vertices.map { vertex -> SIMD3<Float> in
                let offset = vertex.position - center
                return SIMD3(simd_dot(offset, right), simd_dot(offset, up), simd_dot(offset, toward))
            }
            // Of the corners its triangles use: a cut leaves some behind.
            for index in item.mesh.indices {
                let point = points[Int(index)]
                low = simd_min(low, SIMD2(point.x, point.y))
                high = simd_max(high, SIMD2(point.x, point.y))
            }
            return points
        }
        let span = high - low
        guard span.x > 1e-6, span.y > 1e-6 else { return [] }

        // A pixel to spare all round, so that the outline is not cut off.
        let density = Float(largestSide - 2) / Swift.max(span.x, span.y)
        low -= SIMD2(repeating: 1 / density)
        let width = Swift.max(1, Int((span.x * density).rounded(.up)) + 2)
        let height = Swift.max(1, Int((span.y * density).rounded(.up)) + 2)
        high = low + SIMD2(Float(width), Float(height)) / density

        var nearest = [Float](repeating: -.greatestFiniteMagnitude, count: width * height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        var shows = false
        // A triangle takes the pixels a hair past its edges too, so that
        // two that share an edge leave no gap between them; the nearer of
        // them has each such pixel.
        let slack: Float = 5e-4
        nearest.withUnsafeMutableBufferPointer { nearest in
            pixels.withUnsafeMutableBufferPointer { pixels in
                for (item, points) in zip(meshes, seen) {
                    let mesh = item.mesh
                    // Each corner's color as the light leaves it, thinned
                    // towards the paper, out of 255.
                    let tones = mesh.vertices.map { vertex -> SIMD3<Float> in
                        var facing: Float = 1
                        let length = simd_length(vertex.normal)
                        if length > 1e-12 {
                            let normal = vertex.normal / length
                            let turned = SIMD3(simd_dot(normal, right), simd_dot(normal, up), simd_dot(normal, toward))
                            facing = Swift.max(0, simd_dot(turned, light))
                        }
                        let lit = simd_clamp(
                            (item.color ?? vertex.color) * (ambient + (1 - ambient) * facing),
                            SIMD3(repeating: 0), SIMD3(repeating: 1)
                        )
                        return (SIMD3(repeating: 1) - (SIMD3(repeating: 1) - lit) * strength) * 255
                    }
                    let indices = mesh.indices
                    for triangle in stride(from: 0, to: indices.count - 2, by: 3) {
                        let first = Int(indices[triangle]), second = Int(indices[triangle + 1])
                        let third = Int(indices[triangle + 2])
                        // In pixels from the picture's top left corner.
                        let ax = (points[first].x - low.x) * density, ay = (high.y - points[first].y) * density
                        let bx = (points[second].x - low.x) * density, by = (high.y - points[second].y) * density
                        let cx = (points[third].x - low.x) * density, cy = (high.y - points[third].y) * density
                        let area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
                        guard abs(area) > 1e-9 else { continue }
                        // The pixels whose middles its box takes in.
                        let left = Swift.max(0, Int((Swift.min(ax, bx, cx) - 0.5).rounded(.up)))
                        let last = Swift.min(width - 1, Int((Swift.max(ax, bx, cx) - 0.5).rounded(.down)))
                        let top = Swift.max(0, Int((Swift.min(ay, by, cy) - 0.5).rounded(.up)))
                        let bottom = Swift.min(height - 1, Int((Swift.max(ay, by, cy) - 0.5).rounded(.down)))
                        guard left <= last, top <= bottom else { continue }
                        let az = points[first].z, bz = points[second].z, cz = points[third].z
                        let ar = tones[first].x, ag = tones[first].y, ab = tones[first].z
                        let br = tones[second].x, bg = tones[second].y, bb = tones[second].z
                        let cr = tones[third].x, cg = tones[third].y, cb = tones[third].z
                        let inverse = 1 / area
                        // How much of the first and second corners a pixel
                        // further across has.
                        let firstStep = (by - cy) * inverse, secondStep = (cy - ay) * inverse
                        for row in top...bottom {
                            let y = Float(row) + 0.5, x = Float(left) + 0.5
                            var a = ((bx - x) * (cy - y) - (by - y) * (cx - x)) * inverse
                            var b = ((cx - x) * (ay - y) - (cy - y) * (ax - x)) * inverse
                            var pixel = row * width + left
                            for _ in left...last {
                                let c = 1 - a - b
                                if a >= -slack, b >= -slack, c >= -slack {
                                    let depth = a * az + b * bz + c * cz
                                    if depth > nearest[pixel] {
                                        nearest[pixel] = depth
                                        let at = pixel * 4
                                        pixels[at] = UInt8(Swift.min(255, Swift.max(0, a * ar + b * br + c * cr)))
                                        pixels[at + 1] = UInt8(Swift.min(255, Swift.max(0, a * ag + b * bg + c * cg)))
                                        pixels[at + 2] = UInt8(Swift.min(255, Swift.max(0, a * ab + b * bb + c * cb)))
                                        pixels[at + 3] = 255
                                        shows = true
                                    }
                                }
                                a += firstStep
                                b += secondStep
                                pixel += 1
                            }
                        }
                    }
                }
            }
        }
        guard shows else { return [] }
        return [ProjectedDecal(
            id: UUID(), low: SIMD2<Double>(low), high: SIMD2<Double>(high), width: width, height: height,
            pixels: Data(pixels)
        )]
    }
}

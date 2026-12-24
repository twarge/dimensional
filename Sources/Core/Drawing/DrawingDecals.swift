// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CoreGraphics
import Foundation
import ImageIO
import simd

// Decals on a drawing. A view shows a decal where it shows the decal's
// face: looked at from in front, and not behind anything. Lines are told
// seen from hidden by cutting them where they cross (see `HiddenLine`); a
// picture is told pixel by pixel instead. The decal's patch — the face's
// own triangles, cut to the picture — is drawn as the view sees it into a
// picture of its own, each pixel kept only if no triangle of any solid is
// nearer the viewer there. What comes out is a picture and where on the
// view it goes, which the window, the PDF and the SVG each place the same.

/// A decal as one view of a drawing shows it: a picture, clear wherever the
/// decal is not or is hidden, and the rectangle of the view's own plane it
/// fills, in millimeters of the model.
///
/// A shaded view's picture of the part is one of these too
/// (`DrawingShading`): it is placed, cut by breaks and drawn the same way.
public struct ProjectedDecal: Sendable {
    /// The decal's feature; of a view's shading, a number of its own.
    public var id: UUID
    public var low: SIMD2<Double>
    public var high: SIMD2<Double>
    /// Where it is shown, where that is less than all of it: a piece of a
    /// picture a break cut through. In the same millimeters as `low`.
    public var clip: (low: SIMD2<Double>, high: SIMD2<Double>)?
    /// The circle it is shown inside, where a detail shows it: cut off at
    /// the detail's own circle, as the detail's lines are.
    public var round: (center: SIMD2<Double>, radius: Double)?
    /// In pixels.
    public var width: Int
    public var height: Int
    /// Four bytes a pixel, red, green, blue and how solid, the colors
    /// already times that; the top row first.
    public var pixels: Data

    /// The picture, for drawing.
    public var image: CGImage? {
        guard let provider = CGDataProvider(data: pixels as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    /// The picture as a PNG file's bytes, for a file that carries its
    /// pictures inside it.
    public var png: Data? {
        let data = NSMutableData()
        guard let image, let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

extension DecalImage {
    /// The picture's pixels, the way up it is shown and no more than
    /// `side` along its longer side: four bytes each, the colors already
    /// times how solid, the top row first.
    func pixels(longestSide side: Int) -> (width: Int, height: Int, bytes: [UInt8])? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Swift.max(side, 1),
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        var bytes = [UInt8](repeating: 0, count: decoded.width * decoded.height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: decoded.width, height: decoded.height, bitsPerComponent: 8,
                bytesPerRow: decoded.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(decoded, in: CGRect(x: 0, y: 0, width: decoded.width, height: decoded.height))
            return true
        }
        return drawn ? (decoded.width, decoded.height, bytes) : nil
    }
}

enum DrawingDecals {
    /// The most pixels along the longer side of a decal's picture on a
    /// view: enough for a sheet printed large, and no more than the
    /// picture itself has.
    static let largestSide = 1536

    /// The decals of `sources` as the view through `frame` shows them.
    /// `origin` is the point of the model that lands on the view's own
    /// origin. One that faces away, or is wholly behind something, is left
    /// out.
    static func project(_ sources: [DrawingSource], frame: DrawingFrame, origin: SIMD3<Double>) -> [ProjectedDecal] {
        guard sources.contains(where: { !$0.decals.isEmpty }) else { return [] }
        let toward = SIMD3<Float>(frame.toward)
        func project(_ point: SIMD3<Float>) -> SIMD3<Double> { frame.project(SIMD3<Double>(point), from: origin) }
        // Every solid as the view sees it: any of them may be in front.
        let solids = sources.map { source in (source.mesh.vertices.map { project($0.position) }, source.mesh.indices) }

        var out = [ProjectedDecal]()
        for source in sources {
            for patch in source.decals where !patch.indices.isEmpty {
                // The triangles of it that face the viewer.
                let corners = patch.vertices.map { project($0.position) }
                var facing = [Int]()
                var low = SIMD2<Double>(repeating: .greatestFiniteMagnitude), high = -low
                for triangle in stride(from: 0, to: patch.indices.count - 2, by: 3) {
                    let at = (0..<3).map { Int(patch.indices[triangle + $0]) }
                    let normal = at.reduce(SIMD3<Float>.zero) { $0 + patch.vertices[$1].normal }
                    guard simd_dot(normal, toward) > 1e-3 * simd_length(normal) else { continue }
                    facing.append(triangle)
                    for corner in at {
                        low = simd_min(low, SIMD2(corners[corner].x, corners[corner].y))
                        high = simd_max(high, SIMD2(corners[corner].x, corners[corner].y))
                    }
                }
                let span = high - low
                guard !facing.isEmpty, span.x > 1e-9, span.y > 1e-9 else { continue }

                // As fine as the picture is on its face, within reason.
                let finest = Double(patch.image.width) / Swift.max(patch.placement.width, 1e-9)
                let density = Swift.min(finest, Double(largestSide) / Swift.max(span.x, span.y))
                // Whole pixels, and not one more for the last hair of it.
                let width = Swift.max(1, Int((span.x * density - 1e-3).rounded(.up)))
                let height = Swift.max(1, Int((span.y * density - 1e-3).rounded(.up)))
                high = low + SIMD2(Double(width), Double(height)) / density
                guard let picture = patch.image.pixels(
                    longestSide: Int((Swift.max(patch.placement.width, patch.placement.height) * density).rounded(.up))
                ) else { continue }

                /// Goes over the pixels whose middles a triangle of the
                /// view covers, with how much of each corner is there.
                func cover(
                    _ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>,
                    _ each: (_ pixel: Int, _ share: SIMD3<Double>) -> Void
                ) {
                    let area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
                    guard abs(area) > 1e-18 else { return }
                    let left = Swift.max(0, Int(((Swift.min(a.x, b.x, c.x) - low.x) * density).rounded(.down)))
                    let right = Swift.min(width - 1, Int(((Swift.max(a.x, b.x, c.x) - low.x) * density).rounded(.up)))
                    let top = Swift.max(0, Int(((high.y - Swift.max(a.y, b.y, c.y)) * density).rounded(.down)))
                    let bottom = Swift.min(height - 1, Int(((high.y - Swift.min(a.y, b.y, c.y)) * density).rounded(.up)))
                    guard left <= right, top <= bottom else { return }
                    for row in top...bottom {
                        let y = high.y - (Double(row) + 0.5) / density
                        for column in left...right {
                            let x = low.x + (Double(column) + 0.5) / density
                            let first = ((b.x - x) * (c.y - y) - (b.y - y) * (c.x - x)) / area
                            let second = ((c.x - x) * (a.y - y) - (c.y - y) * (a.x - x)) / area
                            let third = 1 - first - second
                            guard first >= -1e-9, second >= -1e-9, third >= -1e-9 else { continue }
                            each(row * width + column, SIMD3(first, second, third))
                        }
                    }
                }

                // How near the viewer the nearest solid is at each pixel.
                var nearest = [Double](repeating: -.greatestFiniteMagnitude, count: width * height)
                for (points, indices) in solids {
                    for triangle in stride(from: 0, to: indices.count - 2, by: 3) {
                        let a = points[Int(indices[triangle])], b = points[Int(indices[triangle + 1])]
                        let c = points[Int(indices[triangle + 2])]
                        guard Swift.max(a.x, b.x, c.x) >= low.x, Swift.min(a.x, b.x, c.x) <= high.x,
                              Swift.max(a.y, b.y, c.y) >= low.y, Swift.min(a.y, b.y, c.y) <= high.y
                        else { continue }
                        cover(a, b, c) { pixel, share in
                            nearest[pixel] = Swift.max(nearest[pixel], share.x * a.z + share.y * b.z + share.z * c.z)
                        }
                    }
                }

                // The decal, a hair nearer than its own face, wherever
                // nothing is nearer than that.
                var pixels = [UInt8](repeating: 0, count: width * height * 4)
                var shows = false
                let slack = Double(patch.lift) * 0.5
                for triangle in facing {
                    let at = (0..<3).map { Int(patch.indices[triangle + $0]) }
                    let a = corners[at[0]], b = corners[at[1]], c = corners[at[2]]
                    let uvs = at.map { SIMD2<Double>(patch.vertices[$0].uv) }
                    cover(a, b, c) { pixel, share in
                        guard share.x * a.z + share.y * b.z + share.z * c.z >= nearest[pixel] - slack else { return }
                        let uv = uvs[0] * share.x + uvs[1] * share.y + uvs[2] * share.z
                        // Between the four pixels of the picture round it.
                        let x = Swift.min(Swift.max(uv.x * Double(picture.width) - 0.5, 0), Double(picture.width - 1))
                        let y = Swift.min(Swift.max((1 - uv.y) * Double(picture.height) - 0.5, 0), Double(picture.height - 1))
                        let column = Swift.min(Int(x), picture.width - 2 < 0 ? 0 : picture.width - 2)
                        let row = Swift.min(Int(y), picture.height - 2 < 0 ? 0 : picture.height - 2)
                        let across = x - Double(column), down = y - Double(row)
                        let next = picture.width > 1 ? 4 : 0, below = picture.height > 1 ? picture.width * 4 : 0
                        let from = (row * picture.width + column) * 4
                        for channel in 0..<4 {
                            let upper = Double(picture.bytes[from + channel]) * (1 - across)
                                + Double(picture.bytes[from + next + channel]) * across
                            let lower = Double(picture.bytes[from + below + channel]) * (1 - across)
                                + Double(picture.bytes[from + below + next + channel]) * across
                            let value = (upper * (1 - down) + lower * down) * Double(patch.opacity)
                            pixels[pixel * 4 + channel] = UInt8(Swift.min(Swift.max(value.rounded(), 0), 255))
                        }
                        if pixels[pixel * 4 + 3] > 0 { shows = true }
                    }
                }
                guard shows else { continue }
                out.append(ProjectedDecal(
                    id: patch.id, low: low, high: high, width: width, height: height, pixels: Data(pixels)
                ))
            }
        }
        return out
    }
}

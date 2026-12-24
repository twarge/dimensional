// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC
//
// The two things Scripts/make-icon.sh needs done to a picture.
//
//   swift icon-picture.swift cutout LIGHT.png DARK.png OUT.png CANVAS CONTENT [WIRE.png SHADE LIGHT LINE]
//       The solid alone, out of two renders of one view: what differs from the
//       dark canvas's ground in DARK is the solid, and its colors are LIGHT's.
//       It is drawn CONTENT pixels across its longer side in the middle of a
//       clear square CANVAS pixels wide.
//       Prints the solid's box in the render, "LEFT TOP WIDTH HEIGHT".
//       With the last four, the solid is colored and drawn: its light and
//       shade run from the color SHADE to the color LIGHT ("#rrggbb"), and
//       its edges are heavy lines of the color LINE. WIRE is a snapshot of
//       the visible edges alone, light on dark, through the same camera, as
//       high as it likes and the render's height across the same angle.
//   swift icon-picture.swift floor OUT.png CANVAS CONTENT RENDER BOX AZIMUTH ELEVATION BOUNDS GRID STRENGTH [bare]
//       The floor the solid stands on, as the render's own camera would see
//       it: a grid that fades with distance, and the solid's shadow. RENDER
//       is the render's width, BOX what cutout printed, the angles are the
//       view's in radians, and BOUNDS is the solid's box in the model,
//       "x0,y0,z0,x1,y1,z1". The camera is the canvas's (Viewpoint.swift:
//       45 degrees, a fit with a quarter to spare, as Headless.image has it);
//       if the solid's box does not come out where BOX says, that has
//       changed and this stops. The grid's lines are the color GRID
//       ("#rrggbb") and STRENGTH opaque, 0 to 1. With `bare`, the shadow and
//       no grid.
//   swift icon-picture.swift fit IN.png OUT.png CANVAS CONTENT
//       IN drawn CONTENT pixels wide in the middle of a clear CANVAS square.

import CoreGraphics
import Foundation
import ImageIO
import simd
import UniformTypeIdentifiers

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func load(_ path: String) -> CGImage {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { fail("\(path) is not a picture.") }
    return image
}

func context(_ width: Int, _ height: Int) -> CGContext {
    guard let made = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { fail("No room for a \(width) by \(height) picture.") }
    made.interpolationQuality = .high
    return made
}

func write(_ image: CGImage, _ path: String) {
    guard let destination = CGImageDestinationCreateWithURL(
        URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil
    ) else { fail("\(path) could not be written.") }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fail("\(path) could not be written.") }
}

/// `image`, `content` across its longer side, in the middle of a clear square.
func centered(_ image: CGImage, canvas: Int, content: Int) -> CGImage {
    let scale = CGFloat(content) / CGFloat(max(image.width, image.height))
    let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
    let drawn = context(canvas, canvas)
    drawn.draw(image, in: CGRect(
        x: (CGFloat(canvas) - size.width) / 2, y: (CGFloat(canvas) - size.height) / 2,
        width: size.width, height: size.height
    ))
    return drawn.makeImage()!
}

/// A color written "#rrggbb", each part 0 to 255.
func color(_ text: String) -> SIMD3<Float> {
    guard text.hasPrefix("#"), text.count == 7, let value = UInt32(text.dropFirst(), radix: 16)
    else { fail("\(text) is not a color like #1e8a3c.") }
    return SIMD3(Float(value >> 16 & 255), Float(value >> 8 & 255), Float(value & 255))
}

let words = Array(CommandLine.arguments.dropFirst())
switch words.first {
case "cutout" where words.count == 6 || words.count == 10:
    let light = load(words[1]), dark = load(words[2])
    guard light.width == dark.width, light.height == dark.height else { fail("The two renders differ in size.") }
    let width = light.width, height = light.height
    let colors = context(width, height), mask = context(width, height)
    let whole = CGRect(x: 0, y: 0, width: width, height: height)
    colors.draw(light, in: whole)
    mask.draw(dark, in: whole)
    let pixels = colors.data!.bindMemory(to: UInt8.self, capacity: width * height * 4)
    let ground = mask.data!.bindMemory(to: UInt8.self, capacity: width * height * 4)
    // The ground is the color of a corner; a pixel within a little of it is
    // ground, and so are the faint ones along the solid's outline.
    let corner = (Int(ground[0]), Int(ground[1]), Int(ground[2]))
    var (left, right, top, bottom) = (width, -1, height, -1)
    for y in 0..<height {
        for x in 0..<width {
            let at = (y * width + x) * 4
            let far = max(abs(Int(ground[at]) - corner.0), abs(Int(ground[at + 1]) - corner.1), abs(Int(ground[at + 2]) - corner.2))
            if far > 24 {
                pixels[at + 3] = 255
                (left, right, top, bottom) = (min(left, x), max(right, x), min(top, y), max(bottom, y))
            } else {
                (pixels[at], pixels[at + 1], pixels[at + 2], pixels[at + 3]) = (0, 0, 0, 0)
            }
        }
    }
    if words.count == 10 {
        let (shade, lit, ink) = (color(words[7]), color(words[8]), color(words[9]))
        let count = width * height
        /// A soft blur, as three passes of a box each way.
        func blurred(_ values: inout [Float], radius: Int) {
            var other = [Float](repeating: 0, count: count)
            let span = Float(2 * radius + 1)
            for _ in 0..<3 {
                for y in 0..<height {
                    var sum: Float = 0
                    let row = y * width
                    for x in -radius...radius { sum += values[row + min(max(x, 0), width - 1)] }
                    for x in 0..<width {
                        other[row + x] = sum / span
                        sum += values[row + min(x + radius + 1, width - 1)] - values[row + max(x - radius, 0)]
                    }
                }
                for x in 0..<width {
                    var sum: Float = 0
                    for y in -radius...radius { sum += other[min(max(y, 0), height - 1) * width + x] }
                    for y in 0..<height {
                        values[y * width + x] = sum / span
                        sum += other[min(y + radius + 1, height - 1) * width + x] - other[max(y - radius, 0) * width + x]
                    }
                }
            }
        }
        // The edges, brought to the render's size about its middle, and
        // spread: a hairline blurred is a ridge, and how high up the ridge
        // the line is cut says how heavy it is.
        let wire = load(words[6])
        let gray = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        )!
        gray.interpolationQuality = .high
        let across = CGFloat(wire.width) * CGFloat(height) / CGFloat(wire.height)
        gray.draw(wire, in: CGRect(x: (CGFloat(width) - across) / 2, y: 0, width: across, height: CGFloat(height)))
        let drawn = gray.data!.bindMemory(to: UInt8.self, capacity: count)
        let ground = Float(drawn[0])
        var edges = (0..<count).map { min(1, max(0, (Float(drawn[$0]) - ground - 1) / 110)) }
        let radius = max(1, height * 14 / 4096)
        blurred(&edges, radius: radius)
        // The outline too: wherever the solid is, but near where it is not.
        var inside = (0..<count).map { pixels[$0 * 4 + 3] == 255 ? Float(1) : 0 }
        blurred(&inside, radius: radius)
        for index in 0..<count where pixels[index * 4 + 3] == 255 {
            let at = index * 4
            let light = (0.2126 * Float(pixels[at]) + 0.7152 * Float(pixels[at + 1]) + 0.0722 * Float(pixels[at + 2])) / 255
            let line = max(min(1, max(0, (edges[index] - 0.055) / 0.025)), min(1, max(0, (0.93 - inside[index]) / 0.03)))
            let body = shade + (lit - shade) * min(1, max(0, (light - 0.5) / 0.47))
            let mixed = body + (ink - body) * line
            (pixels[at], pixels[at + 1], pixels[at + 2]) = (UInt8(mixed.x), UInt8(mixed.y), UInt8(mixed.z))
        }
    }
    guard right >= left, let all = colors.makeImage(),
          let solid = all.cropping(to: CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1))
    else { fail("There is no solid in the render.") }
    write(centered(solid, canvas: Int(words[4]) ?? 1024, content: Int(words[5]) ?? 680), words[3])
    print(left, top, right - left + 1, bottom - top + 1)
case "floor" where words.count == 11 || (words.count == 12 && words[11] == "bare"):
    let canvas = Double(words[2]) ?? 1024, content = Double(words[3]) ?? 680, render = Double(words[4]) ?? 4096
    let box = words[5].split(separator: " ").compactMap { Double($0) }
    let bounds = words[8].split(separator: ",").compactMap { Double($0) }
    guard let azimuth = Double(words[6]), let elevation = Double(words[7]), box.count == 4, bounds.count == 6
    else { fail("floor: the box is four numbers, the angles two, the bounds six.") }
    let low = SIMD3(bounds[0], bounds[1], bounds[2]), high = SIMD3(bounds[3], bounds[4], bounds[5])
    let center = (low + high) / 2
    // The canvas's camera, looking at the middle of the solid.
    let half = tan(45 * Double.pi / 180 / 2)
    let toward = SIMD3(cos(elevation) * sin(azimuth), -cos(elevation) * cos(azimuth), sin(elevation))
    let eye = center + toward * (length(high - low) / 2 * 1.25 / sin(45 * Double.pi / 180 / 2))
    let forward = -toward
    let right = normalize(cross(forward, SIMD3(0, 0, 1)))
    let up = cross(right, forward)
    func depth(_ point: SIMD3<Double>) -> Double { dot(point - eye, forward) }
    /// Where a point of the model is in the render, from its top left.
    func seen(_ point: SIMD3<Double>) -> CGPoint {
        let offset = point - eye, far = depth(point) * half
        return CGPoint(x: (dot(offset, right) / far + 1) / 2 * render, y: (1 - dot(offset, up) / far) / 2 * render)
    }
    var corners = [CGPoint]()
    for x in [low.x, high.x] { for y in [low.y, high.y] { for z in [low.z, high.z] { corners.append(seen(SIMD3(x, y, z))) } } }
    let found = (corners.map(\.x).min()!, corners.map(\.y).min()!, corners.map(\.x).max()!, corners.map(\.y).max()!)
    guard abs(found.0 - box[0]) < 3, abs(found.1 - box[1]) < 3,
          abs(found.2 - found.0 - box[2]) < 3, abs(found.3 - found.1 - box[3]) < 3
    else { fail("floor: the solid is not where this camera would put it; the view or the canvas's camera has changed.") }
    /// The same point on the icon's layer, as cutout places the solid.
    let scale = content / max(box[2], box[3])
    func placed(_ point: SIMD3<Double>) -> CGPoint {
        let at = seen(point)
        return CGPoint(
            x: canvas / 2 + (at.x - (box[0] + box[2] / 2)) * scale, y: canvas / 2 + (at.y - (box[1] + box[3] / 2)) * scale
        )
    }
    let size = Int(canvas), unit = canvas / 1024
    let drawn = context(size, size)
    drawn.translateBy(x: 0, y: canvas)
    drawn.scaleBy(x: 1, y: -1)
    if words.count == 11 {
        // The grid, a line every half of the solid's width, under a mask
        // that lets it go before the horizon.
        let fade = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        )!
        let shades = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(), colors: [
            CGColor(gray: 0, alpha: 1), CGColor(gray: 1, alpha: 1),
        ] as CFArray, locations: [0, 1])!
        // Clipped to under the flipped picture, the mask's low rows are
        // the picture's high ones: clear to 16% down, full from 72%.
        fade.drawLinearGradient(
            shades, start: CGPoint(x: 0, y: canvas * 0.16), end: CGPoint(x: 0, y: canvas * 0.72),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
        drawn.saveGState()
        drawn.clip(to: CGRect(x: 0, y: 0, width: canvas, height: canvas), mask: fade.makeImage()!)
        let ink = color(words[9])
        drawn.setStrokeColor(CGColor(
            srgbRed: CGFloat(ink.x) / 255, green: CGFloat(ink.y) / 255, blue: CGFloat(ink.z) / 255,
            alpha: CGFloat(Double(words[10]) ?? 0.5)
        ))
        drawn.setLineWidth(2.4 * unit)
        let step = (high.x - low.x) / 2, reach = step * 40, near = 3.0
        func line(_ from: SIMD3<Double>, _ to: SIMD3<Double>) {
            var (a, b) = (from, to)
            let (da, db) = (depth(a), depth(b))
            if da < near, db < near { return }
            if da < near { a += (b - a) * ((near - da) / (db - da)) }
            if db < near { b += (a - b) * ((near - db) / (depth(a) - db)) }
            drawn.move(to: placed(a))
            drawn.addLine(to: placed(b))
        }
        for index in -40...40 {
            let along = Double(index) * step
            line(SIMD3(center.x + along, center.y - reach, low.z), SIMD3(center.x + along, center.y + reach, low.z))
            line(SIMD3(center.x - reach, center.y + along, low.z), SIMD3(center.x + reach, center.y + along, low.z))
        }
        drawn.strokePath()
        drawn.restoreGState()
    }
    // Shadows: a soft one thrown away from the light, to the right and
    // back, and a closer, darker one under the solid itself. Each is drawn
    // off the picture so that only its shadow falls on it.
    let wide = high.x - low.x, away = canvas * 4
    func shadow(_ outline: [SIMD3<Double>], blur: Double, darkness: Double) {
        drawn.saveGState()
        drawn.setShadow(
            offset: CGSize(width: away, height: 0), blur: blur * unit,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: darkness)
        )
        drawn.translateBy(x: -away, y: 0)
        drawn.addLines(between: outline.map(placed))
        drawn.closePath()
        drawn.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        drawn.fillPath()
        drawn.restoreGState()
    }
    shadow([
        SIMD3(low.x, low.y, low.z), SIMD3(high.x, low.y, low.z), SIMD3(high.x + wide * 0.4, low.y + wide * 0.4, low.z),
        SIMD3(high.x + wide * 0.4, high.y + wide * 0.4, low.z), SIMD3(low.x + wide * 0.4, high.y + wide * 0.4, low.z),
        SIMD3(low.x, high.y, low.z),
    ], blur: 44, darkness: 0.42)
    shadow([
        SIMD3(low.x, low.y, low.z), SIMD3(high.x, low.y, low.z), SIMD3(high.x, high.y, low.z), SIMD3(low.x, high.y, low.z),
    ], blur: 12, darkness: 0.42)
    write(drawn.makeImage()!, words[1])
case "fit" where words.count == 5:
    write(centered(load(words[1]), canvas: Int(words[3]) ?? 1024, content: Int(words[4]) ?? 824), words[2])
default:
    fail("usage: icon-picture.swift cutout LIGHT DARK OUT CANVAS CONTENT | floor OUT CANVAS CONTENT RENDER BOX AZIMUTH ELEVATION BOUNDS GRID STRENGTH [bare] | fit IN OUT CANVAS CONTENT")
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CoreGraphics
import DimensionalCore
import Foundation
import ImageIO
import Metal
import simd

// Decals in the ray-traced still. The canvas draws a decal as a patch of
// its face lifted a hair off it; a ray tracer has no need to. A ray that
// strikes a face a decal is on works out where on the face it struck, in
// the face's own across and up (as `DecalFrame.place` does), and so where
// in the picture, and what it finds there is laid over the face's own
// color before the light is added up: lit, shadowed and reflected as the
// face is.

extension RayTracer {
    /// How many numbers of the table a decal is: six rows of four, laid out
    /// as the kernel's `Decal`.
    nonisolated static let decalRows = 6

    /// A decal for the kernel: its face as a sheet, where on the sheet it
    /// is, and which of the pictures it shows.
    nonisolated static func rows(of patch: DecalPatch, picture: Int) -> [SIMD4<Float>] {
        let placement = patch.placement
        let frame = placement.frame
        let turn = placement.rotation * .pi / 180
        return [
            SIMD4(SIMD3<Float>(frame.origin), Float(frame.radius ?? 0)),
            SIMD4(SIMD3<Float>(frame.x), patch.opacity),
            SIMD4(SIMD3<Float>(frame.y), Float(picture)),
            SIMD4(SIMD3<Float>(frame.normal), 0),
            SIMD4(Float(placement.offset.x), Float(placement.offset.y), Float(cos(turn)), Float(sin(turn))),
            SIMD4(Float(placement.width), Float(placement.height), 0, 0),
        ]
    }

    /// How many pixels a side each picture is kept at. Every picture is
    /// stretched to a square of it, whatever its shape, and stretched back
    /// by where the kernel looks in it.
    nonisolated private static let pictureSide = 1024

    /// The decals' pictures, one to a layer, as light rather than as a
    /// screen's numbers, and each color already times how solid it is, so
    /// that the edge of a picture blends into nothing and not into black.
    nonisolated static func decalTexture(of pictures: [DecalImage], on device: MTLDevice) -> MTLTexture? {
        let side = pictureSide
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type2DArray
        descriptor.pixelFormat = .rgba16Float
        descriptor.width = side
        descriptor.height = side
        descriptor.arrayLength = max(pictures.count, 1)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor),
              let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
        else { return nil }
        for (layer, picture) in pictures.enumerated() {
            // The way up it says it is, as the canvas reads it.
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: side,
            ]
            guard let source = CGImageSourceCreateWithData(picture.data as CFData, nil),
                  let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  let context = CGContext(
                      data: nil, width: side, height: side, bitsPerComponent: 32, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                          | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
                  )
            else { continue }
            context.interpolationQuality = .high
            context.draw(decoded, in: CGRect(x: 0, y: 0, width: side, height: side))
            guard let data = context.data else { continue }
            let floats = data.bindMemory(to: Float.self, capacity: context.bytesPerRow * side / 4)
            var halves = [Float16](repeating: 0, count: side * side * 4)
            for row in 0..<side {
                let from = row * context.bytesPerRow / 4
                for value in 0..<(side * 4) { halves[row * side * 4 + value] = Float16(floats[from + value]) }
            }
            halves.withUnsafeBytes {
                texture.replace(
                    region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, slice: layer,
                    withBytes: $0.baseAddress!, bytesPerRow: side * 8, bytesPerImage: 0
                )
            }
        }
        return texture
    }
}

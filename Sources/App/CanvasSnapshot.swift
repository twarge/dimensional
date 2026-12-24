// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CoreGraphics
import ImageIO
import Metal
import DimensionalCore
import RealityKit
import UniformTypeIdentifiers

/// The 3D view, rendered offscreen into an image, for looking at what the
/// canvas draws without a screen.
///
/// A window snapshot (`cacheDisplay`) captures the SwiftUI chrome and leaves
/// the RealityKit layer blank, and a screen capture needs permissions an
/// automated run does not have. `RealityRenderer` renders a scene into a Metal
/// texture instead. The scene is a `CanvasScene`, built and synced by exactly
/// the code the canvas uses, and the camera is placed by the canvas's own
/// `applyCamera` — so what comes out is the canvas's picture in all but the
/// window around it.
@MainActor
enum CanvasSnapshot {
    enum Failure: Error {
        case noDevice
        case noImage
    }

    /// Renders `model` as the canvas would with this viewpoint and appearance.
    ///
    /// Pass a `scene` that persists between calls to render successive models
    /// the way the canvas sees them, as updates to one scene.
    static func render(
        _ model: DimensionalModel,
        viewpoint: Viewpoint,
        appearance: CanvasScene.Appearance,
        size: CGSize = CGSize(width: 900, height: 600),
        scene: CanvasScene = CanvasScene(),
        over: ((_ camera: Entity) -> Entity?)? = nil
    ) async throws -> CGImage {
        guard let device = MTLCreateSystemDefaultDevice() else { throw Failure.noDevice }
        let width = Int(size.width)
        let height = Int(size.height)

        var appearance = appearance
        appearance.viewport = SIMD2(Float(width), Float(height))
        // Framed for this picture's shape, not the window canvas's.
        var viewpoint = viewpoint
        viewpoint.aspect = Float(size.width / max(size.height, 1))
        appearance.sight = viewpoint.sight(in: model)
        // The grid as far as the view shows, as the canvas has it.
        if appearance.gridSpan == nil { appearance.gridSpan = viewpoint.visibleHalfHeight(in: model) }
        // And the lighting where the canvas would have it for this view.
        if appearance.lightingTurn == nil { appearance.lightingTurn = viewpoint.lightingTurn() }
        scene.sync(model, appearance)
        await scene.settleReflections()
        let renderer = try RealityRenderer()
        renderer.entities.append(scene.root)
        let camera = Entity()
        renderer.entities.append(camera)
        CanvasScene.applyCamera(to: camera, viewpoint: viewpoint, model: model)
        renderer.activeCamera = camera
        // Anything to stand over the model, such as the window's handles,
        // placed from the camera.
        if let extra = over?(camera) { renderer.entities.append(extra) }
        // The canvas's own background.
        renderer.cameraSettings.colorBackground = .color(CanvasPalette.of(light: appearance.isLight).canvasCGColor)
        defer {
            // The scene's root can belong to one renderer or view at a time,
            // and the caller may hand it on.
            renderer.entities.removeAll()
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw Failure.noImage }
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))

        // A couple of frames, so anything RealityKit prepares asynchronously
        // on the first — materials being compiled — is in the last.
        for _ in 0..<3 {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                do {
                    try renderer.updateAndRender(
                        deltaTime: 1.0 / 60, cameraOutput: output,
                        onComplete: { _ in done.resume() }
                    )
                } catch {
                    done.resume()
                }
            }
        }

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(
            &bytes, bytesPerRow: width * 4,
            from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0
        )
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &bytes, width: width, height: height, bitsPerComponent: 8,
                  bytesPerRow: width * 4, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                      | CGBitmapInfo.byteOrder32Little.rawValue
              ),
              let image = context.makeImage()
        else { throw Failure.noImage }
        return image
    }

    static func writePNG(_ image: CGImage, to url: URL) {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil
        ) else { return }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }
}

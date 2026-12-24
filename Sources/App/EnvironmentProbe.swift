// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CoreGraphics
import DimensionalCore
import Foundation
import Metal
import RealityKit

/// The model's own surroundings as its parts see them: the studio with the
/// model and the floor drawn into it, for the parts to reflect.
///
/// RealityKit lights a surface from a picture of the surroundings and from
/// nothing else, so a polished part shows the studio's lamps and never the
/// part beside it. The probe makes that picture include the model: it stands
/// at the middle of the model, looks along the six axes, and lays what it
/// sees over the studio's own picture.
///
/// It is one picture from one place. What a part reflects is right for a part
/// at the middle and drifts the further out it is, and nothing reflects
/// itself; a still that needs those is the ray tracer's.
@MainActor
enum EnvironmentProbe {
    /// The side of each of the six views, in pixels: a quarter of the way
    /// round the picture it fills.
    static let faceSize = 256

    /// What marks a pixel the model did not cover, where the studio shows.
    private static let keyColor = CGColor(red: 0, green: 1, blue: 0, alpha: 1)

    /// The six views: where each looks and which way is up in it.
    private nonisolated static let faces: [(forward: SIMD3<Float>, up: SIMD3<Float>)] = [
        (SIMD3(1, 0, 0), SIMD3(0, 0, 1)), (SIMD3(-1, 0, 0), SIMD3(0, 0, 1)),
        (SIMD3(0, 1, 0), SIMD3(0, 0, 1)), (SIMD3(0, -1, 0), SIMD3(0, 0, 1)),
        (SIMD3(0, 0, 1), SIMD3(0, 1, 0)), (SIMD3(0, 0, -1), SIMD3(0, 1, 0)),
    ]

    /// The surroundings of `model` drawn as `appearance` asks, or nil where
    /// there is nothing to render them with.
    ///
    /// `scene` is the probe's own copy of the model, kept between calls so
    /// that a model that changed a little uploads a little.
    static func render(
        _ model: DimensionalModel, appearance: CanvasScene.Appearance, scene: CanvasScene,
        stations: [Station]
    ) async -> [EnvironmentResource?] {
        var made: [EnvironmentResource?] = []
        await render(model, appearance: appearance, scene: scene, stations: stations, into: &made)
        return made + Array(repeating: nil, count: max(stations.count - made.count, 0))
    }

    /// Somewhere a probe stands: the middle of the model, for everything,
    /// or the middle of one part, for that part, which is then left out of
    /// what it sees.
    struct Station {
        var part: Int?
        var center: SIMD3<Float>
    }

    private static func render(
        _ model: DimensionalModel, appearance: CanvasScene.Appearance, scene: CanvasScene,
        stations: [Station], into made: inout [EnvironmentResource?]
    ) async {
        guard !model.bounds.isEmpty, let studio = CanvasMaterials.studioImage(for: appearance.lighting),
              let device = MTLCreateSystemDefaultDevice(),
              let renderer = try? RealityRenderer()
        else { return }

        var appearance = appearance
        appearance.drawStyle = .visualized
        appearance.lines = Viewpoint.Lines()
        appearance.selectedObjects = []
        appearance.selectedElements = [:]
        appearance.hovered = nil
        // The probe's own cameras are perspective ones, whatever the view's
        // is, and the sun's shadows are fitted to the camera's kind.
        appearance.sight = nil
        scene.sync(model, appearance)
        // The probe stands inside whatever is at the middle of the model.
        // Seeing only the outsides of things, it sees out of that.
        cullBackFaces(under: scene.root)

        let camera = Entity()
        let radius = max(model.bounds.radius, 1e-3)
        camera.components.set(
            PerspectiveCameraComponent(near: radius * 1e-3, far: radius * 60, fieldOfViewInDegrees: 90)
        )
        renderer.entities.append(scene.root)
        renderer.entities.append(camera)
        renderer.activeCamera = camera
        renderer.cameraSettings.colorBackground = .color(keyColor)
        defer { renderer.entities.removeAll() }

        let side = faceSize
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm_srgb, width: side, height: side, mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor),
              let output = try? RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))
        else { return }

        func draw(frames: Int) async -> [UInt8] {
            for _ in 0..<frames {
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
            var bytes = [UInt8](repeating: 0, count: side * side * 4)
            texture.getBytes(
                &bytes, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0
            )
            return bytes
        }

        // The background comes out tone-mapped with everything else, so
        // what the key looks like is found by drawing nothing over it.
        scene.root.isEnabled = false
        let empty = await draw(frames: 1)
        scene.root.isEnabled = true
        let key = Array(empty[0..<3])
        // The picture is the studio's, which may be turned from the world
        // the views were taken in (`CanvasLighting.turn`).
        let turn = appearance.lightingTurn ?? 0

        for station in stations {
            let hidden = station.part.flatMap { scene.partEntity($0) }
            hidden?.isEnabled = false
            defer { hidden?.isEnabled = true }
            var views: [[UInt8]] = []
            for (index, face) in faces.enumerated() {
                camera.look(
                    at: station.center + face.forward, from: station.center, upVector: face.up, relativeTo: nil
                )
                // The first view also waits out what RealityKit prepares on
                // its first frames: materials compiled, the shadow map drawn.
                views.append(await draw(frames: index == 0 ? 3 : 2))
                if Task.isCancelled { return }
            }
            let captured = views
            let image = await Task.detached(priority: .userInitiated) {
                composite(captured, side: side, key: key, over: studio, turn: turn)
            }.value
            guard let image, !Task.isCancelled else { return }
            #if DEBUG
            // DIMENSIONAL_PROBE_DUMP writes each station's picture out, to
            // look at what the parts are lit from.
            if let path = ProcessInfo.processInfo.environment["DIMENSIONAL_PROBE_DUMP"] {
                CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: "\(path)-\(made.count).png"))
            }
            #endif
            made.append(try? await EnvironmentResource(equirectangular: image, options: .init(samplingQuality: .finest)))
        }
    }

    private static func cullBackFaces(under entity: Entity) {
        if let model = entity as? ModelEntity, entity.name != "floor", var component = model.model {
            component.materials = component.materials.map { material in
                if var custom = material as? CustomMaterial {
                    custom.faceCulling = .back
                    return custom
                }
                if var stock = material as? PhysicallyBasedMaterial {
                    stock.faceCulling = .back
                    return stock
                }
                return material
            }
            model.model = component
        }
        for child in entity.children { cullBackFaces(under: child) }
    }

    /// The studio's picture with the six views laid over it wherever they
    /// show the model or the floor.
    ///
    /// The picture is the kind RealityKit lights from: all the way round
    /// from left to right, straight up at the top, and its up is the
    /// document's Z (see `CanvasScene.syncStudio`), turned about it by
    /// `turn` from the world the views were taken in, as the studio is.
    private nonisolated static func composite(
        _ views: [[UInt8]], side: Int, key: [UInt8], over studio: CGImage, turn: Float
    ) -> CGImage? {
        let width = studio.width, height = studio.height
        guard let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 32, bytesPerRow: 0,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                      | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ),
              let data = context.data
        else { return nil }
        context.draw(studio, in: CGRect(x: 0, y: 0, width: width, height: height))

        // The views are stored for a screen; the picture is in linear light.
        let linear: [Float] = (0..<256).map { value in
            let c = Float(value) / 255
            return c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4)
        }
        let bases = faces.map { face -> (f: SIMD3<Float>, r: SIMD3<Float>, u: SIMD3<Float>) in
            let right = simd_normalize(simd_cross(face.forward, face.up))
            return (face.forward, right, simd_cross(right, face.forward))
        }
        let turning = simd_quatf(angle: turn, axis: SIMD3(0, 0, 1))
        let rowBytes = context.bytesPerRow
        let pixels = data.bindMemory(to: Float.self, capacity: rowBytes * height / 4)
        for row in 0..<height {
            let polar = Float.pi * (Float(row) + 0.5) / Float(height)
            let sinPolar = sin(polar), cosPolar = cos(polar)
            for column in 0..<width {
                let around = 2 * Float.pi * ((Float(column) + 0.5) / Float(width) + longitudeTurn)
                // In the picture's own frame, whose up is Y…
                let ex = sinPolar * sin(around) * handedness, ey = cosPolar, ez = -sinPolar * cos(around)
                // …and in the document's, whose up is Z, turned as the
                // studio is.
                let direction = turning.act(SIMD3<Float>(ex, -ez, ey))
                var best = 0
                var most: Float = -1
                for (index, basis) in bases.enumerated() {
                    let along = simd_dot(direction, basis.f)
                    if along > most { most = along; best = index }
                }
                let basis = bases[best]
                let x = simd_dot(direction, basis.r) / most, y = simd_dot(direction, basis.u) / most
                let px = min(max(Int((x + 1) / 2 * Float(side)), 0), side - 1)
                let py = min(max(Int((1 - y) / 2 * Float(side)), 0), side - 1)
                let at = (py * side + px) * 4
                let view = views[best]
                let blue = view[at], green = view[at + 1], red = view[at + 2]
                // The key color: nothing there, so the studio stays.
                if abs(Int(blue) - Int(key[0])) < 4 && abs(Int(green) - Int(key[1])) < 4
                    && abs(Int(red) - Int(key[2])) < 4 { continue }
                let out = row * rowBytes / 4 + column * 4
                pixels[out] = linear[Int(red)]
                pixels[out + 1] = linear[Int(green)]
                pixels[out + 2] = linear[Int(blue)]
            }
        }
        return context.makeImage()
    }

    /// Where round the picture the document's axes fall. Found by lighting
    /// a mirror ball from a picture colored by direction and trying each
    /// way round until every color sat on the side of the ball it named.
    private nonisolated static let longitudeTurn: Float = 0.5
    private nonisolated static let handedness: Float = 1
}

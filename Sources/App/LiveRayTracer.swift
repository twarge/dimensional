// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CoreGraphics
import DimensionalCore
import Foundation
import Metal
import simd

#if !canImport(MetalFX)

/// Where there is no MetalFX, on visionOS and in the simulator, there is
/// no denoiser for it (see the other `LiveRayTracer`).
enum LiveRayTracer {
    static let isAvailable = false
}

#else

import MetalFX

/// The Visualized style's picture, ray traced as the canvas is worked in.
///
/// `RayTracer` makes a still by following many paths of light through
/// each pixel, and takes seconds over it. This draws the same model in the
/// same studio with the same kernel, a frame at a time: a couple of paths
/// through each pixel (`paths`), which is nearly all grain, and then
/// MetalFX's denoiser, which makes a clean picture of that from what it is
/// told of the surface behind each pixel (how far off it is, which way it
/// faces, what it is made of, and where it was in the frame before) and
/// from the frames that went before. The paths are followed in a picture smaller than the one
/// shown, and the denoiser makes up the size as well.
///
/// It is the same picture whether the view is turning or still: there is
/// no second, slower way of drawing that takes over when it stops. A view
/// that has stopped is drawn for a moment longer, while the denoiser has
/// frames to add that tell it something, and then left as it is.
///
/// All of it is used from one thread at a time: the canvas's own for
/// drawing (see `LiveRayTraceView`), or the main one for a picture to check
/// it by (`still`).
final class LiveRayTracer: @unchecked Sendable {
    /// What is picked and what is under the pointer, as the canvas has it
    /// (see `CanvasScene.Appearance`).
    struct Marks: Equatable, Sendable {
        var selectedObjects: Set<Int> = []
        var selectedElements: [Int: Set<DimensionalElement>] = [:]
        var hovered: DimensionalSubElement?
        /// Parts drawn fainter: those outside the part being worked in,
        /// while a thing in it is dragged.
        var faded: Set<Int> = []
    }

    /// Everything a frame is drawn from.
    struct Wanted: Sendable {
        var model: DimensionalModel
        var hiddenPart: Int?
        var uniforms: RayTracer.Uniforms
        var marks: Marks
        /// The parts a drag draws moved, by how (`CanvasMoves.parts`).
        var moves: [Int: simd_float4x4] = [:]
        /// How light the floor is, and the canvas behind everything.
        var floor: Float
        var ground: Float
        /// How far off the nearest and the furthest things that matter
        /// are, along the way the eye looks.
        var near: Float
        var far: Float
        var lighting: CanvasLighting

        @MainActor
        init(
            model: DimensionalModel, viewpoint: Viewpoint, hiddenPart: Int?, marks: Marks = Marks(),
            isLight: Bool, width: Int, height: Int, lighting: CanvasLighting = .current,
            turnsModel: Bool = CanvasLighting.turnsModel,
            showsGrid: Bool = CanvasGrid.showsInVisualized, showsFloor: Bool = CanvasGrid.showsFloor
        ) {
            self.lighting = lighting
            self.model = model
            self.hiddenPart = hiddenPart
            self.marks = marks
            let palette = CanvasPalette.of(light: isLight)
            uniforms = RayTracer.Uniforms(
                model: model, viewpoint: viewpoint, width: max(width, 1), height: max(height, 1), lighting: lighting,
                turnsModel: turnsModel, showsGrid: showsGrid, showsFloor: showsFloor
            )
            uniforms.picked = SIMD4(RayTracer.light(palette.selection), 0.6)
            uniforms.pointed = SIMD4(RayTracer.light(palette.hover), 0.6)
            // As far towards the canvas as the scene fades them.
            let canvas = LiveRayTracer.light(shownAs: Float(palette.canvas))
            uniforms.faded = SIMD4(canvas, canvas, canvas, palette.sketchFade * CanvasScene.outsideFade)
            floor = palette.floor
            ground = Float(palette.canvas)
            let radius = max(model.bounds.radius, 1e-3)
            near = radius * 0.01
            far = radius * 1000
        }
    }

    /// Whether this machine's graphics can ray trace and denoise at all.
    static let isAvailable: Bool = {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { return false }
        return MTLFXTemporalDenoisedScalerDescriptor.supportsDevice(device)
    }()

    /// How many frames a view that has stopped is still drawn for: as
    /// many as the denoiser goes on learning from.
    static let lingering = 40

    /// How many pixels the paths are followed through, at most: as many
    /// as leave a frame done in time for the next, to begin with, and
    /// fewer if this machine turns out to need longer (see `draw`). The
    /// denoiser makes the picture up to three times as wide and as high.
    private static let budgets = [600_000, 420_000, 300_000, 200_000]

    /// How many paths are followed through each pixel for a frame. Two
    /// through half as many pixels each way come nearer the still than
    /// one through all of them, for less than half the work.
    private static let paths: UInt32 = 2

    /// How many frames a canvas has to have been one size for before the
    /// denoiser is made again for it, which takes a few frames' time:
    /// until then a canvas being resized is drawn at the size it was and
    /// stretched.
    private static let sizeSettles = 10

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let seeing: MTLComputePipelineState
    private let showing: MTLComputePipelineState
    private var studio: RayTracer.Studio
    private var lighting = CanvasLighting.studio
    /// What `show` is given to read when there is no picture.
    private let blank: MTLTexture

    private struct Key: Equatable {
        var model: UUID
        var hiddenPart: Int?
        var floor: Float
    }

    private var key: Key?
    private var scene: RayTracer.Scene?
    private var marks = Marks()
    private var uniforms: RayTracer.Uniforms?
    private var ground: Float = 0.12
    private var near: Float = 0.01
    private var far: Float = 1000

    /// The frame as the paths leave it and what the denoiser is told of
    /// it, at the size the paths are followed at; and the denoiser, and
    /// the picture it makes, at the size shown.
    private struct Frame {
        var noisy: MTLTexture
        var depth: MTLTexture
        var motion: MTLTexture
        var matt: MTLTexture
        var mirror: MTLTexture
        var normal: MTLTexture
        var roughness: MTLTexture
        /// How far what each pixel's surface reflects is from it.
        var reach: MTLTexture
        var clean: MTLTexture
        var denoiser: any MTLFXTemporalDenoisedScaler
    }

    private var frame: Frame?
    /// The size the canvas is now, and how many frames it has been that
    /// and not the size of `frame`.
    private var size = (width: 0, height: 0)
    private var sizeHeld = 0
    /// Which of `budgets` is in use, and how the last frames went by it.
    private var step = 0
    private var slow = 0
    private var quick = 0
    private var patience = 240
    private var sinceMade = 0
    /// Whether the denoiser has no frame before this one to go by.
    private var isFirst = true
    /// Where the eye was for the frame before.
    private var before: RayTracer.Uniforms?
    /// How many frames have been drawn, which is what moves each one's
    /// paths about within their pixels.
    private var count = 0
    /// How many frames have been drawn since anything changed.
    private(set) var frames = 0

    /// Whether there is nothing a further frame would add.
    var isSettled: Bool { scene == nil || frame == nil ? frames > 0 : frames >= Self.lingering }

    /// How long the graphics took over the last frame, in seconds.
    private(set) var lastFrame = 0.0

    #if DEBUG
    /// The size the paths are followed at and the size shown, for a probe
    /// to say.
    var sizes: String {
        guard let frame else { return "no picture" }
        return "\(frame.noisy.width)×\(frame.noisy.height) made up to \(frame.clean.width)×\(frame.clean.height)"
    }
    #endif


    @MainActor
    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing,
              MTLFXTemporalDenoisedScalerDescriptor.supportsDevice(device),
              let queue = device.makeCommandQueue()
        else { throw RayTracer.Failure.noDevice }
        self.device = device
        self.queue = queue
        seeing = try RayTracer.pipeline("sight", on: device)
        showing = try RayTracer.pipeline("show", on: device)
        studio = try RayTracer.Studio(device: device, queue: queue, lighting: lighting)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float, width: 1, height: 1, mipmapped: false
        )
        descriptor.usage = .shaderRead
        guard let blank = device.makeTexture(descriptor: descriptor) else { throw RayTracer.Failure.noMemory }
        self.blank = blank
    }

    /// Takes up what is to be drawn. True when it is not what was drawn
    /// last.
    func take(_ wanted: Wanted) -> Bool {
        var fresh = false
        let key = Key(model: wanted.model.id, hiddenPart: wanted.hiddenPart, floor: wanted.floor)
        if key != self.key {
            self.key = key
            let geometry = RayTracer.Geometry(model: wanted.model, hiddenPart: wanted.hiddenPart, floor: wanted.floor)
            scene = geometry.indices.isEmpty ? nil : try? RayTracer.Scene(geometry, device: device, queue: queue)
            marks = Marks()
            fresh = true
        }
        if scene?.move(wanted.moves) == true { fresh = true }
        if lighting != wanted.lighting, let lit = try? RayTracer.Studio(device: device, queue: queue, lighting: wanted.lighting) {
            lighting = wanted.lighting
            studio = lit
            fresh = true
        }
        if marks != wanted.marks {
            marks = wanted.marks
            scene?.mark(
                selectedObjects: marks.selectedObjects, selectedElements: marks.selectedElements,
                hovered: marks.hovered, faded: marks.faded
            )
            fresh = true
        }
        let width = Int(wanted.uniforms.width), height = Int(wanted.uniforms.height)
        if size != (width, height) {
            size = (width, height)
            sizeHeld = 0
            if frame == nil { make() }
            fresh = true
        }
        if uniforms != wanted.uniforms || ground != wanted.ground {
            // A picture drawn another way has nothing to do with the one
            // before.
            if uniforms?.orthographic != wanted.uniforms.orthographic { isFirst = true }
            uniforms = wanted.uniforms
            ground = wanted.ground
            near = wanted.near
            far = wanted.far
            fresh = true
        }
        if fresh { frames = 0 }
        return fresh
    }

    /// Makes `frame` again, for the canvas's size as it is now.
    private func make() {
        frame = made(width: size.width, height: size.height)
        isFirst = true
        sizeHeld = 0
        sinceMade = 0
        frames = 0
    }

    /// The textures and the denoiser for a picture of `width` by `height`.
    private func made(width: Int, height: Int) -> Frame? {
        let most = min(MTLFXTemporalDenoisedScalerDescriptor.supportedInputContentMaxScale(device: device), 3)
        let scale = min(max((Float(width * height) / Float(Self.budgets[step])).squareRoot(), 1), most)
        let small = (width: max(Int((Float(width) / scale).rounded(.up)), 1), height: max(Int((Float(height) / scale).rounded(.up)), 1))
        let descriptor = MTLFXTemporalDenoisedScalerDescriptor()
        descriptor.inputWidth = small.width
        descriptor.inputHeight = small.height
        descriptor.outputWidth = width
        descriptor.outputHeight = height
        descriptor.colorTextureFormat = .rgba16Float
        descriptor.outputTextureFormat = .rgba16Float
        descriptor.depthTextureFormat = .r32Float
        descriptor.motionTextureFormat = .rg16Float
        descriptor.diffuseAlbedoTextureFormat = .rgba16Float
        descriptor.specularAlbedoTextureFormat = .rgba16Float
        descriptor.normalTextureFormat = .rgba16Float
        descriptor.roughnessTextureFormat = .r16Float
        descriptor.specularHitDistanceTextureFormat = .r16Float
        descriptor.isSpecularHitDistanceTextureEnabled = true
        guard let denoiser = descriptor.makeTemporalDenoisedScaler(device: device) else { return nil }
        func texture(_ format: MTLPixelFormat, _ usage: MTLTextureUsage, whole: Bool = false) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: whole ? width : small.width, height: whole ? height : small.height,
                mipmapped: false
            )
            descriptor.usage = usage.union([.shaderRead, .shaderWrite])
            descriptor.storageMode = .private
            return device.makeTexture(descriptor: descriptor)
        }
        guard let noisy = texture(.rgba16Float, denoiser.colorTextureUsage),
              let depth = texture(.r32Float, denoiser.depthTextureUsage),
              let motion = texture(.rg16Float, denoiser.motionTextureUsage),
              let matt = texture(.rgba16Float, denoiser.diffuseAlbedoTextureUsage),
              let mirror = texture(.rgba16Float, denoiser.specularAlbedoTextureUsage),
              let normal = texture(.rgba16Float, denoiser.normalTextureUsage),
              let roughness = texture(.r16Float, denoiser.roughnessTextureUsage),
              let reach = texture(.r16Float, denoiser.specularHitDistanceTextureUsage),
              let clean = texture(.rgba16Float, denoiser.outputTextureUsage, whole: true)
        else { return nil }
        return Frame(
            noisy: noisy, depth: depth, motion: motion, matt: matt, mirror: mirror, normal: normal,
            roughness: roughness, reach: reach, clean: clean, denoiser: denoiser
        )
    }

    /// Laid out as the kernel's `Sight`.
    private struct Sight {
        /// Where the eye was for the frame before, as `Uniforms` has it.
        var eye: SIMD4<Float>
        var forward: SIMD4<Float>
        var right: SIMD4<Float>
        var up: SIMD4<Float>
        /// What is behind everything, as light.
        var ground: SIMD4<Float>
        /// Where in its pixel each path starts, from the pixel's middle.
        var jitter: SIMD2<Float>
        var near: Float
        var far: Float
        var paths: UInt32
        var frame: UInt32
        var spare: (UInt32, UInt32) = (0, 0)
    }

    /// The `index`th of a run of numbers between 0 and 1 that never
    /// bunch: where each frame's paths start in their pixels.
    private static func spread(_ index: Int, base: Int) -> Float {
        var result: Float = 0, share: Float = 1, left = index
        while left > 0 {
            share /= Float(base)
            result += share * Float(left % base)
            left /= base
        }
        return result
    }

    /// The light that a screen shows as `shade`: `RayTracer.toned` backwards.
    private static func light(shownAs shade: Float) -> Float {
        var low: Float = 0, high: Float = 4
        for _ in 0 ..< 40 {
            let middle = (low + high) / 2
            if RayTracer.toned(middle) < shade { low = middle } else { high = middle }
        }
        return (low + high) / 2
    }

    /// Draws a frame: the paths, and the denoiser over them.
    func draw() {
        if let frame, frame.clean.width != size.width || frame.clean.height != size.height {
            sizeHeld += 1
            if sizeHeld >= Self.sizeSettles { make() }
        }
        guard let scene, var uniforms, let frame, let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeComputeCommandEncoder()
        else {
            frames += 1
            return
        }
        let width = frame.noisy.width, height = frame.noisy.height
        let before = isFirst ? uniforms : (self.before ?? uniforms)
        let turn = count % 64 + 1
        let jitter = SIMD2(Self.spread(turn, base: 2) - 0.5, Self.spread(turn, base: 3) - 0.5)
        let ground = Self.light(shownAs: self.ground)
        var sight = Sight(
            eye: before.eye, forward: before.forward, right: before.right, up: before.up,
            ground: SIMD4(ground, ground, ground, 1), jitter: jitter, near: near, far: far,
            paths: Self.paths, frame: UInt32(truncatingIfNeeded: count)
        )
        // The canvas's size, which the picture is scaled up to.
        uniforms.shown.x = Float(height) / Float(max(uniforms.height, 1))
        uniforms.width = UInt32(width)
        uniforms.height = UInt32(height)
        uniforms.frame = UInt32(truncatingIfNeeded: count)
        encoder.setComputePipelineState(seeing)
        encoder.setTexture(frame.noisy, index: 0)
        encoder.setTexture(frame.depth, index: 3)
        encoder.setTexture(frame.motion, index: 4)
        encoder.setTexture(frame.matt, index: 5)
        encoder.setTexture(frame.mirror, index: 6)
        encoder.setTexture(frame.normal, index: 7)
        encoder.setTexture(frame.roughness, index: 8)
        encoder.setTexture(frame.reach, index: 9)
        encoder.setBytes(&uniforms, length: MemoryLayout<RayTracer.Uniforms>.stride, index: 0)
        scene.bind(to: encoder)
        studio.bind(to: encoder)
        encoder.setBytes(&sight, length: MemoryLayout<Sight>.stride, index: 10)
        encoder.dispatchThreadgroups(
            MTLSize(width: (width + 7) / 8, height: (height + 7) / 8, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1)
        )
        encoder.endEncoding()

        let denoiser = frame.denoiser
        denoiser.colorTexture = frame.noisy
        denoiser.depthTexture = frame.depth
        denoiser.motionTexture = frame.motion
        denoiser.diffuseAlbedoTexture = frame.matt
        denoiser.specularAlbedoTexture = frame.mirror
        denoiser.normalTexture = frame.normal
        denoiser.roughnessTexture = frame.roughness
        denoiser.specularHitDistanceTexture = frame.reach
        denoiser.outputTexture = frame.clean
        // The denoiser asks for the way back to the pixel's middle.
        denoiser.jitterOffsetX = -jitter.x
        denoiser.jitterOffsetY = -jitter.y
        denoiser.motionVectorScaleX = 1
        denoiser.motionVectorScaleY = 1
        denoiser.isDepthReversed = true
        denoiser.shouldResetHistory = isFirst
        // The eye looks down its own -Z, with X across and Y up.
        let eye = uniforms.eye.xyz, forward = uniforms.forward.xyz
        let across = simd_length(uniforms.right.xyz), tall = simd_length(uniforms.up.xyz)
        let right = uniforms.right.xyz / across, up = uniforms.up.xyz / tall
        denoiser.worldToViewMatrix = simd_float4x4(columns: (
            SIMD4(right.x, up.x, -forward.x, 0), SIMD4(right.y, up.y, -forward.y, 0),
            SIMD4(right.z, up.z, -forward.z, 0),
            SIMD4(-simd_dot(right, eye), -simd_dot(up, eye), simd_dot(forward, eye), 1)
        ))
        denoiser.viewToClipMatrix = uniforms.orthographic != 0
            ? simd_float4x4(columns: (
                SIMD4(1 / across, 0, 0, 0), SIMD4(0, 1 / tall, 0, 0), SIMD4(0, 0, 1 / (far - near), 0),
                SIMD4(0, 0, far / (far - near), 1)
            ))
            : simd_float4x4(columns: (
                SIMD4(1 / across, 0, 0, 0), SIMD4(0, 1 / tall, 0, 0), SIMD4(0, 0, 0, -1), SIMD4(0, 0, near, 0)
            ))
        denoiser.encode(commandBuffer: commands)
        commands.commit()
        commands.waitUntilCompleted()
        lastFrame = commands.gpuEndTime - commands.gpuStartTime
        scene.drawn()
        self.before = self.uniforms
        isFirst = false
        count += 1
        frames += 1

        // A frame is a sixtieth of a second, and this is not all of it.
        // Fewer pixels once it has been late for a while, since making
        // the denoiser again shows; more only after it has had time to
        // spare for much longer, and longer still each time that turns
        // out to have been too many. The first frames of a new denoiser
        // are slow whatever the size.
        sinceMade += 1
        guard sinceMade > 30 else { return }
        if lastFrame > 0.0145 {
            quick = 0
            slow += 1
            if slow >= 20, step < Self.budgets.count - 1 {
                step += 1
                slow = 0
                patience *= 2
                make()
            }
        } else if lastFrame < 0.007 {
            slow = 0
            quick += 1
            if quick >= patience, step > 0 {
                step -= 1
                quick = 0
                make()
            }
        } else {
            slow = max(slow - 1, 0)
            quick = 0
        }
    }

    /// Laid out as the kernel's `Shown`.
    private struct Shown {
        var ground: SIMD4<Float>
    }

    /// A list of commands to put `show` in, and whatever puts the result
    /// on a screen.
    func commands() -> MTLCommandBuffer? { queue.makeCommandBuffer() }

    /// Writes the picture as it stands onto `screen`, as a screen shows
    /// light.
    func show(on screen: MTLTexture, in commands: MTLCommandBuffer) {
        guard let encoder = commands.makeComputeCommandEncoder() else { return }
        let light = Self.light(shownAs: ground)
        let clean = scene == nil ? nil : frame?.clean
        var shown = Shown(ground: SIMD4(light, light, light, clean == nil ? 1 : 0))
        encoder.setComputePipelineState(showing)
        encoder.setTexture(screen, index: 0)
        encoder.setTexture(clean ?? blank, index: 1)
        encoder.setBytes(&shown, length: MemoryLayout<Shown>.stride, index: 0)
        encoder.dispatchThreadgroups(
            MTLSize(width: (screen.width + 7) / 8, height: (screen.height + 7) / 8, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1)
        )
        encoder.endEncoding()
    }

    /// The canvas's picture of `model` as the view comes to where it is
    /// over `turned` frames, half a degree or so each as it is by hand,
    /// and then stays there for `stopped` more: what the debug snapshot
    /// checks it by. `moves` are parts dragged to where they are drawn
    /// over the same frames, a step each, from where they stand.
    @MainActor
    static func still(
        model: DimensionalModel, viewpoint: Viewpoint, hiddenPart: Int?, marks: Marks = Marks(), isLight: Bool = false,
        width: Int, height: Int, turned: Int, stopped: Int, moves: [Int: simd_float4x4] = [:]
    ) throws -> CGImage {
        let tracer = try LiveRayTracer()
        var spent = 0.0, drawn = 0, taking = 0.0
        for frame in stride(from: turned, through: -stopped, by: -1) {
            var earlier = viewpoint
            earlier.azimuth -= Float(max(frame, 0)) * 0.01
            var wanted = Wanted(
                model: model, viewpoint: earlier, hiddenPart: hiddenPart, marks: marks, isLight: isLight,
                width: width, height: height
            )
            // Slid, not turned, as far along as the view has come.
            let come = turned > 0 ? Float(turned - max(frame, 0)) / Float(turned) : 1
            wanted.moves = moves.mapValues { move in
                var partway = move
                partway.columns.3 = SIMD4(move.columns.3.x * come, move.columns.3.y * come, move.columns.3.z * come, 1)
                return partway
            }
            let began = ProcessInfo.processInfo.systemUptime
            _ = tracer.take(wanted)
            if drawn >= 4 { taking += ProcessInfo.processInfo.systemUptime - began }
            guard tracer.scene != nil else { throw RayTracer.Failure.nothingToDraw }
            tracer.draw()
            // The first few frames are slow, the kernels being new.
            if drawn >= 4 { spent += tracer.lastFrame }
            drawn += 1
        }
        if drawn > 4 {
            NSLog(
                "Dimensional: drew %d frames of %d by %d, %.1f ms each, taken up in %.2f ms each", drawn, width, height,
                spent / Double(drawn - 4) * 1000, taking / Double(drawn - 4) * 1000
            )
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
        )
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .shared
        guard let screen = tracer.device.makeTexture(descriptor: descriptor), let commands = tracer.commands()
        else { throw RayTracer.Failure.noMemory }
        tracer.show(on: screen, in: commands)
        commands.commit()
        commands.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        screen.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ),
              let image = context.makeImage()
        else { throw RayTracer.Failure.noMemory }
        return image
    }
}

private extension SIMD4 where Scalar == Float {
    var xyz: SIMD3<Float> { SIMD3(x, y, z) }
}

#endif

extension RayTracer {
    /// The canvas's kernels, compiled with the still's and after it, whose
    /// paths they follow.
    static let liveKernels = #"""

    struct Sight {
        // where the eye was for the frame before, as `Uniforms` has it
        float4 eye;
        float4 forward;
        float4 right;
        float4 up;
        // what is behind everything
        float4 ground;
        // where in its pixel each path starts, from the pixel's middle
        float2 jitter;
        // the nearest and the furthest that depth is measured between
        float near;
        float far;
        uint paths;
        uint frame;
        uint spare0;
        uint spare1;
    };

    // Where in the picture, in pixels, the eye that looks along `forward`
    // from `eye` sees `point`.
    static float2 seenAt(float3 point, float4 eye, float4 forward, float4 right, float4 up, constant Uniforms &u) {
        float3 v = point - eye.xyz;
        float deep = u.orthographic != 0 ? 1.0f : max(dot(v, forward.xyz), 1e-6f);
        float x = dot(v, right.xyz) / (dot(right.xyz, right.xyz) * deep);
        float y = dot(v, up.xyz) / (dot(up.xyz, up.xyz) * deep);
        return float2((x + 1.0f) * 0.5f * float(u.width), (1.0f - y) * 0.5f * float(u.height));
    }

    // A frame of the canvas's picture: the light along the few paths
    // through each pixel, which is mostly grain, and beside it what the
    // denoiser needs to know of the surface each pixel shows to make a picture of
    // that: how deep in the view it is, where in the picture it was a
    // frame ago, what it scatters and what it reflects, which way it
    // faces, how rough it is, and how far off what it reflects is.
    kernel void sight(
        uint2 at [[thread_position_in_grid]],
        texture2d<float, access::write> noisy [[texture(0)]],
        texture2d<float> picture [[texture(1)]],
        constant Uniforms &u [[buffer(0)]],
        const device packed_float3 *positions [[buffer(1)]],
        const device packed_float3 *normals [[buffer(2)]],
        const device uint *indices [[buffer(3)]],
        const device uint *triangleMaterials [[buffer(4)]],
        const device Material *materials [[buffer(5)]],
        instance_acceleration_structure structure [[buffer(6)]],
        const device float *lampRows [[buffer(7)]],
        const device float *lampColumns [[buffer(8)]],
        texture2d_array<float> pictures [[texture(2)]],
        const device Decal *decals [[buffer(9)]],
        constant Sight &s [[buffer(10)]],
        const device Placed *places [[buffer(11)]],
        const device uint *bases [[buffer(12)]],
        texture2d<float, access::write> depth [[texture(3)]],
        texture2d<float, access::write> motion [[texture(4)]],
        texture2d<float, access::write> matt [[texture(5)]],
        texture2d<float, access::write> mirror [[texture(6)]],
        texture2d<float, access::write> normal [[texture(7)]],
        texture2d<float, access::write> roughness [[texture(8)]],
        texture2d<float, access::write> reach [[texture(9)]]
    ) {
        if (at.x >= u.width || at.y >= u.height) { return; }
        uint state = mixed(at.x + at.y * u.width) ^ mixed(s.frame * 9781u + 17u);
        float2 within = float2(0.5f) + s.jitter;
        First first;
        float4 seen = followed(
            at, within, state, first, s.paths > 1u, 1.0f, picture, u, positions, normals, indices, triangleMaterials, materials,
            structure, lampRows, lampColumns, pictures, decals, places, bases
        );
        for (uint path = 1u; path < s.paths; path++) {
            First other;
            seen += followed(
                at, within, state, other, false, float(s.paths) / float(s.paths - 1u), picture, u, positions, normals,
                indices, triangleMaterials, materials,
                structure, lampRows, lampColumns, pictures, decals, places, bases
            );
        }
        seen /= float(max(s.paths, 1u));
        // A bright speck is more than the denoiser can spread.
        noisy.write(float4(min(seen.rgb, float3(8.0f)) + s.ground.rgb * (1.0f - seen.a), 1.0f), at);

        if (first.met < 0.5f) {
            depth.write(float4(0.0f), at);
            motion.write(float4(0.0f), at);
            matt.write(float4(1.0f), at);
            mirror.write(float4(0.0f), at);
            normal.write(float4(-u.forward.xyz, 0.0f), at);
            roughness.write(float4(1.0f), at);
            reach.write(float4(0.0f), at);
            return;
        }
        float deep = dot(first.point - u.eye.xyz, u.forward.xyz);
        depth.write(float4(u.orthographic != 0
            ? clamp((s.far - deep) / (s.far - s.near), 0.0f, 1.0f)
            : clamp(s.near / max(deep, s.near), 0.0f, 1.0f)), at);
        float2 now = seenAt(first.point, u.eye, u.forward, u.right, u.up, u);
        // Where it was then: the same place, unless a drag has moved it.
        float2 then = seenAt(first.before, s.eye, s.forward, s.right, s.up, u);
        motion.write(float4(then - now, 0.0f, 0.0f), at);
        matt.write(float4(first.matt, 1.0f), at);
        mirror.write(float4(first.mirror, 1.0f), at);
        normal.write(float4(first.normal, 0.0f), at);
        roughness.write(float4(first.roughness), at);
        reach.write(float4(first.onward < 0.0f ? 1000.0f * s.near : first.onward), at);
    }

    struct Shown {
        // what is behind everything, as light, and in `a` whether there
        // is nothing to show but that
        float4 ground;
    };

    // Light as a screen can show it (see `RayTracer.toned`).
    static float3 toned(float3 light) {
        float3 x = max(light, float3(0.0f));
        float3 filmed = clamp(x * (2.51f * x + 0.03f) / (x * (2.43f * x + 0.59f) + 0.14f), 0.0f, 1.0f);
        return select(1.055f * pow(filmed, float3(1.0f / 2.4f)) - 0.055f, filmed * 12.92f, filmed <= float3(0.0031308f));
    }

    // The picture onto the screen.
    kernel void show(
        uint2 at [[thread_position_in_grid]],
        texture2d<float, access::write> screen [[texture(0)]],
        texture2d<float> clean [[texture(1)]],
        constant Shown &s [[buffer(0)]]
    ) {
        if (at.x >= screen.get_width() || at.y >= screen.get_height()) { return; }
        constexpr sampler smooth(filter::linear, address::clamp_to_edge);
        float2 uv = (float2(at) + 0.5f) / float2(screen.get_width(), screen.get_height());
        float3 seen = s.ground.a > 0.5f ? s.ground.rgb : clean.sample(smooth, uv, level(0)).rgb;
        screen.write(float4(toned(seen), 1.0f), at);
    }
    """#
}

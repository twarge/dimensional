// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if canImport(MetalFX)

import DimensionalCore
import Metal
import QuartzCore
import SwiftUI
import simd

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The ray-traced picture of the model that lies under the canvas while it
/// is Visualized (see `LiveRayTracer`).
///
/// The canvas's RealityView is clear wherever it draws nothing, and while
/// this is under it the scene draws its surfaces as depth alone (see
/// `CanvasScene.Appearance.isRayTraced`): what shows of the model is this
/// picture, and what RealityKit still draws, the handles, edges and
/// sketches, lies over it and is hidden by it where the model is in front.
/// Both are seen through the one camera (`Viewpoint.ray`), so they agree.
struct LiveRayTraceView {
    var model: DimensionalModel
    var viewpoint: Viewpoint
    var hiddenPart: Int?
    var marks: LiveRayTracer.Marks
    var isLight: Bool
    var lighting: CanvasLighting
    /// Whether the lighting stays where the eye is (`CanvasLighting.turn`).
    var turnsModel: Bool
    var showsGrid: Bool
    var showsFloor: Bool
    /// What a drag moves, which the picture is told of at each step as
    /// the scene is, and this view is not (`CanvasMoves`).
    var moves: CanvasMoves?
    /// Keeps what RealityKit draws over the picture in step with it.
    var step: RayTraceStep?

    @MainActor
    fileprivate func update(_ surface: RayTraceSurface) {
        surface.step = step
        surface.moves = moves
        surface.show(
            model: model, viewpoint: viewpoint, hiddenPart: hiddenPart, marks: marks, isLight: isLight,
            lighting: lighting, turnsModel: turnsModel, showsGrid: showsGrid, showsFloor: showsFloor
        )
    }
}

#if os(macOS)
extension LiveRayTraceView: NSViewRepresentable {
    func makeNSView(context: Context) -> RayTraceSurface { RayTraceSurface() }
    func updateNSView(_ surface: RayTraceSurface, context: Context) { update(surface) }
    static func dismantleNSView(_ surface: RayTraceSurface, coordinator: ()) { surface.stop() }
}
#else
extension LiveRayTraceView: UIViewRepresentable {
    func makeUIView(context: Context) -> RayTraceSurface { RayTraceSurface() }
    func updateUIView(_ surface: RayTraceSurface, context: Context) { update(surface) }
    static func dismantleUIView(_ surface: RayTraceSurface, coordinator: ()) { surface.stop() }
}
#endif

#if os(macOS)
typealias RayTraceSurfaceBase = NSView
#else
typealias RayTraceSurfaceBase = UIView
#endif

/// Keeps what RealityKit draws over the ray-traced picture, the edges
/// and handles and sketches, in step with it as the view turns and as a
/// thing is dragged.
///
/// A view turned reaches RealityKit at once and is on screen a frame
/// later; the ray-traced picture of it has to be made first, and comes a
/// frame or two after that, so the edges would run ahead of the surfaces
/// they are the edges of. So while the picture is ray traced the canvas
/// does not move RealityKit's camera itself: it leaves it to this, which
/// moves it when the picture seen from there is handed to the screen.
/// A step of a drag is the same: the parts it moves and the gizmo that
/// goes with them are put where it has them when the picture of them
/// there is.
@MainActor @Observable
final class RayTraceStep {
    /// Moves RealityKit's camera to where a picture was made from.
    @ObservationIgnored var move: ((Viewpoint, DimensionalModel) -> Void)?
    /// Puts the parts a drag moves, and its gizmo, where a picture has them.
    @ObservationIgnored var place: (([Int: simd_float4x4], PlacementGizmo?) -> Void)?
    /// Whether what a drag moves is this's to place: pictures are being
    /// made and one has been.
    var places: Bool { isLive && hasPicture }
    /// Whether pictures are being made, so that the camera is this's to move.
    @ObservationIgnored fileprivate(set) var isLive = false
    /// Whether one has been made, which the first takes a good part of a
    /// second to be: until then RealityKit goes on drawing the model, and
    /// what the canvas is turning to can be followed.
    fileprivate(set) var hasPicture = false
    /// The view RealityKit's camera was last put at, by `move` or by the
    /// canvas. The handles are sized and placed for that view and no other:
    /// sized for the view asked for while the camera still stood where the
    /// last picture was made from, the gizmo swelled as the camera then
    /// came on toward it, and shrank back at the next update.
    @ObservationIgnored var cameraView: Viewpoint?
}

/// A Metal layer, and the thread that draws the model into it.
final class RayTraceSurface: RayTraceSurfaceBase {
    var step: RayTraceStep? {
        didSet {
            oldValue?.isLive = oldValue === step && driver != nil
            step?.isLive = driver != nil
        }
    }
    /// What a drag moves on the canvas at one step of it.
    private struct Held: Equatable {
        var parts: [Int: simd_float4x4] = [:]
        var gizmo: PlacementGizmo?
    }

    /// The views asked for and not yet shown, by the number each was
    /// asked for with, and what a drag had moved in each: nil where
    /// that is not for `step` to place.
    private var asked: [(serial: Int, viewpoint: Viewpoint, model: DimensionalModel, held: Held?)] = []
    private var serial = 0
    /// The model RealityKit's camera was last moved for.
    private var movedFor: UUID?

    /// The picture asked for with `serial` is on its way to the screen.
    fileprivate func shows(_ serial: Int) {
        guard let last = asked.last(where: { $0.serial <= serial }) else { return }
        asked.removeAll { $0.serial <= serial }
        if let step, step.isLive, !step.hasPicture { step.hasPicture = true }
        // A step of a drag leaves the view where it was, and the camera.
        if let step, step.cameraView != last.viewpoint || movedFor != last.model.id {
            step.cameraView = last.viewpoint
            movedFor = step.move == nil ? nil : last.model.id
            step.move?(last.viewpoint, last.model)
        }
        if let held = last.held { step?.place?(held.parts, held.gizmo) }
    }

    /// What a drag moves, followed step by step.
    var moves: CanvasMoves? {
        didSet {
            guard moves !== oldValue else { return }
            moves?.follow(self) { [weak self] moves in self?.follow(moves) }
        }
    }
    private var held = Held()
    private var lit: Set<DimensionalSubElement> = []
    /// Whether a drag has ended, or a build has come in under one, and
    /// the canvas has not yet said in what.
    private var awaitsCanvas = false
    /// The build the moves were of when the canvas last handed over a
    /// model (`CanvasMoves.model`).
    private var builtFor: UUID?

    /// A step of a drag: a picture of the parts where it has them.
    ///
    /// Not the last step, which puts them back where they stand: that
    /// comes with the model built of where they were let go, or with
    /// none if the drag was given up, and either way the canvas is made
    /// again for it and says which (`show`). A picture of the model as it
    /// was with nothing moved, in between, would show the thing back where
    /// it was picked up for a frame. Nor a step in a build the canvas has
    /// not handed over yet, as when the build of a change comes in while
    /// its thing glides there: the moves are from where that build has
    /// the parts, and in the model before it would put them elsewhere for
    /// a frame.
    private func follow(_ moves: CanvasMoves) {
        let now = Held(parts: moves.parts, gizmo: moves.gizmo)
        guard now != held || moves.lit != lit else { return }
        // A gizmo taken hold of and not yet moved changes no picture.
        let changes = !now.parts.isEmpty || moves.lit != lit
        if moves.model != builtFor {
            awaitsCanvas = true
            for index in asked.indices { asked[index].held = nil }
        } else if !now.parts.isEmpty {
            awaitsCanvas = false
        } else if !held.parts.isEmpty {
            awaitsCanvas = true
            for index in asked.indices { asked[index].held = nil }
        }
        held = now
        lit = moves.lit
        if changes, !awaitsCanvas { push() }
    }

    private let metalLayer = CAMetalLayer()
    private let driver: RayTraceDriver?
    private var shown: (
        model: DimensionalModel, viewpoint: Viewpoint, hiddenPart: Int?, marks: LiveRayTracer.Marks, isLight: Bool,
        lighting: CanvasLighting, turnsModel: Bool, showsGrid: Bool, showsFloor: Bool
    )?

    /// As many pixels as the picture is made at. A bigger canvas has one
    /// of this many, stretched: the denoiser's work goes by the size of
    /// the picture it makes, and more would not leave a frame done in
    /// time for the next.
    private static let mostPixels = 3_000_000.0

    init() {
        let drawnOn = metalLayer
        driver = (try? LiveRayTracer()).map { RayTraceDriver(tracer: $0, layer: drawnOn) }
        super.init(frame: .zero)
        driver?.shows = { [weak self] serial in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.shows(serial) } }
        }
        metalLayer.device = driver?.device
        metalLayer.pixelFormat = .bgra8Unorm
        // The kernel writes straight onto it.
        metalLayer.framebufferOnly = false
        metalLayer.isOpaque = true
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        #if os(macOS)
        layer = metalLayer
        wantsLayer = true
        #else
        isUserInteractionEnabled = false
        metalLayer.frame = bounds
        layer.addSublayer(metalLayer)
        #endif
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not in a nib") }

    deinit { driver?.stop() }

    func stop() {
        driver?.stop()
        step?.isLive = false
        step?.hasPicture = false
    }

    func show(
        model: DimensionalModel, viewpoint: Viewpoint, hiddenPart: Int?, marks: LiveRayTracer.Marks, isLight: Bool,
        lighting: CanvasLighting, turnsModel: Bool, showsGrid: Bool, showsFloor: Bool
    ) {
        shown = (model, viewpoint, hiddenPart, marks, isLight, lighting, turnsModel, showsGrid, showsFloor)
        awaitsCanvas = false
        builtFor = moves?.model
        held = Held(parts: moves?.parts ?? [:], gizmo: moves?.gizmo)
        lit = moves?.lit ?? []
        push()
    }

    #if os(macOS)
    // The canvas's input layer is over this, and takes every click.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        resize(scale: window?.backingScaleFactor ?? 2)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        resize(scale: window?.backingScaleFactor ?? 2)
    }
    #else
    override func layoutSubviews() {
        super.layoutSubviews()
        metalLayer.frame = bounds
        resize(scale: traitCollection.displayScale)
    }
    #endif

    private func resize(scale: CGFloat) {
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        guard size.width >= 1, size.height >= 1 else { return }
        metalLayer.contentsScale = scale
        if metalLayer.drawableSize != size { metalLayer.drawableSize = size }
        push()
    }

    /// Hands the thread what is to be drawn now, at the layer's size.
    private func push() {
        let size = metalLayer.drawableSize
        guard let driver, let shown, size.width >= 1, size.height >= 1 else { return }
        let fit = min(1, (Self.mostPixels / Double(size.width * size.height)).squareRoot())
        serial += 1
        // What a drag moves is the step's to place only while it moves
        // anything: with nothing moved the canvas places it all itself.
        asked.append((serial, shown.viewpoint, shown.model, held.parts.isEmpty ? nil : held))
        // Never many: each is dropped when its picture, or a later one, is shown.
        if asked.count > 64 { asked.removeFirst(asked.count - 64) }
        // What a held thing is lined up by is lit as what is picked is
        // (see `CanvasScene.light`).
        var marks = shown.marks
        for element in lit {
            marks.selectedElements[element.objectID, default: []].insert(element.element)
            marks.selectedObjects.remove(element.objectID)
        }
        var wanted = LiveRayTracer.Wanted(
            model: shown.model, viewpoint: shown.viewpoint, hiddenPart: shown.hiddenPart, marks: marks,
            isLight: shown.isLight, width: Int(Double(size.width) * fit), height: Int(Double(size.height) * fit),
            lighting: shown.lighting, turnsModel: shown.turnsModel, showsGrid: shown.showsGrid,
            showsFloor: shown.showsFloor
        )
        wanted.moves = held.parts
        driver.want(serial: serial, wanted)
    }
}

/// The thread a canvas's ray-traced picture is drawn on, and what it is
/// told to draw.
///
/// Away from the main thread, because it waits: for the graphics to
/// finish each frame, and for the screen to be ready for the next. It
/// draws a frame whenever what it is told to draw has changed, a few more
/// once nothing does (see `LiveRayTracer.lingering`), and then sleeps
/// until something does.
private final class RayTraceDriver: @unchecked Sendable {
    private let tracer: LiveRayTracer
    private let layer: CAMetalLayer
    private let condition = NSCondition()
    private var wanted: LiveRayTracer.Wanted?
    private var serial = 0
    /// Called, from this thread, when the picture asked for with a serial
    /// number is handed to the screen.
    var shows: (@Sendable (Int) -> Void)?
    private var isNew = false
    private var isStopped = false

    var device: MTLDevice { tracer.device }

    init(tracer: LiveRayTracer, layer: CAMetalLayer) {
        self.tracer = tracer
        self.layer = layer
        let thread = Thread { [self] in run() }
        thread.name = "Dimensional ray tracing"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func want(serial: Int, _ wanted: LiveRayTracer.Wanted) {
        condition.lock()
        self.wanted = wanted
        self.serial = serial
        isNew = true
        condition.signal()
        condition.unlock()
    }

    func stop() {
        condition.lock()
        isStopped = true
        condition.signal()
        condition.unlock()
    }

    #if DEBUG
    private struct SpinLog {
        /// `spin` or `drag`, whichever probe is asked for.
        static let probe = ["SPIN", "DRAG"].first { ProcessInfo.processInfo.environment["DIMENSIONAL_\($0)"] != nil }?
            .lowercased()
        var since = 0.0
        var frames = 0
        var spent = 0.0
        var worst = 0.0
        /// The longest that what was to be drawn took to take up: for a
        /// step of a drag, the parts where it has them.
        var taking = 0.0
    }
    #endif

    private func run() {
        #if DEBUG
        var log = SpinLog()
        #endif
        var isSettled = false
        while true {
            condition.lock()
            while !isStopped, wanted == nil || (!isNew && isSettled) { condition.wait() }
            guard !isStopped, let wanted else {
                condition.unlock()
                return
            }
            let new = isNew
            let serial = serial
            isNew = false
            condition.unlock()

            autoreleasepool {
                #if DEBUG
                let began = ProcessInfo.processInfo.systemUptime
                #endif
                // A picture that is not the last one is a canvas at work,
                // which a render in any window waits for.
                if new, tracer.take(wanted) { CanvasHaste.note() }
                #if DEBUG
                log.taking = max(log.taking, ProcessInfo.processInfo.systemUptime - began)
                #endif
                if !tracer.isSettled {
                    tracer.draw()
                    present()
                    if new { shows?(serial) }
                    #if DEBUG
                    log.frames += 1
                    log.spent += tracer.lastFrame
                    log.worst = max(log.worst, tracer.lastFrame)
                    #endif
                }
                else if new { shows?(serial) }
                isSettled = tracer.isSettled
            }
            #if DEBUG
            // DIMENSIONAL_SPIN, which turns the view, and DIMENSIONAL_DRAG,
            // which drags a thing, have this say each second how that
            // went here.
            let now = ProcessInfo.processInfo.systemUptime
            if let probe = SpinLog.probe, now - log.since >= 1 {
                if log.frames > 0 {
                    FileHandle.standardError.write(Data(String(
                        format: "%@: ray traced %d frames of %@, %.1f ms each, %.1f ms at worst, taken up in %.2f ms at worst\n",
                        probe, log.frames, tracer.sizes, log.spent / Double(log.frames) * 1000, log.worst * 1000,
                        log.taking * 1000
                    ).utf8))
                }
                log = SpinLog(since: now)
            }
            #endif
        }
    }

    private func present() {
        guard let drawable = layer.nextDrawable(), let commands = tracer.commands() else { return }
        tracer.show(on: drawable.texture, in: commands)
        commands.present(drawable)
        commands.commit()
    }
}

#endif

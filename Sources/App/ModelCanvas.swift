// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Metal
import DimensionalCore
import RealityKit
import SwiftUI
import simd

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What a drag moves on the canvas at each step: the parts drawn moved, by
/// how, the gizmo where a held handle has it, and the faces and edges the
/// thing is lined up by, which are lit. Told straight to the canvases that
/// draw them, which move those parts' entities and the gizmo's, light those
/// parts' faces, and go over nothing else: a step of a drag is a matrix for
/// each thing that moves, and no view is made again for it. Only whether
/// anything is moved at all is observed, which how the canvas draws follows.
@MainActor
@Observable
final class CanvasMoves {
    @ObservationIgnored var parts: [Int: simd_float4x4] = [:] {
        didSet {
            guard parts != oldValue else { return }
            if isMoving != !parts.isEmpty { isMoving = !parts.isEmpty }
            tell()
        }
    }
    @ObservationIgnored var gizmo: PlacementGizmo? {
        didSet { if gizmo != oldValue { tell() } }
    }
    @ObservationIgnored var lit: Set<DimensionalSubElement> = [] {
        didSet { if lit != oldValue { tell() } }
    }
    /// Whether any part is drawn moved.
    private(set) var isMoving = false
    /// The build the parts are moved in, as whoever moves them has it. A
    /// build that comes in while things are drawn moved changes the model
    /// and how far they are moved in the same turn, and the canvas is
    /// handed that model only when it is next made again: what draws from
    /// the model it was handed (`RayTraceSurface`) leaves a step of
    /// another build until it has that one.
    @ObservationIgnored var model: UUID?
    @ObservationIgnored private var followers: [(owner: () -> AnyObject?, change: (CanvasMoves) -> Void)] = []

    /// Has `change` called now and at each change, while `owner` lives.
    func follow(_ owner: AnyObject, _ change: @escaping (CanvasMoves) -> Void) {
        followers.removeAll { $0.owner() == nil || $0.owner() === owner }
        followers.append(({ [weak owner] in owner }, change))
        change(self)
    }

    private func tell() {
        for follower in followers where follower.owner() != nil { follower.change(self) }
    }
}

/// RealityKit viewport for a tessellated model.
///
/// The scene itself is `CanvasScene`, which outlives every model this view is
/// handed and brings itself up to date with each one — so an edit re-uploads
/// the parts it changed and nothing else. This view owns the camera, turns
/// input (`CanvasGesture`) into camera moves and picks, and says how the scene
/// should look: draw style, selection, the face or edge under the pointer.
struct ModelCanvas: View {
    var model: DimensionalModel
    /// What is drawn in the model's place while it has not been built yet:
    /// the meshes kept from its last build (`MeshCache`), or
    /// else the parts a first build has got to so far, with boxes for those
    /// still to come (`DocumentSession.interim`). Only drawn: everything
    /// that picks, measures or follows the pointer goes by `model`, which
    /// has none of it.
    var interim: DimensionalModel?
    /// What the scene draws: the model, or what stands in for its picture.
    private var drawn: DimensionalModel { interim ?? model }
    /// Core object ids of the selected parts.
    var selection: Set<Int> = []
    /// Selected faces and edges.
    var subSelection: Set<DimensionalSubElement> = []
    /// Whether a click on a solid picks the face or edge under it, and a
    /// double click the whole solid, rather than a click the whole solid —
    /// and the pointer lights up what a click would pick.
    var picksSubElements = false
    /// The canvas is only looked through: a render's frame lies on it. The
    /// view turns, slides and zooms as ever, and nothing is picked,
    /// lit up under the pointer, or moved.
    var navigatesOnly = false
    /// The face or edge the arrow keys are on and have not picked, lit as
    /// the pointer lights what it is over (`CanvasKeyPicking.swift`).
    var keyLit: DimensionalSubElement?
    /// The edges round a face, which wireframe lights for the face under
    /// the pointer, having no surface to light.
    var hoverEdges: (DimensionalSubElement) -> Set<Int> = { _ in [] }
    @Binding var viewpoint: Viewpoint
    /// Called with the part struck by a click — nil for empty space — and
    /// whether the click was meant to extend the selection rather than replace
    /// it.
    var onPick: ((Int?, Bool) -> Void)?
    /// Called with the part struck by an Option-click, to pick the whole
    /// body it is, and whether Shift or Command was held as well to add it.
    var onPickBody: ((Int?, Bool) -> Void)?
    /// Called with the part struck by a double-click, after it is picked,
    /// and the face or edge under the pointer: to open what made it.
    var onOpen: ((Int, DimensionalSubElement?) -> Void)?
    /// The same, for a click while `picksSubElements` is on: the face or edge
    /// struck, nil for empty space or a part whose mesh names none.
    var onPickSubElement: ((DimensionalSubElement?, Bool) -> Void)?
    /// While a sketch is being edited, clicks land on its plane instead of
    /// selecting, and arrive here in the sketch's own coordinates.
    var sketchPlane: SketchPlane?
    /// Called with the point clicked on the sketch plane, how much of the
    /// sketch a few pixels covers — which is what "near" has to mean when
    /// deciding whether a click meant a line — and the click count, so a
    /// double-click can end a polyline.
    var onSketchPoint: ((SIMD2<Double>, Double, Int) -> Void)?
    /// While a sketch is being edited, whether a click is meant for the
    /// model rather than the plane: to take an edge of it into the sketch.
    var sketchPicksModel = false
    /// Called, while `sketchPicksModel` is on, with the edge under a click
    /// (nil for none), where the click meets the sketch's plane, and the
    /// same tolerance as `onSketchPoint`.
    var onSketchModelPick: ((DimensionalSubElement?, SIMD2<Double>?, Double) -> Void)?
    /// Called as the pointer moves over the sketch plane, with the same
    /// tolerance; nil when it leaves the plane or the canvas, or is over a
    /// control. This is what the rubber band and the snap marker follow.
    var onSketchHover: ((SIMD2<Double>?, Double) -> Void)?
    /// Called when the button goes down on the sketch plane. True means the
    /// drag that follows moves sketch geometry instead of turning the camera.
    var onSketchPress: ((SIMD2<Double>, Double) -> Bool)?
    /// What a finger takes hold of here and does not slide the view, and
    /// whether it does of a handle here in the sketch's coordinates.
    /// Neither changes anything.
    var fingerHolds: ((CGPoint, CGSize) -> FingerHold?)?
    var fingerHoldsSketch: ((SIMD2<Double>, Double) -> Bool)?
    /// The pointer during such a drag, in the sketch's coordinates, and
    /// whether the button has been let go.
    var onSketchDrag: ((SIMD2<Double>, Bool) -> Void)?
    /// A click the window wants first — on a plane being chosen, say — with
    /// the canvas's size, the face or edge under it, and whether it adds to
    /// the selection. True takes the click.
    var onDirectTap: ((CGPoint, CGSize, DimensionalSubElement?, Bool) -> Bool)?
    /// The pointer moving, for whatever the window draws under it.
    var onDirectHover: ((CGPoint?, CGSize) -> Void)?
    /// The button going down. True means the drag that follows belongs to a
    /// tool's handle instead of turning the camera.
    var onDirectPress: ((CGPoint, CGSize) -> Bool)?
    /// The pointer during such a drag, and whether the button has been let go.
    var onDirectDrag: ((CGPoint, CGSize, Bool) -> Void)?
    /// Such a drag taken back: true when what it was moving went back.
    var onDirectPutBack: (() -> Bool)?
    /// Called when a lasso drawn on the canvas is let go, with the parts
    /// that lie wholly inside it and whether they add to the selection.
    /// Nil when a drag on empty canvas should select nothing: a plane is
    /// being chosen, say, or a tool is at work.
    var onLasso: ((Set<Int>, Bool) -> Void)?
    /// The same while a sketch is being edited: the lasso's outline on the
    /// sketch's plane, in its coordinates.
    var onSketchLasso: (([SIMD2<Double>], Bool) -> Void)?
    /// The side of an Apple Pencil was double-tapped, or it was squeezed:
    /// what for, where its tip is, the canvas's size and what is under it.
    var onPencil: ((PencilAction, CGPoint, CGSize, DimensionalSubElement?) -> Void)?
    /// A right-click that turned nothing, or a finger held still, on the
    /// sketch's plane: where, in its coordinates, with the same tolerance as
    /// `onSketchPoint`, and where on the canvas. True when it opened a menu.
    var onSketchSecondary: ((SIMD2<Double>, Double, CGPoint) -> Bool)?
    /// A right-click that turned nothing, or a finger held still, on the
    /// model with no sketch open: where on the canvas, the canvas's size,
    /// and the face or edge a click there would pick. True when it opened
    /// a menu.
    var onSecondary: ((CGPoint, CGSize, DimensionalSubElement?) -> Bool)?
    /// What alone may be lit under the pointer and picked, while only some
    /// faces and edges will do: a polar pattern's axis being picked, say.
    /// Nil for anything.
    var accepts: ((DimensionalSubElement) -> Bool)?
    /// A part not to draw: the sketch being edited, which the overlay draws
    /// itself, construction geometry and all.
    var hiddenPart: Int?
    /// Parts drawn fainter: while a thing is dragged, those outside the
    /// part being worked in, which stay where they are.
    var fadedParts: Set<Int> = []
    /// Parts drawn moved, by how: a sketch turning over. Asked for in this
    /// view's own body, which each step of the turn runs again, and not in
    /// the window's.
    var turnedParts: () -> [Int: simd_float4x4] = { [:] }
    /// What a drag moves, which the scene is told of at each step and this
    /// view is not (`CanvasMoves`).
    var moves: CanvasMoves?
    /// Where a control sits over the canvas, in the canvas's own coordinates.
    ///
    /// The input layer is under such a control and does not see its clicks;
    /// this keeps it from treating the pointer resting there as resting on
    /// the canvas too, and from picking through the control if a click ever
    /// did reach it.
    var ignoring: CGRect = .zero
    /// A sketch tool is drawing: on a touch screen one finger is then the
    /// pointer rather than an orbit (see `CanvasInputLayer`).
    var dragTracksPointer = false
    /// The handles drawn over the model, solid and lit: see `HandleLayer`.
    var handles = CanvasHandles()

    /// Persistent across models: see `CanvasScene`. Cheap to make, so the
    /// copies SwiftUI makes and discards when it re-creates this view cost
    /// nothing.
    @State private var scene = CanvasScene()
    @State private var handleLayer = HandleLayer()
    @State private var canvasSize: CGSize = .zero
    /// How far the canvas runs out under the panels at each side of the
    /// window: what is framed is framed in what is between them.
    @Environment(\.panelClearance) private var panelClearance
    @Environment(\.displayScale) private var displayScale
    /// Light or dark: the canvas's ground, and with it the colors baked
    /// into the scene's materials, which are made again when it changes.
    @Environment(\.colorScheme) private var colorScheme
    /// The orbit under way, between one report of the drag and the next.
    @State private var orbitDrag: OrbitDrag?
    /// Whether a square view had hold of the last orbit when the hand let
    /// go: the coasting that follows then turns nothing.
    @State private var orbitRests = false
    /// The face or edge under the pointer, while picking those.
    @State private var hovered: DimensionalSubElement?
    /// Where the button went down, while the drag from there belongs to the
    /// sketch rather than the camera.
    @State private var sketchDragFrom: CGPoint?
    /// The same, for a drag that belongs to a tool's handle.
    @State private var directDragFrom: CGPoint?
    /// Where the button last went down, which is where a lasso starts.
    @State private var pressedAt: CGPoint?
    /// The lasso being drawn, in the canvas's coordinates: a rectangle's
    /// four corners, or a lasso's every point.
    @State private var lasso: [CGPoint] = []
    /// Whether a drag draws a lasso, or a rectangle.
    @AppStorage(Preference.selectsWithLasso) private var selectsWithLasso = false
    /// How far the model is faded back behind a sketch, from 0 to what
    /// the sketch's Dim Model control says, 1 until it is changed: up on
    /// opening one and down on leaving it, over a moment.
    @State private var sketchFade: Float = 0
    @AppStorage(Preference.sketchDimming) private var sketchDimming = Preference.defaultSketchDimming
    @AppStorage(Preference.tracesRays) private var tracesRays = true
    @AppStorage(CanvasLighting.preference) private var lighting = CanvasLighting.studio
    @AppStorage(CanvasLighting.turnsModelPreference) private var lightingTurnsModel = false
    @AppStorage(CanvasGrid.visualizedPreference) private var gridInVisualized = true
    @AppStorage(CanvasGrid.otherPreference) private var gridElsewhere = false
    @AppStorage(CanvasGrid.floorPreference) private var showsFloor = true
    #if canImport(MetalFX)
    @State private var rayTraceStep = RayTraceStep()
    #endif

    /// Whether the model's picture is the ray tracer's, under the scene
    /// (see `LiveRayTraceView`): in Visualized, where the graphics can,
    /// and not while the model is drawn some way the ray tracer does not
    /// draw it: faded behind a sketch, with parts drawn moved by a sketch
    /// turning over, colored by its finishes or by a study. Parts a drag
    /// moves it does draw, where the drag has them (`RayTracer.Scene.move`),
    /// and what is outside the part a thing is dragged in it draws fainter,
    /// as the scene does (`LiveRayTracer.Marks.faded`).
    private var isRayTraced: Bool {
        #if os(visionOS)
        false
        #else
        tracesRays && viewpoint.drawStyle == .visualized && LiveRayTracer.isAvailable
            && sketchPlane == nil && sketchFade == 0 && turnedParts().isEmpty
            && !viewpoint.showsFinishes
            && !drawn.bounds.isEmpty && !drawn.parts.contains { !$0.warmth.isEmpty || $0.isThermalSlice }
        #endif
    }
    /// Whether there is a ray-traced picture to see yet, and not only one
    /// on its way (`RayTraceStep.hasPicture`).
    private var showsRayTraced: Bool {
        #if canImport(MetalFX)
        isRayTraced && rayTraceStep.hasPicture
        #else
        false
        #endif
    }
    /// Whether what a drag moves is put where it has it by the ray
    /// tracing, when the picture of it there is shown, and not by the
    /// canvas at once (see `RayTraceStep`).
    private var placesWithPicture: Bool {
        #if canImport(MetalFX)
        showsRayTraced && rayTraceStep.isLive && moves?.isMoving == true
        #else
        false
        #endif
    }
    @State private var fading: Task<Void, Never>?
    /// Counts the times the system's colors have changed, so that the
    /// scene is drawn again in them: what is picked is lit in the system's
    /// color for it (`CanvasPalette.systemSelection`).
    @State private var systemColors = 0

    /// Tells the view the shape of what is seen of the canvas, which is
    /// what a fit fills (see `Viewpoint.aspect`): the canvas less what of
    /// it is under the panels. Only a real change of shape.
    private func noteShape(of size: CGSize) {
        let clear = size.width - 2 * panelClearance
        guard size.height > 0, clear > 0 else { return }
        let aspect = Float(clear / size.height)
        if abs(aspect - viewpoint.aspect) > 0.01 { viewpoint.aspect = aspect }
    }

    var body: some View {
        #if DEBUG
        let _ = DragProbe.canvasesMade += 1
        #endif
        // Read, so that the first ray-traced picture comes here, and the
        // end of a drag that was ray traced: the picture is asked for
        // again with what it ended in (`RayTraceSurface.follow`).
        let _ = (showsRayTraced, isRayTraced && moves?.isMoving == true)
        canvasView
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSColor.systemColorsDidChangeNotification)) { _ in
            CanvasPalette.forgetSystemColors()
            systemColors += 1
        }
        #endif
        // No `.id(model.id)` here: a new model updates the one scene rather
        // than replacing it. The camera survives as before — orbit and distance
        // belong to this view, not to the RealityView inside it.
        .background(CanvasPalette(colorScheme).canvasColor)
        .overlay {
            if lasso.count > 1 {
                Path { path in
                    path.addLines(lasso)
                    path.closeSubpath()
                }
                .fill(Color.accentColor.opacity(0.12))
                .overlay {
                    Path { path in
                        path.addLines(lasso)
                        if !selectsWithLasso { path.closeSubpath() }
                    }
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [5, 4]))
                }
                .allowsHitTesting(false)
            }
        }
        .overlay {
            CanvasInputLayer(
                ignoring: ignoring, dragTracksPointer: dragTracksPointer, holdsForMenu: onSketchSecondary != nil || onSecondary != nil,
                fingerHolds: fingerHolds == nil && fingerHoldsSketch == nil ? nil : { fingerHold(at: $0) }
            ) { handle($0) }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            canvasSize = size
            noteShape(of: size)
        }
        .onChange(of: panelClearance) { noteShape(of: canvasSize) }
        .onChange(of: picksSubElements) { _, picks in
            if !picks { hovered = nil }
        }
        .onChange(of: navigatesOnly) { _, only in
            guard only else { return }
            hovered = nil
            lasso = []
            orbitDrag = nil
        }
        .onChange(of: sketchPicksModel) { _, picks in
            if !picks { hovered = nil }
        }
        .onChange(of: model.id) {
            // What was under the pointer may be gone, or numbered differently.
            hovered = nil
        }
        .onChange(of: sketchPlane != nil, initial: true) { _, sketching in
            fade(to: sketching ? Preference.sketchFadeShare(sketchDimming) : 0)
        }
        .onChange(of: sketchDimming) { _, dimming in
            // As the control is dragged, at once: each step is its own.
            guard sketchPlane != nil else { return }
            fading?.cancel()
            sketchFade = Preference.sketchFadeShare(dimming)
        }
    }

    /// Fades the model back behind a sketch, or brings it forward again.
    ///
    /// The scene's colors are baked into its materials, which SwiftUI's
    /// animations do not reach, so the fade is stepped here: a dozen frames
    /// over a fifth of a second, eased, each one materials made afresh.
    private func fade(to target: Float) {
        fading?.cancel()
        let from = sketchFade
        guard from != target else { return }
        let frames = 12
        fading = Task { @MainActor in
            for frame in 1...frames {
                try? await Task.sleep(for: .milliseconds(16))
                if Task.isCancelled { return }
                let t = Float(frame) / Float(frames)
                let eased = t * t * (3 - 2 * t)
                sketchFade = from + (target - from) * eased
            }
        }
    }

    /// The scene, seen through the canvas's own camera.
    @ViewBuilder
    private var canvasView: some View {
        #if os(visionOS)
        // visionOS gives a RealityView no virtual camera: its content sits in
        // the room, at real size. The canvas is a picture of the model from a
        // camera this view owns, so there the picture is rendered into a flat
        // layer instead — see `FlatCanvasView`.
        FlatCanvas(scene: scene, model: drawn, viewpoint: viewpoint, appearance: appearance, moves: moves)
        #else
        // Known cost, kept for now: on macOS a RealityView draws every display
        // frame while its window is visible, idle or not, even with nothing
        // in it, and waits on the main thread for each frame's turn
        // (`RenderThread::commitFrame → waitForFramePacing`), most of every
        // frame. There is no public switch to draw only on change. Clicks feel
        // slow because of it: after a selection, 60–130 ms go by before a
        // frame. Drawing with a RealityRenderer into a Metal layer only when
        // something changes, as `FlatCanvasView` does on visionOS, cut the
        // main thread's busy time from about 880 to 130 ms a second and the
        // stall to about 3 ms in a trial. But the picture came out darker:
        // RealityView lights the scene with an image of its own, which
        // RealityRenderer lacks, so that light would have to be matched
        // first, and SpinProbe would need another way to count frames.
        RealityView { [scene, handleLayer] content in
            content.camera = .virtual
            content.add(scene.root)

            let camera = Entity()
            camera.name = "camera"
            content.add(camera)
            CanvasScene.applyCamera(to: camera, viewpoint: viewpoint, model: drawn)
            scene.sync(drawn, appearance)
            content.add(handleLayer.root)
            handleLayer.sync(shownHandles, camera: camera, viewpoint: viewpoint, model: model, size: canvasSize)
            // A step of a drag comes here and not through the view. While
            // the picture is ray traced, what the step moves is put there
            // when the picture of it is (see `RayTraceStep`); what is put
            // back where it stands, at once.
            #if canImport(MetalFX)
            let waits = { [rayTraceStep] in rayTraceStep.places }
            rayTraceStep.place = { [weak scene, weak handleLayer] parts, gizmo in
                scene?.move(parts)
                handleLayer?.move(gizmo: gizmo)
            }
            #else
            let waits = { false }
            #endif
            moves?.follow(scene) { [weak scene, weak handleLayer] moves in
                if moves.parts.isEmpty || !waits() {
                    scene?.move(moves.parts)
                    handleLayer?.move(gizmo: moves.gizmo)
                }
                scene?.light(moves.lit)
            }
            #if DEBUG
            if SpinProbe.isAsked || DragProbe.isAsked {
                _ = content.subscribe(to: SceneEvents.Update.self) { SpinProbe.frames.append($0.deltaTime) }
            }
            #endif
        } update: { content in
            // Read, so that a change of the system's colors comes here.
            _ = systemColors
            if let camera = content.entities.first(where: { $0.name == "camera" }) {
                #if canImport(MetalFX)
                // While the picture under this is ray traced, the camera
                // moves when the picture does (see `RayTraceStep`).
                // The handles move with it, fitted to the view it is moved
                // to, since they are sized for where the camera stands.
                rayTraceStep.move = { [weak camera, handleLayer, handles = shownHandles, model, canvasSize] seen, drawn in
                    guard let camera else { return }
                    CanvasScene.applyCamera(to: camera, viewpoint: seen, model: drawn)
                    handleLayer.sync(handles, camera: camera, viewpoint: seen, model: model, size: canvasSize)
                }
                let isLed = showsRayTraced && rayTraceStep.isLive
                #else
                let isLed = false
                #endif
                // Fitted to the view the camera is at, which while the
                // picture is ray traced is the last picture's, not this one.
                var seen = viewpoint
                if isLed {
                    #if canImport(MetalFX)
                    seen = rayTraceStep.cameraView ?? viewpoint
                    #endif
                } else {
                    CanvasScene.applyCamera(to: camera, viewpoint: viewpoint, model: drawn)
                    #if canImport(MetalFX)
                    rayTraceStep.cameraView = viewpoint
                    #endif
                }
                handleLayer.sync(shownHandles, camera: camera, viewpoint: seen, model: model, size: canvasSize)
            }
            if !placesWithPicture { scene.move(moves?.parts ?? [:]) }
            scene.light(moves?.lit ?? [])
            scene.sync(drawn, appearance)
            scene.follow(viewpoint)
        }
        .background {
            #if canImport(MetalFX)
            if isRayTraced {
                LiveRayTraceView(
                    model: drawn, viewpoint: viewpoint, hiddenPart: hiddenPart,
                    marks: LiveRayTracer.Marks(
                        selectedObjects: appearance.selectedObjects, selectedElements: appearance.selectedElements,
                        hovered: appearance.hovered, faded: fadedParts
                    ),
                    isLight: colorScheme == .light, lighting: lighting, turnsModel: lightingTurnsModel,
                    showsGrid: gridInVisualized, showsFloor: showsFloor, moves: moves, step: rayTraceStep
                )
            }
            #endif
        }
        #endif
    }

    /// The handles, with the gizmo where a held handle has it now.
    private var shownHandles: CanvasHandles {
        var shown = handles
        if let held = moves?.gizmo, held.id == handles.gizmo?.id { shown.gizmo = held }
        return shown
    }

    /// How the scene should look now.
    private var appearance: CanvasScene.Appearance {
        var appearance = CanvasScene.Appearance(
            drawStyle: viewpoint.drawStyle,
            selection: selection,
            subSelection: subSelection,
            hovered: !navigatesOnly && ((picksSubElements && sketchPlane == nil) || (sketchPicksModel && sketchPlane != nil))
                ? hovered ?? keyLit : nil,
            hiddenPart: hiddenPart
        )
        if viewpoint.drawStyle == .wireframe, let lit = appearance.hovered, case .face = lit.element {
            appearance.hoverEdges = [lit.objectID: hoverEdges(lit)]
        }
        appearance.showsFinishes = viewpoint.showsFinishes
        appearance.faintCuts = sketchPlane != nil
        appearance.fade = sketchFade
        appearance.fadedParts = fadedParts
        appearance.turned = turnedParts()
        appearance.isLight = colorScheme == .light
        appearance.isRayTraced = showsRayTraced
        // Until it is, the plain drawing, which is quickly made.
        if isRayTraced, !showsRayTraced { appearance.drawStyle = .shaded }
        appearance.lighting = lighting
        appearance.lightingTurn = viewpoint.lightingTurn(turnsModel: lightingTurnsModel)
        // A sketch being drawn has its own grid, on its own plane.
        appearance.showsGrid = viewpoint.drawStyle == .visualized ? gridInVisualized : gridElsewhere && sketchPlane == nil
        appearance.showsFloor = showsFloor
        appearance.gridSpan = viewpoint.visibleHalfHeight(in: drawn)
        appearance.lines = viewpoint.lines
        appearance.sight = viewpoint.sight(in: drawn)
        if canvasSize.width > 0 {
            appearance.viewport = SIMD2(Float(canvasSize.width * displayScale), Float(canvasSize.height * displayScale))
        }
        return appearance
    }

    private func handle(_ gesture: CanvasGesture) {
        if navigatesOnly {
            switch gesture {
            // A drag has nothing to select here, and turns the view too.
            case let .orbit(translation, ended, coasting): orbit(translation, ended: ended, coasting: coasting)
            case let .drag(translation, _, ended): orbit(translation, ended: ended)
            case let .pan(delta): translateTarget(by: delta)
            case let .zoom(amount, anchor): zoom(by: amount, about: anchor)
            case let .carry(from, to, scale): carry(from: from, to: to, scale: scale)
            case let .roll(angle): viewpoint.roll += Float(angle)
            case .fit: if !drawn.bounds.isEmpty { viewpoint.fit(drawn.bounds) }
            case .press, .putBack, .tap, .hover, .pencil, .secondaryTap: break
            }
            return
        }
        switch gesture {
        case let .press(point):
            sketchDragFrom = nil
            directDragFrom = nil
            pressedAt = point
            lasso = []
            if let onDirectPress, canvasSize.width > 0, !ignoring.contains(point), onDirectPress(point, canvasSize) {
                directDragFrom = point
                return
            }
            guard let sketchPlane, let onSketchPress, canvasSize.width > 0, !ignoring.contains(point),
                  let at = sketchPlane.project(viewpoint.ray(through: point, in: canvasSize, model: model))
            else { return }
            if onSketchPress(at, tolerance) { sketchDragFrom = point }
        case let .orbit(translation, ended, coasting):
            if moveWhatWasPressed(by: translation, ended: ended) { return }
            orbit(translation, ended: ended, coasting: coasting)
        case let .drag(translation, modifiers, ended):
            if moveWhatWasPressed(by: translation, ended: ended) { return }
            guard let from = pressedAt, onLasso != nil || onSketchLasso != nil else { return }
            let to = CGPoint(x: from.x + translation.width, y: from.y + translation.height)
            if selectsWithLasso {
                lasso.append(to)
                if lasso.count == 1 { lasso.insert(from, at: 0) }
            } else {
                // A rectangle, square to the screen, from where the button
                // went down to where it is.
                lasso = [from, CGPoint(x: to.x, y: from.y), to, CGPoint(x: from.x, y: to.y)]
            }
            if ended {
                select(within: lasso, extending: modifiers.extendsSelection)
                lasso = []
            }
        case let .putBack(translation):
            lasso = []
            // What cannot go back stays where it had got to.
            if directDragFrom != nil, onDirectPutBack?() == true {
                directDragFrom = nil
            } else {
                _ = moveWhatWasPressed(by: translation, ended: true)
            }
        case let .pan(delta):
            translateTarget(by: delta)
        case let .zoom(amount, anchor):
            zoom(by: amount, about: anchor)
        case let .carry(from, to, scale):
            carry(from: from, to: to, scale: scale)
        case let .tap(point, modifiers, count):
            pick(at: point, extending: modifiers.extendsSelection, count: count,
                 body: modifiers.picksBody ? modifiers.extendsSelection : nil)
        case let .hover(point):
            hover(at: point)
        case let .roll(angle):
            viewpoint.roll += Float(angle)
        case .fit:
            if !drawn.bounds.isEmpty { viewpoint.fit(drawn.bounds) }
        case let .pencil(action, at):
            guard canvasSize.width > 0 else { return }
            // A Pencil that does not say where its tip is is taken to be
            // where it last touched, and before that in the middle.
            let point = at ?? pressedAt ?? CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
            onPencil?(action, point, canvasSize, at == nil || sketchPlane != nil ? nil : subElement(at: point))
        case let .secondaryTap(point):
            guard canvasSize.width > 0 else { return }
            guard let sketchPlane else {
                // While its menu is up, what is lit is what the pointer is
                // on in the menu, and not what it was on here: let go of
                // first, since the menu is waited on.
                let was = hovered
                hovered = nil
                if onSecondary?(point, canvasSize, subElement(at: point)) != true { hovered = was }
                return
            }
            guard let onSketchSecondary,
                  let at = sketchPlane.project(viewpoint.ray(through: point, in: canvasSize, model: model)) else { return }
            _ = onSketchSecondary(at, tolerance, point)
        }
    }

    /// A drag that began on a tool's handle or on a piece of the sketch
    /// moves that, and is not the camera's or the lasso's. True when it was
    /// such a drag.
    private func moveWhatWasPressed(by translation: CGSize, ended: Bool) -> Bool {
        if let from = directDragFrom {
            let point = CGPoint(x: from.x + translation.width, y: from.y + translation.height)
            onDirectDrag?(point, canvasSize, ended)
            if ended { directDragFrom = nil }
            return true
        }
        if let from = sketchDragFrom {
            let point = CGPoint(x: from.x + translation.width, y: from.y + translation.height)
            if let sketchPlane,
               let at = sketchPlane.project(viewpoint.ray(through: point, in: canvasSize, model: model)) {
                onSketchDrag?(at, ended)
            }
            if ended { sketchDragFrom = nil }
            return true
        }
        return false
    }

    /// Selects what a finished rectangle or lasso holds: in a sketch, the pieces of it;
    /// otherwise the parts, each of which has to lie wholly inside, as it
    /// is seen. One too small to have been meant is a click that slipped.
    private func select(within outline: [CGPoint], extending: Bool) {
        let xs = outline.map(\.x), ys = outline.map(\.y)
        guard outline.count > 2, canvasSize.width > 0,
              max(xs.max()! - xs.min()!, ys.max()! - ys.min()!) >= 4
        else { return }
        if let sketchPlane, let onSketchLasso {
            let onPlane = outline.compactMap {
                sketchPlane.project(viewpoint.ray(through: $0, in: canvasSize, model: model))
            }
            if onPlane.count == outline.count { onSketchLasso(onPlane, extending) }
            return
        }
        guard let onLasso else { return }
        let projection = viewpoint.screenProjection(in: canvasSize, model: model)
        let polygon = outline.map { SIMD2(Float($0.x), Float($0.y)) }
        var inside = Set<Int>()
        for part in model.parts where part.id != hiddenPart && !part.isUnpicked && !part.localMesh.vertices.isEmpty {
            let isInside = part.localMesh.vertices.allSatisfy { vertex in
                projection.project(part.placed(vertex.position)).map { DocumentSession.contains(polygon, $0) } ?? false
            }
            if isInside { inside.insert(part.id) }
        }
        onLasso(inside, extending)
    }

    /// Turns a click into a selection.
    /// `body`, when a click is to pick a whole body: whether it adds it.
    private func pick(at location: CGPoint, extending: Bool, count: Int, body: Bool? = nil) {
        guard canvasSize.width > 0, !ignoring.contains(location) else { return }
        let ray = viewpoint.ray(through: location, in: canvasSize, model: model)

        if let onDirectTap, onDirectTap(location, canvasSize, subElement(at: location), extending) { return }

        // Editing a sketch takes the click: while a tool is active, pointing at
        // the plane is what the pointer is for, and selecting something else
        // would take the drawing away mid-shape.
        if let sketchPlane, sketchPicksModel, let onSketchModelPick {
            onSketchModelPick(subElement(at: location), sketchPlane.project(ray), tolerance)
            return
        }
        if let sketchPlane, let onSketchPoint {
            if let point = sketchPlane.project(ray) {
                onSketchPoint(point, tolerance, count)
            }
            return
        }
        if let adds = body, let onPickBody {
            onPickBody(model.firstPart(hitBy: ray)?.id, adds)
            return
        }
        if picksSubElements, let onPickSubElement {
            let hit = subElement(at: location)
            // A second click on a face or edge takes the whole solid it is on.
            if count >= 2, let hit {
                onPick?(hit.objectID, extending)
                if !extending { onOpen?(hit.objectID, hit) }
                return
            }
            hovered = hit
            onPickSubElement(hit, extending)
            // Nothing with a face to name: a sketch, which is picked whole,
            // or empty space, which lets go of everything.
            if hit == nil {
                let part = model.firstPart(hitBy: ray)?.id
                onPick?(part, extending)
                if count >= 2, !extending, let part { onOpen?(part, nil) }
            }
            return
        }
        let part = model.firstPart(hitBy: ray)?.id
        onPick?(part, extending)
        if count >= 2, !extending, let part { onOpen?(part, nil) }
    }

    /// The pointer resting on the canvas: the rubber band's position in a
    /// sketch, or what a click would pick while picking faces and edges.
    private func hover(at location: CGPoint?) {
        if canvasSize.width > 0 { onDirectHover?(location, canvasSize) }
        if sketchPicksModel, sketchPlane != nil {
            let hit = location.flatMap(subElement(at:))
            if hit != hovered { hovered = hit }
            onSketchHover?(nil, tolerance)
            return
        }
        if let onSketchHover {
            guard let location, let sketchPlane, canvasSize.width > 0 else {
                onSketchHover(nil, tolerance)
                return
            }
            let ray = viewpoint.ray(through: location, in: canvasSize, model: model)
            onSketchHover(sketchPlane.project(ray), tolerance)
            return
        }
        guard picksSubElements, sketchPlane == nil else { return }
        let hit = location.flatMap(subElement(at:))
        if hit != hovered { hovered = hit }
    }

    /// The face or edge under a point on screen. Only edges that are drawn
    /// can be picked: a wireframe's hidden ones while it shows them, and a
    /// shaded view's while it has them. A face can be in every style: a
    /// wireframe's is what its edges go round, and is lit by them. A cut's
    /// face is not drawn there, and is looked through.
    private func subElement(at location: CGPoint) -> DimensionalSubElement? {
        guard canvasSize.width > 0 else { return nil }
        let ray = viewpoint.ray(through: location, in: canvasSize, model: model)
        let projection = viewpoint.screenProjection(in: canvasSize, model: model)
        let isWireframe = viewpoint.drawStyle == .wireframe
        return model.pick(
            ray,
            pointer: SIMD2(Float(location.x), Float(location.y)),
            edgeTolerance: Self.edgeReach,
            depthSlack: Float(tolerance),
            hiddenEdges: isWireframe && viewpoint.lines.hiddenEdges,
            solidEdges: viewpoint.lines.edges,
            ignoring: isWireframe ? Set(model.parts.lazy.filter(\.isSectionCap).map(\.id)) : [],
            project: projection.project,
            rayToward: projection.ray(toward:),
            accepts: accepts.map { accepts in { hit in hit.subElement.map(accepts) ?? false } }
        )?.subElement
    }

    /// How near an edge, in points, the pointer has to be to pick it instead
    /// of the face behind.
    static let edgeReach: Float = 5

    private func fingerHold(at point: CGPoint) -> FingerHold? {
        guard canvasSize.width > 0, !navigatesOnly else { return nil }
        if let hold = fingerHolds?(point, canvasSize) { return hold }
        guard let sketchPlane, let fingerHoldsSketch,
              let at = sketchPlane.project(viewpoint.ray(through: point, in: canvasSize, model: model))
        else { return nil }
        return fingerHoldsSketch(at, tolerance) ? .handle : nil
    }

    /// How much of the model a few points on screen covers, so that a hit test
    /// stays as forgiving when zoomed in as when zoomed out.
    private var tolerance: Double {
        let radius = viewpoint.radius(in: model)
        let visibleHeight = viewpoint.projection == .orthographic
            ? radius * 2 * viewpoint.zoom
            : 2 * viewpoint.distance(forRadius: radius)
                * viewpoint.perspectiveHalf
        return Double(visibleHeight / Float(max(canvasSize.height, 1)) * 8)
    }

    /// The model follows the hand, turning about the screen's own axes like
    /// a trackball (see `Turntable.orbited(by:)`).
    ///
    /// Brought slowly up to a view square to the document — Front, Top and
    /// the rest — it stops there, which is felt, unless the key that lets a
    /// drag go anywhere is down. Only a hand does that: the coasting after
    /// two fingers lift catches on nothing, and does not carry off a view
    /// that was caught when they lifted.
    private func orbit(_ translation: CGSize, ended: Bool, coasting: Bool = false) {
        if coasting, orbitRests {
            if ended { orbitDrag = nil }
            return
        }
        if !coasting, orbitDrag == nil { orbitRests = false }
        var drag = orbitDrag ?? OrbitDrag()
        let catches = !coasting && !DocumentView.dragsFreely
        viewpoint.orbit(&drag, to: translation, catchingAt: catches ? ProcessInfo.processInfo.systemUptime : nil)
        if drag.hasCaught { Haptics.alignment() }
        if ended, !coasting { orbitRests = drag.isHeld }
        orbitDrag = ended ? nil : drag
    }

    /// Zooms about a point on screen, which stays put — FreeCAD's "zoom at
    /// cursor", on by default there, so a detail can be zoomed into without
    /// panning it to the middle first.
    private func zoom(by amount: Double, about anchor: CGPoint) {
        zoom(by: amount, about: anchor, on: surface(under: anchor))
    }

    /// What was under one point of the screen goes under another and is
    /// `scale` times the size, so it stays under the fingers.
    private func carry(from: CGPoint, to: CGPoint, scale: Double) {
        guard canvasSize.height > 0, scale > 0 else { return }
        let held = surface(under: from)
        zoom(by: 1 - 1 / scale, about: from, on: held)
        // What a point of the screen is worth, as far off as what they hold.
        var half = viewpoint.visibleHalfHeight(in: model)
        if let held {
            let eye = viewpoint.camera(in: model).eye
            let forward = simd_normalize(viewpoint.lookAt(in: model) - eye)
            half = viewpoint.perspectiveHalf * simd_dot(held - eye, forward)
        }
        let delta = CGSize(width: to.x - from.x, height: to.y - from.y)
        viewpoint.target = viewpoint.lookAt(in: model)
            + screenOffset(delta, scale: 2 * half / Float(canvasSize.height))
    }

    /// Where the model is under a point of the screen, in perspective. A
    /// parallel view shows everything at one size, however far off.
    private func surface(under point: CGPoint) -> SIMD3<Float>? {
        guard canvasSize.width > 0, viewpoint.projection == .perspective else { return nil }
        let ray = viewpoint.ray(through: point, in: canvasSize, model: model)
        return model.firstFace(hitBy: ray).map { ray.origin + ray.direction * $0.distance }
    }

    private func zoom(by amount: Double, about anchor: CGPoint, on surface: SIMD3<Float>?) {
        // Zoom is a distance multiplier, so closing the pinch — or scrolling
        // up — has to shrink it.
        let old = viewpoint.zoom
        let new = max(0.02, min(40, old * Float(1 - amount)))
        guard new != old else { return }
        if canvasSize.width > 0 {
            let target = viewpoint.lookAt(in: model)
            if let point = surface {
                // Toward the model's surface under the pointer: eye and target
                // close on that point together, so it stays under the pointer
                // and the eye comes ever nearer it without going through it,
                // into the solid, where the near side is cut away and nothing
                // can be picked.
                viewpoint.target = point + (target - point) * (new / old)
            } else {
                let offset = viewpoint.offsetOnTargetPlane(at: anchor, in: canvasSize, model: model)
                viewpoint.target = target + offset * (1 - new / old)
            }
        }
        viewpoint.zoom = new
    }

    /// Slides the target across the plane facing the camera, so the model tracks
    /// the pointer rather than the world axes.
    ///
    /// Applied step by step, for a drag as for a scroll: the offset is linear
    /// in the movement and nothing it depends on changes while panning, so
    /// the steps add up to exactly the offset of the whole movement.
    private func translateTarget(by delta: CGSize) {
        // Proportional to how far away the camera is, so the model keeps pace
        // with the pointer whether it fills the view or sits far off.
        let scale = viewpoint.distance(forRadius: viewpoint.radius(in: model)) * 0.002
        viewpoint.target = viewpoint.lookAt(in: model) + screenOffset(delta, scale: scale)
    }

    /// Screen-space movement expressed in the document's coordinates, a
    /// point of the screen being worth `scale` there.
    private func screenOffset(_ translation: CGSize, scale: Float) -> SIMD3<Float> {
        let target = viewpoint.lookAt(in: model)
        let (eye, up) = viewpoint.camera(in: model)
        let forward = simd_normalize(target - eye)
        let right = simd_normalize(simd_cross(forward, up))
        let screenUp = simd_cross(right, forward)

        return -right * Float(translation.width) * scale
            + screenUp * Float(translation.height) * scale
    }
}

#if os(visionOS)

/// The canvas on visionOS: the scene rendered by `RealityRenderer` into a
/// Metal layer, as `CanvasSnapshot` renders it into an image.
///
/// Flat, deliberately. The camera, the picking rays and the sketch overlay all
/// assume one picture through one camera, which is what a window shows; the
/// model as an object in the room would be a different canvas.
private struct FlatCanvas: UIViewRepresentable {
    var scene: CanvasScene
    var model: DimensionalModel
    var viewpoint: Viewpoint
    var appearance: CanvasScene.Appearance
    var moves: CanvasMoves?

    func makeUIView(context: Context) -> FlatCanvasView {
        let view = FlatCanvasView(root: scene.root)
        update(view)
        moves?.follow(view) { [weak view, weak scene] moves in
            scene?.move(moves.parts)
            scene?.light(moves.lit)
            view?.setNeedsRender()
        }
        return view
    }

    func updateUIView(_ view: FlatCanvasView, context: Context) {
        update(view)
    }

    private func update(_ view: FlatCanvasView) {
        scene.move(moves?.parts ?? [:])
        scene.light(moves?.lit ?? [])
        scene.sync(model, appearance)
        scene.follow(viewpoint)
        CanvasScene.applyCamera(to: view.camera, viewpoint: viewpoint, model: model)
        view.setNeedsRender()
    }
}

/// A Metal layer that draws a RealityKit scene when asked to, not every frame:
/// the canvas changes only when the model, the camera or the selection does.
final class FlatCanvasView: UIView {
    let camera = Entity()
    private let renderer: RealityRenderer?
    private var isRendering = false
    /// Frames still owed. More than one per change, so that whatever RealityKit
    /// prepares asynchronously on the first — a material — is in the last.
    private var framesOwed = 0

    override class var layerClass: AnyClass { CAMetalLayer.self }
    private var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    init(root: Entity) {
        renderer = try? RealityRenderer()
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        metalLayer.device = MTLCreateSystemDefaultDevice()
        metalLayer.pixelFormat = .bgra8Unorm_srgb
        metalLayer.framebufferOnly = false
        guard let renderer else { return }
        renderer.entities.append(root)
        renderer.entities.append(camera)
        renderer.activeCamera = camera
        // The canvas's own background.
        renderer.cameraSettings.colorBackground = .color(CanvasPalette.dark.canvasCGColor)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not in a nib") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = traitCollection.displayScale
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        setNeedsRender()
    }

    func setNeedsRender() {
        framesOwed = 3
        render()
    }

    private func render() {
        guard let renderer, !isRendering, framesOwed > 0,
              metalLayer.drawableSize.width >= 1, metalLayer.drawableSize.height >= 1,
              let drawable = metalLayer.nextDrawable(),
              let output = try? RealityRenderer.CameraOutput(.singleProjection(colorTexture: drawable.texture))
        else { return }
        framesOwed -= 1
        isRendering = true
        nonisolated(unsafe) let finished = drawable
        do {
            try renderer.updateAndRender(deltaTime: 1.0 / 60, cameraOutput: output, onComplete: { [weak self] _ in
                finished.present()
                Task { @MainActor in
                    self?.isRendering = false
                    self?.render()
                }
            })
        } catch {
            isRendering = false
        }
    }
}

#endif

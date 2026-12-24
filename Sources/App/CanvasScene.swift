// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Metal
import os
import QuartzCore
import DimensionalCore
import RealityKit
import simd

/// The canvas's RealityKit scene, kept for the life of the view and brought up
/// to date with each new model rather than rebuilt.
///
/// An edit changes one dimension and rebuilds a feature or two; the model that
/// comes back still holds every other part, with the very same shapes. Throwing
/// the scene away for it — which is what keying the view by the model did —
/// re-uploaded every part's geometry to the GPU on every edit. Here each part
/// keeps its entity, matched by its FreeCAD object id, and its geometry is
/// touched only when the core's shape revision for it says the shape changed
/// (`DimensionalPart.revision`). A changed part is rewritten into the GPU buffers
/// it already has when they are big enough, which they are for most edits, and
/// given new ones only when not.
///
/// Highlights work the same way: hovering or selecting a face or an edge
/// changes a material parameter or rewrites one part's ids, never the meshes
/// themselves (see `CanvasMaterials`).
///
/// Independent of `RealityView`, so the debug snapshot can render the same
/// scene, built by the same code, offscreen.
@MainActor
final class CanvasScene {
    /// Everything about how the parts are drawn that is not their geometry.
    struct Appearance: Equatable {
        var drawStyle: Viewpoint.DrawStyle = .shaded
        /// Parts drawn as wholly selected.
        var selectedObjects: Set<Int> = []
        /// Faces and edges drawn as selected, by part.
        var selectedElements: [Int: Set<DimensionalElement>] = [:]
        /// The face or edge under the pointer.
        var hovered: DimensionalSubElement?
        /// Edges lit as the pointer's, by part: in wireframe, those round
        /// the face under it, which has no surface there to light.
        var hoverEdges: [Int: Set<Int>] = [:]
        /// A part not to draw: the sketch being edited, which the overlay
        /// draws itself, construction geometry and all.
        var hiddenPart: Int?
        /// The canvas's size in device pixels, which the hatching on a cut
        /// face is measured in. Set by whatever shows the scene.
        var viewport = SIMD2<Float>(900, 600)
        /// Cut faces hatched faintly, under a sketch being drawn.
        var faintCuts = false
        /// How far the model is faded back behind a sketch being edited, so
        /// that the sketch's lines are what stands out: 0 not at all, 1 as
        /// far as a sketch has it by default (`CanvasPalette.sketchFade`),
        /// between while it fades, and less or more where the sketch's
        /// Dim Model control says (`Preference.sketchDimming`). Faces and
        /// edges that are picked or under the pointer keep their color.
        var fade: Float = 0
        /// Parts faded back on their own, whatever `fade` is: those outside
        /// the part being worked in, while a thing in it is dragged.
        var fadedParts: Set<Int> = []
        /// Faces colored by their finish rather than drawn as finished.
        var showsFinishes = false
        /// Parts drawn moved from where their meshes have them: a sketch
        /// turning over onto the other side of what it lies on (SketchFlip.swift).
        var turned: [Int: simd_float4x4] = [:]
        /// The edges and sketches to draw over the surfaces.
        /// Until something says, what the style starts with.
        var lines: Viewpoint.Lines {
            get {
                if let chosenLines { return chosenLines }
                var viewpoint = Viewpoint()
                viewpoint.drawStyle = drawStyle
                return viewpoint.lines
            }
            set { chosenLines = newValue }
        }
        private var chosenLines: Viewpoint.Lines?
        /// Where the scene is seen from, when whatever shows it says: what
        /// the outlines of curved faces are found by.
        var sight: Sight?
        /// Whether the canvas is the light one: its lines, and what lights
        /// up under the pointer, are colored to stand out from it (see
        /// `CanvasPalette`). Set by whatever shows the scene.
        var isLight = false
        /// The solids, the floor and their light are drawn by something
        /// else, under the scene: the canvas's ray tracing (see
        /// `LiveRayTraceView`). The scene then draws its surfaces as depth
        /// alone, which leaves them clear for that picture to show through
        /// and still hides the edges, handles and sketches behind them;
        /// and it has no studio, no floor and no decals of its own.
        var isRayTraced = false
        /// How the visualized style is lit.
        var lighting = CanvasLighting.current
        /// How far the lighting is turned about Z from where it stands in
        /// the world, to keep it where the eye is (`CanvasLighting.turn`);
        /// nil for none, or for a picture made offscreen to work out from
        /// its view (`CanvasSnapshot`).
        var lightingTurn: Float?
        /// Whether the grid under the model is drawn: on the visualized
        /// style's floor, and in the other styles on the bare canvas.
        /// Until something says, as the canvas has it for the style.
        var showsGrid: Bool {
            get { chosenGrid ?? (drawStyle == .visualized ? CanvasGrid.showsInVisualized : CanvasGrid.showsElsewhere) }
            set { chosenGrid = newValue }
        }
        private var chosenGrid: Bool?
        /// Whether the visualized style stands the model on a floor.
        var showsFloor = CanvasGrid.showsFloor
        /// How much the view shows either side of what it looks at, which
        /// the grid's step follows; the model's radius if nothing says.
        var gridSpan: Float?

        init(
            drawStyle: Viewpoint.DrawStyle = .shaded,
            selectedObjects: Set<Int> = [],
            selectedElements: [Int: Set<DimensionalElement>] = [:],
            hovered: DimensionalSubElement? = nil,
            hiddenPart: Int? = nil
        ) {
            self.drawStyle = drawStyle
            self.selectedObjects = selectedObjects
            self.selectedElements = selectedElements
            self.hovered = hovered
            self.hiddenPart = hiddenPart
        }

        /// From a window's selection: whole parts, and faces and edges.
        ///
        /// A part with faces or edges selected shows those rather than
        /// glowing as a whole, which would wash out the very thing picked.
        init(
            drawStyle: Viewpoint.DrawStyle,
            selection: Set<Int>,
            subSelection: Set<DimensionalSubElement>,
            hovered: DimensionalSubElement?,
            hiddenPart: Int?
        ) {
            var elements = [Int: Set<DimensionalElement>]()
            for element in subSelection {
                elements[element.objectID, default: []].insert(element.element)
            }
            self.init(
                drawStyle: drawStyle,
                selectedObjects: selection.subtracting(elements.keys),
                selectedElements: elements,
                hovered: hovered,
                hiddenPart: hiddenPart
            )
        }
    }

    /// The scene's root, holding the parts; the lights ride on the camera
    /// (see `attachLights`). Made on first use, so a `CanvasScene` that
    /// SwiftUI builds and then discards — as it does with a `@State` initial
    /// value each time the view is re-created — costs nothing.
    private(set) lazy var root: Entity = makeRoot()
    private let partsRoot = Entity()

    private var records: [Int: PartRecord] = [:]
    private var modelID: UUID?

    /// How many part geometries this scene has uploaded — built afresh or
    /// rewritten in place — since it was made, and which parts the last model
    /// change uploaded. What shows that an edit re-uploads only what it
    /// changed.
    private(set) var uploadCount = 0
    /// How many surfaces have been given a new entity because the way they
    /// are drawn changed (see `apply`).
    private(set) var remadeSurfaces = 0
    private(set) var lastUploads: [Int] = []
    /// Of those, the parts rewritten into the GPU buffers they already had.
    private(set) var lastUploadsInPlace: [Int] = []

    #if DEBUG
    /// Every upload by any canvas in the process, by part id, for the debug
    /// scenario, which can reach the session but not the view.
    static var debugUploadLog: [Int] = []
    /// Off for a scene that is not a window's — the scenario's own snapshot
    /// scene — so the log is the windows' alone.
    var recordsInDebugLog = true
    /// The model a window's scene last synced to, so the scenario can wait
    /// for the window to have drawn what the session shows.
    static var debugLastModelID: UUID?
    /// How many times a window's scene has been gone over, part by part.
    static var debugSyncs = 0
    #endif

    /// Brings the scene in line with `model` drawn as `appearance` asks.
    ///
    /// Cheap when nothing changed: the geometry pass is skipped for the same
    /// model, and each part compares what it is asked to show with what it
    /// last showed before touching a material.
    func sync(_ model: DimensionalModel, _ appearance: Appearance) {
        _ = root
        #if DEBUG
        if recordsInDebugLog { Self.debugSyncs += 1 }
        #endif
        if model.id != modelID {
            modelID = model.id
            syncGeometry(model, appearance)
            decals.sync(model) { records[$0]?.entity }
        }
        #if DEBUG
        if recordsInDebugLog { Self.debugLastModelID = model.id }
        #endif
        if appearance.isLight != palette.isLight
            || CanvasPalette.systemSelection(light: appearance.isLight) != palette.selection {
            // The colors are baked into the materials, so a change of
            // appearance, or of the system's color for what is picked,
            // makes every one of them again; the geometry stays.
            palette = .of(light: appearance.isLight)
            studioBounds = nil
            for record in records.values {
                record.surfaceHighlight = nil
                record.lineHighlight = nil
                record.hiddenViewport = nil
                record.outlineWhite = nil
                record.pickedLines = nil
                record.pickedDashes = nil
                record.pickedOutline = nil
                record.pickedOutlineDashes = nil
            }
        }
        lastAppearance = appearance
        let appearance = lighted(appearance)
        traceOutlines(appearance)
        syncStudio(model, appearance)
        syncFloor(model, appearance)
        for record in records.values {
            apply(appearance, to: record)
            place(record)
        }
        decals.apply(appearance)
    }

    /// The parts a drag draws moved, by how, over where they stand.
    private var moved: [Int: simd_float4x4] = [:]

    /// Draws `parts` moved, and what was moved and is not among them back
    /// where it stands: a step of a drag, which sets those parts' entities'
    /// transforms and goes over nothing else.
    func move(_ parts: [Int: simd_float4x4]) {
        guard parts != moved else { return }
        let was = moved
        moved = parts
        for id in was.keys where parts[id] == nil { records[id].map(place) }
        for id in parts.keys { records[id].map(place) }
    }

    /// The faces and edges a drag lights, by part, over what is picked:
    /// those a held thing is lined up by.
    private var lit: [Int: Set<DimensionalElement>] = [:]

    /// Lights `elements` as picked ones are, and puts out what was lit and
    /// is not among them: of the parts they are of, and of no others.
    func light(_ elements: Set<DimensionalSubElement>) {
        var byPart = [Int: Set<DimensionalElement>]()
        for element in elements { byPart[element.objectID, default: []].insert(element.element) }
        guard byPart != lit else { return }
        let changed = Set(lit.keys).union(byPart.keys)
        lit = byPart
        guard let appearance = lastAppearance.map(lighted) else { return }
        for id in changed { records[id].map { apply(appearance, to: $0) } }
    }

    /// `appearance` with what a drag lights picked too. A part with faces
    /// or edges lit shows those rather than glowing whole, as one with
    /// them picked does.
    private func lighted(_ appearance: Appearance) -> Appearance {
        guard !lit.isEmpty else { return appearance }
        var lighted = appearance
        for (part, elements) in lit {
            lighted.selectedElements[part, default: []].formUnion(elements)
            lighted.selectedObjects.remove(part)
        }
        return lighted
    }

    /// Stands a part's entity where its part stands, with any move the
    /// canvas alone draws it with: a sketch turning over, a thing dragged.
    private func place(_ record: PartRecord) {
        let placed = record.placement ?? matrix_identity_float4x4
        let turn = (lastAppearance?.turned[record.id] ?? moved[record.id]).map { $0 * placed } ?? placed
        if record.entity.transform.matrix != turn { record.entity.transform = Transform(matrix: turn) }
    }

    /// The pictures on the parts' faces, which are no part of their meshes.
    private let decals = CanvasDecals()

    /// The colors the materials were last made in.
    private var palette = CanvasPalette.of(light: false)

    // MARK: Studio

    /// The rendered style's surroundings: light from all round, a sun that
    /// casts shadows, and a floor under the model for them to fall on.
    ///
    /// Fixed in the world, unlike the camera's own lights: a shadow that
    /// moved as the view turned would say nothing about the shape. Unless
    /// it is asked to stay where the eye is (`Appearance.lightingTurn`),
    /// when it turns about Z with the view, as a model turned on a
    /// turntable under a photographer's lamps is: the light still comes
    /// from somewhere on the model, and the shadows still fall from it.
    private let studio = Entity()
    private let sun = Entity()
    private let surroundings = Entity()
    private var floor: ModelEntity?
    private var studioBounds: (min: SIMD3<Float>, max: SIMD3<Float>)?
    private var studioIsParallel = false
    private var studioLighting: CanvasLighting?

    /// Whether the parts reflect each other and the floor as well as the
    /// studio (see `EnvironmentProbe`). Off for the probe's own scene.
    var reflectsNeighbors = true
    private var probeScene: CanvasScene?
    private var probeTask: Task<Void, Never>?
    private var probed: ProbeKey?

    /// What the probe's picture depends on.
    private struct ProbeKey: Equatable {
        var model: UUID
        var hiddenPart: Int?
        var showsFinishes: Bool
        /// The floor the parts reflect is the light one or the dark.
        var isLight: Bool
        var lighting: CanvasLighting
        /// Where the lighting is turned to: a view gone round with it
        /// lights the model, and the floor round it, from somewhere else.
        var turn: Float
    }

    /// Waits for the reflections of the model last synced to be in place.
    func settleReflections() async {
        await probeTask?.value
    }

    private func syncProbe(_ model: DimensionalModel, _ appearance: Appearance) {
        guard reflectsNeighbors else { return }
        let key = ProbeKey(
            model: model.id, hiddenPart: appearance.hiddenPart, showsFinishes: appearance.showsFinishes,
            isLight: appearance.isLight, lighting: appearance.lighting, turn: appearance.lightingTurn ?? 0
        )
        guard key != probed else { return }
        probed = key
        probeTask?.cancel()
        let scene = probeScene ?? {
            let made = CanvasScene()
            made.reflectsNeighbors = false
            #if DEBUG
            made.recordsInDebugLog = false
            #endif
            probeScene = made
            return made
        }()
        // Every part reflects what the middle of the model sees, which is
        // wrong for a part well away from it: its neighbor shows in the
        // wrong place. The parts that reflect clearly get a picture each,
        // taken from their own middle, up to as many as can be kept fresh.
        var stations = [EnvironmentProbe.Station(part: nil, center: model.bounds.center)]
        for part in model.parts where stations.count <= Self.partProbeLimit {
            guard !part.isSketch, !part.isSectionCap, part.id != appearance.hiddenPart,
                  !part.localMesh.vertices.isEmpty,
                  part.object.material?.isMetal == true || part.object.material?.isTransparent == true
                      || !part.finishes.isEmpty
            else { continue }
            stations.append(.init(part: part.id, center: part.bounds.center))
        }
        probeTask = Task { [weak self] in
            // A model being dragged changes every frame; the reflections
            // follow when it rests.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let environments = await EnvironmentProbe.render(
                model, appearance: appearance, scene: scene, stations: stations
            )
            guard !Task.isCancelled, let self, self.probed == key else { return }
            var lit: Set<Int> = []
            for (station, environment) in zip(stations, environments) {
                guard let environment else { continue }
                let light = Self.light(from: environment)
                guard let part = station.part else {
                    self.surroundings.components.set(light)
                    continue
                }
                guard let entity = self.records[part]?.entity else { continue }
                let lamp = self.partSurroundings[part] ?? {
                    let made = Entity()
                    made.orientation = self.surroundings.orientation
                    self.studio.addChild(made)
                    self.partSurroundings[part] = made
                    return made
                }()
                lamp.components.set(light)
                entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: lamp))
                lit.insert(part)
            }
            self.dropPartSurroundings(except: lit)
        }
    }

    /// Light from a picture of the surroundings, turned with the entity
    /// that carries it: left alone, RealityKit keeps the picture's up along
    /// Y whichever way the entity is turned.
    private static func light(from environment: EnvironmentResource) -> ImageBasedLightComponent {
        var light = ImageBasedLightComponent(source: .single(environment), intensityExponent: 0)
        light.inheritsRotation = true
        return light
    }

    /// The most parts that get reflections of their own.
    private static let partProbeLimit = 8
    /// The surroundings of each part that has its own, by part.
    private var partSurroundings: [Int: Entity] = [:]

    private func dropPartSurroundings(except kept: Set<Int> = []) {
        for (part, lamp) in partSurroundings where !kept.contains(part) {
            lamp.removeFromParent()
            partSurroundings[part] = nil
            records[part]?.entity.components.remove(ImageBasedLightReceiverComponent.self)
        }
    }

    /// The entity that draws a part, for the probe to leave out.
    func partEntity(_ id: Int) -> Entity? { records[id]?.entity }

    /// How far the sun's shadow map is pushed back from what it records.
    private static let sunShadowBias: Float = 2

    /// How far an orthographic eye stands from the model's middle, and how
    /// far to either side of the middle its shadows are drawn, in radii of
    /// the model.
    private static let parallelEyeDistance: Float = 100
    private static let parallelShadowReach: Float = 5
    /// Half the floor's diagonal, and a little, in radii.
    private static let floorReach: Float = 30

    /// Where an orthographic camera stands, and what it clips, for the sun
    /// to cast shadows in its view.
    ///
    /// RealityKit fits the sun's shadow map to the camera's view from its
    /// near plane out to the shadows' `maximumDistance`, widening as a
    /// perspective view would: by the ratio of the two. The near plane a
    /// perspective camera wants, a thousandth of the distance, spreads the
    /// map over thousands of times the view and no shadow survives it
    /// (measured: none below a ratio of about 1:40, sharp from 2:3). So
    /// the eye stands far back, where near and far are nearly one
    /// distance, and the planes close in on the model: in front, no nearer
    /// than the floor in view needs; behind, the shadows' reach. The depth
    /// between the two is what the map is spread over, and so how soft
    /// the shadows are: ten radii draws them as a perspective view does.
    static func shadowedParallelCamera(
        eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float>,
        bounds: DimensionalBounds, halfHeight: Float, aspect: Float
    ) -> (eye: SIMD3<Float>, near: Float, far: Float) {
        let radius = max(bounds.radius, 1e-3)
        let forward = simd_normalize(target - eye)
        let right = simd_normalize(simd_cross(forward, up))
        let screenUp = simd_cross(right, forward)
        let distance = radius * parallelEyeDistance
        let stand = eye + forward * (simd_dot(bounds.center - eye, forward) - distance)

        // The nearest the floor comes within the view: its depth changes
        // evenly across the screen, so the least is at a corner.
        let floorHeight = bounds.min.z - radius * 0.002
        var nearest = distance - radius * floorReach
        if abs(forward.z) > 1e-4 {
            let halfWidth = halfHeight * max(aspect, 1)
            let inView = (floorHeight - stand.z) / forward.z
                - (abs(right.z) * halfWidth + abs(screenUp.z) * halfHeight) / abs(forward.z)
            nearest = max(nearest, inView)
        }
        let near = min(distance - radius * parallelShadowReach, nearest - radius * 0.05)
        return (stand, near, distance + radius * floorReach)
    }

    private func syncStudio(_ model: DimensionalModel, _ appearance: Appearance) {
        let isRendered = appearance.drawStyle == .visualized && !appearance.isRayTraced && !model.bounds.isEmpty
        if studio.isEnabled != isRendered { studio.isEnabled = isRendered }
        guard isRendered else {
            if partsRoot.components.has(ImageBasedLightReceiverComponent.self) {
                partsRoot.components.remove(ImageBasedLightReceiverComponent.self)
            }
            // Outside the studio nothing is lit by it; coming back, the
            // reflections are made again.
            if probed != nil {
                probeTask?.cancel()
                probed = nil
                dropPartSurroundings()
            }
            return
        }
        if studio.parent == nil {
            studio.name = "studio"
            root.addChild(studio)
            // The picture of the surroundings has its up along Y; the
            // document's is Z.
            surroundings.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3(1, 0, 0))
            studio.addChild(surroundings)
            studio.addChild(sun)
        }
        if studioLighting != appearance.lighting {
            studioLighting = appearance.lighting
            if let environment = CanvasMaterials.studioEnvironment(for: appearance.lighting) {
                surroundings.components.set(Self.light(from: environment))
            }
            sun.orientation = simd_quatf(from: SIMD3(0, 0, -1), to: -appearance.lighting.sun.toward)
            studioBounds = nil
        }
        if !partsRoot.components.has(ImageBasedLightReceiverComponent.self) {
            partsRoot.components.set(ImageBasedLightReceiverComponent(imageBasedLight: surroundings))
        }
        // The room, its lamps and the sun, and the probes' pictures of
        // them, all turn together as the eye goes round, where they are
        // to stay with it; the floor and the model do not.
        let turned = simd_quatf(angle: appearance.lightingTurn ?? 0, axis: SIMD3(0, 0, 1))
        if studio.orientation != turned { studio.orientation = turned }
        syncProbe(model, appearance)

        let bounds = model.bounds
        let isParallel = appearance.sight?.isParallel ?? false
        if let studioBounds, studioBounds.min == bounds.min, studioBounds.max == bounds.max,
           studioIsParallel == isParallel { return }
        studioBounds = (bounds.min, bounds.max)
        studioIsParallel = isParallel
        let radius = max(bounds.radius, 1e-3)

        // The shadow map covers what the sun can see of the model and the
        // floor round it; no further, or its texels are spent on nothing.
        // 2600 is what the studio's white sun was set to by eye; the ray
        // tracer's measure of the same sun is 1.6.
        let lit = appearance.lighting.sun
        var light = DirectionalLightComponent(
            color: CanvasMaterials.platformColor(lit.color), intensity: 2600 / 1.6 * lit.strength
        )
        light.isRealWorldProxy = false
        sun.components.set(light)
        // The bias is in the shadow map's own terms, not the document's
        // units, so one value serves a part of any size (measured: 10 mm
        // and 1 m draw alike). Below RealityKit's own 1 a lit face shadows
        // itself in stripes, worst where the sun grazes it; from about 4
        // the shadows come away from what casts them and a thin wall's
        // far side loses its shade. 2 is clear of both.
        // How far from the eye shadows are drawn. An orthographic eye
        // stands well back (see `shadowedParallelCamera`), and its shadows
        // end just behind the model.
        let reach = isParallel ? Self.parallelEyeDistance + Self.parallelShadowReach : 12
        sun.components.set(DirectionalLightComponent.Shadow(maximumDistance: radius * reach, depthBias: Self.sunShadowBias))

    }

    /// The floor, and the grid on it (see `CanvasMaterials.floor`): the
    /// visualized style's floor, ruled or not, and in the other styles
    /// the grid alone, if it is asked for.
    private func syncFloor(_ model: DimensionalModel, _ appearance: Appearance) {
        let isLit = appearance.drawStyle == .visualized
        let bounds = model.bounds
        // Turned off, the visualized style keeps its grid, ruled on nothing
        // as in the other styles.
        let hasFloor = isLit && appearance.showsFloor
        var isShown = !bounds.isEmpty && !(isLit && appearance.isRayTraced) && (hasFloor || appearance.showsGrid)
        // Not from underneath: it would be between the eye and the model.
        if isShown, let sight = appearance.sight, CanvasGrid.isUnder(
            floor: Self.floorHeight(bounds), eye: sight.position, forward: -sight.toward, isParallel: sight.isParallel
        ) {
            isShown = false
        }
        guard isShown else {
            if floor?.isEnabled == true { floor?.isEnabled = false }
            return
        }
        let radius = max(bounds.radius, 1e-3)
        // Ruled on nothing, it is the grid an empty model stands on.
        let span = appearance.gridSpan ?? radius
        let grid = hasFloor
            ? CanvasGrid(span: span, isShown: appearance.showsGrid)
            : CanvasGrid(planeSpan: span, radius: radius)
        let look = FloorLook(isLit: hasFloor, grid: grid, isLight: palette.isLight, fades: reflectsNeighbors)
        let entity: ModelEntity
        if let floor, floorRadius == radius {
            entity = floor
            if look != floorLook { entity.model?.materials = [material(for: look)] }
        } else {
            // Far wider than the model, so that it has gone over to the
            // canvas well before its edge.
            let side = radius * CanvasGrid.side
            let mesh = MeshResource.generatePlane(width: side, depth: side)
            if let floor {
                floor.model?.mesh = mesh
                floor.model?.materials = [material(for: look)]
                entity = floor
            } else {
                entity = ModelEntity(mesh: mesh, materials: [material(for: look)])
                entity.name = "floor"
                // Generated lying in X and Z, facing up Y.
                entity.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3(1, 0, 0))
                root.addChild(entity)
                floor = entity
            }
            floorRadius = radius
        }
        floorLook = look
        if !entity.isEnabled { entity.isEnabled = true }
        if hasFloor != entity.components.has(ImageBasedLightReceiverComponent.self) {
            if hasFloor {
                entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: surroundings))
            } else {
                entity.components.remove(ImageBasedLightReceiverComponent.self)
            }
        }
        // Just under the lowest point, so that what stands on it does not
        // share its depth.
        let place = SIMD3(bounds.center.x, bounds.center.y, Self.floorHeight(bounds))
        if entity.position != place { entity.position = place }
    }

    /// Where the floor is: just under the model's lowest point, so that
    /// what stands on it does not share its depth. The ray tracers' is too.
    nonisolated static func floorHeight(_ bounds: DimensionalBounds) -> Float {
        bounds.min.z - max(bounds.radius, 1e-3) * 0.002
    }

    private struct FloorLook: Equatable {
        var isLit: Bool
        var grid: CanvasGrid
        var isLight: Bool
        var fades: Bool
    }

    private var floorLook: FloorLook?
    private var floorRadius: Float?

    private func material(for look: FloorLook) -> RealityKit.Material {
        CanvasMaterials.floor(palette: palette, grid: look.grid, lit: look.isLit, fades: look.fades)
    }

    // MARK: Geometry

    private func syncGeometry(_ model: DimensionalModel, _ appearance: Appearance) {
        // One entity per object when the source could separate them; that is
        // what makes selection and per-object visibility possible. A merged
        // mesh is the fallback for formats with no object structure, drawn as
        // one part that no FreeCAD object can be (-1). A document that draws
        // nothing — brand new, or everything hidden — is a legitimate state,
        // and there is then nothing to build.
        var parts = model.parts
        if parts.isEmpty && !model.mesh.vertices.isEmpty {
            parts = [DimensionalPart(
                id: -1,
                object: DimensionalObject(name: model.fileName, label: model.fileName),
                mesh: model.mesh
            )]
        }

        // A part built anew is drawn as it now is, even mid-turn.
        showRough(false)
        var uploads = [Int]()
        var inPlace = [Int]()
        let present = Set(parts.map(\.id))
        for (id, record) in records where !present.contains(id) {
            record.entity.removeFromParent()
            records[id] = nil
        }
        let legend = model.finishLegend
        for part in parts {
            let record: PartRecord
            let finishCodes = Self.finishCodes(of: part, legend: legend)
            // A box standing in for a solid still being built is seen
            // through, so that it reads as a promise and not a solid.
            let opacity = part.isPlaceholder ? Self.placeholderOpacity : part.object.opacity
            if let existing = records[part.id] {
                record = existing
                existing.entity.name = part.object.label
                existing.isCap = part.isSectionCap
                existing.isSketch = part.isSketch
                if existing.color != part.object.color || existing.material != part.object.material
                    || existing.opacity != opacity {
                    existing.color = part.object.color
                    existing.material = part.object.material
                    existing.opacity = opacity
                    existing.surfaceHighlight = nil
                }
                // A revision of zero is a source that cannot tell, and then
                // only a new model's own identity says anything — so its
                // geometry is taken as changed.
                if part.revision != 0, existing.revision == part.revision {
                    // The same solid, perhaps standing elsewhere, which only
                    // its entity's transform says.
                    existing.placement = part.placement
                    // Or finished differently: only what its vertices say
                    // of their faces changes.
                    if existing.finishCodes != finishCodes {
                        existing.finishCodes = finishCodes
                        if let target = existing.surfaceMesh {
                            _ = try? Self.fill(
                                target, layout: .surface,
                                vertices: Self.surfaceVertices(
                                    existing.mesh, selected: existing.selectedFaces, finishes: finishCodes,
                                    warmth: existing.warmth, yielding: existing.yielding, highest: existing.highest
                                ),
                                indices: existing.mesh.indices, topology: .triangle, position: \.position
                            )
                        }
                    }
                    continue
                }
            } else {
                record = PartRecord(id: part.id, color: part.object.color)
                record.material = part.object.material
                record.opacity = opacity
                record.isCap = part.isSectionCap
                record.isSketch = part.isSketch
                record.entity.name = part.object.label
                partsRoot.addChild(record.entity)
                records[part.id] = record
            }
            // What it was playing, and on what, if it was.
            let played = record.motion.map { (motion: $0, base: record.mesh) }
                ?? record.settling.map { (motion: $0.motion, base: $0.base) }
            record.revision = part.revision
            record.finishCodes = finishCodes
            record.warmth = part.warmth
            record.yielding = part.yielding
            record.highest = part.highest
            record.mesh = part.localMesh
            record.placement = part.placement
            record.motion = part.motion.flatMap { $0.shapes.first?.count == part.localMesh.vertices.count ? $0 : nil }
            record.settling = nil
            // Asked to stop, it plays on to where it rests, and holds there:
            // its mesh now, drawn still.
            if record.motion == nil, part.holdsMotion, let played,
               played.base.vertices.count == part.localMesh.vertices.count,
               played.base.edgeIndices.count == part.localMesh.edgeIndices.count {
                let now = CACurrentMediaTime()
                record.settling = (played.motion, played.base, playStart + played.motion.nextRest(after: now - playStart))
            }
            record.coarse = nil
            record.coarseSurface = nil
            record.coarseLines = nil
            do {
                let buffers = (record.surfaceMesh, record.lineMesh)
                try upload(record, selected: appearance.selectedElements[part.id] ?? [])
                uploads.append(part.id)
                if (buffers.0 != nil || buffers.1 != nil),
                   buffers.0 === record.surfaceMesh, buffers.1 === record.lineMesh {
                    inPlace.append(part.id)
                }
            } catch {
                print("Dimensional: could not upload \(part.object.label): \(error)")
            }
        }
        lastUploads = uploads
        lastUploadsInPlace = inPlace
        syncMotion()
        if !uploads.isEmpty { coarsen() }
        uploadCount += uploads.count
        #if DEBUG
        if recordsInDebugLog { Self.debugUploadLog += uploads }
        #endif
    }

    // MARK: Playing

    /// What moves the parts a study of how they move plays: a mode swung
    /// to and fro, a shock or a drop over and over. Each frame rewrites
    /// where the vertices of each such part are, in the buffers they are
    /// drawn from, and nothing else.
    /// Steps by the clock rather than the display's frames, as the scene
    /// is drawn in the previews too, which have no display link.
    private var player: Task<Void, Never>?
    private var playStart: CFTimeInterval = 0

    private func syncMotion() {
        let moving = records.values.contains { $0.motion != nil || $0.settling != nil }
        if moving, player == nil {
            // Begun where it rests, as the parts were drawn still.
            playStart = CACurrentMediaTime() - (records.values.lazy.compactMap(\.motion).first?.rest ?? 0)
            player = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    guard let self, self.playMotion(at: CACurrentMediaTime()) else { break }
                    try? await Task.sleep(for: .milliseconds(16))
                }
                self?.player = nil
            }
        } else if !moving, let player {
            player.cancel()
            self.player = nil
        }
        // Moved as they are now before they are drawn at all, not a frame
        // later: a part held at its rest would show it a moment early.
        if moving { _ = playMotion(at: CACurrentMediaTime()) }
    }

    /// Moves each part that plays, or plays on to its rest, to where it is
    /// at `now`; whether any did.
    private func playMotion(at now: CFTimeInterval) -> Bool {
        var moved = false
        for record in records.values {
            let mesh: DimensionalMesh
            let offsets: [SIMD3<Float>]
            if let motion = record.motion {
                mesh = record.mesh
                offsets = motion.offsets(at: now - playStart)
            } else if let settling = record.settling {
                if now >= settling.until {
                    // At its rest: as it is drawn still, and held.
                    record.settling = nil
                    mesh = record.mesh
                    offsets = [SIMD3<Float>](repeating: .zero, count: mesh.vertices.count)
                } else {
                    mesh = settling.base
                    offsets = settling.motion.offsets(at: now - playStart)
                }
            } else {
                continue
            }
            moved = true
            guard offsets.count == mesh.vertices.count else { continue }
            record.surfaceMesh?.withUnsafeMutableBytes(bufferIndex: 0) { raw in
                let vertices = raw.bindMemory(to: SurfaceVertex.self)
                for i in 0..<Swift.min(vertices.count, mesh.vertices.count) {
                    vertices[i].position = mesh.vertices[i].position + offsets[i]
                }
            }
            if !mesh.edgeIndices.isEmpty {
                record.lineMesh?.withUnsafeMutableBytes(bufferIndex: 0) { raw in
                    let vertices = raw.bindMemory(to: LineVertex.self)
                    for k in 0..<Swift.min(vertices.count, mesh.edgeIndices.count) {
                        let i = Int(mesh.edgeIndices[k])
                        vertices[k].position = mesh.vertices[i].position + offsets[i]
                    }
                }
            }
        }
        return moved
    }

    /// How opaque a placeholder box is drawn (`DimensionalPart.isPlaceholder`).
    /// It is drawn only: the canvas picks from the model it is handed apart
    /// from what it draws (`ModelCanvas.interim`), which has no boxes.
    static let placeholderOpacity: Float = 0.2

    // MARK: Turning

    /// A model with more triangles than this is drawn more roughly while the
    /// view turns: below it every part is drawn in full at the frame rate.
    /// Nil, never.
    static func roughFrom(_ detail: MotionDetail) -> Int? {
        #if DEBUG
        // For a probe to time a turn with and without: DIMENSIONAL_ROUGH_FROM.
        if let given = ProcessInfo.processInfo.environment["DIMENSIONAL_ROUGH_FROM"].flatMap(Int.init) { return given }
        #endif
        return detail.modelFrom
    }

    private var coarsening: Task<Void, Never>?
    /// What the coarse meshes there are were made for.
    private var coarsenedFor: MotionDetail?
    private var settling: Task<Void, Never>?
    private var isRough = false
    private var lastLook: Look?

    /// What of a view moves the model on screen.
    private struct Look: Equatable {
        var azimuth: Float, elevation: Float, roll: Float, zoom: Float
        var target: SIMD3<Float>?
        var projection: Viewpoint.Projection

        init(_ viewpoint: Viewpoint) {
            azimuth = viewpoint.azimuth
            elevation = viewpoint.elevation
            roll = viewpoint.roll
            zoom = viewpoint.zoom
            target = viewpoint.target
            projection = viewpoint.projection
        }
    }

    /// Notes where the view is: a view on the move draws the big parts of a
    /// big model from their coarser meshes, until it has been still a moment.
    func follow(_ viewpoint: Viewpoint) {
        let look = Look(viewpoint)
        defer { lastLook = look }
        if MotionDetail.now != coarsenedFor {
            showRough(false)
            coarsen()
        }
        guard let lastLook, lastLook != look else { return }
        // A view that turns has frames to draw, which a render waits for.
        CanvasHaste.note()
        guard records.values.contains(where: { $0.coarseSurface != nil }) else { return }
        showRough(true)
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            self?.showRough(false)
        }
    }

    /// Puts the coarser meshes up, or the full ones back.
    private func showRough(_ rough: Bool) {
        guard rough != isRough else { return }
        isRough = rough
        if !rough { settling?.cancel() }
        for record in records.values {
            guard let coarse = record.coarseSurface, let surface = record.surface,
                  record.coarseRevision == record.revision else { continue }
            if rough {
                record.fineSurface = surface.model?.mesh
                record.fineLines = record.lines?.model?.mesh
                surface.model?.mesh = coarse
                record.occluder?.model?.mesh = coarse
                if let lines = record.coarseLines {
                    record.lines?.model?.mesh = lines
                    record.hiddenLines?.model?.mesh = lines
                }
            } else {
                if let fine = record.fineSurface {
                    surface.model?.mesh = fine
                    record.occluder?.model?.mesh = fine
                }
                if let fine = record.fineLines {
                    record.lines?.model?.mesh = fine
                    record.hiddenLines?.model?.mesh = fine
                }
                record.fineSurface = nil
                record.fineLines = nil
            }
            Self.drawAgain(record.lines)
            // Its outline is traced again, from the mesh now drawn.
            record.outlineSight = nil
        }
        if !rough, let appearance = lastAppearance.map(lighted) {
            for record in records.values { applyOutline(appearance, to: record) }
        }
    }

    /// The appearance last synced, for the outlines traced when the view
    /// comes to rest.
    private var lastAppearance: Appearance?

    /// Makes the coarser meshes of the big parts of a big model, away from
    /// the main thread, for the parts that are still as they were.
    private func coarsen() {
        coarsening?.cancel()
        let detail = MotionDetail.now
        let total = records.values.reduce(0) { $0 + $1.mesh.triangleCount }
        if detail != coarsenedFor || Self.roughFrom(detail).map({ total <= $0 }) ?? true {
            for record in records.values { record.coarse = nil; record.coarseSurface = nil; record.coarseLines = nil }
            coarsenedFor = detail
        }
        guard let from = Self.roughFrom(detail), total > from else { return }
        let wanted = records.values
            // Nor a part in a study's colors, which its rougher mesh has none of.
            .filter { $0.mesh.triangleCount > detail.partFrom && !$0.isWire && !$0.isCap && $0.warmth.isEmpty
                && $0.coarseSurface == nil }
            .map { (id: $0.id, revision: $0.revision, mesh: $0.mesh) }
        guard !wanted.isEmpty else { return }
        coarsening = Task { [weak self] in
            // A part at a time on each core.
            let made = await withTaskGroup(of: (id: Int, revision: UInt64, mesh: DimensionalMesh)?.self) { group in
                var made = [(id: Int, revision: UInt64, mesh: DimensionalMesh)]()
                var next = 0
                func add() {
                    let part = wanted[next]
                    next += 1
                    group.addTask(priority: .utility) {
                        guard !Task.isCancelled else { return nil }
                        let target = max(part.mesh.triangleCount / detail.shareKept, detail.fewestKept)
                        return part.mesh.coarsened(toward: target).map { (part.id, part.revision, $0) }
                    }
                }
                while next < min(wanted.count, ProcessInfo.processInfo.activeProcessorCount) { add() }
                for await part in group {
                    if let part { made.append(part) }
                    if next < wanted.count, !Task.isCancelled { add() }
                }
                return made
            }
            // Into the GPU a few at a time, so that no one turn of the main
            // thread is kept long: 400 at once took 180 ms.
            var start = 0
            while start < made.count {
                guard !Task.isCancelled, let self else { return }
                let began = ContinuousClock.now
                var end = start
                while end < made.count, ContinuousClock.now - began < .milliseconds(4) {
                    if self.coarsenedFor == detail { self.take(made[end]) }
                    end += 1
                }
                start = end
                await Task.yield()
            }
            #if DEBUG
            if ProcessInfo.processInfo.environment["DIMENSIONAL_SPIN"] != nil {
                let triangles = made.reduce(0) { $0 + $1.mesh.triangleCount }
                FileHandle.standardError.write(Data("spin: \(made.count) parts made coarser, to \(triangles) triangles\n".utf8))
            }
            #endif
        }
    }

    private func take(_ part: (id: Int, revision: UInt64, mesh: DimensionalMesh)) {
        guard let record = records[part.id], record.revision == part.revision else { return }
        do {
            let surface = try Self.fill(
                nil, layout: .surface,
                vertices: Self.surfaceVertices(part.mesh, selected: record.selectedFaces, finishes: record.finishCodes),
                indices: part.mesh.indices, topology: .triangle, position: \.position
            )
            record.coarseSurfaceMesh = surface
            record.coarseSurface = try MeshResource(from: surface)
            if part.mesh.edgeIndices.isEmpty {
                record.coarseLines = nil
            } else {
                let lines = try Self.fill(
                    nil, layout: .line,
                    vertices: Self.lineVertices(part.mesh, selected: record.selectedEdges, hovered: record.hoverEdges),
                    indices: nil, topology: .line, position: \.position
                )
                record.coarseLineMesh = lines
                record.coarseLines = try MeshResource(from: lines)
            }
            record.coarseRevision = part.revision
            record.coarse = (part.mesh, MeshOutline(part.mesh))
        } catch {
            record.coarse = nil
            record.coarseSurface = nil
            record.coarseLines = nil
        }
    }

    /// Puts a part's current mesh on the GPU: into the buffers it has when
    /// they have room, into new ones when they do not.
    private func upload(_ record: PartRecord, selected: Set<DimensionalElement>) throws {
        let mesh = record.mesh
        record.selectedFaces = Set(selected.compactMap { if case let .face(i) = $0 { i } else { nil } })
        record.selectedEdges = Set(selected.compactMap { if case let .edge(i) = $0 { i } else { nil } })

        // A sketch is a wire: it has edges and no triangles, so there is no
        // surface to build and nothing behind its lines but the background.
        if mesh.indices.isEmpty {
            record.surface?.removeFromParent()
            record.surface = nil
            record.surfaceMesh = nil
        } else {
            let vertices = Self.surfaceVertices(
                mesh, selected: record.selectedFaces, finishes: record.finishCodes, warmth: record.warmth,
                yielding: record.yielding, highest: record.highest
            )
            let target = try Self.fill(
                record.surfaceMesh, layout: .surface, vertices: vertices,
                indices: mesh.indices, topology: .triangle, position: \.position
            )
            if target !== record.surfaceMesh {
                record.surfaceMesh = target
                let resource = try MeshResource(from: target)
                if let surface = record.surface {
                    surface.model?.mesh = resource
                } else {
                    let surface = ModelEntity(mesh: resource, materials: [])
                    surface.name = Self.surfaceName
                    record.entity.addChild(surface)
                    record.surface = surface
                    record.surfaceHighlight = nil
                }
            }
        }

        if mesh.edgeIndices.isEmpty {
            record.lines?.removeFromParent()
            record.lines = nil
            record.hiddenLines?.removeFromParent()
            record.hiddenLines = nil
            record.lineMesh = nil
        } else {
            let vertices = Self.lineVertices(mesh, selected: record.selectedEdges, hovered: record.hoverEdges)
            record.lineSight = nil
            let target = try Self.fill(
                record.lineMesh, layout: .line, vertices: vertices,
                indices: nil, topology: .line, position: \.position
            )
            if target !== record.lineMesh {
                record.lineMesh = target
                let resource = try MeshResource(from: target)
                record.hiddenLines?.model?.mesh = resource
                if let lines = record.lines {
                    lines.model?.mesh = resource
                    Self.drawAgain(lines)
                } else {
                    let lines = ModelEntity(mesh: resource, materials: [])
                    record.entity.addChild(lines)
                    record.lines = lines
                    record.lineHighlight = nil
                }
            }
            record.lines?.name = record.isWire ? Self.wireName : Self.edgeName
        }
        record.madeOutline = nil
        record.outlineSight = nil
        // Its bounds may be others now: see `put`.
        record.outlineCount = 0
    }

    // MARK: Appearance

    /// How far what is outside the part being worked in is faded while a
    /// thing is dragged, as a share of how far a sketch fades the model.
    static let outsideFade: Float = 0.7

    private func apply(_ appearance: Appearance, to record: PartRecord) {
        var appearance = appearance
        appearance.fade = palette.sketchFade(share: appearance.fade)
        let id = record.id
        // What stays put while something beside it is dragged: most of the
        // way a sketch fades the model.
        if appearance.fadedParts.contains(id) {
            appearance.fade = max(appearance.fade, palette.sketchFade * Self.outsideFade)
        }
        let style = appearance.drawStyle
        let shown = id != appearance.hiddenPart
        if record.entity.isEnabled != shown { record.entity.isEnabled = shown }

        // Selected faces and edges live in the vertices (see
        // `CanvasMaterials`), so a change to them rewrites this part's
        // buffers in place — its own ids, not its geometry.
        let selected = appearance.selectedElements[id] ?? []
        let faces = Set(selected.compactMap { if case let .face(i) = $0 { i } else { nil } })
        let edges = Set(selected.compactMap { if case let .edge(i) = $0 { i } else { nil } })
        if faces != record.selectedFaces, let target = record.surfaceMesh {
            record.selectedFaces = faces
            if let coarse = record.coarse, let rough = record.coarseSurfaceMesh {
                _ = try? Self.fill(
                    rough, layout: .surface,
                    vertices: Self.surfaceVertices(coarse.mesh, selected: faces, finishes: record.finishCodes),
                    indices: coarse.mesh.indices, topology: .triangle, position: \.position
                )
            }
            _ = try? Self.fill(
                target, layout: .surface,
                vertices: Self.surfaceVertices(
                    record.mesh, selected: faces, finishes: record.finishCodes, warmth: record.warmth,
                    yielding: record.yielding, highest: record.highest
                ),
                indices: record.mesh.indices, topology: .triangle, position: \.position
            )
        }
        // The edges round a face under the pointer, in wireframe, the same
        // way: a few edges' vertices rewritten as the pointer goes from one
        // face to the next.
        let hoverEdges = appearance.hoverEdges[id] ?? []
        if edges != record.selectedEdges || hoverEdges != record.hoverEdges, let target = record.lineMesh {
            record.selectedEdges = edges
            record.hoverEdges = hoverEdges
            if let coarse = record.coarse, let rough = record.coarseLineMesh {
                _ = try? Self.fill(
                    rough, layout: .line, vertices: Self.lineVertices(coarse.mesh, selected: edges, hovered: hoverEdges),
                    indices: nil, topology: .line, position: \.position
                )
            }
            record.lineSight = nil
            _ = try? Self.fill(
                target, layout: .line, vertices: Self.lineVertices(record.mesh, selected: edges, hovered: hoverEdges),
                indices: nil, topology: .line, position: \.position
            )
        }

        var hoveredFace = 0
        var hoveredEdge = 0
        if let hovered = appearance.hovered, hovered.objectID == id {
            switch hovered.element {
            case let .face(index): hoveredFace = index
            case let .edge(index): hoveredEdge = index
            }
        }

        if var surface = record.surface {
            // RealityKit goes on drawing a surface that was seen through
            // as it drew it then once its material is a solid one: flat
            // white, unlit, and behind its own edges. A box standing in for
            // a solid still being built left the solid like that, and so
            // did a look through X-ray. So a surface that changes between
            // the ways of being drawn gets a new entity for the mesh it has.
            // (A cut face goes from hatched to a study's colors and back
            // as the study is shown or not, which is such a change too.)
            let isTraced = appearance.isRayTraced && !record.isSketch
            let pass: PartRecord.Pass = record.isSketch ? .drawing : isTraced ? .depth
                : record.isCap && record.warmth.isEmpty ? .hatched : style == .wireframe ? .depth
                : style == .xray || (record.opacity ?? record.material?.opacity ?? 1) < 1 ? .seenThrough : .solid
            if let was = record.surfacePass, was != pass, let mesh = surface.model?.mesh {
                let made = ModelEntity(mesh: mesh, materials: [])
                made.name = Self.surfaceName
                surface.removeFromParent()
                record.entity.addChild(made)
                record.surface = made
                record.surfaceHighlight = nil
                surface = made
                remadeSurfaces += 1
            }
            record.surfacePass = pass
            let highlight = CanvasMaterials.Highlight(
                hovered: hoveredFace, objectSelected: appearance.selectedObjects.contains(id),
                finishMode: style == .wireframe || style == .xray ? 0
                    : appearance.showsFinishes ? 2 : style == .visualized ? 1 : 0,
                fade: record.isSketch ? 0 : record.isCap ? appearance.fade / 2 : appearance.fade
            )
            if record.surfaceHighlight != highlight || record.surfaceStyle != style || record.surfaceTraced != isTraced
                || (record.isCap && (record.hatchViewport != appearance.viewport || record.hatchFaint != appearance.faintCuts)) {
                record.surfaceHighlight = highlight
                record.surfaceStyle = style
                record.surfaceTraced = isTraced
                record.hatchViewport = appearance.viewport
                record.hatchFaint = appearance.faintCuts
                // A cut through a part a study colors shows the stress
                // inside it, in the study's colors and not hatched.
                surface.model?.materials = [isTraced
                    // Its picture is the ray tracer's, under the scene.
                    ? OcclusionMaterial()
                    : record.isCap && record.warmth.isEmpty
                    ? CanvasMaterials.hatch(
                        // A cut lies in the plane a sketch is drawn on, and
                        // is what it is drawn against: faded half as far.
                        color: palette.faded(record.color ?? SIMD3(repeating: 0.85), by: highlight.fade),
                        viewport: appearance.viewport,
                        opacity: style == .xray ? 0.28 : record.opacity ?? record.material?.opacity ?? 1,
                        faint: appearance.faintCuts, palette: palette
                    )
                    : record.isSketch
                        ? CanvasMaterials.profile(selected: highlight.objectSelected)
                        : style == .wireframe
                            // Drawn into the depth buffer and nowhere else:
                            // what tells an edge in view from one behind.
                            ? OcclusionMaterial()
                            : CanvasMaterials.surface(
                                color: record.color, material: record.material, opacity: record.opacity, style: style,
                                highlight: highlight, palette: palette
                            )]
            }
            // A sketch is a drawing, not a thing on the bench; one that is
            // picked is drawn whatever the style makes of sketches.
            let enabled = style == .wireframe
                ? !record.isSketch && !record.isCap
                : style.drawsSurfaces
                    && !(record.isSketch && !appearance.lines.sketches && !highlight.objectSelected)
            if surface.isEnabled != enabled { surface.isEnabled = enabled }

            // X-ray's surfaces are drawn after the lines and so hide none of
            // them; the same surface again, as depth alone, is what makes an
            // edge behind it a hidden one.
            let occludes = style == .xray && !record.isSketch && !record.isCap
            if occludes, let mesh = surface.model?.mesh {
                if let occluder = record.occluder {
                    // Even the mesh it has costs RealityKit work to be given.
                    if occluder.model?.mesh !== mesh { occluder.model?.mesh = mesh }
                } else {
                    let occluder = ModelEntity(mesh: mesh, materials: [OcclusionMaterial()])
                    occluder.name = "occluder"
                    record.entity.addChild(occluder)
                    record.occluder = occluder
                }
            }
            if let occluder = record.occluder, occluder.isEnabled != occludes { occluder.isEnabled = occludes }
        }

        if let lines = record.lines {
            // A solid picked whole has no surface to glow in a wireframe:
            // its lines are all drawn as picked there.
            let whole = style == .wireframe && !record.isWire && !record.isSketch
                && appearance.selectedObjects.contains(id)
            let highlight = CanvasMaterials.Highlight(hovered: hoveredEdge, objectSelected: whole)
            let fade = record.isSketch ? 0 : appearance.fade
            let white = palette.faded(
                CanvasMaterials.lineWhite(for: style, overBackground: record.isWire, palette: palette), by: fade
            )
            // Lines that are a thing of their own and not a sketch — rays
            // of light — are drawn in their own color.
            // And a sketch that is picked, in the color of what is picked.
            let tint = record.isSketch
                ? (appearance.selectedObjects.contains(id) ? palette.selection : nil)
                : record.isWire ? record.color.map { palette.faded($0, by: fade) } : nil
            // An edge lies in its faces, at the very depth they are drawn
            // at, whatever the style draws them as: color, or depth alone
            // in a wireframe and under X-ray. It has to win over them, or
            // it and they win by turns along it and it comes out as dashes.
            let nearer = !record.isWire
            // A sketch that is picked is drawn over everything, and wider:
            // picked in the list, it may be inside a solid built from it.
            let over = record.isSketch && tint != nil
            // The edges in view are drawn wider than a pixel. A line a
            // pixel wide is all there only where it runs through the middle
            // of a pixel; between, two pixels share it, each half as dark
            // and fainter than that to the eye, and it is dots along its
            // length. Wider, too, than the dashes of the edges behind,
            // which would otherwise show beside them.
            let ring = nearer || over ? CanvasMaterials.reach(in: appearance.viewport) : .zero
            let changed = record.lineHighlight != highlight || record.lineWhite != white || record.lineTint != tint
                || record.lineNearer != nearer || record.lineRing != ring
            // The lines that are picked, wider again than the rest, so
            // that they are seen to be among them: further copies, of
            // those lines alone.
            let picked = nearer && !record.isSketch && (whole || !edges.isEmpty)
            // Looked at only while there are such copies, or are to be:
            // a turn of the view comes through here for every part.
            let wider = PickedLines(white: white, viewport: appearance.viewport, highlight: highlight)
            if picked || record.pickedLines != nil {
                Self.widen(lines, in: picked ? appearance.viewport : nil, afresh: record.pickedLines != wider) { spread in
                    CanvasMaterials.lines(
                        white: white, highlight: highlight, nearer: true, spread: spread, onlyPicked: true,
                        palette: palette
                    )
                }
                record.pickedLines = picked ? wider : nil
            }
            if changed {
                record.lineHighlight = highlight
                record.lineWhite = white
                record.lineTint = tint
                record.lineNearer = nearer
                record.lineRing = ring
                lines.model?.materials = [
                    CanvasMaterials.lines(
                        white: white, highlight: highlight, tint: tint, nearer: nearer || over, ring: ring,
                        overAll: over, palette: palette
                    ),
                ]
                Self.draw(lines, times: ring == .zero ? 1 : CanvasMaterials.lineCopies)
            }
            // The edges behind something, dashed: the same lines again, drawn
            // whatever is in front of them. Where an edge is in view the
            // solid line lies over its dashes.
            // A sketch has them too, so that it is there to see behind a
            // solid: it is a drawing, and nothing on the bench hides it.
            let showsSketch = record.isSketch
                && (appearance.lines.sketches || appearance.selectedObjects.contains(id))
            let showsHidden = record.isSketch
                ? showsSketch : appearance.lines.edges && appearance.lines.hiddenEdges && !record.isWire
            if showsHidden {
                let hidden: ModelEntity
                if let existing = record.hiddenLines {
                    hidden = existing
                } else if let mesh = lines.model?.mesh {
                    hidden = ModelEntity(mesh: mesh, materials: [])
                    hidden.name = "hidden"
                    record.entity.addChild(hidden)
                    record.hiddenLines = hidden
                    record.hiddenViewport = nil
                } else {
                    hidden = lines
                }
                if hidden !== lines, record.hiddenViewport != appearance.viewport || record.hiddenWhite != white
                    || record.hiddenTint != tint || record.hiddenWhole != whole {
                    record.hiddenViewport = appearance.viewport
                    record.hiddenWhite = white
                    record.hiddenTint = tint
                    record.hiddenWhole = whole
                    hidden.model?.materials = [CanvasMaterials.lines(
                        white: white, highlight: .init(objectSelected: whole), dashedIn: appearance.viewport, tint: tint,
                        palette: palette
                    )]
                }
            }
            // And the dashes of the lines that are picked, where they are
            // behind something: wider than other dashes the same way.
            if let hidden = record.hiddenLines, hidden !== lines, (picked && showsHidden) || record.pickedDashes != nil {
                let dashes = picked && showsHidden
                Self.widen(
                    hidden, in: dashes ? appearance.viewport : nil, afresh: record.pickedDashes != wider,
                    spreads: CanvasMaterials.pickedSpreads(in: appearance.viewport, dashed: true)
                ) { spread in
                    CanvasMaterials.lines(
                        white: white, highlight: .init(objectSelected: whole), dashedIn: appearance.viewport,
                        spread: spread, onlyPicked: true, palette: palette
                    )
                }
                record.pickedDashes = dashes ? wider : nil
            }
            if let hidden = record.hiddenLines, hidden.isEnabled != showsHidden { hidden.isEnabled = showsHidden }
            // Dashes are measured out along the edge as it lies on screen,
            // which is somewhere else whenever the view moves.
            if showsHidden, let sight = appearance.sight.map(record.seen), record.lineSight != sight, let target = record.lineMesh {
                record.lineSight = sight
                let count = record.mesh.edgeCount * 2
                target.withUnsafeMutableBytes(bufferIndex: 0) { raw in
                    Self.measureOnScreen(
                        UnsafeMutableRawBufferPointer(rebasing: raw.prefix(count * MemoryLayout<LineVertex>.stride)),
                        from: sight
                    )
                }
            }
            // A wire is always drawn: it has no surface to stand in for it, so
            // hiding its lines would hide the object.
            let enabled = record.isSketch ? showsSketch : record.isWire || appearance.lines.edges
            if lines.isEnabled != enabled { lines.isEnabled = enabled }
        }
        applyOutline(appearance, to: record)
    }

    /// The outlines of a part's curved faces, in the styles that are all
    /// lines: where a face turns away from the eye is no edge of the solid,
    /// and without it a cylinder is two circles with nothing between. Drawn
    /// as the edges are, solid in view over dashes that show through; found
    /// again whenever the view moves, since they move with it.
    private func applyOutline(_ appearance: Appearance, to record: PartRecord) {
        let style = appearance.drawStyle
        var shows = (style == .wireframe || style == .xray) && !record.isWire && !record.isCap
            && !record.outline.isEmpty
        if shows, let sight = appearance.sight.map(record.seen) {
            if record.outlineSight != sight {
                record.outlineSight = sight
                record.tracing?.cancel()
                record.tracing = nil
                let hasCoarse = record.coarse != nil && record.coarseRevision == record.revision
                if let traced = record.traced, traced.sight == sight {
                    put(traced.vertices, into: record)
                } else if hasCoarse, isRough, let coarse = record.coarse {
                    // On the move: traced at once, round the coarser mesh drawn.
                    put(Self.outline(coarse.outline, of: coarse.mesh, from: sight), into: record)
                } else if hasCoarse {
                    // At rest, a part that big is traced away from the main
                    // thread, and the outline drawn when it is done if the
                    // view is still where it was.
                    let outline = record.outline, mesh = record.mesh
                    record.tracing = Task { [weak self, weak record] in
                        let vertices = await Task.detached(priority: .userInitiated) {
                            Self.outline(outline, of: mesh, from: sight)
                        }.value
                        guard !Task.isCancelled, let self, let record, record.outlineSight == sight,
                              let appearance = self.lastAppearance.map(self.lighted) else { return }
                        self.put(vertices, into: record)
                        self.applyOutline(appearance, to: record)
                    }
                } else {
                    put(Self.outline(record.outline, of: record.mesh, from: sight), into: record)
                }
                record.traced = nil
            }
            shows = !record.outlineIsEmpty && record.outlineSeen != nil
        } else {
            shows = false
        }
        if shows { lightOutline(of: record, appearance) }
        drawOutline(appearance, shows: shows, of: record)
    }

    /// Lights the stretches of a part's outline that are of a face picked
    /// or under the pointer, in a wireframe, where the face is seen by the
    /// lines round it: its edges (`DocumentSession.lit`) and, where it
    /// turns away from the eye, these. A cylinder's wall has two edges, the
    /// circles at its ends, and the rest of what is seen of it is outline.
    /// Written into the vertices it has, as an edge's picking is.
    private func lightOutline(of record: PartRecord, _ appearance: Appearance) {
        var lit = OutlineLit()
        if appearance.drawStyle == .wireframe {
            lit.picked = record.selectedFaces
            if let hovered = appearance.hovered, hovered.objectID == record.id, case let .face(face) = hovered.element {
                lit.hovered = face
            }
        }
        guard lit != record.outlineLit, let target = record.outlineMesh, record.outlineCount > 0 else { return }
        record.outlineLit = lit
        let count = record.outlineCount
        target.withUnsafeMutableBytes(bufferIndex: 0) { raw in
            let vertices = UnsafeMutableRawBufferPointer(rebasing: raw.prefix(count * MemoryLayout<LineVertex>.stride))
                .bindMemory(to: LineVertex.self)
            for index in vertices.indices {
                let face = Int(-vertices[index].tag.x)
                vertices[index].tag.y = face <= 0
                    ? 0 : (lit.picked.contains(face) ? 1 : 0) + (face == lit.hovered ? 2 : 0)
            }
        }
    }

    /// Traces the outlines this turn needs at once, a part on each core:
    /// the outline of a curved part follows the eye, so in a wireframe of a
    /// model of many it is most of the work of a step of a turn.
    private func traceOutlines(_ appearance: Appearance) {
        guard appearance.drawStyle == .wireframe || appearance.drawStyle == .xray, let sight = appearance.sight
        else { return }
        // The parts' outlines first wanted now are worked out together.
        let unmade = records.values.filter { $0.madeOutline == nil && !$0.isWire && !$0.isCap }
        if unmade.count > 1 {
            let meshes = unmade.map(\.mesh)
            var made = [MeshOutline?](repeating: nil, count: meshes.count)
            made.withUnsafeMutableBufferPointer { buffer in
                nonisolated(unsafe) let out = buffer
                DispatchQueue.concurrentPerform(iterations: meshes.count) { out[$0] = MeshOutline(meshes[$0]) }
            }
            for (record, outline) in zip(unmade, made) { record.madeOutline = outline }
        }
        var wanted = [PartRecord]()
        var sources = [(outline: MeshOutline, mesh: DimensionalMesh, sight: Sight)]()
        for record in records.values
        where record.outlineSight != record.seen(sight) && !record.isWire && !record.isCap && !record.outline.isEmpty
            && record.id != appearance.hiddenPart {
            let coarse = record.coarseRevision == record.revision ? record.coarse : nil
            if let coarse, isRough {
                sources.append((coarse.outline, coarse.mesh, record.seen(sight)))
            } else if coarse == nil {
                sources.append((record.outline, record.mesh, record.seen(sight)))
            } else {
                // Traced away from the main thread instead: see `applyOutline`.
                continue
            }
            wanted.append(record)
        }
        guard wanted.count > 1 else { return }
        var traced = [[LineVertex]](repeating: [], count: wanted.count)
        traced.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let out = buffer
            let sources = sources
            DispatchQueue.concurrentPerform(iterations: sources.count) { index in
                out[index] = Self.outline(sources[index].outline, of: sources[index].mesh, from: sources[index].sight)
            }
        }
        for (index, (record, vertices)) in zip(wanted, traced).enumerated() {
            record.traced = (sources[index].sight, vertices)
        }
    }

    /// The outline of a mesh as it is seen, ready to draw.
    nonisolated static func outline(_ outline: MeshOutline, of mesh: DimensionalMesh, from sight: Sight) -> [LineVertex] {
        var vertices = outlineVertices(outline.facedLines(of: mesh, from: sight))
        vertices.withUnsafeMutableBytes { measureOnScreen($0, from: sight) }
        return vertices
    }

    /// Puts a part's outline on the GPU.
    ///
    /// RealityKit goes over a mesh again for each thing changed in it, which
    /// for hundreds of outlines is most of a step of a turn. So one is drawn
    /// with more lines than it has, those left over of no length, and within
    /// the part's own bounds: a step then changes where its vertices are and
    /// nothing else.
    private func put(_ vertices: [LineVertex], into record: PartRecord) {
        record.outlineIsEmpty = vertices.isEmpty
        // As traced, none of it is lit: see `lightOutline`.
        record.outlineLit = OutlineLit()
        guard let last = vertices.last else { return }
        let hasRoom = vertices.count <= record.outlineCount
        let count = hasRoom ? record.outlineCount : vertices.count * 2
        let vertices = vertices + repeatElement(last, count: count - vertices.count)
        if hasRoom, let target = record.outlineMesh {
            target.replaceUnsafeMutableBytes(bufferIndex: 0) { raw in
                vertices.withUnsafeBytes { raw.copyMemory(from: $0) }
            }
            return
        }
        guard let target = try? Self.fill(
            record.outlineMesh, layout: .line, vertices: vertices, indices: nil, topology: .line,
            position: \.position, bounds: Self.outlineBounds(of: record.mesh)
        ) else { return }
        record.outlineCount = count
        if target !== record.outlineMesh, let resource = try? MeshResource(from: target) {
            record.outlineMesh = target
            if let seen = record.outlineSeen, let hidden = record.outlineHidden {
                seen.model?.mesh = resource
                hidden.model?.mesh = resource
                Self.drawAgain(seen)
            } else {
                let seen = ModelEntity(mesh: resource, materials: [])
                seen.name = "outline"
                let hidden = ModelEntity(mesh: resource, materials: [])
                hidden.name = "hidden outline"
                record.entity.addChild(hidden)
                record.entity.addChild(seen)
                record.outlineSeen = seen
                record.outlineHidden = hidden
                record.outlineWhite = nil
            }
        }
    }

    /// What a mesh's outline is within, wherever it is seen from. It follows
    /// the curve between the mesh's vertices, so it can bulge a little out
    /// of theirs.
    private static func outlineBounds(of mesh: DimensionalMesh) -> BoundingBox {
        var bounds = BoundingBox()
        for vertex in mesh.vertices { bounds.formUnion(vertex.position) }
        let bulge = SIMD3(repeating: bounds.boundingRadius * 0.02)
        return BoundingBox(min: bounds.min - bulge, max: bounds.max + bulge)
    }

    /// Shows or hides a part's outline, in the colors of `appearance`.
    private func drawOutline(_ appearance: Appearance, shows: Bool, of record: PartRecord) {
        let style = appearance.drawStyle
        if shows {
            let white = palette.faded(CanvasMaterials.lineWhite(for: style, palette: palette), by: appearance.fade)
            // Of a solid picked whole, all of it as picked, as its edges are.
            let whole = style == .wireframe && appearance.selectedObjects.contains(record.id)
            let highlight = CanvasMaterials.Highlight(objectSelected: whole)
            let changed = record.outlineWhite != white || record.outlineViewport != appearance.viewport
                || record.outlineWhole != whole
            if changed {
                record.outlineWhite = white
                record.outlineViewport = appearance.viewport
                record.outlineWhole = whole
                // As wide as the edges in view, and by the same means.
                if let seen = record.outlineSeen {
                    seen.model?.materials = [
                        CanvasMaterials.lines(
                            white: white, highlight: highlight, nearer: true,
                            ring: CanvasMaterials.reach(in: appearance.viewport), palette: palette
                        ),
                    ]
                    Self.draw(seen, times: CanvasMaterials.lineCopies)
                }
                record.outlineHidden?.model?.materials = [
                    CanvasMaterials.lines(
                        white: white, highlight: highlight, dashedIn: appearance.viewport, palette: palette
                    ),
                ]
            }
            // The stretches of a picked face, wider, as its edges are.
            let picked = style == .wireframe && (whole || !record.outlineLit.picked.isEmpty)
            let wider = PickedLines(white: white, viewport: appearance.viewport, highlight: highlight)
            // To one side only, the side the surface's normal is on: on
            // the other the surface itself is in front of a copy, however
            // near it is drawn, since that is what an outline is.
            if let seen = record.outlineSeen, picked || record.pickedOutline != nil {
                Self.widen(
                    seen, in: picked ? appearance.viewport : nil, afresh: record.pickedOutline != wider,
                    spreads: CanvasMaterials.outwardSpreads(in: appearance.viewport)
                ) { spread in
                    CanvasMaterials.lines(
                        white: white, highlight: highlight, nearer: true, spread: spread, outward: true,
                        onlyPicked: true, palette: palette
                    )
                }
                record.pickedOutline = picked ? wider : nil
            }
            if let hidden = record.outlineHidden,
               (picked && appearance.lines.hiddenEdges) || record.pickedOutlineDashes != nil {
                let dashes = picked && appearance.lines.hiddenEdges
                Self.widen(
                    hidden, in: dashes ? appearance.viewport : nil, afresh: record.pickedOutlineDashes != wider,
                    spreads: CanvasMaterials.outwardSpreads(in: appearance.viewport, dashed: true)
                ) { spread in
                    CanvasMaterials.lines(
                        white: white, highlight: highlight, dashedIn: appearance.viewport, spread: spread,
                        outward: true, onlyPicked: true, palette: palette
                    )
                }
                record.pickedOutlineDashes = dashes ? wider : nil
            }
        }
        for (entity, shows) in [(record.outlineSeen, shows), (record.outlineHidden, shows && appearance.lines.hiddenEdges)] {
            if let entity, entity.isEnabled != shows { entity.isEnabled = shows }
        }
    }

    /// Has a part's lines drawn `count` times over in the one draw, which
    /// is how a line in view is made wider than the pixel it is: each time
    /// knows which it is, and its material draws all but the first a
    /// little to one side on screen (see `CanvasMaterials.lines(ring:)`).
    /// As instances of the one mesh, so that a wider line is no more
    /// things for RealityKit to draw: as entities of their own, three more
    /// for each of a thousand parts took a turn of the view from 17 ms to
    /// 29. Once, it is drawn as any entity is.
    private static func draw(_ lines: ModelEntity, times count: Int) {
        guard count > 1, let mesh = lines.model?.mesh, let copies = instances(count),
              let component = try? MeshInstancesComponent(mesh: mesh, instances: copies) else {
            lines.components.remove(MeshInstancesComponent.self)
            return
        }
        lines.components.set(component)
    }

    /// The same for a mesh put in place of the one its copies were made
    /// with, where it is drawn more than once.
    private static func drawAgain(_ lines: ModelEntity?) {
        guard let lines, lines.components.has(MeshInstancesComponent.self) else { return }
        draw(lines, times: CanvasMaterials.lineCopies)
    }

    /// Where each of `count` copies of a mesh is: where the mesh is, all of
    /// them, their materials being what draws them apart. Every part's
    /// lines share the one list.
    private static func instances(_ count: Int) -> LowLevelInstanceData? {
        if let made = instanceLists[count] { return made }
        guard let made = try? LowLevelInstanceData(instanceCount: count) else { return nil }
        made.withMutableTransforms { transforms in
            for index in transforms.indices { transforms[index] = matrix_identity_float4x4 }
        }
        instanceLists[count] = made
        return made
    }

    private static var instanceLists: [Int: LowLevelInstanceData] = [:]

    /// Draws the lines of `seen` that are picked wider again than the
    /// rest, in a canvas of `viewport` pixels, or as they are where that
    /// is nil: the same lines again, each copy to one side on screen (see
    /// `CanvasMaterials.pickedSpreads`), by a `material` that draws those
    /// lines and no others. The copies are the entity's own children,
    /// shown and hidden with it, and are given `material` again when
    /// `afresh` or when there were none. They are aside by `spreads` where
    /// that is given, as the dashes of such lines are.
    private static func widen(
        _ seen: ModelEntity, in viewport: SIMD2<Float>?, afresh: Bool,
        spreads given: [SIMD2<Float>]? = nil, material: (SIMD2<Float>) -> RealityKit.Material
    ) {
        let name = pickedName
        var copies = seen.children.compactMap { $0 as? ModelEntity }.filter { $0.name == name }
        guard let viewport, let mesh = seen.model?.mesh else {
            for copy in copies where copy.isEnabled { copy.isEnabled = false }
            return
        }
        let spreads = given ?? CanvasMaterials.pickedSpreads(in: viewport)
        var afresh = afresh
        while copies.count < spreads.count {
            let copy = ModelEntity(mesh: mesh, materials: [])
            copy.name = name
            seen.addChild(copy)
            copies.append(copy)
            afresh = true
        }
        for (copy, spread) in zip(copies, spreads) {
            if copy.model?.mesh !== mesh { copy.model?.mesh = mesh }
            if afresh { copy.model?.materials = [material(spread)] }
            if !copy.isEnabled { copy.isEnabled = true }
        }
    }

    private static let pickedName = "picked wider"

    /// Which faces' stretches of a part's outline are lit.
    struct OutlineLit: Equatable {
        var picked = Set<Int>()
        var hovered = 0
    }

    /// What the copies that make a part's picked lines wider are drawn by.
    struct PickedLines: Equatable {
        var white: Float
        var viewport: SIMD2<Float>
        var highlight: CanvasMaterials.Highlight
    }

    // MARK: Building

    private func makeRoot() -> Entity {
        let root = Entity()
        root.name = "root"
        partsRoot.name = "parts"
        root.addChild(partsRoot)
        return root
    }

    /// Gives the camera its lights, once: a key from above and to the left of
    /// the viewer and a weaker fill from below and to the right, both
    /// children of the camera so they turn with it, as FreeCAD's headlight
    /// does.
    ///
    /// They used to be fixed in the world, from two directions roughly
    /// opposite each other. With no ambient light in the scene, a face turned
    /// towards neither was black however correct its normal — which is why
    /// pointing the reversed faces' normals outward once made other flat
    /// faces dark, and the attempt was reverted. Lit from the viewer's side,
    /// every face the camera can see faces at least one of the two lights.
    static func attachLights(to camera: Entity, isStudioLit: Bool = false) {
        // The studio has its own light; the camera's would wash its shadows out.
        for name in [keyLightName, fillLightName] {
            if let light = camera.findEntity(named: name), light.isEnabled == isStudioLit {
                light.isEnabled = !isStudioLit
            }
        }
        guard camera.findEntity(named: keyLightName) == nil else { return }
        // A directional light shines along its entity's -Z, as the camera
        // looks along its own; these are directions in the camera's frame.
        let lights: [(name: String, intensity: Float, direction: SIMD3<Float>)] = [
            (keyLightName, 4000, SIMD3(0.35, -0.45, -1)),
            (fillLightName, 1500, SIMD3(-0.5, 0.3, -1)),
        ]
        for light in lights {
            let entity = Entity()
            entity.name = light.name
            entity.components.set(DirectionalLightComponent(intensity: light.intensity))
            entity.orientation = simd_quatf(from: SIMD3(0, 0, -1), to: simd_normalize(light.direction))
            entity.isEnabled = !isStudioLit
            camera.addChild(entity)
        }
    }

    private static let keyLightName = "key light"
    private static let fillLightName = "fill light"

    /// One drawn part and what it last showed.
    ///
    /// Its surface and edges are separate children rather than one
    /// entity whose material changes, because a draw style has to remove the
    /// surface outright. Making it transparent instead left translucent ghosts
    /// over the wireframe — the surface was still being drawn, just faintly.
    @MainActor
    private final class PartRecord {
        let id: Int
        let entity = Entity()
        var revision: UInt64 = 0
        /// Where its part puts its mesh, which is in the part's own
        /// coordinates: nil where that is where it was built.
        var placement: simd_float4x4?

        /// The eye as the part's own coordinates have it, which is what its
        /// mesh is in: what its outline and its dashes are seen from. In a
        /// parallel view they are the same wherever the eye stands, so there
        /// it stands in one place, and a pan or a zoom works out neither again.
        func seen(_ sight: Sight) -> Sight {
            var seen = sight
            if let placement {
                let inverse = placement.inverse
                let eye = inverse * SIMD4(sight.position, 1), toward = inverse * SIMD4(sight.toward, 0)
                seen = Sight(
                    position: SIMD3(eye.x, eye.y, eye.z), toward: SIMD3(toward.x, toward.y, toward.z),
                    isParallel: sight.isParallel
                )
            }
            if seen.isParallel { seen.position = .zero }
            return seen
        }
        var mesh = DimensionalMesh(vertices: [], indices: [])
        var color: SIMD3<Float>?
        /// How a study of how the parts move plays this one (`playMotion`).
        var motion: PartMotion?
        /// Asked to stop, what it played, on the mesh it moved, until the
        /// time it comes to rest (`PartMotion.rest`), when its own mesh,
        /// drawn still there, is put back.
        var settling: (motion: PartMotion, base: DimensionalMesh, until: CFTimeInterval)?

        var surface: ModelEntity?
        var surfaceMesh: LowLevelMesh?
        var lines: ModelEntity?
        var lineMesh: LowLevelMesh?

        var surfaceHighlight: CanvasMaterials.Highlight?
        /// A cut face, and the canvas size its hatching was last set up for.
        var isCap = false
        var hatchViewport: SIMD2<Float>?
        var hatchFaint = false
        var lineHighlight: CanvasMaterials.Highlight?
        var lineWhite: Float?
        var lineTint: SIMD3<Float>?
        var surfaceStyle: Viewpoint.DrawStyle?
        var surfaceTraced = false
        /// How the surface was last drawn, which decides the pass
        /// RealityKit draws it in.
        var surfacePass: Pass?
        enum Pass { case solid, seenThrough, depth, drawing, hatched }
        var hiddenLines: ModelEntity?
        var occluder: ModelEntity?
        var hiddenViewport: SIMD2<Float>?
        var hiddenTint: SIMD3<Float>?
        var hiddenWhite: Float?
        var hiddenWhole = false
        var lineNearer: Bool?
        /// How far round themselves its lines in view were last drawn, to
        /// be wider: zero for a line drawn once (`CanvasMaterials.reach`).
        var lineRing: SIMD2<Float>?
        /// Where its edges' lengths on screen were last measured from.
        var lineSight: Sight?
        /// Where its curved faces can turn away from the eye, the lines
        /// where they last did, and where that was seen from. Worked out
        /// when first wanted, which is only in a wireframe or an x-ray: it
        /// goes over every triangle, for each part built.
        var madeOutline: MeshOutline?
        var outline: MeshOutline {
            if let madeOutline { return madeOutline }
            let made = MeshOutline(mesh)
            madeOutline = made
            return made
        }
        var outlineSight: Sight?
        var outlineIsEmpty = true
        var outlineMesh: LowLevelMesh?
        var outlineSeen: ModelEntity?
        var outlineHidden: ModelEntity?
        var outlineWhite: Float?
        var outlineViewport: SIMD2<Float>?
        var outlineWhole = false
        /// How many vertices the outline is drawn with, those of the lines
        /// left over among them (`put`), and which faces' stretches of it
        /// are lit as picked and as under the pointer.
        var outlineCount = 0
        var outlineLit = OutlineLit()
        /// What the copies that make its picked lines wider, and its
        /// outline's, were last made for; nil when they are to be made again.
        var pickedLines: PickedLines?
        var pickedDashes: PickedLines?
        var pickedOutline: PickedLines?
        var pickedOutlineDashes: PickedLines?
        /// The outline being traced away from the main thread.
        var tracing: Task<Void, Never>?
        /// The outline traced for this turn, with the parts' others.
        var traced: (sight: Sight, vertices: [LineVertex])?
        var material: PartMaterial?
        /// The document's own opacity, over its material's.
        var opacity: Float?
        /// Each finished face's finish as its vertices carry it: see
        /// `finishCodes(of:legend:)`.
        var finishCodes = [Int: SIMD2<Float>]()
        /// How warm each vertex is, where the part is drawn by its
        /// temperature: see `DimensionalPart.warmth`.
        var warmth = [Float]()
        /// How near its yield each vertex is: see `DimensionalPart.yielding`.
        var yielding = [Float]()
        /// How near the most stressed tenth of the parts each vertex is:
        /// see `DimensionalPart.highest`.
        var highest = [Float]()
        var selectedFaces = Set<Int>()
        var selectedEdges = Set<Int>()
        var hoverEdges = Set<Int>()
        /// The rougher meshes drawn while the view turns, the revision
        /// they were made from, and the full ones they stand in for while
        /// they are up: see `follow(_:)`.
        var coarseRevision: UInt64 = 0
        var coarse: (mesh: DimensionalMesh, outline: MeshOutline)?
        var coarseSurface: MeshResource?
        var coarseLines: MeshResource?
        var coarseSurfaceMesh: LowLevelMesh?
        var coarseLineMesh: LowLevelMesh?
        var fineSurface: MeshResource?
        var fineLines: MeshResource?

        /// A sketch: its lines are the object, whatever its fill.
        var isSketch = false

        var isWire: Bool { isSketch || mesh.indices.isEmpty }

        init(id: Int, color: SIMD3<Float>?) {
            self.id = id
            self.color = color
        }
    }

    /// A surface vertex: position, normal, and (face number, selected).
    struct SurfaceVertex {
        var position: SIMD3<Float>
        var normal: SIMD3<Float>
        var tag: SIMD2<Float>
        /// The face's finish: see `finishCodes(of:legend:)`.
        var finish: SIMD2<Float>
    }

    /// A part's finishes as the surface shader reads them, by face number:
    /// how rough the face is drawn plus one, or zero to leave the
    /// material's own; and the coating's number, with eight times the
    /// finish's place in the model's legend, counted from one, on top.
    static func finishCodes(of part: DimensionalPart, legend: [SurfaceFinish]) -> [Int: SIMD2<Float>] {
        part.finishes.mapValues { finish in
            let place = (legend.firstIndex(of: finish) ?? 0) + 1
            return SIMD2(
                finish.drawnRoughness.map { $0 + 1 } ?? 0,
                Float((finish.coating?.code ?? 0) + 8 * place)
            )
        }
    }

    /// A line or point vertex: position and (edge number, selected). Lines
    /// get vertices of their own rather than indexing the surface's: a corner
    /// vertex belongs to three edges, and an id per vertex can name only one.
    struct LineVertex {
        var position: SIMD3<Float>
        var tag: SIMD2<Float>
        /// How far along its edge it is, for dashes to be measured out by:
        /// in the model's units, with zero after it, until the edge has
        /// been measured as it lies on screen (see `measureOnScreen`).
        var along: SIMD2<Float> = .zero
        /// Of an outline, the surface's normal there, which is the side
        /// the copies that make it wider when it is picked are drawn on
        /// (see `MeshOutline.Line.normals`); of an edge, nothing.
        var normal: SIMD3<Float> = .zero
    }

    ///
    /// A part drawn by its temperature says so where its finish would be:
    /// how warm the vertex is, and -1, which is no finish's code.
    static func surfaceVertices(
        _ mesh: DimensionalMesh, selected: Set<Int>, finishes: [Int: SIMD2<Float>] = [:], warmth: [Float] = [],
        yielding: [Float] = [], highest: [Float] = []
    ) -> [SurfaceVertex] {
        let isWarm = warmth.count == mesh.vertices.count
        // How near its yield a vertex is goes below the -1 that says it is
        // drawn by a study: -2 is at yield, and beyond is past it.
        let yields = isWarm && yielding.count == mesh.vertices.count
        // And how near the most stressed tenth of the parts, below -1 in
        // what says whether its face is picked, which is otherwise 0 or 1:
        // -2 is where that tenth begins.
        let rings = isWarm && highest.count == mesh.vertices.count
        return mesh.vertices.enumerated().map { index, vertex in
            let face = Int(vertex.faceID)
            let picked = face > 0 && selected.contains(face)
            return SurfaceVertex(
                position: vertex.position, normal: vertex.normal,
                tag: SIMD2(Float(face), picked ? 1 : rings ? -1 - highest[index] : 0),
                finish: isWarm ? SIMD2(warmth[index], yields ? -1 - yielding[index] : -1) : finishes[face] ?? .zero
            )
        }
    }

    /// Two vertices per segment, each carrying the segment's edge number.
    /// Each vertex tagged with its edge's number, and 1 when the edge is
    /// picked or 2 when it is lit as the pointer's (`hovered`), which wins.
    static func lineVertices(_ mesh: DimensionalMesh, selected: Set<Int>, hovered: Set<Int> = []) -> [LineVertex] {
        var vertices = [LineVertex]()
        vertices.reserveCapacity(mesh.edgeIndices.count)
        // An edge's segments come one after another, so its length runs on
        // from each to the next and starts again with the next edge.
        var length: Float = 0
        var last = -1
        for segment in 0..<mesh.edgeCount {
            let edge = Int(mesh.edgeID(ofSegment: segment) ?? 0)
            // 1 picked, 2 round the face under the pointer, 3 both: the
            // pointer's color, and as wide as what is picked.
            let tag = SIMD2<Float>(
                Float(edge), edge <= 0 ? 0 : (selected.contains(edge) ? 1 : 0) + (hovered.contains(edge) ? 2 : 0)
            )
            let from = mesh.vertices[Int(mesh.edgeIndices[segment * 2])].position
            let to = mesh.vertices[Int(mesh.edgeIndices[segment * 2 + 1])].position
            if edge != last { length = 0 }
            last = edge
            vertices.append(LineVertex(position: from, tag: tag, along: SIMD2(length, 0)))
            length += simd_distance(from, to)
            vertices.append(LineVertex(position: to, tag: tag, along: SIMD2(length, 0)))
        }
        return vertices
    }

    /// Two vertices per segment of an outline, on no edge of the solid.
    /// Tagged with the face it is the outline of, below zero, which no
    /// edge's number is: what lights the outline with its face goes by it
    /// (`light(outlineOf:)`), and the pointer over an edge of that number
    /// does not.
    nonisolated static func outlineVertices(_ lines: [MeshOutline.Line]) -> [LineVertex] {
        var vertices = [LineVertex]()
        for line in lines {
            var length: Float = 0
            let tag = SIMD2<Float>(-Float(line.face), 0)
            for index in line.points.indices.dropLast() {
                let from = line.points[index], to = line.points[index + 1]
                vertices.append(LineVertex(position: from, tag: tag, along: SIMD2(length, 0), normal: line.normals[index]))
                length += simd_distance(from, to)
                vertices.append(
                    LineVertex(position: to, tag: tag, along: SIMD2(length, 0), normal: line.normals[index + 1])
                )
            }
        }
        return vertices
    }

    /// Rewrites how far along its line each of these line vertices is, two
    /// to a segment, as the line lies on screen seen from `sight`, so that
    /// dashes come out one length there whichever way the line runs: an
    /// edge running away from the eye is short on screen and long in the
    /// model.
    ///
    /// The length is in the model's units across the line of sight when the
    /// view is parallel, and per unit of depth in perspective; the shader
    /// knows how many pixels either is. A value is carried across a segment
    /// evenly in space, not on screen, and in perspective those differ; so
    /// there the length goes in multiplied by the vertex's depth, with the
    /// depth beside it, and the one divided by the other where it is drawn
    /// is the length carried evenly on screen.
    nonisolated static func measureOnScreen(_ raw: UnsafeMutableRawBufferPointer, from sight: Sight) {
        let vertices = raw.bindMemory(to: LineVertex.self)
        let forward = -sight.toward
        func place(_ position: SIMD3<Float>) -> (onScreen: SIMD3<Float>, depth: Float) {
            let from = position - sight.position
            let depth = simd_dot(from, forward)
            let across = from - forward * depth
            if sight.isParallel { return (across, 1) }
            // Behind the eye there is no such place; its dashes are not seen.
            let clamped = max(depth, 1e-4 * max(simd_length(from), 1e-6))
            return (across / clamped, clamped)
        }
        var length: Float = 0
        var edge: Float = -1
        var last = SIMD3<Float>(repeating: .nan)
        for segment in 0..<vertices.count / 2 {
            let from = vertices[segment * 2], to = vertices[segment * 2 + 1]
            // A line's segments come one after another, each starting where
            // the last ended.
            if from.tag.x != edge || from.position != last { length = 0 }
            edge = from.tag.x
            last = to.position
            let a = place(from.position), b = place(to.position)
            vertices[segment * 2].along = SIMD2(length * a.depth, a.depth)
            length += simd_distance(a.onScreen, b.onScreen)
            vertices[segment * 2 + 1].along = SIMD2(length * b.depth, b.depth)
        }
    }

    enum Layout {
        case surface, line

        var attributes: [LowLevelMesh.Attribute] {
            switch self {
            case .surface: [
                .init(semantic: .position, format: .float3, offset: MemoryLayout<SurfaceVertex>.offset(of: \.position)!),
                .init(semantic: .normal, format: .float3, offset: MemoryLayout<SurfaceVertex>.offset(of: \.normal)!),
                .init(semantic: .uv1, format: .float2, offset: MemoryLayout<SurfaceVertex>.offset(of: \.tag)!),
                .init(semantic: .uv0, format: .float2, offset: MemoryLayout<SurfaceVertex>.offset(of: \.finish)!),
            ]
            case .line: [
                .init(semantic: .position, format: .float3, offset: MemoryLayout<LineVertex>.offset(of: \.position)!),
                .init(semantic: .uv1, format: .float2, offset: MemoryLayout<LineVertex>.offset(of: \.tag)!),
                .init(semantic: .uv0, format: .float2, offset: MemoryLayout<LineVertex>.offset(of: \.along)!),
                .init(semantic: .normal, format: .float3, offset: MemoryLayout<LineVertex>.offset(of: \.normal)!),
            ]
            }
        }

        var stride: Int {
            switch self {
            case .surface: MemoryLayout<SurfaceVertex>.stride
            case .line: MemoryLayout<LineVertex>.stride
            }
        }
    }

    /// Writes vertices and indices into `existing` when it has room, or into a
    /// new `LowLevelMesh` sized with some headroom when it does not, and
    /// returns whichever was written. `indices` nil means one per vertex, in
    /// order — lines and points, whose vertices are already in drawing order.
    ///
    /// `LowLevelMesh` takes the importer's interleaved vertex buffer more or
    /// less as-is — no `MeshDescriptor` round trip — which matters at CAD
    /// scale, where a document can carry hundreds of thousands of triangles.
    /// Rewriting it in place, rather than building a new one, is what keeps an
    /// edit from reallocating GPU memory for a part that changed only a little.
    ///
    /// `bounds` is what the vertices are within, where that is to hold for
    /// others put in their place later; nil is what these are within.
    @discardableResult
    static func fill<Vertex>(
        _ existing: LowLevelMesh?,
        layout: Layout,
        vertices: [Vertex],
        indices: [UInt32]?,
        topology: MTLPrimitiveType,
        position: KeyPath<Vertex, SIMD3<Float>>,
        bounds given: BoundingBox? = nil
    ) throws -> LowLevelMesh {
        let indexCount = indices?.count ?? vertices.count
        let mesh: LowLevelMesh
        if let existing,
           existing.descriptor.vertexCapacity >= vertices.count,
           existing.descriptor.indexCapacity >= indexCount
        {
            mesh = existing
        } else {
            // A quarter more than needed, so an edit that grows the part a
            // little still lands in place next time.
            let descriptor = LowLevelMesh.Descriptor(
                vertexCapacity: max(vertices.count + vertices.count / 4, 1),
                vertexAttributes: layout.attributes,
                vertexLayouts: [.init(bufferIndex: 0, bufferStride: layout.stride)],
                indexCapacity: max(indexCount + indexCount / 4, 1)
            )
            mesh = try LowLevelMesh(descriptor: descriptor)
        }

        mesh.withUnsafeMutableBytes(bufferIndex: 0) { raw in
            vertices.withUnsafeBytes { source in raw.copyMemory(from: source) }
        }
        mesh.withUnsafeMutableIndices { raw in
            let buffer = raw.bindMemory(to: UInt32.self)
            if let indices {
                for (index, value) in indices.enumerated() { buffer[index] = value }
            } else {
                for index in 0..<indexCount { buffer[index] = UInt32(index) }
            }
        }

        var bounds = given ?? BoundingBox()
        if given == nil {
            for vertex in vertices {
                let point = vertex[keyPath: position]
                bounds.formUnion(BoundingBox(min: point, max: point))
            }
        }
        mesh.parts.replaceAll([
            LowLevelMesh.Part(indexCount: indexCount, topology: topology, bounds: bounds)
        ])
        return mesh
    }
}

/// When a canvas last drew something asked of it: a view turned, a thing
/// dragged or pointed at.
///
/// A ray-traced render sharpens with the same graphics every window's
/// canvas draws with, and a canvas's frame is wanted in a sixtieth of a
/// second where a render's pass is wanted whenever. So a render makes no
/// passes while any canvas is at work, nor for a moment after
/// (`RayTracer.accumulate`): it goes on when the hand has stopped.
enum CanvasHaste {
    private nonisolated static let last = OSAllocatedUnfairLock(initialState: -Double.infinity)
    /// How long after a canvas last drew a render leaves the graphics be:
    /// longer than the gap between two steps of a view turned slowly.
    private nonisolated static let lull = 0.3

    /// A canvas has a frame to draw. From any thread.
    nonisolated static func note() {
        let now = ProcessInfo.processInfo.systemUptime
        last.withLock { $0 = now }
    }

    /// Whether no canvas has had one for a moment.
    nonisolated static var isOver: Bool {
        ProcessInfo.processInfo.systemUptime - last.withLock { $0 } > lull
    }
}

/// How much a big model is coarsened while the view turns
/// (`Preference.motionDetail`, `CanvasScene.follow`). Medium is how it
/// always was.
enum MotionDetail: String, CaseIterable, Identifiable {
    case off, light, medium, aggressive

    static let standard = MotionDetail.medium
    /// Where it is kept: `Preference.motionDetail`.
    static let key = "motionDetail"
    var id: Self { self }

    static var now: MotionDetail {
        UserDefaults.standard.string(forKey: key).flatMap(MotionDetail.init(rawValue:)) ?? .standard
    }

    var title: String {
        switch self {
        case .off: "Off"
        case .light: "Light"
        case .medium: "Medium"
        case .aggressive: "Aggressive"
        }
    }

    /// A model of more triangles than this is coarsened; nil, never.
    var modelFrom: Int? {
        switch self {
        case .off: nil
        case .light: 1_000_000
        case .medium: 400_000
        case .aggressive: 150_000
        }
    }

    /// A part of no more triangles than this is drawn in full, always.
    var partFrom: Int {
        switch self {
        case .off, .medium: 2_000
        case .light: 5_000
        case .aggressive: 500
        }
    }

    /// A coarse mesh has about this fraction of its part's triangles, and
    /// at least `fewestKept`.
    var shareKept: Int {
        switch self {
        case .off, .medium: 8
        case .light: 4
        case .aggressive: 20
        }
    }

    var fewestKept: Int {
        switch self {
        case .off, .medium: 500
        case .light: 1_000
        case .aggressive: 200
        }
    }
}

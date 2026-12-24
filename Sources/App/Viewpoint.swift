// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

/// Where the camera is and how it projects.
///
/// Expressed in the document's own coordinates, which are Z-up: FreeCAD writes
/// geometry that way and Dimensional draws it unchanged, so the camera adopts the
/// same convention rather than rotating every model on import. That is what
/// makes Front, Top and Right mean what a machinist means by them.
struct Viewpoint: Equatable {
    /// Angle about +Z, measured from the -Y axis so that zero looks at the front.
    var azimuth: Float = ViewPreset.isometric.azimuth
    /// Angle above the XY plane. ±π/2 looks straight down or up.
    var elevation: Float = ViewPreset.isometric.elevation
    /// Roll about the viewing direction.
    var roll: Float = 0
    /// Multiple of the distance at which the model exactly fills the view, so 1
    /// is a fit and larger is further away.
    var zoom: Float = 1
    /// What the camera looks at, moved by panning.
    var target: SIMD3<Float>?
    var projection: Projection = .perspective
    /// Shaded with edges by default: surfaces alone read as a blob, because
    /// the boundaries between faces are the part's shape.
    var drawStyle: DrawStyle = .shaded
    /// Faces colored by how they are finished rather than by what they
    /// are made of, with the finishes listed beside them.
    var showsFinishes = false
    /// What Shaded and Visualized draw besides their surfaces, each kept
    /// apart: Shaded starts with its edges and Visualized without, as a
    /// thing on a bench has none drawn on it.
    var shadedLines = Lines(edges: true)
    var visualizedLines = Lines()
    /// Whether Wireframe dashes in the edges behind something, or leaves
    /// them out.
    var wireframeShowsHiddenEdges = true

    /// The lines a style of surfaces may draw over them, and with them
    /// the other thing that lies on a surface and is not it: its decals.
    struct Lines: Equatable {
        /// The solids' edges, where they are in view.
        var edges = false
        /// And where they are behind something, dashed.
        var hiddenEdges = false
        /// Sketches, which Visualized leaves out as drawings and not things.
        var sketches = false
        /// The pictures on the faces. Shaded may leave them off to show
        /// the bare part; Visualized, which is how the thing looks, has
        /// them whatever this says.
        var decals = true
    }

    /// The lines of the style in use. Wireframe is all lines and chooses
    /// only whether to show the hidden ones; X-ray has nothing to choose.
    var lines: Lines {
        get {
            switch drawStyle {
            case .wireframe: Lines(edges: true, hiddenEdges: wireframeShowsHiddenEdges, sketches: true)
            case .xray: Lines(edges: true, hiddenEdges: true, sketches: true)
            case .shaded:
                Lines(
                    edges: shadedLines.edges, hiddenEdges: shadedLines.hiddenEdges, sketches: true,
                    decals: shadedLines.decals
                )
            case .visualized: visualizedLines
            }
        }
        set {
            switch drawStyle {
            case .wireframe: wireframeShowsHiddenEdges = newValue.hiddenEdges
            case .xray: break
            case .shaded: shadedLines = newValue
            case .visualized: visualizedLines = newValue
            }
        }
    }

    enum Projection: String, CaseIterable {
        case perspective, orthographic
    }

    /// FreeCAD's own draw styles, minus the ones that need a hidden-line pass.
    enum DrawStyle: String, CaseIterable, Identifiable {
        /// Edges alone.
        case wireframe
        /// Surfaces to see through, with every edge drawn, the hidden ones
        /// included.
        case xray
        /// Lit surfaces in the document's colors, with their edges.
        case shaded
        /// As the thing would look on a bench: its materials, lit by a
        /// studio and a sun that casts shadows, standing on a floor.
        case visualized

        public var id: String { rawValue }

        var title: String {
            switch self {
            case .wireframe: "Wireframe"
            case .xray: "X-Ray"
            case .shaded: "Shaded"
            case .visualized: "Visualized"
            }
        }

        var symbol: Symbol {
            switch self {
            case .wireframe: "cube"
            case .xray: "cube.transparent"
            case .shaded: "cube.fill"
            case .visualized: "shippingbox.fill"
            }
        }

        var drawsSurfaces: Bool { self != .wireframe }
        /// Whether what it draws of edges and sketches is the user's to say.
        var choosesEdges: Bool { self == .shaded || self == .visualized }
        var choosesHiddenEdges: Bool { self != .xray }
        var choosesSketches: Bool { self == .visualized }
        var choosesDecals: Bool { self == .shaded }
    }

    /// The perspective camera's vertical field of view, in degrees.
    static let standardFieldOfView: Float = 45
    /// The field of view this view has: the standard one, except part way
    /// through a move between perspective and a parallel view, which
    /// narrows it as it backs off (or widens it as it closes in), so that
    /// what is looked at keeps its size while the perspective flattens out
    /// — a dolly zoom — and the parallel view at the end is what the last
    /// step of the move already showed (see `CameraMove`).
    var fieldOfView: Float = Viewpoint.standardFieldOfView
    /// tan of half the field of view.
    var perspectiveHalf: Float { tan(fieldOfView * .pi / 180 / 2) }

    /// Which way the camera looks and which way is up: the azimuth,
    /// elevation and roll together.
    var turntable: Turntable {
        get { Turntable(azimuth: azimuth, elevation: elevation, roll: roll) }
        set { (azimuth, elevation, roll) = (newValue.azimuth, newValue.elevation, newValue.roll) }
    }

    /// Looks straight at a sketch's plane, with the sketch's own X axis running
    /// to the right (see `Turntable.init(facing:)`).
    ///
    /// Orthographic too: a sketch is drawn in two dimensions, and perspective
    /// would keep a rectangle drawn on the plane from looking like one.
    mutating func align(to plane: SketchPlane) {
        turntable = Turntable(facing: plane)
        projection = .orthographic
    }

    /// Turns the view by `drag`, which has gone `translation` points since it
    /// began: the model follows the hand, turning about the screen's own
    /// axes like a trackball (see `Turntable.orbited(by:)`).
    ///
    /// Given the time of the report it stops on a view square to the
    /// document that it comes up to slowly (see `OrbitDrag`).
    mutating func orbit(_ drag: inout OrbitDrag, to translation: CGSize, catchingAt time: Double? = nil) {
        turntable = drag.turn(
            turntable, to: SIMD2(Float(translation.width), Float(translation.height)), catchingAt: time
        )
    }

    mutating func apply(_ preset: ViewPreset) {
        azimuth = preset.azimuth
        elevation = preset.elevation
        roll = 0
    }

    /// Turns to look from a direction, the short way round from where it is
    /// now, so going from one side of the rear to the other does not spin
    /// through the front, and a view an orbit has left upside down tips back
    /// the nearer way, over the top or under the bottom. The elevation may
    /// come out beyond ±π, which is the same view.
    mutating func look(azimuth: Float, elevation: Float) {
        self.azimuth += remainder(azimuth - self.azimuth, 2 * .pi)
        self.elevation += remainder(elevation - self.elevation, 2 * .pi)
        roll = 0
    }

    /// Frames `bounds`, which is what Fit All and Fit Selection both do.
    mutating func fit(_ bounds: DimensionalBounds) {
        target = bounds.center
        zoom = 1
        fitRadius = max(bounds.radius, .leastNormalMagnitude)
    }

    /// Frames `points` as seen from where the view looks now, without
    /// turning it: they fill `room`, a rectangle of a canvas of `canvas`
    /// size in its own coordinates, as far as they can without leaving it.
    /// What Fit does in a sketch, where the room is what the rails and the
    /// hint leave of the canvas. Exact for a parallel view, and for a
    /// perspective one at the depth of the points' middle.
    mutating func frame(_ points: [SIMD3<Float>], in room: CGRect, of canvas: CGSize, model: DimensionalModel) {
        guard !points.isEmpty, room.width > 1, room.height > 1, canvas.height > 1 else { return }
        let (eye, up) = camera(in: model)
        let forward = simd_normalize(lookAt(in: model) - eye)
        let right = simd_normalize(simd_cross(forward, up))
        let screenUp = simd_cross(right, forward)
        var low = SIMD2<Float>(repeating: .greatestFiniteMagnitude), high = -low
        var depth: Float = 0
        for point in points {
            let across = SIMD2(simd_dot(point, right), simd_dot(point, screenUp))
            low = simd_min(low, across)
            high = simd_max(high, across)
            depth += simd_dot(point, forward)
        }
        depth /= Float(points.count)
        // Points on screen to the model's units, as large as fits both ways.
        let span = simd_max(high - low, SIMD2(repeating: 1e-6))
        let scale = min(Float(room.width) / span.x, Float(room.height) / span.y)
        let halfHeight = Float(canvas.height) / 2 / scale
        // The radius that shows that half height at zoom 1 (see
        // `visibleHalfHeight` and `radius(in:)`).
        let reach = projection == .orthographic ? halfHeight : halfHeight * cos(fieldOfView * .pi / 180 / 2)
        zoom = 1
        fitRadius = max(reach * min(1, max(aspect, 0.1)), .leastNormalMagnitude)
        // The middle of the points at the middle of the room, which is off
        // the canvas's own middle by as much as the rails are uneven.
        let middle = (low + high) / 2
        let shift = SIMD2(Float(room.midX - canvas.width / 2), Float(room.midY - canvas.height / 2)) / scale
        target = right * (middle.x - shift.x) + screenUp * (middle.y + shift.y) + forward * depth
    }

    /// Radius the zoom is relative to. Set by a fit; the model's own radius
    /// until then.
    var fitRadius: Float?

    func radius(in model: DimensionalModel) -> Float {
        (fitRadius ?? max(model.bounds.radius, .leastNormalMagnitude)) / min(1, max(aspect, 0.1))
    }

    /// The canvas's width over its height, as the canvas last reported it.
    ///
    /// A fit makes the model's sphere fill the view's height. In a canvas
    /// narrower than it is tall — an iPad in portrait, between the tree and
    /// the inspector — that leaves the sides of a long part off screen, so
    /// there the radius grows by the shortfall and the sphere fills the width
    /// instead. A canvas wider than tall, as a Mac window and a landscape iPad
    /// are, is framed exactly as before.
    var aspect: Float = 1

    func lookAt(in model: DimensionalModel) -> SIMD3<Float> {
        target ?? model.bounds.center
    }

    /// Distance at which a sphere of `radius` exactly fills the field of view.
    func distance(forRadius radius: Float) -> Float {
        radius / sin(fieldOfView * .pi / 180 / 2) * zoom
    }

    /// Half the height the view shows across the plane through what it
    /// looks at, facing the camera: what the grid's spacing follows, the
    /// same in perspective and parallel, and what a move between them
    /// keeps going smoothly.
    func visibleHalfHeight(in model: DimensionalModel) -> Float {
        let reach = radius(in: model) * zoom
        return projection == .orthographic ? reach : reach / cos(fieldOfView * .pi / 180 / 2)
    }

    /// Where the camera sits, and which way is up on screen (see
    /// `Turntable.up`).
    func camera(in model: DimensionalModel) -> (eye: SIMD3<Float>, up: SIMD3<Float>) {
        let radius = radius(in: model)
        let target = lookAt(in: model)
        var distance = distance(forRadius: radius)
        if projection == .orthographic, !model.bounds.isEmpty {
            // How far off a parallel view stands changes nothing it shows, so
            // it stands clear of the whole model however far it is zoomed
            // in: within it, the near side would be cut away and a pick
            // would start inside the solid.
            let clear = simd_length(target - model.bounds.center) + model.bounds.radius * 1.5
            distance = max(distance, clear)
        }
        return (target + direction * distance, turntable.up)
    }

    /// The ray through a point on screen, for picking.
    ///
    /// `point` is in the view's own coordinates, origin top-left, which is what
    /// a tap gesture reports; `size` is the view's size.
    func ray(through point: CGPoint, in size: CGSize, model: DimensionalModel) -> DimensionalRay {
        let radius = radius(in: model)
        let (eye, up) = camera(in: model)
        let target = lookAt(in: model)
        let forward = simd_normalize(target - eye)
        let right = simd_normalize(simd_cross(forward, up))
        let screenUp = simd_cross(right, forward)

        // Normalized device coordinates, with Y flipped: screen Y grows
        // downward and the camera's up vector does not.
        let ndcX = Float(point.x / size.width) * 2 - 1
        let ndcY = 1 - Float(point.y / size.height) * 2
        let aspect = Float(size.width / max(size.height, 1))

        switch projection {
        case .perspective:
            let half = perspectiveHalf
            let direction = forward + right * (ndcX * half * aspect) + screenUp * (ndcY * half)
            return DimensionalRay(origin: eye, direction: direction)
        case .orthographic:
            // Scale matches the camera component: a sphere of `radius` fills the
            // vertical extent at zoom 1.
            let halfHeight = radius * zoom
            let origin = eye
                + right * (ndcX * halfHeight * aspect)
                + screenUp * (ndcY * halfHeight)
            return DimensionalRay(origin: origin, direction: forward)
        }
    }

    /// Where a point in the model lands on screen — the inverse of `ray`, in
    /// the same coordinates, so that whatever is drawn over the canvas at the
    /// projected point is exactly what a click there would hit.
    ///
    /// Nil for a point behind a perspective camera, which has no place on
    /// screen.
    func project(_ point: SIMD3<Float>, in size: CGSize, model: DimensionalModel) -> CGPoint? {
        screenProjection(in: size, model: model).project(point).map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
    }

    /// `project`, with the camera worked out once — for projecting many points
    /// against one view, as picking an edge does on every pointer move.
    func screenProjection(in size: CGSize, model: DimensionalModel) -> ScreenProjection {
        let (eye, up) = camera(in: model)
        let forward = simd_normalize(lookAt(in: model) - eye)
        let right = simd_normalize(simd_cross(forward, up))
        return ScreenProjection(
            eye: eye, forward: forward, right: right, up: simd_cross(right, forward),
            size: SIMD2(Float(size.width), Float(size.height)),
            aspect: Float(size.width / max(size.height, 1)),
            orthographicHalfHeight: projection == .orthographic ? radius(in: model) * zoom : nil,
            perspectiveHalf: perspectiveHalf
        )
    }

    /// The model-space offset from the target to what lies under `point` on
    /// the plane through the target facing the camera.
    ///
    /// Zooming scales exactly that offset — the plane's visible extent grows
    /// and shrinks with the zoom — so moving the target by the offset times
    /// one minus the zoom's ratio keeps the point under the pointer still.
    func offsetOnTargetPlane(at point: CGPoint, in size: CGSize, model: DimensionalModel) -> SIMD3<Float> {
        let view = screenProjection(in: size, model: model)
        let ndcX = Float(point.x / size.width) * 2 - 1
        let ndcY = 1 - Float(point.y / size.height) * 2
        let halfHeight = view.orthographicHalfHeight
            ?? view.perspectiveHalf * distance(forRadius: radius(in: model))
        return view.right * (ndcX * halfHeight * view.aspect) + view.up * (ndcY * halfHeight)
    }

    /// Where the model is seen from, for what is drawn differently from
    /// each place: the outlines of curved faces.
    func sight(in model: DimensionalModel) -> Sight {
        Sight(position: camera(in: model).eye, toward: direction, isParallel: projection == .orthographic)
    }

    /// Unit vector from the target toward the camera.
    var direction: SIMD3<Float> { turntable.direction }

    /// How far about Z the Visualized style's lighting is turned for this
    /// view: none, unless it is to stay where the eye is
    /// (`CanvasLighting.turn`).
    func lightingTurn(turnsModel: Bool = CanvasLighting.turnsModel) -> Float {
        CanvasLighting.turn(azimuth: azimuth, turnsModel: turnsModel)
    }
}

/// One camera's mapping from the model to the screen, in the view's own
/// coordinates, origin top-left.
struct ScreenProjection {
    var eye: SIMD3<Float>
    var forward: SIMD3<Float>
    var right: SIMD3<Float>
    var up: SIMD3<Float>
    var size: SIMD2<Float>
    var aspect: Float
    /// Half the visible height for an orthographic camera; nil for
    /// perspective.
    var orthographicHalfHeight: Float?
    /// tan(field of view / 2), for perspective.
    var perspectiveHalf: Float

    /// The camera's line of sight through a model point: from the eye for
    /// perspective, straight ahead from the eye's plane for orthographic.
    func ray(toward point: SIMD3<Float>) -> DimensionalRay {
        if orthographicHalfHeight != nil {
            return DimensionalRay(origin: point - forward * simd_dot(point - eye, forward), direction: forward)
        }
        return DimensionalRay(origin: eye, direction: point - eye)
    }

    /// Nil for a point behind a perspective camera.
    func project(_ point: SIMD3<Float>) -> SIMD2<Float>? {
        let offset = point - eye
        let ndcX: Float
        let ndcY: Float
        if let halfHeight = orthographicHalfHeight {
            ndcX = simd_dot(offset, right) / (halfHeight * aspect)
            ndcY = simd_dot(offset, up) / halfHeight
        } else {
            let depth = simd_dot(offset, forward)
            guard depth > 1e-6 else { return nil }
            ndcX = simd_dot(offset, right) / (depth * perspectiveHalf * aspect)
            ndcY = simd_dot(offset, up) / (depth * perspectiveHalf)
        }
        return SIMD2((ndcX + 1) / 2 * size.x, (1 - ndcY) / 2 * size.y)
    }
}

/// The standard views, with FreeCAD's own angles and key equivalents.
///
/// The axonometric three are derived from the quaternions in `Gui/Camera.cpp`:
/// isometric is the textbook 45°/35.264°, trimetric an exact 30°/35°, and
/// dimetric the pair FreeCAD chose to match other CAD applications.
enum ViewPreset: String, CaseIterable, Identifiable {
    case front, top, right, rear, bottom, left
    case isometric, dimetric, trimetric

    var id: String { rawValue }

    var azimuth: Float {
        switch self {
        case .front, .rear, .top, .bottom: self == .rear ? .pi : 0
        case .right: .pi / 2
        case .left: -.pi / 2
        case .isometric: 0.785398
        case .dimetric: 0.361367
        case .trimetric: 0.523599
        }
    }

    var elevation: Float {
        switch self {
        case .front, .rear, .right, .left: 0
        case .top: .pi / 2
        case .bottom: -.pi / 2
        case .isometric: 0.615480
        case .dimetric: 0.339836
        case .trimetric: 0.610865
        }
    }

    var title: String { rawValue.capitalized }

    /// FreeCAD's bindings, kept so the muscle memory carries over.
    var shortcut: KeyEquivalent? {
        switch self {
        case .front: "1"
        case .top: "2"
        case .right: "3"
        case .rear: "4"
        case .bottom: "5"
        case .left: "6"
        case .isometric: "0"
        case .dimetric: "7"
        case .trimetric: "8"
        }
    }

    var symbol: Symbol {
        switch self {
        case .front: "square"
        case .top: "square.on.square"
        case .right: "square.righthalf.filled"
        case .rear: "square.dashed"
        case .bottom: "square.on.square.dashed"
        case .left: "square.lefthalf.filled"
        case .isometric, .dimetric, .trimetric: "cube"
        }
    }
}

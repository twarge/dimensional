// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import RealityKit

/// The camera a scene is seen through, placed the same way wherever the
/// scene is drawn: the canvas in a window, a picture made offscreen, the
/// Finder's preview of a document.
extension CanvasScene {
    static let surfaceName = "surface"
    static let edgeName = "edges"
    /// A wire's own lines, as distinct from a solid's edges: they are the whole
    /// of the object, so every draw style shows them.
    static let wireName = "wire"

    /// Points the camera at the model, framed to its bounds so any document — a
    /// 10 mm bracket or a 2 m assembly — opens fully in view.
    ///
    /// `look(at:from:upVector:)` rather than a rotation built from the viewing
    /// direction alone: that leaves the roll arbitrary, so the horizon tilted by
    /// whatever the shortest arc happened to be.
    @MainActor
    static func applyCamera(to camera: Entity, viewpoint: Viewpoint, model: DimensionalModel) {
        let radius = viewpoint.radius(in: model)
        let (viewEye, up) = viewpoint.camera(in: model)
        var eye = viewEye
        let target = viewpoint.lookAt(in: model)
        let isStudioLit = viewpoint.drawStyle == .visualized && !model.bounds.isEmpty

        // Clipping planes follow the model's size: fixed ones cannot serve both
        // a bracket measured in millimeters and an assembly measured in meters.
        // How far off the eye stands, which a parallel view keeps clear of
        // the model (`Viewpoint.camera`).
        let distance = simd_length(eye - target)
        let far = Self.far(
            eye: eye, target: target, distance: distance, radius: radius, bounds: model.bounds,
            span: viewpoint.visibleHalfHeight(in: model)
        )
        switch viewpoint.projection {
        case .perspective:
            camera.components.remove(OrthographicCameraComponent.self)
            camera.components.set(
                PerspectiveCameraComponent(
                    near: max(distance * 0.001, radius * 1e-4),
                    far: far,
                    fieldOfViewInDegrees: viewpoint.fieldOfView
                )
            )
        case .orthographic:
            camera.components.remove(PerspectiveCameraComponent.self)
            var orthographic = OrthographicCameraComponent()
            // Scale is half the vertical extent in world units — measured on
            // the iPad simulator, where twice this drew the model at half the
            // size of the sketch laid over it; a sphere of `radius` fills the
            // height at zoom 1.
            orthographic.scale = radius * viewpoint.zoom
            orthographic.near = max(distance * 0.001, radius * 1e-4)
            orthographic.far = far
            if isStudioLit {
                // Where the eye stands along its line changes nothing an
                // orthographic view draws but the sun's shadows.
                let stand = CanvasScene.shadowedParallelCamera(
                    eye: eye, target: target, up: up, bounds: model.bounds,
                    halfHeight: orthographic.scale, aspect: viewpoint.aspect
                )
                eye = stand.eye
                orthographic.near = stand.near
                orthographic.far = stand.far
            }
            camera.components.set(orthographic)
        }

        camera.look(at: target, from: eye, upVector: up, relativeTo: nil)
        CanvasScene.attachLights(to: camera, isStudioLit: isStudioLit)
    }

    /// How far back the far plane stands: behind the whole model and as
    /// far as the floor under it is drawn, its grid in the plain styles
    /// running out `PlaneGrid.reach` of what the view shows, up to 20 of
    /// the model's radii, and the visualized floor fading by 4.5. Ten of
    /// the view's radii behind what it looks at, as it was, cut that grid
    /// off straight across, the sooner where the view was fitted to
    /// something smaller than the model or looks away from its middle.
    static func far(
        eye: SIMD3<Float>, target: SIMD3<Float>, distance: Float, radius: Float, bounds: DimensionalBounds,
        span: Float
    ) -> Float {
        var far = distance + radius * 10
        guard !bounds.isEmpty, distance > 0 else { return far }
        let forward = (target - eye) / distance
        let modelRadius = max(bounds.radius, 1e-3)
        far = max(far, simd_dot(bounds.center - eye, forward) + modelRadius * 1.05)
        let reach = max(
            min(PlaneGrid.reach(forSpan: span), modelRadius * CanvasGrid.side / 2), modelRadius * CanvasGrid.ends
        )
        let middle = SIMD3(bounds.center.x, bounds.center.y, CanvasScene.floorHeight(bounds))
        let across = simd_length(SIMD2(forward.x, forward.y))
        return max(far, simd_dot(middle - eye, forward) + reach * across + modelRadius * 0.05)
    }
}

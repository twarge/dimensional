// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import QuartzCore
import simd
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The camera on its way from one view to another: which way it looks, what
/// it looks at, how much it shows, and how it projects, each worked out for
/// any point of the way so that every frame of the move is one smooth step
/// on from the last.
///
/// - Which way it looks turns about one axis at a steady rate, the short way
///   round (`Turntable.interpolated(to:fraction:)`).
/// - How much it shows — half the height of what it shows at what it looks
///   at — changes by the same ratio at each step, so a big change of size
///   does not rush at one end.
/// - Between perspective and a parallel view it does a dolly zoom: the field
///   of view narrows as the camera backs off, keeping what is looked at the
///   same size while the perspective flattens out, until the camera is so
///   far off and the field so narrow that the parallel view at the end is
///   what the step before it showed. Changing the projection at the end
///   instead made the picture jump at the last frame: the near side of the
///   model shrank and the far side grew, by a dozen points.
struct CameraMove {
    let from: Viewpoint
    let goal: Viewpoint
    private let fromTarget: SIMD3<Float>
    private let toTarget: SIMD3<Float>
    private let fromHalfHeight: Float
    private let toHalfHeight: Float
    /// tan of half the field of view at each end; nothing for a parallel
    /// view, which is a perspective one infinitely far off.
    private let fromSpread: Float
    private let toSpread: Float
    private let model: DimensionalModel

    /// Narrower than this the camera is taken to be parallel: a twentieth
    /// of a degree, where a point a model's radius nearer the eye than
    /// what is looked at is drawn a two-thousandth bigger, a fraction of a
    /// point on any screen.
    static let parallelSpread: Float = tan(0.05 * .pi / 180 / 2)

    init(from: Viewpoint, to goal: Viewpoint, model: DimensionalModel) {
        self.from = from
        self.goal = goal
        self.model = model
        fromTarget = from.lookAt(in: model)
        toTarget = goal.lookAt(in: model)
        fromHalfHeight = max(from.visibleHalfHeight(in: model), .leastNormalMagnitude)
        toHalfHeight = max(goal.visibleHalfHeight(in: model), .leastNormalMagnitude)
        fromSpread = from.projection == .orthographic ? 0 : from.perspectiveHalf
        toSpread = goal.projection == .orthographic ? 0 : goal.perspectiveHalf
    }

    /// The view `fraction` of the way, from 0 to 1, along the move: the
    /// fraction of the distance, not of the time, which `eased` turns the
    /// one into the other.
    func viewpoint(at fraction: Float) -> Viewpoint {
        if fraction >= 1 { return goal }
        var view = from
        view.turntable = from.turntable.interpolated(to: goal.turntable, fraction: fraction)
        view.target = fromTarget + (toTarget - fromTarget) * fraction
        // How much is shown is reckoned from the goal's frame from the
        // start, so that its zoom alone carries the change of size.
        view.fitRadius = goal.fitRadius ?? max(model.bounds.radius, .leastNormalMagnitude)
        let halfHeight = fromHalfHeight * pow(toHalfHeight / fromHalfHeight, fraction)
        let spread = fromSpread + (toSpread - fromSpread) * fraction
        let radius = view.radius(in: model)
        if spread < Self.parallelSpread {
            view.projection = .orthographic
            view.fieldOfView = Viewpoint.standardFieldOfView
            view.zoom = halfHeight / radius
        } else {
            view.projection = .perspective
            let half = atan(spread)
            view.fieldOfView = 2 * half * 180 / .pi
            view.zoom = halfHeight * cos(half) / radius
        }
        return view
    }

    /// The fraction of the way along at `t`, the fraction of the time.
    static func eased(_ t: Float) -> Float { Easing.smootherstep(t) }
}

/// Calls back once a frame, in step with the display, until told to stop:
/// what a camera move takes its steps from. A timer that slept a fixed
/// time took them every 8 to 11 ms, which against a display drawing every
/// 8.3 or 16.7 ms put two steps in some frames and none in others — a move
/// that stuttered however smooth its curve. Each call is given when the
/// frame it makes will be shown, so a step is placed where it will be seen
/// rather than when it happened to be worked out.
@MainActor
final class FrameClock: NSObject {
    private var link: CADisplayLink?
    private var fallback: Task<Void, Never>?
    private var tick: ((CFTimeInterval) -> Bool)?

    /// `tick` is given the time, on `CACurrentMediaTime`'s clock, that the
    /// frame will be shown at, and returns false when it is done.
    func start(_ tick: @escaping (CFTimeInterval) -> Bool) {
        stop()
        self.tick = tick
        #if os(macOS)
        // A display that is asleep draws no frames and its link never
        // calls: a move begun then would stand where it started until the
        // display woke. It has no frames to keep step with either.
        let screen = NSScreen.main
        let display = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        let link = CGDisplayIsAsleep(display ?? CGMainDisplayID()) != 0
            ? nil : screen?.displayLink(target: self, selector: #selector(step(_:)))
        #else
        let link: CADisplayLink? = CADisplayLink(target: self, selector: #selector(step(_:)))
        #endif
        if let link {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            self.link = link
            return
        }
        // No display to keep step with: a window off screen, none, or one
        // that is asleep.
        fallback = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let tick = self.tick else { return }
                if !tick(CACurrentMediaTime()) { return self.stop() }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    func stop() {
        link?.invalidate()
        link = nil
        fallback?.cancel()
        fallback = nil
        tick = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let tick else { return stop() }
        if !tick(link.targetTimestamp) { stop() }
    }
}

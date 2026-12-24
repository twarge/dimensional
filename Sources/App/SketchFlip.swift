// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import QuartzCore
import simd
import SwiftUI

// Flip Sides: a sketch put on the other side of what it lies on, its face,
// its datum plane, or its own plane turned over (see SketchPlane.swift in
// the core, and FreeCAD's MapReversed, which it is). The switch is in the
// sketch's inspector, under Plane, open or not.
//
// The document changes once, as one step, when the switch is flipped. The
// canvas then turns the sketch over where it stood, like a page, over the
// side it faced, rather than have it jump: each frame the parts it is drawn
// as are drawn turned as far as the turn has got, from wherever the build
// shown has them, and an open one's overlay is drawn on the plane as it
// turns. An open sketch looked at square on is come round to from its new
// side in the same time. With Reduce Motion on it is simply there, and the
// view is put square to it at once. What is built from the sketch, a pad,
// is built again from it as it now is, and goes the other way.

/// A sketch turning over on the canvas: where it stood, and the turn that
/// takes it from there to where it goes, in the document's coordinates.
struct SketchTurn {
    var id: UUID
    var from: Placement
    /// The turn, in the sketch's own coordinates as they stood: about
    /// `axis` through `angle` degrees, with its origin moved by `shift`.
    var axis: SIMD3<Double>
    var angle: Double
    var shift: SIMD3<Double>
    var began: CFTimeInterval
    var duration: Double
    /// Where it was last drawn, for a turn that takes over from this one.
    var shown: Placement

    init(id: UUID, from: Placement, to: Placement, began: CFTimeInterval, duration: Double) {
        self.id = id
        self.from = from
        self.began = began
        self.duration = duration
        shown = from
        let relative = from.inverse.then(to)
        // The shorter way round, which for a flip is half a turn either way.
        var turn = simd_normalize(relative.rotation)
        if turn.real < 0 { turn = simd_quatd(real: -turn.real, imag: -turn.imag) }
        let length = simd_length(turn.imag)
        axis = length > 1e-12 ? turn.imag / length : SIMD3(0, 0, 1)
        angle = length > 1e-12 ? 2 * atan2(length, turn.real) * 180 / .pi : 0
        // Half a turn goes over the side it faced, as a page turns, and
        // not down through what it lies on: its X sets off along its normal.
        if abs(angle - 180) < 1e-6, simd_dot(simd_cross(axis, SIMD3(1, 0, 0)), SIMD3(0, 0, 1)) < 0 {
            axis = -axis
        }
        shift = relative.position
    }

    /// Where it stands `fraction` of the way through the turn.
    func plane(at fraction: Double) -> Placement {
        from.then(Placement(position: shift * fraction, axis: axis, angle: angle * fraction))
    }
}

extension Placement {
    /// The sketch plane it is, for drawing on.
    var drawnPlane: SketchPlane {
        SketchPlane(origin: SIMD3<Float>(position), xAxis: SIMD3<Float>(xAxis), yAxis: SIMD3<Float>(yAxis))
    }
}

extension DocumentSession {
    /// Puts the sketch `id` on the other side of what it lies on, or turns
    /// its own plane over, as one step, and turns it over on the canvas.
    func flipSketch(_ id: UUID) {
        let contents = current
        guard let feature = contents.feature(id), case var .sketch(sketch) = feature.kind else { return }
        let open = editing?.featureID == id
        // An open one as the editor last left it, a moment ahead of the document.
        if open, let working { sketch = working }
        var flipped = sketch
        flipped.flipSides()
        if open {
            changeSketch("Flip Sides") { $0.flipSides() }
        } else {
            commit?("Flip Sides") { contents in
                guard let index = contents.features.firstIndex(where: { $0.id == id }),
                      case var .sketch(sketch) = contents.features[index].kind else { return }
                sketch.flipSides()
                contents.features[index].kind = .sketch(sketch)
            }
        }
        turnOver(id, from: sketch, to: flipped)
    }

    /// Turns the sketch `id` over on the canvas from where it stood as
    /// `sketch` to where it stands as `flipped`, the same on the other side,
    /// and an open one looked at square on has the view come round to it:
    /// for Flip Sides, and for an undo or a redo of it while it is open.
    func turnOver(_ id: UUID, from sketch: Feature.Sketch, to flipped: Feature.Sketch) {
        let open = editing?.featureID == id
        // Where it stands now, and where it goes: on a face or a datum the
        // frame that gives it, with its place there turned over.
        func within(_ sketch: Feature.Sketch) -> Placement {
            sketch.attachment?.within ?? sketch.datum?.within ?? sketch.plane
        }
        let frame = current.frame(of: id)
        let was = plane(of: sketch, id: id)
        let base = was.then(within(sketch).inverse)
        let from = frame.then(was)
        let to = frame.then(base.then(within(flipped)))

        // An open one is drawn on where it goes; on a face or a datum the
        // build says so too once it is in (`followSketchPlane`).
        let goes = to.drawnPlane
        let squareOn: Bool
        if open, let plane = editing?.plane {
            squareOn = simd_dot((viewGoal ?? viewpoint).direction, plane.normal) > 0.999
            if flipped.attachment == nil, flipped.datum == nil { editing?.plane = goes }
        } else {
            squareOn = false
        }
        // Looked at square on, the view comes round to it from its new side,
        // and goes with it: what is drawn is where it was on the screen.
        if squareOn {
            var goal = viewGoal ?? viewpoint
            goal.align(to: goes)
            if let target = goal.target {
                goal.target = SIMD3<Float>(to.then(from.inverse).place(SIMD3<Double>(target)))
            }
            glide(to: goal, duration: Self.sketchGlideDuration)
        }

        // A turn under way is taken over from where it had got to.
        let start = sketchTurn.flatMap { $0.id == id ? $0.shown : nil } ?? from
        guard !Motion.isReduced else {
            sketchTurning.stop()
            return endSketchTurn()
        }
        sketchTurn = SketchTurn(
            id: id, from: start, to: to, began: CACurrentMediaTime(), duration: Self.sketchGlideDuration
        )
        stepSketchTurn(at: 0)
        sketchTurning.start { [weak self] shown in
            guard let self, let turn = self.sketchTurn else { return false }
            let t = min(1, max(0, (shown - turn.began) / turn.duration))
            if t >= 1 {
                self.endSketchTurn()
                return false
            }
            self.stepSketchTurn(at: Double(CameraMove.eased(Float(t))))
            return true
        }
    }

    /// Draws the sketch turning `fraction` of the way over: each part it is
    /// drawn as moved from where the build shown has it to where the turn
    /// has got, and an open one's overlay on the plane as it turns.
    private func stepSketchTurn(at fraction: Double) {
        guard var turn = sketchTurn else { return }
        let now = turn.plane(at: fraction)
        turn.shown = now
        sketchTurn = turn
        let frame = current.frame(of: turn.id)
        // Where it was until the build with it turned over is in, then
        // where it goes.
        if let built = state(of: turn.id)?.plane {
            let moved = now.then(frame.then(built).inverse).matrix
            turnedParts = Dictionary(evaluation.partIDs(of: turn.id).map { ($0, moved) }, uniquingKeysWith: { a, _ in a })
        }
        turningSketchPlane = editing?.featureID == turn.id ? now.drawnPlane : nil
    }

    private func endSketchTurn() {
        sketchTurn = nil
        if !turnedParts.isEmpty { turnedParts = [:] }
        if turningSketchPlane != nil { turningSketchPlane = nil }
    }

    /// The sketch being edited as it is drawn: on the plane it is turning
    /// over on, while it turns.
    func turning(_ editing: SketchSession) -> SketchSession {
        guard let plane = turningSketchPlane, sketchTurn?.id == editing.featureID else { return editing }
        var turned = editing
        turned.plane = plane
        return turned
    }
}

extension FeatureInspector {
    /// The sketch's Flip Sides switch, under Plane: on when it is on the
    /// other side of what it lies on.
    func flipSidesToggle(_ sketch: Feature.Sketch, _ id: UUID) -> some View {
        Toggle("Flip Sides", isOn: Binding(
            get: { sketch.isFlipped },
            set: { flipped in if flipped != sketch.isFlipped { session.flipSketch(id) } }
        ))
        .help(sketch.attachment != nil || sketch.datum != nil
            ? "Puts the sketch on the other side of what it lies on, turned over about its Y, as FreeCAD's Flip Sides does: what is built from it goes the other way"
            : "Turns the sketch's plane over about its Y, through its origin: what is built from it goes the other way")
    }
}

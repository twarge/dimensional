// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// Which way the canvas's camera looks and which way is up on screen: the
/// document stood on a turntable that turns about its Z axis, tipped towards
/// or away from the eye, and the whole picture rolled about the line of sight.
/// Any way of looking can be written so; an orbit turns it as a trackball
/// does (`orbited(by:)`).
///
/// The canvas, the Finder's preview and the view cube all go by this. It
/// lives here rather than beside them so that what a drag does on screen can
/// be tested.
public struct Turntable: Equatable, Sendable {
    /// Angle about +Z, measured from the -Y axis so that zero looks at the front.
    public var azimuth: Float
    /// Angle above the XY plane. ±π/2 looks straight down or up; past that
    /// the eye has gone over the top or under the bottom and the model is
    /// seen upside down, as an orbit can take it. An orbit keeps it within
    /// ±π.
    public var elevation: Float
    /// The picture's turn about the line of sight, counterclockwise on screen:
    /// two fingers twisted on a trackpad, or what squares a sketch's X with
    /// the screen.
    public var roll: Float

    public init(azimuth: Float = 0, elevation: Float = 0, roll: Float = 0) {
        self.azimuth = azimuth
        self.elevation = elevation
        self.roll = roll
    }

    /// How far a drag turns the view, in radians for each point.
    public static let radiansPerPoint: Float = 0.01

    /// Unit vector from what is looked at towards the eye.
    public var direction: SIMD3<Float> {
        SIMD3(
            cos(elevation) * sin(azimuth),
            -cos(elevation) * cos(azimuth),
            sin(elevation)
        )
    }

    /// Which way is up on screen before the roll: the way the eye moves as
    /// the view tips up, which is +Z as the eye sees it while the model is
    /// upright and -Z once the eye has gone over the top or under the
    /// bottom.
    ///
    /// Up turns with the eye rather than being fixed at +Z, so it is never
    /// along the line of sight and the picture never turns over: looking
    /// straight down it is away from the side the eye is on, so the front
    /// of a Top view is at the bottom of the screen, as on a plan; looking
    /// straight up it is towards that side, so the front of a Bottom view is
    /// at the top, as a bottom view is drawn below a front one. A drag that
    /// tips the view goes on smoothly through either and out the other side,
    /// as other CAD apps' orbits do.
    public var levelUp: SIMD3<Float> {
        SIMD3(-sin(elevation) * sin(azimuth), sin(elevation) * cos(azimuth), cos(elevation))
    }

    /// Whether the eye has gone over the top or under the bottom, so that
    /// the model's Z points down the screen. Not quite at straight down or
    /// up, where the two are the same picture.
    public var isUpsideDown: Bool { cos(elevation) < -2e-3 }

    /// Which way is up on screen.
    public var up: SIMD3<Float> {
        roll == 0 ? levelUp : simd_quatf(angle: roll, axis: -direction).act(levelUp)
    }

    /// The screen's axes in the document: to the right, up, and out of the
    /// screen towards the eye.
    public var screenAxes: (right: SIMD3<Float>, up: SIMD3<Float>, toward: SIMD3<Float>) {
        let forward = -direction
        let right = simd_normalize(simd_cross(forward, up))
        return (right, simd_cross(right, forward), direction)
    }

    /// Turned by a drag of `translation` points, measured on screen with y
    /// down, from here, the way a trackball turns.
    ///
    /// The model follows the hand, turning about the screen's own axes,
    /// which go round with the camera: a drag right turns it about the
    /// screen's up, a drag down about the screen's right, and a drag on the
    /// slant about the axis square across it. It is the same whichever way
    /// the view is turned, tipped, rolled or upside down, and nothing stops
    /// it: up and down go on over the top and under the bottom, and left and
    /// right go on round whatever is at the top of the screen, even looking
    /// straight down, where a turntable would only spin the model in place.
    ///
    /// Nothing keeps the document's Z upright either, so a drag round in a
    /// circle leaves the horizon tilted; the view cube and the standard
    /// views put it straight.
    public func orbited(by translation: SIMD2<Float>) -> Turntable {
        let angle = simd_length(translation) * Self.radiansPerPoint
        guard angle > 0 else { return self }
        let (right, up, toward) = screenAxes
        // Turning the model by the right-hand rule about this axis takes its
        // front the way the hand went; the eye goes round the other way.
        let axis = simd_normalize(up * translation.x + right * translation.y)
        let turn = simd_quatf(angle: -angle, axis: axis)
        return Turntable(toward: turn.act(toward), up: turn.act(up), near: self)
    }

    /// The view that looks from `toward` with `up` up the screen.
    ///
    /// Every view can be written two ways — from one side upright, or from
    /// the opposite azimuth over the top and upside down, rolled half a turn
    /// — so this takes the one nearer `near`, and an orbit's angles change a
    /// little at each step rather than jumping as the eye passes over the
    /// top. Looking straight down or up the azimuth says nothing, so it is
    /// left as `near` had it and the roll does the work.
    public init(toward: SIMD3<Float>, up: SIMD3<Float>, near: Turntable) {
        let toward = simd_normalize(toward)
        let flat = simd_length(SIMD2(toward.x, toward.y))
        let azimuth = flat > 1e-6 ? atan2(toward.x, -toward.y) : near.azimuth
        let elevation = atan2(toward.z, flat)
        func distance(_ a: Float, _ e: Float) -> Float {
            abs(remainder(a - near.azimuth, 2 * .pi)) + abs(remainder(e - near.elevation, 2 * .pi))
        }
        let (a, e) = distance(azimuth, elevation) <= distance(azimuth + .pi, .pi - elevation)
            ? (azimuth, elevation) : (azimuth + .pi, .pi - elevation)
        self.init(
            azimuth: near.azimuth + remainder(a - near.azimuth, 2 * .pi),
            elevation: remainder(e, 2 * .pi)
        )
        let level = levelUp
        let up = simd_normalize(up - toward * simd_dot(up, toward))
        roll = atan2(simd_dot(simd_cross(level, up), -toward), simd_dot(level, up))
    }

    /// Looking straight at a sketch's plane, with the sketch's own X axis
    /// running to the right.
    ///
    /// Both halves matter. The normal fixes where the eye is, but not how
    /// the plane is turned in front of it — and a sketch whose X does not
    /// point right is one where the coordinates you type do not match what
    /// you see. So the roll is set from the plane's X axis afterwards.
    public init(facing plane: SketchPlane) {
        let normal = plane.normal
        self.init(
            // Looking straight down or up leaves the azimuth undetermined, so
            // it contributes nothing and the roll does all the work.
            azimuth: abs(normal.z) < 0.9999 ? atan2(normal.x, -normal.y) : 0,
            elevation: asin(max(-1, min(1, normal.z)))
        )
        // Where the sketch's X lands on screen unrolled, and how far that is
        // from level.
        let (right, _, toward) = screenAxes
        let x = plane.xAxis
        roll = atan2(simd_dot(simd_cross(right, x), -toward), simd_dot(right, x))
    }
}

extension Turntable {
    /// Which way the camera faces, as one turn: the screen's right, up and
    /// out of the screen are where this takes X, Y and Z.
    public var orientation: simd_quatf {
        let (right, up, toward) = screenAxes
        return simd_normalize(simd_quatf(simd_float3x3(columns: (right, up, toward))))
    }

    /// The view part of the way from here to `goal`, `fraction` from 0 to
    /// 1, the short way round.
    ///
    /// Between two views that both stand upright, well off straight down
    /// or up, the angles are stepped together: the model turns on its
    /// turntable and tips, and the horizon stays level all the way, as a
    /// turn between Front and Isometric should. Where either end looks
    /// down or up from near the pole, or has gone over the top, the azimuth
    /// there says little and stepping it spins the picture in place before
    /// it tips, so the camera's orientation is slerped instead: the whole
    /// picture turns about one fixed axis at a steady rate. The angles
    /// written back follow on from where it set out (see
    /// `init(toward:up:near:)`).
    public func interpolated(to goal: Turntable, fraction: Float) -> Turntable {
        if fraction <= 0 { return self }
        if fraction >= 1 { return goal }
        if isUpright, goal.isUpright {
            return Turntable(
                azimuth: azimuth + remainder(goal.azimuth - azimuth, 2 * .pi) * fraction,
                elevation: elevation + remainder(goal.elevation - elevation, 2 * .pi) * fraction,
                roll: roll + remainder(goal.roll - roll, 2 * .pi) * fraction
            )
        }
        let turn = simd_slerp(orientation, goal.orientation, fraction)
        return Turntable(toward: turn.act(SIMD3(0, 0, 1)), up: turn.act(SIMD3(0, 1, 0)), near: self)
    }

    /// Standing up the right way and looking from no nearer straight down
    /// or up than 80°.
    public var isUpright: Bool { cos(elevation) > 0.17 }

    /// The view square to the document that this one is nearest: looking
    /// along one of its axes, with another of them up the screen. Front,
    /// Top and the rest are six of the twenty-four; the others are those
    /// rolled by quarter turns.
    public var squared: Turntable {
        func axis(nearest way: SIMD3<Float>) -> SIMD3<Float> {
            let size = abs(way)
            let index = size.x >= size.y && size.x >= size.z ? 0 : size.y >= size.z ? 1 : 2
            var axis = SIMD3<Float>.zero
            axis[index] = way[index] < 0 ? -1 : 1
            return axis
        }
        let (_, up, toward) = screenAxes
        let along = axis(nearest: toward)
        // Up is one of the two axes left.
        return Turntable(toward: along, up: axis(nearest: up - along * simd_dot(up, along)), near: self)
    }

    /// The view a click on the view cube turns this one to: looking from
    /// `toward`, with whichever of the document's axes is nearest the way up
    /// the screen that the least turn from here would leave. So the picture
    /// keeps as much of how it was turned as a square view can, rather than
    /// being stood upright: from Top with the right-hand side at the bottom
    /// of the screen, a click on Front leaves the right-hand side at the
    /// bottom; from Front upright, Top comes up with the front at the bottom,
    /// as it would anyway. Looking from a face or an edge one of four axes
    /// can be up, a quarter turn apart; from a corner one of six, a sixth of
    /// a turn apart.
    public func turned(toLookFrom toward: SIMD3<Float>) -> Turntable {
        let goal = simd_normalize(toward)
        let (_, up, from) = screenAxes
        // Straight behind, the least turn is any half turn: the one about
        // the screen's up keeps up where it is.
        let turn = simd_dot(from, goal) > -0.9999
            ? simd_quatf(from: from, to: goal) : simd_quatf(angle: .pi, axis: up)
        let carried = turn.act(up)
        var best = SIMD3<Float>.zero, nearest = -Float.infinity
        for index in 0..<3 {
            var axis = SIMD3<Float>.zero
            axis[index] = 1
            // An axis along the line of sight cannot be up.
            let across = axis - goal * simd_dot(axis, goal)
            guard simd_length(across) > 1e-3 else { continue }
            for way in [simd_normalize(across), -simd_normalize(across)] where simd_dot(way, carried) > nearest {
                (best, nearest) = (way, simd_dot(way, carried))
            }
        }
        return Turntable(toward: goal, up: best, near: self)
    }

    /// How far the camera has to turn to get from this view to `other`, in
    /// radians: nothing between two ways of writing one view.
    public func angle(to other: Turntable) -> Float {
        let turn = orientation.inverse * other.orientation
        return 2 * atan2(simd_length(turn.imag), abs(turn.real))
    }
}

/// How a move of the camera goes from start to finish: setting off from
/// rest, gathering speed, and slowing to rest again, with no jolt at either
/// end — smootherstep, whose speed and acceleration are both nothing at 0
/// and at 1. Smoothstep, which went before, starts and stops with a jolt
/// of acceleration that shows as a tick at each end of a turn.
public enum Easing {
    public static func smootherstep(_ t: Float) -> Float {
        let t = min(1, max(0, t))
        return t * t * t * (t * (t * 6 - 15) + 10)
    }
}

/// An orbit under way, from the first report of the drag to the last.
///
/// Taken a step at a time: a trackball's turns do not add up the way a
/// turntable's do, so the drag measured from its start would not say where
/// the view is now. Each step turns the view about the screen's axes as they
/// are at that step (see `Turntable.orbited(by:)`).
///
/// A drag that catches stops on a view square to the document when it
/// comes up to one slowly, as a hand lining the view up does and one
/// swinging it round does not. The view then stays there while the hand
/// goes a little further, and goes on from there, so nothing jumps: an
/// orbit only ever says how much further to turn. A square view the drag
/// set out from, or has just been let go by, does not catch it again until
/// the view has been clear of it — otherwise no drag could leave one.
public struct OrbitDrag: Sendable {
    /// The drag's translation at its last report, and when that was.
    private var last = SIMD2<Float>.zero
    private var lastTime: Double?
    /// How fast the drag is going, in points a second, evened out over its
    /// last few reports.
    private var speed: Float?
    private var hasBegun = false
    /// The square view that has it, and where the hand alone would have
    /// the view by now.
    private var held: (square: Turntable, free: Turntable)?
    /// A square view that does not catch it until it has been clear of it.
    private var shunned: Turntable?
    /// Whether the last step was caught by a square view it was not on:
    /// what the hand is told of.
    public private(set) var hasCaught = false
    /// Whether a square view has hold of it.
    public var isHeld: Bool { held != nil }

    /// How near a square view the view comes before it is caught, how far
    /// the hand goes on before it is let go, and how fast, in points of
    /// drag a second, is too fast to be lining anything up.
    public static let catchAngle: Float = 2.5 * .pi / 180
    public static let holdAngle: Float = 4 * .pi / 180
    public static let catchSpeed: Float = 60

    public init() {}

    /// `view` turned by the drag's step from its last report to this one,
    /// `translation` points from where it began, measured on screen with y
    /// down. Given the time of the report, in seconds on any clock that
    /// only goes forward, it catches on square views; given none, it turns
    /// as the hand does and nothing more.
    public mutating func turn(
        _ view: Turntable, to translation: SIMD2<Float>, catchingAt time: Double? = nil
    ) -> Turntable {
        let step = translation - last
        last = translation
        hasCaught = false
        guard let time else {
            held = nil
            shunned = nil
            lastTime = nil
            speed = nil
            return view.orbited(by: step)
        }
        let pace = simd_length(step)
        if let before = lastTime, pace > 0 {
            let now = pace / Float(max(time - before, 1.0 / 240))
            speed = speed.map { $0 * 0.6 + now * 0.4 } ?? now
        }
        if pace > 0 || lastTime == nil { lastTime = time }
        if !hasBegun {
            hasBegun = true
            let square = view.squared
            if view.angle(to: square) <= Self.catchAngle { shunned = square }
        }
        if let (square, free) = held {
            let gone = free.orbited(by: step)
            if gone.angle(to: square) <= Self.holdAngle {
                held = (square, gone)
                return square
            }
            held = nil
            shunned = square
            return square.orbited(by: step)
        }
        let turned = view.orbited(by: step)
        if let away = shunned, turned.angle(to: away) > Self.holdAngle { shunned = nil }
        let square = turned.squared
        guard pace > 0, let speed, speed <= Self.catchSpeed, turned.angle(to: square) <= Self.catchAngle,
              shunned.map({ square.angle(to: $0) > Self.catchAngle }) ?? true
        else { return turned }
        held = (square, turned)
        hasCaught = true
        return square
    }
}

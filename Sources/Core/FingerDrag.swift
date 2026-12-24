// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import simd

/// What fingers on a touch screen do to the view, from the first to land to
/// the last to lift.
///
/// One finger slides the view. Two that set out the same way turn it; two
/// that do anything else hold it, and it slides and zooms so that what is
/// under them stays there. It is one or the other, told apart by how they
/// set out: a pinch is never quite even, and one that also turned the view
/// would lose what it holds.
///
/// One that lands on something to be dragged drags that instead. It is not
/// yet a drag while it is still where it landed, so two fingers that land on
/// the model still move the view, the first of them always a moment ahead;
/// and a second that lands part way puts back what was being dragged.
///
/// A finger may land or lift at any time. Every step is measured from where
/// the fingers were at the last one, and a change of fingers only starts the
/// measuring again, so the view goes on from where it is and nothing jumps.
///
/// While a tool draws, one finger is the pointer, and two only hold, since
/// nothing else would slide the sketch. A second finger takes the point back
/// without placing it, and the one left when it lifts does nothing.
public struct FingerDrag: Sendable {
    public struct Finger: Sendable, Equatable {
        public var id: Int
        /// In points, y down.
        public var at: SIMD2<Double>

        public init(id: Int, at: SIMD2<Double>) {
            self.id = id
            self.at = at
        }
    }

    public enum Step: Sendable, Equatable {
        /// Turned by this much since this orbit began, in points.
        case orbit(SIMD2<Double>, ended: Bool)
        /// What was under `from` is under `to`, and `scale` times the size.
        case carry(from: SIMD2<Double>, to: SIMD2<Double>, scale: Double)
        /// The finger as the pointer: over here, lifted here, and taken back.
        case point(SIMD2<Double>)
        case place(SIMD2<Double>)
        case unpoint
        /// The finger takes hold of what it landed on, here; has gone this
        /// far with it, in points; and lets it go where it was, the drag
        /// having got this far.
        case press(SIMD2<Double>)
        case drag(SIMD2<Double>, ended: Bool)
        case putBack(SIMD2<Double>)
    }

    private enum Mode {
        case idle
        /// One finger that may yet be a tap, and where it landed.
        case waiting(SIMD2<Double>)
        /// One finger left of two, not moving the view until this time.
        case settling(until: Double)
        case pointing
        /// One finger dragging what it landed on, here.
        case dragging(from: SIMD2<Double>)
        /// Two or more that have not yet said what they are doing, and where
        /// they landed.
        case deciding([Finger])
        /// From here, the fingers this far apart.
        case orbiting(from: SIMD2<Double>, spread: Double)
        case holding
    }

    /// How far one finger goes before it is a drag and not a tap, in points.
    public static let slop = 10.0
    /// How long the last of two fingers rests before it slides the view, in
    /// seconds: two fingers lifted together never leave at the same instant.
    public static let settling = 0.08
    /// How far each of two fingers goes before they are told apart, and how
    /// far one goes alone before the other is taken to be staying put.
    static let tell = 3.0
    static let tellAlone = 16.0
    /// How much further from their middle two fingers turning the view come,
    /// or nearer it, before they are pinching after all.
    static let pinch = 24.0

    /// Whether one finger is the pointer. Settled when the first one lands,
    /// so a tool changed part way does not make half a drag into the other.
    private let points: Bool
    /// Whether the first finger landed on something that it drags.
    private let holds: Bool
    private var mode = Mode.idle
    private var fingers: [Finger] = []
    /// Whether it has turned out to be a drag.
    public private(set) var hasBegun = false

    public init(points: Bool = false, holds: Bool = false) {
        self.points = points
        self.holds = holds
    }

    /// The fingers now down, in any order, at `time` in seconds: called when
    /// one lands, moves or lifts.
    public mutating func report(_ now: [Finger], at time: Double) -> [Step] {
        let now = now.sorted { $0.id < $1.id }
        defer { fingers = now }
        guard now.map(\.id) == fingers.map(\.id) else {
            let steps = finish(lifted: now.isEmpty)
            switch now.count {
            case 0: mode = .idle
            case 1 where !hasBegun: mode = .waiting(now[0].at)
            case 1: mode = points ? .idle : .settling(until: time + Self.settling)
            default:
                hasBegun = true
                mode = points ? .holding : .deciding(now)
            }
            return steps
        }
        guard let first = now.first else { return [] }
        let (middle, spread) = Self.middle(now)
        switch mode {
        case .idle:
            return []
        case let .waiting(landed):
            guard simd_distance(first.at, landed) > Self.slop else { return [] }
            hasBegun = true
            // This from where it landed: what is there comes to the finger.
            if holds {
                mode = .dragging(from: landed)
                return [.press(landed), .drag(first.at - landed, ended: false)]
            }
            // From here, not from where it landed, or the view would jump.
            mode = points ? .pointing : .holding
            return points ? [.point(first.at)] : []
        case let .settling(until):
            if time >= until { mode = .holding }
            return []
        case .pointing:
            return [.point(first.at)]
        case let .dragging(from):
            return [.drag(first.at - from, ended: false)]
        case let .deciding(landed):
            switch Self.together(from: landed, to: now) {
            case nil:
                return []
            case true?:
                mode = .orbiting(from: middle, spread: spread)
                return []
            case false?:
                mode = .holding
                // From where they landed: what they took hold of is there.
                return carry(from: landed, to: now)
            }
        case let .orbiting(from, spreadThen):
            guard abs(spread - spreadThen) <= Self.pinch else {
                mode = .holding
                return [.orbit(middle - from, ended: true)]
            }
            return [.orbit(middle - from, ended: false)]
        case .holding:
            return carry(from: fingers, to: now)
        }
    }

    /// The system took the fingers away.
    public mutating func cancel() -> [Step] {
        defer { (mode, fingers) = (.idle, []) }
        return finish(lifted: false)
    }

    /// Ends what the fingers were doing, where they were.
    private func finish(lifted: Bool) -> [Step] {
        guard let last = fingers.first else { return [] }
        switch mode {
        case let .orbiting(from, _): return [.orbit(Self.middle(fingers).at - from, ended: true)]
        case .pointing: return lifted ? [.place(last.at)] : [.unpoint]
        case let .dragging(from): return [lifted ? .drag(last.at - from, ended: true) : .putBack(last.at - from)]
        case .idle, .waiting, .settling, .deciding, .holding: return []
        }
    }

    /// Whether the fingers are going the same way, once they have gone far
    /// enough to say.
    private static func together(from landed: [Finger], to now: [Finger]) -> Bool? {
        let gone = zip(landed, now).map { $1.at - $0.at }
        let far = gone.map(simd_length)
        guard far.count > 1 else { return nil }
        if far[0] >= tell, far[1] >= tell { return simd_dot(gone[0], gone[1]) > 0.5 * far[0] * far[1] }
        return max(far[0], far[1]) >= tellAlone ? false : nil
    }

    private func carry(from: [Finger], to: [Finger]) -> [Step] {
        let (from, before) = Self.middle(from)
        let (to, after) = Self.middle(to)
        // One finger has no spread, and two all but touching say nothing of
        // a zoom.
        let scale = min(before, after) > 1 ? after / before : 1
        return from == to && scale == 1 ? [] : [.carry(from: from, to: to, scale: scale)]
    }

    /// The middle of the fingers, and how far from it they are on average.
    private static func middle(_ fingers: [Finger]) -> (at: SIMD2<Double>, spread: Double) {
        let count = Double(fingers.count)
        let at = fingers.reduce(SIMD2<Double>.zero) { $0 + $1.at } / count
        return (at, fingers.reduce(0) { $0 + simd_distance($1.at, at) } / count)
    }
}

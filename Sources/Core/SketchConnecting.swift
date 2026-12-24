// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// Joining what is dragged to what it is dragged onto.
//
// A point moved by hand is caught by what it comes near as a drawing tool's
// pointer is: another point, the middle of a line, a curve, an axis. While it
// is caught the sketch is shown as it would be joined, and letting go there
// adds the constraint that keeps it so. A curve moved as a whole is caught by
// its points, and only by other points: its ends meet what they are brought
// to, and it does not stick to every curve it is carried across.

/// A point being dragged that something has caught: which point, and where
/// and by what.
public struct SketchConnection: Equatable, Sendable {
    public var element: SketchElement
    public var snap: SketchSnap

    public init(element: SketchElement, snap: SketchSnap) {
        self.element = element
        self.snap = snap
    }
}

extension Feature.Sketch {
    /// The points the constraints hold in one place with `element`, itself
    /// among them: what is coincident with it, and an end joined to another
    /// by a tangent or a right angle between ends, and so on round.
    public func joined(with element: SketchElement) -> Set<SketchElement> {
        var found: Set<SketchElement> = [element]
        var grew = true
        while grew {
            grew = false
            for constraint in constraints {
                guard let pair = constraint.joinedPoints,
                      found.contains(pair.0) != found.contains(pair.1)
                else { continue }
                found.insert(pair.0)
                found.insert(pair.1)
                grew = true
            }
        }
        return found
    }

    /// The sketch's pieces as they stand with one of the points in hand
    /// caught by something within `reach` of where the hand has it, and what
    /// caught it; nil when nothing is near, or the sketch cannot hold them
    /// together without what caught it moving.
    ///
    /// `moves` are the points in hand and where the pointer has them: one
    /// for a point, each of its points for a curve going as a whole. What is
    /// `held` from the step before is kept a little further than it was
    /// caught from (see `SketchSnapper.snap`).
    ///
    /// Left out are what the point is joined to already, the pieces that end
    /// at it and whatever ends where they do, which would fold one of them
    /// to nothing, and anything it is on already. The join is tried with
    /// the solver, the piece caught being held where it is: the hand brings
    /// its point to the other, never the other to it.
    public func catching(
        _ moves: [SketchMove], within reach: Double, holding held: SketchConnection? = nil
    ) -> (geometry: [SketchGeometry], connection: SketchConnection, equations: [Int: SketchEquation])? {
        let points = moves.filter { $0.element.isPoint && !$0.element.isFixedReference }
        guard !points.isEmpty, reach > 0 else { return nil }
        let isWhole = points.count > 1

        var mine = Set<SketchElement>()
        for move in points { mine.formUnion(joined(with: move.element)) }
        let own = Set(mine.map(\.geometry).filter { $0 >= 0 })
        var shut = mine
        for position in own {
            guard let piece = geometry.piece(at: position) else { continue }
            for point in piece.pointPositions {
                shut.formUnion(joined(with: SketchElement(geometry: position, point: point)))
            }
        }
        // The lines it is at the middle of already, which it is on too.
        func halves(_ line: Int) -> Bool {
            let ends: Set = [SketchElement(geometry: line, point: .start), SketchElement(geometry: line, point: .end)]
            return constraints.contains {
                $0.kind == .symmetric && $0.elements.count == 3
                    && mine.contains($0.elements[2]) && Set($0.elements.prefix(2)) == ends
            }
        }
        func allows(_ target: SketchSnap.Target) -> Bool {
            switch target {
            case let .point(element):
                return !shut.contains(element)
            case let .midpoint(line):
                return !isWhole && !own.contains(line) && !halves(line)
            case let .curve(curve):
                return !isWhole && !own.contains(curve.geometry) && !halves(curve.geometry) && !constraints.contains {
                    $0.kind == .pointOnObject && $0.elements.count >= 2
                        && mine.contains($0.elements[0]) && $0.elements[1] == curve
                }
            case .pendingStart:
                return false
            }
        }

        // The nearest catch among the points in hand, the one held already
        // before any other.
        var best: (move: SketchMove, snap: SketchSnap, distance: Double)?
        for move in points {
            let isHeld = held?.element == move.element
            let snap = SketchSnapper.snap(
                move.to, in: geometry, tolerance: reach,
                holding: isHeld ? held?.snap.target : nil, where: allows
            )
            guard let target = snap.target else { continue }
            let distance = isHeld && target == held?.snap.target ? -1 : simd_distance(move.to, snap.point)
            if best == nil || distance < best!.distance { best = (move, snap, distance) }
        }
        guard let best, let target = best.snap.target,
              let spec = SketchSnapper.constraint(placing: best.move.element, at: best.snap)
        else { return nil }

        var trial = self
        trial.add([spec])
        if let piece = target.piece, let caught = geometry.piece(at: piece),
           caught.projection == nil, caught.copy == nil,
           !constraints.contains(where: { $0.kind == .block && $0.elements.first?.geometry == piece }) {
            trial.add([SketchConstraintSpec(.block, .curve(piece))])
        }
        let shift = best.snap.point - best.move.to
        let shifted = moves.map { SketchMove($0.element, to: $0.to + shift) }
        guard let state = try? trial.solve(moving: shifted, analyze: false), !state.hasConflicts,
              trial.geometry.count == geometry.count,
              let at = trial.geometry.location(of: best.move.element),
              let place = SketchSnapper.place(of: target, near: at, in: trial.geometry),
              simd_distance(at, place) < 1e-6,
              !zip(geometry, trial.geometry).contains(where: { !$0.isFolded && $1.isFolded })
        else { return nil }
        // What the equations' parameters came to with it, by position: the
        // join and the hold are added after the sketch's own constraints.
        var equations = [Int: SketchEquation]()
        for position in constraints.indices {
            if let equation = trial.constraints[position].equation { equations[position] = equation }
        }
        return (trial.geometry, SketchConnection(element: best.move.element, snap: SketchSnap(at, target: target)), equations)
    }

    /// Puts the sketch where `catching` has it and says what caught the
    /// point in hand; nil, and nothing moved, when nothing does.
    public mutating func caught(
        moving moves: [SketchMove], within reach: Double, holding held: SketchConnection? = nil
    ) -> SketchConnection? {
        guard let caught = catching(moves, within: reach, holding: held) else { return nil }
        geometry = caught.geometry
        for (position, equation) in caught.equations { constraints[position].equation = equation }
        return caught.connection
    }

    /// Joins a dragged point to what caught it, when the sketch will take
    /// the constraint: not one that fights what is there, nor one that adds
    /// nothing to it. False leaves the sketch as it was.
    @discardableResult
    public mutating func connect(_ connection: SketchConnection) -> Bool {
        guard let spec = SketchSnapper.constraint(placing: connection.element, at: connection.snap),
              spec.elements.allSatisfy({ geometry.stillNames($0) })
        else { return false }
        return (try? constrain([spec])) != nil
    }
}

extension SketchConstraint {
    /// The two points it holds in one place, when it does that.
    var joinedPoints: (SketchElement, SketchElement)? {
        guard elements.count == 2, elements[0].isPoint, elements[1].isPoint else { return nil }
        switch kind {
        case .coincident, .tangent, .perpendicular: return (elements[0], elements[1])
        default: return nil
        }
    }
}

extension SketchSnap.Target {
    /// The piece of the sketch it is on, when it is on one and not on the
    /// origin or an axis.
    var piece: Int? {
        let position: Int
        switch self {
        case let .point(element), let .curve(element): position = element.geometry
        case let .midpoint(line): position = line
        case .pendingStart: return nil
        }
        return position >= 0 ? position : nil
    }
}

extension SketchGeometry {
    /// Whether it has come down to nothing: a line with no length, a circle
    /// or an arc with no radius.
    var isFolded: Bool {
        switch kind {
        case .line: simd_distance(start, end) < SketchPlanner.minimumSize
        case .circle, .arc: radius < SketchPlanner.minimumSize
        default: false
        }
    }
}

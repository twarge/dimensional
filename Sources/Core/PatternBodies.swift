// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A pattern of bodies: a linear, polar or scaled pattern, or a mirror, of a
// body as a whole, made in the part the body is in rather than in the body.
// It stands beside the body in the sidebar, a feature of the part as the
// body is; the body is left as it is, drawn where it was, and with the
// pattern suppressed it is all there is.
//
// A linear or a polar pattern of bodies builds nothing: each copy is the
// body shown again where the pattern's move puts it, as an instance shows
// it, a part of its own that is the body's solid placed (`placesCopies`,
// and `Instances.occurrences`). The copies are not joined to one another
// or to the body, and change as the body does. A mirror or a scaled pattern
// of bodies makes what is no move of the body, a solid of the other hand or
// of another size, and builds that: its solid is the copies alone.
//
// It names a feature of the body, as an instance does, which stands for the
// body as it ends up: what the history has made of that feature's solid by
// the pattern's turn, followed along the body (each feature built onto the
// last), as the solid an extrusion goes up to a face of is. It builds onto
// nothing, so the body is no longer than it was; it is not among its own
// inputs either, which would use the body up, and is handed to it first,
// where the solid a pattern builds onto goes. In Cadmium it is written in
// the part, after the body's braces, naming the body by one of its
// features: `Ring = circularPattern(Arm, instances = 6, axis = [0, 0, 1])`.
//
// One that places copies and that one body uses up, as a boolean's tool, is
// in that body, as an instance so used is (`bodyMembership`): written in
// its braces before what uses it, naming the body it repeats, and given in
// its coordinates. The copies are the body it repeats as that stands,
// moved in the coordinates of the body that uses them; so where it repeats
// a solid made in that body, the body is the same shape wherever it stands.

extension Feature {
    /// What a pattern of bodies repeats: a feature of the body, which
    /// stands for the body as it ends up. Nil for anything else.
    public var repeatedBody: UUID? {
        switch kind {
        case let .mirror(mirror): mirror.isApart ? mirror.target : nil
        case let .linearPattern(pattern): pattern.isApart ? pattern.target : nil
        case let .polarPattern(pattern): pattern.isApart ? pattern.target : nil
        case let .scaledPattern(pattern): pattern.isApart ? pattern.target : nil
        default: nil
        }
    }

    /// Whether it is a pattern of bodies.
    public var isPatternOfBodies: Bool { repeatedBody != nil }

    /// Whether it is a linear or a polar pattern of bodies, which builds
    /// nothing and shows the body again where each copy goes.
    public var placesCopies: Bool {
        switch kind {
        case let .linearPattern(pattern): pattern.isApart
        case let .polarPattern(pattern): pattern.isApart
        default: false
        }
    }

    /// Whether it builds nothing and shows solids built already, each a
    /// part of its own: an instance, or a pattern that places copies.
    public var showsAgain: Bool { isInstance || placesCopies }

    /// Why a pattern of bodies cannot repeat it, where it can never be
    /// what one repeats: it is no body, part, instance or pattern of
    /// bodies, and has no solid to show again.
    public var whyNotRepeated: String? {
        let what: String
        switch kind {
        case .sketch: what = "a sketch"
        case .datum: what = "a datum"
        case .mate: what = "a mate"
        case .decal: what = "a decal"
        case .note: what = "a note"
        case .thermal, .heat, .structural: what = "part of a study"
        case .source: what = "a light source"
        case .detector: what = "a detector"
        case .emptyBody: what = "a body with nothing in it yet"
        default: return nil
        }
        return "A pattern of bodies repeats a body, a part, an instance or another pattern of bodies, and \(label) is \(what)."
    }

    /// Where a linear or a polar pattern puts each copy, the original left
    /// out: a move in the pattern's coordinates, with the name of the copy's
    /// place, which stays the copy's while the pattern is made longer.
    /// Empty for anything else.
    public func copyMoves() throws -> [(tag: String, move: Placement)] {
        switch kind {
        case let .linearPattern(pattern):
            func steps(_ run: LinearPattern.Run?) throws -> [SIMD3<Double>] {
                guard let run, run.count > 1 else { return [.zero] }
                let length = simd_length(run.direction)
                let gaps = (0..<(run.count - 1)).map {
                    run.spacings?.indices.contains($0) == true ? run.spacings![$0] : run.spacing
                }
                guard length > 1e-12, gaps.allSatisfy({ abs($0) > 1e-9 }) else {
                    throw KernelError("Its copies would all be in one place.")
                }
                var along = [0.0]
                for gap in gaps { along.append(along[along.count - 1] + gap) }
                return along.map { run.direction / length * $0 }
            }
            var moves = [(tag: String, move: Placement)]()
            // A copy is called by its place along each run.
            let rows = try steps(pattern.second)
            for (across, first) in try steps(pattern.first).enumerated() {
                for (up, second) in rows.enumerated() where simd_length(first + second) > 1e-12 {
                    moves.append((rows.count > 1 ? "\(across)_\(up)" : "\(across)", Placement(position: first + second)))
                }
            }
            return moves
        case let .polarPattern(pattern):
            let length = simd_length(pattern.axis)
            let gaps = (0..<Swift.max(pattern.count - 1, 0)).map {
                pattern.angles?.indices.contains($0) == true ? pattern.angles![$0] : pattern.step
            }
            guard length > 1e-12, gaps.allSatisfy({ abs($0) > 1e-9 }) else {
                throw KernelError("Its copies would all be in one place.")
            }
            var round = [0.0]
            for gap in gaps { round.append(round[round.count - 1] + gap) }
            return (1..<Swift.max(pattern.count, 1)).map { step in
                let turn = simd_quatd(angle: round[step] * .pi / 180, axis: pattern.axis / length)
                return ("\(step)", Placement(position: pattern.origin - turn.act(pattern.origin), rotation: turn))
            }
        default:
            return []
        }
    }

    /// A name for the copy at `tag` that a pattern of bodies places, the
    /// same whenever they are: between the pattern and the body in the
    /// path of what is shown, so that each copy is a part of its own.
    static func copyMark(_ pattern: UUID, _ tag: String) -> UUID {
        var bytes = withUnsafeBytes(of: pattern.uuid) { Array($0) }
        for (index, unit) in "copy \(tag)".utf8.enumerated() {
            bytes[index % 16] = bytes[index % 16] &* 31 &+ unit
        }
        bytes[15] ^= 0x5A
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    /// The names of the copies it places, for what is kept by path.
    var copyMarks: [UUID] {
        guard placesCopies, let moves = try? copyMoves() else { return [] }
        return moves.map { Self.copyMark(id, $0.tag) }
    }

    /// The same pattern made beside the body it is of, or in it: of the
    /// whole solid, with `body` the feature it names. Nil for what is no
    /// pattern or mirror of a whole solid.
    public func apart(_ isApart: Bool, naming body: UUID) -> Feature? {
        var changed = self
        switch kind {
        case var .mirror(mirror):
            mirror.isApart = isApart
            mirror.target = body
            changed.kind = .mirror(mirror)
        case var .linearPattern(pattern):
            guard pattern.isWholeSolid else { return nil }
            pattern.isApart = isApart
            pattern.target = body
            changed.kind = .linearPattern(pattern)
        case var .polarPattern(pattern):
            guard pattern.isWholeSolid else { return nil }
            pattern.isApart = isApart
            pattern.target = body
            changed.kind = .polarPattern(pattern)
        case var .scaledPattern(pattern):
            guard pattern.isWholeSolid else { return nil }
            pattern.isApart = isApart
            pattern.target = body
            changed.kind = .scaledPattern(pattern)
        default:
            return nil
        }
        return changed
    }
}

extension Array where Element == Feature {
    /// The feature whose solid the body that `start` is in has come to
    /// before the feature at `index`: `start`, followed along each feature
    /// built onto the last, as the solid a face is named on is. One that
    /// is suppressed stands for what it would have changed, as anywhere.
    /// Nil when `start` is not there before it.
    func standing(of start: UUID, before index: Int) -> UUID? {
        let earlier = self[..<Swift.min(index, count)]
        guard earlier.contains(where: { $0.id == start }) else { return nil }
        var tip = start
        for later in earlier where later.target == tip { tip = later.id }
        return tip
    }
}

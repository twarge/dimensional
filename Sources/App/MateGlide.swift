// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import QuartzCore
import simd

// A mate puts a thing where it has it, which may be the other side of the
// model and turned over: when Assemble makes one, when one is flipped,
// reversed, given another kind, distance or end, or let hold again, and
// when a build finds that what its mates hold to is elsewhere than it was.
// The document changes once, as one step. The canvas then takes the thing
// there from where it stood, rather than have it jump: each frame the
// solids it is drawn as are drawn as far along as the glide has got, from
// wherever the build shown has them, so that the build of the change
// coming in part way is not seen. What else the mates moved goes at the
// same time, and what is held to a thing that goes, its screws and the
// copies a pattern places of it, goes with it. With Reduce Motion on it is
// simply there. A thing moved by hand is where the hand put it. An undo
// or a redo takes whatever it moves, by hand or by a mate, back the same
// way.

/// Things on their way to where the document now has them, on the canvas.
struct ThingGlide {
    /// One thing's way: where it stood and where it goes, in the document.
    struct Way {
        /// The part it is a thing of, nil for the document.
        var scope: UUID?
        var from: Placement
        var to: Placement
        /// The middle of what it is drawn as, where it stood: what it turns
        /// about on the way, and what goes there in a straight line.
        var pivot: SIMD3<Double>

        /// Where it stands `fraction` of the way there.
        func standing(at fraction: Double) -> Placement {
            let turn = simd_normalize(to.rotation * from.rotation.inverse)
            let part = simd_slerp(simd_quatd(real: 1, imag: .zero), turn, fraction)
            let arrives = to.then(from.inverse).place(pivot)
            let middle = pivot + (arrives - pivot) * fraction
            return Placement(position: middle - part.act(pivot), rotation: part).then(from)
        }
    }

    var ways: [Thing: Way]
    var began: CFTimeInterval
    var duration: Double
    /// What the things are drawn as in the build shown, those of each part
    /// together, which that build stands them by, and the history it is
    /// of: read again when another build is in.
    var drawn = [HeldDrawing]()
    var known: Things?
    var drawnOf: DocumentContents?
    /// Whether the session has been told of the change yet: the window
    /// tells it a moment after the document is changed.
    var isTold = false
}

extension Placement {
    /// Whether this stands where `other` does, as nearly as a build says.
    func isAt(_ other: Placement) -> Bool {
        simd_distance(position, other.position) < 1e-6 && abs(simd_dot(rotation.vector, other.rotation.vector)) > 1 - 1e-12
    }
}

extension DocumentContents {
    /// Whether a mate that was there holds otherwise than it did in
    /// `before`, or holds again or no longer: what its things then glide
    /// for. The way round a mate, and how the two things of a lock stand,
    /// are written down the first time it is settled, which is no change
    /// to it.
    func hasMateChanged(since before: DocumentContents) -> Bool {
        for feature in features {
            guard let now = feature.mate, let old = before.feature(feature.id), var was = old.mate else { continue }
            if was.isFlipped == nil { was.isFlipped = now.isFlipped }
            // So is how the two things of a lock stand.
            if was.relative == nil { was.relative = now.relative }
            if was != now || old.isSuppressed != feature.isSuppressed { return true }
        }
        return false
    }
}

extension DocumentSession {
    /// Takes what stands elsewhere in `after` than in `before` from where
    /// it stood to where it stands, on the canvas: `after` is the document
    /// already. A thing in a part that goes, goes with the part.
    func glideThings(from before: DocumentContents, to after: DocumentContents) {
        let (was, known) = (before.things, after.things)
        let shown = built.things
        // A glide under way is taken over from where it had got to.
        let fraction = thingGlideFraction()
        var ways = [Thing: ThingGlide.Way]()
        var scopes: [UUID?] = [nil]
        while let scope = scopes.popLast() {
            let stood = Set(was.things(in: scope))
            for thing in known.things(in: scope) where stood.contains(thing) {
                let to = known.standing(of: thing)
                if !was.standing(of: thing).isAt(to) {
                    let from = thingGlide?.ways[thing].map { $0.standing(at: fraction) } ?? was.standing(of: thing)
                    ways[thing] = ThingGlide.Way(scope: scope, from: from, to: to, pivot: from.position)
                } else if case let .part(inner) = thing {
                    scopes.append(inner)
                }
            }
        }
        // Nothing this moved: what is on its way goes on as it was.
        guard !ways.isEmpty else { return }
        // And with what this moved, from where it has got to, where this
        // left it where it was going.
        for (thing, way) in thingGlide?.ways ?? [:] where ways[thing] == nil {
            guard known.things(in: way.scope).contains(thing), known.standing(of: thing).isAt(way.to) else { continue }
            let from = way.standing(at: fraction)
            if !from.isAt(way.to) { ways[thing] = ThingGlide.Way(scope: way.scope, from: from, to: way.to, pivot: from.position) }
        }
        let duration = Self.turnDuration
        guard !Motion.isReduced, duration > 0 else {
            thingGliding.stop()
            return endThingGlide()
        }
        // What each turns about: the middle of its solids, which the build
        // shown has where that build stands the thing.
        var boxes = [Thing: DimensionalBounds]()
        for part in model.parts where !part.isSketch && !part.localMesh.vertices.isEmpty {
            guard let feature = evaluation.featureIDs[part.id],
                  let thing = ways.first(where: { shown.thing(holding: feature, in: $0.value.scope) == $0.key })?.key
            else { continue }
            let box = part.bounds
            boxes[thing, default: DimensionalBounds()].expand(to: box.min)
            boxes[thing, default: DimensionalBounds()].expand(to: box.max)
        }
        for (thing, box) in boxes {
            guard let way = ways[thing] else { continue }
            ways[thing]?.pivot = way.from.then(shown.standing(of: thing).inverse).place(SIMD3<Double>(box.center))
        }
        thingGlide = ThingGlide(ways: ways, began: CACurrentMediaTime(), duration: duration)
        stepThingGlide()
        thingGliding.start { [weak self] shown in
            guard let self, self.thingGlide != nil else { return false }
            return self.stepThingGlide(at: shown)
        }
    }

    /// How far along the glide under way is at `time`, eased, of 1.
    private func thingGlideFraction(at time: CFTimeInterval = CACurrentMediaTime()) -> Double {
        guard let glide = thingGlide else { return 1 }
        let t = min(1, max(0, (time - glide.began) / glide.duration))
        return Double(CameraMove.eased(Float(t)))
    }

    /// Draws the things as far along as they are at `time`: each solid
    /// moved from where the build shown has it. False once they are there
    /// and built there, or are no longer to go there.
    @discardableResult
    func stepThingGlide(at time: CFTimeInterval = CACurrentMediaTime()) -> Bool {
        guard var glide = thingGlide else { return false }
        // Taken hold of, they are the drag's; and gone elsewhere since, by
        // an undo say, they are where the document has them.
        let now = current.things
        let goes = glide.ways.allSatisfy { now.things(in: $0.value.scope).contains($0.key) && now.standing(of: $0.key).isAt($0.value.to) }
        guard thingHold == nil, gizmoHold == nil, goes || !glide.isTold else {
            if thingHold == nil, gizmoHold == nil, !draggedParts.isEmpty { draggedParts = [:] }
            thingGlide = nil
            return false
        }
        if goes, !glide.isTold {
            glide.isTold = true
            thingGlide = glide
        }
        // What each is drawn as, in the build that is shown now.
        if glide.drawnOf != built || glide.known == nil {
            let known = built.things
            glide.known = known
            glide.drawnOf = built
            glide.drawn = Dictionary(grouping: glide.ways.keys) { glide.ways[$0]?.scope }.compactMap { scope, things in
                let there = things.filter { known.things(in: scope).contains($0) }
                return there.first.map { heldDrawing(of: $0, in: scope, known: known, followers: Set(there.dropFirst())) }
            }
            thingGlide = glide
        }
        guard let known = glide.known else { return false }
        let fraction = thingGlideFraction(at: time)
        let arrived = fraction >= 1
        // There, and built there: the build draws them from here on. One
        // that was not built is left where it is.
        if arrived, !isBuilding || glide.ways.allSatisfy({ known.standing(of: $0.key).isAt($0.value.to) }) {
            endThingGlide()
            return false
        }
        var moves = [Thing: simd_float4x4]()
        func move(of thing: Thing) -> simd_float4x4 {
            if let moved = moves[thing] { return moved }
            let built = known.standing(of: thing)
            var moved = matrix_identity_float4x4
            if let way = glide.ways[thing] {
                let stands = arrived ? way.to : way.standing(at: fraction)
                if !stands.isAt(built) { moved = stands.then(built.inverse).matrix }
            }
            moves[thing] = moved
            return moved
        }
        var shown = [Int: simd_float4x4]()
        for drawn in glide.drawn {
            if let thing = drawn.thing {
                let own = move(of: thing)
                if own != matrix_identity_float4x4 {
                    for part in drawn.own { shown[part] = own }
                }
            }
            for (part, owner) in drawn.carried {
                let moved = move(of: owner)
                if moved != matrix_identity_float4x4 { shown[part] = moved }
            }
            for (part, copy) in drawn.repeated {
                let moved = move(of: copy.of)
                if moved != matrix_identity_float4x4 { shown[part] = copy.about * moved * copy.back }
            }
        }
        if shown != draggedParts { draggedParts = shown }
        return true
    }

    private func endThingGlide() {
        guard thingGlide != nil else { return }
        thingGlide = nil
        if !draggedParts.isEmpty { draggedParts = [:] }
    }
}

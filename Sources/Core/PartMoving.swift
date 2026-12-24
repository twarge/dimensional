// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// Taking things from one part to another without moving them.
//
// What is in a part is given in the part's coordinates, so the same numbers
// in another part are somewhere else. To stay where it stands, a thing that
// changes part is given again in the new part's coordinates: a part or an
// instance by its placement, a body by everything it was made from that
// says where anything is.

extension Feature {
    /// The same feature in coordinates that `across` takes the old ones
    /// to. False for a STEP import, which says nothing about where it is
    /// that could be said again.
    mutating func express(across: Placement) -> Bool {
        func point(_ p: SIMD3<Double>) -> SIMD3<Double> { across.place(p) }
        func direction(_ d: SIMD3<Double>) -> SIMD3<Double> { across.rotation.act(d) }
        switch kind {
        case var .box(box):
            box.placement = across.then(box.placement)
            kind = .box(box)
        case var .cylinder(cylinder):
            cylinder.placement = across.then(cylinder.placement)
            kind = .cylinder(cylinder)
        case var .sphere(sphere):
            sphere.placement = across.then(sphere.placement)
            kind = .sphere(sphere)
        case var .cone(cone):
            cone.placement = across.then(cone.placement)
            kind = .cone(cone)
        case var .torus(torus):
            torus.placement = across.then(torus.placement)
            kind = .torus(torus)
        case var .wedge(wedge):
            wedge.placement = across.then(wedge.placement)
            kind = .wedge(wedge)
        case var .ellipsoid(ellipsoid):
            ellipsoid.placement = across.then(ellipsoid.placement)
            kind = .ellipsoid(ellipsoid)
        case var .polyhedron(solid):
            solid.placement = across.then(solid.placement)
            kind = .polyhedron(solid)
        case var .lens(lens):
            lens.placement = across.then(lens.placement)
            kind = .lens(lens)
        case var .cylinderLens(lens):
            lens.placement = across.then(lens.placement)
            kind = .cylinderLens(lens)
        case var .fastener(fastener):
            fastener.placement = across.then(fastener.placement)
            kind = .fastener(fastener)
        case var .sketch(sketch):
            sketch.plane = across.then(sketch.plane)
            kind = .sketch(sketch)
        case var .extrude(extrude):
            // A way of its own is in the document's coordinates, and so is
            // a plane it starts at.
            if let along = extrude.direction { extrude.direction = direction(along) }
            if let start = extrude.startPlane {
                extrude.startPlane = Extrude.StartPlane(origin: point(start.origin), normal: direction(start.normal))
            }
            kind = .extrude(extrude)
        case var .revolve(revolve):
            if case let .line(origin, along) = revolve.axis {
                revolve.axis = .line(origin: point(origin), direction: direction(along))
                kind = .revolve(revolve)
            }
        case var .helix(helix):
            if case let .line(origin, along) = helix.axis {
                helix.axis = .line(origin: point(origin), direction: direction(along))
                kind = .helix(helix)
            }
        case var .draft(draft):
            draft.origin = point(draft.origin)
            draft.pull = direction(draft.pull)
            kind = .draft(draft)
        case var .loft(loft):
            // Where it is is where its sections are, but for the point it
            // may run on to.
            guard let apex = loft.apex else { return true }
            loft.apex = point(apex)
            kind = .loft(loft)
        case var .move(move):
            // The same move, of a solid that is now given elsewhere.
            move.placement = across.then(move.placement).then(across.inverse)
            kind = .move(move)
        case var .binder(binder):
            // What it refers to stays where it is, and is brought across
            // from there to wherever the binder is now: it is put where it
            // was put before, in the new coordinates.
            binder.placement = across.then(binder.placement).then(across.inverse)
            kind = .binder(binder)
        case var .mirror(mirror):
            mirror.origin = point(mirror.origin)
            mirror.normal = direction(mirror.normal)
            kind = .mirror(mirror)
        case var .mirrored(mirrored):
            mirrored.origin = point(mirrored.origin)
            mirrored.normal = direction(mirrored.normal)
            kind = .mirrored(mirrored)
        case var .linearPattern(pattern):
            pattern.first.direction = direction(pattern.first.direction)
            if var second = pattern.second {
                second.direction = direction(second.direction)
                pattern.second = second
            }
            kind = .linearPattern(pattern)
        case var .polarPattern(pattern):
            pattern.origin = point(pattern.origin)
            pattern.axis = direction(pattern.axis)
            kind = .polarPattern(pattern)
        case var .source(source):
            source.placement = across.then(source.placement)
            kind = .source(source)
        case var .detector(detector):
            detector.placement = across.then(detector.placement)
            kind = .detector(detector)
        case var .part(part):
            part.placement = across.then(part.placement)
            kind = .part(part)
        case var .instance(instance):
            instance.placement = across.then(instance.placement)
            kind = .instance(instance)
        case .step, .mesh:
            return false
        case .hole, .thread, .boolean, .fillet, .chamfer, .shell, .defeature, .offset, .thicken, .moveFaces, .fullRound, .surface, .sweep, .thermal, .heat, .structural, .decal, .note,
             .sheet, .bend, .unfold, .scaledPattern, .datum, .mate, .emptyBody:
            // Where they are is where what they are made from is.
            return true
        }
        // The numbers are new, and the expressions they were typed as are
        // of the old ones.
        formulas = formulas.filter { !$0.key.hasPrefix("placement") && !$0.key.hasPrefix("plane") }
        return true
    }
}

extension DocumentContents {
    /// What moving `ids` moves: a part or an instance as itself, a body by
    /// the feature it starts from, a sketch nothing has used as itself.
    /// What something else was made from goes where that goes, and is not
    /// moved on its own.
    private func movable(_ ids: Set<UUID>) -> [UUID] {
        var used = Set<UUID>()
        for feature in features {
            for input in feature.tools { used.insert(input) }
        }
        var roots = Set<UUID>()
        for id in ids {
            guard let feature = feature(id) else { continue }
            if feature.isPart || feature.isInstance || feature.isSketch || feature.isBinder {
                if !used.contains(id) { roots.insert(id) }
            } else if let body = body(containing: id), !used.contains(body.tip) {
                roots.insert(body.base)
            }
        }
        return features.map(\.id).filter(roots.contains)
    }

    /// Whether `ids` can go into `part`, or out of every part for nil: a
    /// part cannot go into itself or into anything that is in it.
    public func canMove(_ ids: Set<UUID>, into part: UUID?) -> Bool {
        guard let part else { return !movable(ids).isEmpty }
        guard feature(part)?.isPart == true else { return false }
        let partOf = self.partOf
        let roots = movable(ids)
        guard !roots.isEmpty else { return false }
        var at: UUID? = part
        var steps = 0
        while let next = at, steps <= features.count {
            if roots.contains(next) { return false }
            at = partOf[next]
            steps += 1
        }
        return true
    }

    /// Puts `ids` into `part`, or with nil into no part, each staying where
    /// it stands in the document: given again in the coordinates of where
    /// it goes. A body takes with it what it was made from in the part it
    /// leaves. Nothing is done where a part would end up inside itself.
    public mutating func move(_ ids: Set<UUID>, into part: UUID?) {
        guard canMove(ids, into: part) else { return }
        let roots = movable(ids)
        let partOf = self.partOf
        let partFrames = self.partFrames
        func frame(_ part: UUID?) -> Placement { part.flatMap { partFrames[$0] } ?? .identity }
        let there = frame(part)

        for root in roots where partOf[root] != part {
            guard let moved = feature(root) else { continue }
            let home = partOf[root]
            let across = there.inverse.then(frame(home))
            // The body's own features and, through them, all it was made
            // from that is given in the coordinates it is leaving.
            var closure = [root]
            if !moved.isPart, !moved.isInstance {
                var wanted = Set(body(containing: root)?.features ?? [root])
                // Not what a binder refers to, which stays in its own body.
                for feature in features.reversed() where wanted.contains(feature.id) && !feature.isBinder {
                    for input in feature.inputs where partOf[input] == home { wanted.insert(input) }
                }
                closure = features.map(\.id).filter(wanted.contains)
            }
            // A body that stands somewhere of its own is put where it was by
            // its placement, and what is in it stays in its coordinates.
            var expressed = closure
            if !across.isIdentity, !moved.isPart, !moved.isInstance, let body = body(containing: root),
               let baseIndex = features.firstIndex(where: { $0.id == body.base }),
               let placed = features[baseIndex].bodyPlacement {
                features[baseIndex].bodyPlacement = across.then(placed)
                let members = Set(bodyMembership.filter { $0.value == body.base }.keys)
                expressed = closure.filter { !members.contains($0) }
            }
            if !across.isIdentity {
                // A move that follows an import takes the import's part in
                // it: the two together are where the solid is.
                var folded = Set<UUID>()
                for id in expressed {
                    guard let index = features.firstIndex(where: { $0.id == id }) else { continue }
                    if folded.contains(id) { continue }
                    if features[index].express(across: across) { continue }
                    // An import: what is built on it next is a move, which
                    // takes this in, or a move is put there to.
                    if let next = features[(index + 1)...].firstIndex(where: { $0.target == id }),
                       closure.contains(features[next].id), case var .move(move) = features[next].kind {
                        move.placement = across.then(move.placement)
                        features[next].kind = .move(move)
                        folded.insert(features[next].id)
                    } else {
                        var placed = Feature(
                            name: Self.kernelName(freeName(features[index].shortName + " Placed"), taken: names),
                            kind: .move(Feature.Move(target: id, placement: across))
                        )
                        placed.color = features[index].color
                        placed.opacity = features[index].opacity
                        for other in features.indices where features[other].id != id {
                            features[other].replaceInputs { $0 == id ? placed.id : $0 }
                        }
                        features.insert(placed, at: index + 1)
                        folded.insert(placed.id)
                    }
                }
            }
            if !across.isIdentity, !moved.isPart, !moved.isInstance {
                // An instance of the body shows it as it is given, which
                // is now otherwise: each is put back where it showed it.
                let own = Set(body(containing: root)?.features ?? [root])
                for index in features.indices {
                    guard case var .instance(instance) = features[index].kind, own.contains(instance.of) else { continue }
                    instance.placement = instance.placement.then(across.inverse)
                    features[index].kind = .instance(instance)
                }
            }
            for id in closure {
                guard let index = features.firstIndex(where: { $0.id == id }) else { continue }
                // What is built onto a solid is where the solid is, and
                // says so only if it said so before.
                if id == root || features[index].target == nil || features[index].container != nil {
                    features[index].container = part
                }
            }
            // A part comes before what is in it: that is the order a
            // script names them in.
            if let first = features.firstIndex(where: { closure.contains($0.id) }) { bring(part, before: first) }
        }
    }

    /// Takes the part `part`, and whatever parts it is in, to before the
    /// feature now at `index`, where they are after it.
    private mutating func bring(_ part: UUID?, before index: Int) {
        guard let part, let at = features.firstIndex(where: { $0.id == part }), at > index else { return }
        let feature = features.remove(at: at)
        features.insert(feature, at: index)
        bring(feature.container, before: index)
    }

    /// Takes a part away and leaves what was in it where it stands, in the
    /// part that one was in.
    public mutating func dissolve(_ part: UUID) {
        guard feature(part)?.isPart == true else { return }
        // Its own values go to the scope around it, where they can.
        handOnValues(of: part)
        let partOf = self.partOf
        let held = Set(features.lazy.filter { partOf[$0.id] == part }.map(\.id))
        move(held, into: partOf[part])
        // Anything left in it — what something else was made from — is
        // let go of by the removal itself.
        remove([part])
    }
}

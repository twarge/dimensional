// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// Moving a thing by taking hold of it. A press on a solid, then a drag of a
// few points, moves the thing that solid belongs to in the part being
// worked in: a body, a part or an instance (`Thing`, Standing.swift). It
// slides in the plane of the screen through the point it was pressed at.
// While the button is down the history is shown as it would be; the release
// puts it in the document as one step, and Escape puts it back. A press
// that does not travel is a click, as it was, and a drag from empty canvas,
// or with Shift held, draws the rectangle that selects. A drag begun on a
// solid always moves something (`dragged`): outside the part being worked
// in, the thing of the part around it that the solid is in; and where that
// is a part alone where it is, what is in it. A thing that mates join to others is moved
// with them, by all of them at once (`AssemblyDrag`): each goes as far as
// the mates make it and no further, what is anchored stays, and the copies
// a pattern places of any of them go as it does. A thing nothing but the
// face it was begun on holds slides over that face, and takes what was
// begun on it along. See docs/design/assembly.md.

/// The solids and sketches of a held thing, and of what goes along with
/// it, by the thing each is of. While the pointer has it they are drawn
/// moved by the canvas, and nothing is built until it is let go.
struct HeldDrawing {
    var thing: Thing?
    var own = Set<Int>()
    var carried = [Int: Thing]()
    /// The copies a pattern beside it places of it, or of something that
    /// goes along: each goes as what it is a copy of does, seen from where
    /// the pattern puts the copy (`about`, and `back` again).
    var repeated = [Int: (of: Thing, about: simd_float4x4, back: simd_float4x4)]()
}

extension ThingHold {
    /// Whether `moves` are of nothing but the thing itself and what was
    /// held to it at the press: the rest is where it was read to be.
    func leavesTheRestBe(_ moves: [Thing: Placement]) -> Bool {
        moves.keys.allSatisfy { $0 == thing || aside.contains($0) }
    }
}

/// A thing held by the pointer, between the press and the release.
struct ThingHold {
    var thing: Thing
    /// What it is called, for the name of the step.
    var label: String
    /// The part it is in, and is moved in: nil for the document.
    var scope: UUID?
    /// The history as it was, to go back to on Escape and to change on
    /// release, and the things read from it.
    var base: DocumentContents
    var known: Things
    /// Its placement in the part it is in, and where the coordinates that is
    /// given in stand in the document, as they were at the press.
    var placement: Placement
    var frame: Placement
    /// The point of it under the pointer at the press, in the document, and
    /// which way the eye was: the plane it slides in.
    var grip: SIMD3<Double>
    var normal: SIMD3<Double>
    var pressedAt: CGPoint
    /// Whether the press has traveled far enough to be a move. Until it
    /// has nothing is shown differently, and a release is a click.
    var isMoving = false
    /// The move so far, in the document.
    var delta = Placement.identity
    /// The solids drawn that are not in the scope, which are drawn fainter
    /// while it moves.
    var outside = Set<Int>()
    /// The solids drawn for it, by their part numbers, and the face or edge
    /// of one of them that was pressed.
    var parts = Set<Int>()
    var pressed: (part: Int, element: DimensionalElement)?
    /// About where its middle was at the press, and how big it is.
    var center = SIMD3<Double>.zero
    var size = 1.0
    /// Tells this hold from the one before it, for what is read for it in
    /// the background.
    var id = UUID()
    /// What it and the solids about it can be lined up with, once read
    /// (see `loadLandmarks`): its own as it stood at the press, and the
    /// others' by part, with the box each fills.
    var own: [Landmark]?
    var others = [Int: [Landmark]]()
    var boxes = [Int: DimensionalBounds]()
    /// Its own planes, axes and origin as they stood at the press; those of
    /// the other things in the scope, by thing, with the thing each solid
    /// is of; and those of the scope itself.
    var ownDatums = [Landmark]()
    var datums = [UUID: [Landmark]]()
    var owners = [Int: UUID]()
    var scopeDatums = [Landmark]()
    /// What it is lined up with just now, and which of the faces that
    /// could be laid down is: see `SnapQuery.landing`.
    var snaps = [Snap]()
    var landing = 0
    /// The move the pointer asks for with nothing lined up, where it last
    /// was, and when what it is lined up with was last worked out.
    var free = Placement.identity
    var snappedAt: CFTimeInterval = 0
    /// Where the pointer last was, for a key that changes what it asks.
    var last: (point: CGPoint, size: CGSize)?
    /// Let go anywhere just now: a lining up still on its way is not taken.
    var isFreed = false
    /// The mates' ends as built at the press, by which what is held to the
    /// thing goes along with it; what its own mates ask of its move; and
    /// the solids of what goes along, which are nothing to line up with.
    var geometry = MateGeometry()
    var kept = [PlacementCondition]()
    var carried = Set<Int>()
    /// What each solid drawn at the press was, and the feature it was drawn
    /// for: what a snap is named by when it is kept.
    var sources = [Int: PartSource]()
    var shownBy = [Int: UUID]()
    /// Why it does not move, where it is anchored.
    var fixedBy: String?
    /// What is drawn moved on the canvas while it is held.
    var drawn = HeldDrawing()
    /// Where mates join it to other things, what moves them all together,
    /// from the first move of the pointer: nil for a thing no mate is
    /// near. `moves` is then where each thing that has moved is shown, by
    /// its move in the document, and `freeMoves` where they are with
    /// nothing lined up. `aside` is what was held to it at the press, which
    /// may move with it and it still be lined up with something.
    var solver: AssemblyDrag?
    var moves = [Thing: Placement]()
    var freeMoves = [Thing: Placement]()
    var aside = Set<Thing>()

    /// The thing's placement once it has been moved by `delta`.
    var moved: Placement {
        frame.inverse.then(delta).then(frame).then(placement)
    }

    /// Whether nothing has been moved.
    var isStill: Bool { solver == nil ? delta.isIdentity : moves.isEmpty }

    /// The history with the thing where the pointer has it, and what is
    /// held to it gone along.
    var contents: DocumentContents {
        if solver != nil {
            // Every thing where the mates, kept by all at once, have it.
            // They are then met, so settling leaves them there.
            var contents = base.placing(moves, known: known)
            if !geometry.isEmpty { contents.settle(with: geometry) }
            return contents
        }
        var contents = base
        contents.place(thing, at: moved, known: known)
        if !geometry.isEmpty { contents.settle(since: base, with: geometry) }
        return contents
    }
}

extension DocumentSession {
    /// How far, in points, a press on a solid travels before it moves the
    /// thing: nearer than this it is a click that slipped.
    static let thingDragThreshold: CGFloat = 5

    /// The part being worked in, whose things a drag moves: the one made
    /// active, or the one the active body is in. Nil is the document.
    func scope(in contents: DocumentContents) -> UUID? { activePart(in: contents) }

    /// The thing a solid on the canvas belongs to in the part being worked
    /// in, by the solid's part number. Nil for what is outside that part,
    /// and for what is no solid.
    func thing(ofPart part: Int, in contents: DocumentContents, known: Things? = nil) -> Thing? {
        guard let owner = evaluation.featureIDs[part] else { return nil }
        return mover(of: owner, in: scope(in: contents), known: known ?? contents.things)
    }

    /// The thing directly in `scope` that what is drawn for `owner` is of:
    /// as `Things.thing(holding:in:)`, and for a copy placed by a pattern
    /// of bodies inside a part of the scope, that part. A copy of a body
    /// directly in the scope is no thing: it goes where its body does.
    func mover(of owner: UUID, in scope: UUID?, known: Things) -> Thing? {
        if let thing = known.thing(holding: owner, in: scope) { return thing }
        guard let placed = known.thing(placing: owner, in: scope), !placed.isRepeated else { return nil }
        return placed.thing
    }

    /// The things directly in `scope` that are drawn.
    func shown(in scope: UUID?, known: Things) -> Set<Thing> {
        var beside = Set<Thing>()
        for part in model.parts where !part.isSketch {
            guard let feature = evaluation.featureIDs[part.id], let other = mover(of: feature, in: scope, known: known)
            else { continue }
            beside.insert(other)
        }
        return beside
    }

    /// What a drag begun on the solid drawn for `owner` moves, and the part
    /// it is moved in, with `scope` the part being worked in. A solid is
    /// never pressed for nothing:
    ///
    /// - In the part being worked in, the thing of it the solid belongs to.
    /// - Outside it, the thing of the nearest part around it that does hold
    ///   the solid: with a body of one part active, a body of the part
    ///   around is dragged all the same.
    /// - And where that thing is a part alone where it is, with nothing
    ///   beside it to be moved against, what the solid belongs to inside
    ///   it, and so on inward: an assembly that is all the document holds
    ///   has its own things dragged, not itself across empty space.
    ///
    /// Nil for what is no thing anywhere: a sketch, a copy a pattern places
    /// of a body beside it.
    func dragged(by owner: UUID, workingIn scope: UUID?, known: Things) -> (thing: Thing, scope: UUID?)? {
        var scope = scope
        var thing = mover(of: owner, in: scope, known: known)
        while thing == nil, let inner = scope {
            scope = known.scope(of: .part(inner))
            thing = mover(of: owner, in: scope, known: known)
        }
        guard var thing else { return nil }
        while case let .part(part) = thing, shown(in: scope, known: known).count == 1,
              let inside = mover(of: owner, in: part, known: known) {
            (thing, scope) = (inside, part)
        }
        return (thing, scope)
    }

    /// The button went down on the canvas. True when it is on a solid,
    /// which makes the drag that follows a move of the thing the solid
    /// belongs to (`dragged`) rather than the rectangle that selects: that
    /// is for a drag begun on nothing. Nothing moves until the pointer has
    /// traveled (see `thingDrag`).
    func thingPress(at point: CGPoint, in size: CGSize, contents: DocumentContents) -> Bool {
        thingHold = nil
        let ray = viewpoint.ray(through: point, in: size, model: model)
        let known = contents.things
        guard let (thing, scope, hit) = thingPressed(along: ray, contents: contents, known: known) else { return false }
        // Anchored, it stays, and says what by.
        let geometry = evaluation.mates
        var fixedBy: String?
        if let anchor = contents.anchors(in: scope)[thing], let name = contents.feature(anchor)?.label {
            fixedBy = "\(known.label(of: thing)) is anchored: delete \(name) to move it."
        }
        let projection = viewpoint.screenProjection(in: size, model: model)
        guard var hold = self.hold(
            on: thing, in: scope, contents: contents, known: known, geometry: geometry,
            grip: SIMD3<Double>(ray.origin + ray.direction * hit.distance), normal: SIMD3<Double>(-projection.forward),
            pressedAt: point, evenAlone: true
        ) else { return false }
        hold.fixedBy = fixedBy
        hold.pressed = hit.element.map { (hit.partID, $0) }
        thingHold = hold
        loadLandmarks(for: hold)
        return true
    }

    /// Whether a finger here is on a solid that `thingPress` would take hold
    /// of and could move: on one that is anchored it slides the view. It
    /// changes nothing.
    func thingHolds(at point: CGPoint, in size: CGSize, contents: DocumentContents) -> Bool {
        let ray = viewpoint.ray(through: point, in: size, model: model)
        guard let (thing, scope, _) = thingPressed(along: ray, contents: contents, known: contents.things) else { return false }
        return contents.anchors(in: scope)[thing] == nil
    }

    /// The thing that a press along a line of sight would drag, the part it
    /// is directly in, and the face it was pressed on.
    private func thingPressed(
        along ray: DimensionalRay, contents: DocumentContents, known: Things
    ) -> (thing: Thing, scope: UUID?, hit: DimensionalHit)? {
        // Drag Parts off on the rail: a press only picks it.
        guard dragsParts, editing == nil, !hasTool, planePick == nil, placedDecal == nil, ruler == nil,
              let hit = model.firstFace(hitBy: ray), let owner = evaluation.featureIDs[hit.partID],
              let (thing, scope) = dragged(by: owner, workingIn: scope(in: contents), known: known)
        else { return nil }
        // A fastener on a seat follows the edge it sits on, and one in a
        // Hole feature's holes the holes: neither is dragged off.
        if case let .body(base) = thing, case let .fastener(fastener) = contents.feature(base)?.kind,
           fastener.seat != nil || fastener.holes != nil { return nil }
        return (thing, scope, hit)
    }

    /// A hold on `thing`, which is directly in `scope`, taken at `grip`:
    /// what its mates keep it to, what goes along with it, and the solids
    /// about it that it could be lined up with, which are still to be read
    /// (`loadLandmarks`). A drag of the thing itself has one, and so has a
    /// drag of it by a handle of its gizmo (PlacementGizmo.swift). Nil
    /// where the scope holds nothing else to line it up with, unless it is
    /// wanted `evenAlone`: a thing dragged by hand goes where it is dragged
    /// with nothing beside it too, and has the origin planes to come to.
    func hold(
        on thing: Thing, in scope: UUID?, contents: DocumentContents, known: Things, geometry: MateGeometry,
        grip: SIMD3<Double>, normal: SIMD3<Double>, pressedAt point: CGPoint, evenAlone: Bool = false
    ) -> ThingHold? {
        // What is drawn, by the thing of the scope it belongs to.
        var beside = Set<Thing>()
        var outside = Set<Int>()
        for part in model.parts where !part.isSketch {
            guard let feature = evaluation.featureIDs[part.id] else { continue }
            if let other = mover(of: feature, in: scope, known: known) {
                beside.insert(other)
            } else if known.thing(of: feature) != nil {
                outside.insert(part.id)
            }
        }
        // A handle of the gizmo lines its thing up only where there is
        // something beside it to line up with.
        guard beside.count > 1 || evenAlone else { return nil }
        var hold = ThingHold(
            thing: thing, label: known.label(of: thing), scope: scope, base: contents, known: known,
            placement: known.placement(of: thing), frame: known.frame(of: thing),
            grip: grip, normal: normal, pressedAt: point, outside: outside
        )
        hold.sources = evaluation.partSources
        hold.shownBy = evaluation.featureIDs
        // What its mates keep it to, and what is held to it and goes along.
        var followers = Set<Thing>()
        if !geometry.isEmpty {
            hold.geometry = geometry
            hold.kept = contents.kept(of: thing, with: geometry, standings: evaluation.states.compactMapValues(\.mate))
            followers = contents.followers(of: thing, with: geometry)
        }
        hold.aside = followers
        hold.drawn = heldDrawing(of: thing, in: scope, known: known, followers: followers)
        // The solids that are its own, and the box each solid fills.
        var whole = DimensionalBounds()
        for part in model.parts where !part.isSketch && !part.localMesh.vertices.isEmpty {
            guard let feature = evaluation.featureIDs[part.id] else { continue }
            let box = part.bounds
            let owner = known.thing(holding: feature, in: scope)
            if owner == thing {
                hold.parts.insert(part.id)
                whole.expand(to: box.min)
                whole.expand(to: box.max)
            } else if hold.drawn.carried[part.id] != nil || hold.drawn.repeated[part.id] != nil || hold.drawn.own.contains(part.id) {
                // It goes where this goes, held to it or a copy of what
                // goes: nothing to be lined up with.
                hold.carried.insert(part.id)
            } else {
                hold.boxes[part.id] = box
                // What is outside the scope is no thing of it, and has no
                // origin to line up with.
                if let owner {
                    hold.owners[part.id] = owner.id
                    if hold.datums[owner.id] == nil {
                        hold.datums[owner.id] = Landmark.origin(at: known.standing(of: owner), of: owner.id)
                    }
                }
            }
        }
        hold.center = SIMD3<Double>(whole.center)
        hold.size = max(Double(whole.radius), 1e-3)
        hold.ownDatums = Landmark.origin(at: known.standing(of: thing), of: thing.id).centered(on: hold.center)
        hold.scopeDatums = Landmark.origin(at: known.interior(of: scope))
        return hold
    }

    /// What `thing` is drawn as, and what of its `followers` each solid or
    /// sketch drawn is of. The copies a pattern of bodies places are drawn
    /// for the pattern, which is no thing: those of a pattern inside a
    /// part that moves go with the part, and those of a body that moves,
    /// by a pattern beside it, as the build will then place them. The
    /// screws in a moved thing's holes go with it too, though each is a
    /// thing of its own.
    func heldDrawing(of thing: Thing, in scope: UUID?, known: Things, followers: Set<Thing>) -> HeldDrawing {
        var drawn = HeldDrawing(thing: thing)
        for part in model.parts {
            guard let feature = evaluation.featureIDs[part.id] else { continue }
            var owner = known.thing(holding: feature, in: scope)
            if owner == nil, let placed = known.thing(placing: feature, in: scope) {
                guard placed.thing == thing || followers.contains(placed.thing) else { continue }
                if placed.isRepeated {
                    // The copy is a solid of what the pattern repeats,
                    // moved: by what, in the document, is the pattern's
                    // doing, as the build has it.
                    guard let about = evaluation.copyMoves[part.id] else { continue }
                    drawn.repeated[part.id] = (placed.thing, about.matrix, about.inverse.matrix)
                    continue
                }
                owner = placed.thing
            }
            // A fastener in the holes of one of them, or on an edge of
            // it, is built where those are: it goes as that thing does.
            for _ in 0..<8 {
                guard let rider = owner, rider != thing, !followers.contains(rider),
                      let carrier = known.thing(carrying: rider, in: scope) else { break }
                owner = carrier
            }
            if owner == thing {
                drawn.own.insert(part.id)
            } else if let owner, followers.contains(owner) {
                drawn.carried[part.id] = owner
            }
        }
        return drawn
    }

    /// Draws what is held moved by `delta`, in the document, and what goes
    /// along where `contents` puts it, by the canvas alone: the model drawn
    /// is the one built at the press until the move is let go and built.
    /// `settled` where its mates may have put the thing itself elsewhere,
    /// which `contents` then says.
    func showHeld(
        _ drawn: HeldDrawing, by delta: Placement, known: Things, settled: Bool = false,
        contents: () -> DocumentContents
    ) {
        var shown = [Int: simd_float4x4]()
        let settles = settled && drawn.thing != nil
        let follows = !drawn.carried.isEmpty || drawn.repeated.values.contains { $0.of != drawn.thing }
        let now = settles || follows ? contents().things : nil
        func move(of thing: Thing) -> simd_float4x4 {
            guard let now else { return delta.matrix }
            return now.standing(of: thing).then(known.standing(of: thing).inverse).matrix
        }
        let own = settles ? drawn.thing.map(move) ?? delta.matrix : delta.matrix
        if own != matrix_identity_float4x4 {
            for part in drawn.own { shown[part] = own }
        }
        var moves = [Thing: simd_float4x4]()
        for (part, owner) in drawn.carried {
            if moves[owner] == nil { moves[owner] = move(of: owner) }
            shown[part] = moves[owner]
        }
        for (part, copy) in drawn.repeated {
            var moved = own
            if copy.of != drawn.thing {
                if moves[copy.of] == nil { moves[copy.of] = move(of: copy.of) }
                moved = moves[copy.of] ?? own
            }
            if moved != matrix_identity_float4x4 { shown[part] = copy.about * moved * copy.back }
        }
        if shown != draggedParts { draggedParts = shown }
    }

    /// The hold whose snaps are shown and kept: of the thing in hand, or of
    /// the thing a handle of its gizmo is moving.
    var snapHold: ThingHold? {
        if let hold = thingHold, hold.isMoving { return hold }
        return gizmoHold?.thing
    }

    /// How many of the solids nearest a thing are read for what it can be
    /// lined up with when it is pressed. The one under the pointer is read
    /// when the pointer gets there, if it was not among them.
    static let landmarkNeighbors = 400

    /// Reads, in the background, what the held thing and the solids about
    /// it can be lined up with, and gives it to the hold if that is still
    /// the one held. Asked for at the press, before anything has moved:
    /// the solids are then as the model drawn has them.
    func loadLandmarks(for hold: ThingHold, also wanted: Set<Int> = []) {
        let sources = evaluation.partSources
        var asked = wanted
        if hold.own == nil {
            asked.formUnion(hold.parts)
            // The nearest first, by how far their boxes are from its middle.
            let center = SIMD3<Float>(hold.center)
            let nearest = hold.boxes.sorted {
                simd_distance($0.value.center, center) - $0.value.radius < simd_distance($1.value.center, center) - $1.value.radius
            }
            asked.formUnion(nearest.prefix(Self.landmarkNeighbors).map(\.key))
        }
        let features = Set(asked.compactMap { sources[$0]?.feature })
        guard !features.isEmpty else { return }
        let evaluator = evaluator
        Task { [weak self] in
            let built = await evaluator.landmarks(of: features)
            // Still the one held, by itself or by its gizmo.
            let byGizmo = self?.gizmoHold?.thing?.id == hold.id
            guard let self, var current = byGizmo ? self.gizmoHold?.thing : self.thingHold, current.id == hold.id
            else { return }
            var own = [Landmark]()
            var complete = true
            for part in asked {
                guard let source = sources[part], let found = built[source.feature] else {
                    if hold.parts.contains(part) { complete = false }
                    continue
                }
                // The same solid the model drawn was made from, or what is
                // known of where it stood does not apply to it.
                guard found.info == source.info else {
                    if hold.parts.contains(part) { complete = false }
                    continue
                }
                let landmarks = found.landmarks.placed(by: source.placement ?? .identity).landmarks(part: part)
                if hold.parts.contains(part) {
                    own += landmarks
                } else {
                    current.others[part] = landmarks
                }
            }
            if current.own == nil, complete, !own.isEmpty { current.own = own.centered(on: current.center) }
            if byGizmo { self.gizmoHold?.thing = current } else { self.thingHold = current }
        }
    }

    /// How near, in points on screen, something has to come to being lined
    /// up for the thing to go the rest of the way.
    static let snapReach: Float = 8

    /// What the held thing lines up with where the pointer has it, given
    /// the move a plain drag asks for: the move that lines it up, and what
    /// with. Nil when there is nothing read yet to line it up by. `handle`
    /// is what a handle of its gizmo keeps the move to, which goes before
    /// its mates and before any snap; `lands` is whether the face under
    /// the pointer is one to be laid on, which it is not for a handle that
    /// stands off from the thing.
    func snapped(
        _ hold: inout ThingHold, seed: Placement, ray: DimensionalRay, in size: CGSize,
        handle: [PlacementCondition] = [], lands: Bool = true
    ) -> SnapResult? {
        guard let ask = snapAsk(hold, seed: seed, ray: ray, in: size, handle: handle, lands: lands) else { return nil }
        let (result, over) = ask.run()
        if let over, hold.others[over] == nil { loadLandmarks(for: hold, also: [over]) }
        return result
    }

    /// What `snapped` asks, read on the main actor, to be worked out
    /// anywhere.
    func snapAsk(
        _ hold: ThingHold, seed: Placement, ray: DimensionalRay, in size: CGSize,
        handle: [PlacementCondition] = [], lands: Bool = true
    ) -> SnapAsk? {
        guard let own = hold.own else { return nil }
        let projection = viewpoint.screenProjection(in: size, model: model)
        let at = SIMD3<Float>(seed.place(hold.grip))
        let reach = Double(Self.snapReach / max(projection.pointsPerUnit(at: at), 1e-9))
        var query = SnapQuery(
            moving: own + hold.ownDatums, fixed: [], grip: hold.grip, center: hold.center, size: hold.size, seed: seed,
            rayOrigin: SIMD3<Double>(ray.origin), rayDirection: SIMD3<Double>(ray.direction),
            pressed: hold.pressed, reach: reach, held: hold.snaps
        )
        query.landing = hold.landing
        query.kept = handle + hold.kept
        return SnapAsk(
            query: query, model: lands ? model : nil, ray: ray, ignoring: hold.parts.union(hold.carried),
            sources: evaluation.partSources, middle: SIMD3<Float>(seed.place(hold.center)),
            near: Float(hold.size + reach * 4), boxes: hold.boxes, others: hold.others, owners: hold.owners,
            datums: hold.datums, scopeDatums: hold.scopeDatums
        )
    }

    /// The pointer moved with a solid pressed, or let go of it. `snaps` is
    /// off while the key that lets it go anywhere is down, and it lines up
    /// with nothing while Snap on the rail is off (`snapsParts`); `keeps` is on
    /// at a release with the key that keeps what it is lined up with,
    /// unasked, down.
    func thingDrag(to point: CGPoint, in size: CGSize, ended: Bool, snaps: Bool = true, keeps: Bool = false) {
        guard var hold = thingHold else { return }
        if !hold.isMoving {
            guard hypot(point.x - hold.pressedAt.x, point.y - hold.pressedAt.y) >= Self.thingDragThreshold else {
                if ended { thingHold = nil }
                return
            }
            // Anchored: nothing moves, and it says what by.
            if let fixedBy = hold.fixedBy {
                status = fixedBy
                thingHold = nil
                return
            }
            // Mated, it is moved with what its mates join it to, by all
            // of them at once: any of them may be drawn moved.
            if let solver = hold.base.assemblyDrag(
                of: hold.thing, at: hold.grip, size: hold.size, with: hold.geometry,
                standings: evaluation.states.compactMapValues(\.mate)
            ) {
                hold.solver = solver
                hold.drawn = heldDrawing(
                    of: hold.thing, in: hold.scope, known: hold.known,
                    followers: Set(solver.things).subtracting([hold.thing]).union(hold.aside)
                )
            }
            hold.isMoving = true
            thingHold = hold
            mateOffer = nil
        }
        // Where the pointer's line of sight meets the plane it slides in.
        let ray = viewpoint.ray(through: point, in: size, model: model)
        let origin = SIMD3<Double>(ray.origin), direction = SIMD3<Double>(ray.direction)
        let facing = simd_dot(direction, hold.normal)
        if abs(facing) > 1e-4 {
            let now = origin + direction * (simd_dot(hold.grip - origin, hold.normal) / facing)
            var seed = Placement(position: now - hold.grip)
            var delta = seed
            // Whether it may be lined up with what is about it: not while
            // the drag has moved something that was not held to it, which
            // is then no longer where it was read to be.
            var alone = true
            if let solver = hold.solver {
                // The point taken hold of under the pointer, as far as the
                // mates let all of them go.
                solver.pull(origin: origin, direction: direction)
                hold.freeMoves = solver.moves
                delta = solver.moves[hold.thing] ?? .identity
                seed = delta
                alone = hold.leavesTheRestBe(solver.moves)
            } else if !hold.kept.isEmpty {
                // Let go anywhere, or with nothing lined up yet, it still
                // goes only where its mates allow.
                delta = PlacementSolver.solve(
                    hold.kept, from: delta, anchor: hold.grip,
                    pull: PlacementPull(own: hold.grip, origin: origin, direction: direction), size: hold.size
                ).move
            }
            hold.free = delta
            hold.last = (point, size)
            // Lined up with what it is near, unless it is being let go
            // anywhere: worked out in the background while it moves, and
            // where it is let go, at once.
            let lines = snaps && snapsParts && alone
            hold.isFreed = !lines
            if ended {
                dropSnaps()
                if lines, let result = snapped(&hold, seed: seed, ray: ray, in: size) {
                    take(result, into: &hold)
                } else {
                    hold.delta = delta
                    hold.moves = hold.freeMoves
                    hold.snaps = []
                }
            } else {
                if lines, let ask = snapAsk(hold, seed: seed, ray: ray, in: size) {
                    let id = hold.id
                    snapLater(ask) { [weak self] result, over, latest in
                        guard let self, var current = thingHold, current.id == id, current.isMoving else { return }
                        if let over, current.others[over] == nil { loadLandmarks(for: current, also: [over]) }
                        guard !current.isFreed else { return }
                        // Overtaken, it is still taken where it lines the
                        // thing up and the pointer has hardly moved since.
                        let near = current.last.map { hypot($0.point.x - point.x, $0.point.y - point.y) <= CGFloat(Self.snapReach) } ?? false
                        if latest || (near && !result.snaps.isEmpty) {
                            take(result, into: &current)
                        } else if !current.snaps.isEmpty {
                            current.snaps = []
                            current.delta = current.free
                            current.moves = current.freeMoves
                        } else {
                            return
                        }
                        thingHold = current
                        showHeld(current)
                    }
                }
                // What it is lined up with holds it a moment, until the
                // lining up for where the pointer is now comes in.
                if !lines || hold.snaps.isEmpty || CACurrentMediaTime() - hold.snappedAt > Self.snapPatience {
                    hold.delta = delta
                    hold.moves = hold.freeMoves
                    hold.snaps = []
                }
                thingHold = hold
                showHeld(hold)
            }
        }
        guard ended else { return }
        thingHold = nil
        guard !hold.isStill else {
            draggedParts = [:]
            // Its mates would not let it go anywhere it was pulled.
            if hold.solver?.reached == false { status = "\(hold.label) is held where it is by its mates." }
            return
        }
        showHeld(hold)
        var changed = hold.contents
        // What it is lined up with, to be kept: asked of the user, unless
        // the key that keeps it unasked is down.
        var offer = hold.snaps.isEmpty ? nil : mateOffer(for: hold)
        var action = "Move \(hold.label)"
        if keeps, let kept = offer, kept.items.contains(where: { $0.isTicked && $0.mate != nil }) {
            kept.add(to: &changed)
            action = kept.action
            offer = nil
        }
        var took = false
        adoptsNewFeatures = false
        commit?(action) { document in
            // Only in the history the drag started from.
            guard document == hold.base else { return }
            document = changed
            took = true
        }
        adoptsNewFeatures = true
        guard took else {
            draggedParts = [:]
            preview(hold.base)
            return
        }
        keepDraggedUntilBuilt(changed)
        mateOffer = offer
        // Left selected, with its gizmo on it.
        subSelection = []
        switch hold.thing {
        case let .body(base):
            selectBody(containing: changed.body(containing: base)?.tip ?? base, in: changed)
        case let .part(id), let .instance(id):
            selection = [id]
        }
    }

    /// Whatever a drag on the model has hold of goes back to where it was,
    /// and the rest of the drag moves nothing. True when there was any.
    func putBackHeld() -> Bool {
        cancelDecalDrag() || cancelGizmoDrag() || cancelThingDrag() || cancelBlendDrag()
    }

    /// Escape with a thing held: it goes back, and the rest of the drag
    /// moves nothing. True when one was being moved.
    func cancelThingDrag() -> Bool {
        guard let hold = thingHold else {
            // Or with what it was lined up with on offer: that is let go.
            guard mateOffer != nil else { return false }
            mateOffer = nil
            return true
        }
        thingHold = nil
        guard hold.isMoving else { return false }
        dropSnaps()
        draggedParts = [:]
        return true
    }

    /// Takes what lining it up came to.
    func take(_ result: SnapResult, into hold: inout ThingHold) {
        // Coming into line with something it was not in line with is felt;
        // leaving it is not.
        if let solver = hold.solver {
            // Brought there by all of them at once, where the mates let it
            // come and nothing that was not held to it has to move for it;
            // otherwise it is lined up with nothing.
            guard !result.snaps.isEmpty, solver.bring(to: result.move), solver.reached, hold.leavesTheRestBe(solver.moves) else {
                hold.delta = hold.free
                hold.moves = hold.freeMoves
                hold.snaps = []
                return
            }
            hold.moves = solver.moves
        }
        if result.snaps.contains(where: { snap in !hold.snaps.contains { $0.isSame(as: snap) } }) { Haptics.alignment() }
        hold.delta = result.move
        hold.snaps = result.snaps
        hold.snappedAt = CACurrentMediaTime()
    }

    func showHeld(_ hold: ThingHold) {
        guard hold.solver != nil else {
            showHeld(hold.drawn, by: hold.delta, known: hold.known) { hold.contents }
            return
        }
        // Each thing where the mates have it, with the screws in its holes
        // and the copies a pattern places of it.
        let drawn = hold.drawn
        var shown = [Int: simd_float4x4]()
        let moves = hold.moves.mapValues(\.matrix)
        if let thing = drawn.thing, let own = moves[thing] {
            for part in drawn.own { shown[part] = own }
        }
        for (part, owner) in drawn.carried {
            if let move = moves[owner] { shown[part] = move }
        }
        for (part, copy) in drawn.repeated {
            if let move = moves[copy.of] { shown[part] = copy.about * move * copy.back }
        }
        if shown != draggedParts { draggedParts = shown }
    }

    /// Tab with a thing held over a face: the next of its faces is the one
    /// laid down. True when one was held.
    func nextSnapChoice() -> Bool {
        guard var hold = thingHold, hold.isMoving, let last = hold.last else { return false }
        hold.landing += 1
        thingHold = hold
        thingDrag(to: last.point, in: last.size, ended: false)
        return true
    }

    /// The faces and edges the held thing is lined up by, on it and on what
    /// it is lined up with: lit on the canvas while it is (`CanvasMoves.lit`).
    var snapElements: Set<DimensionalSubElement> {
        guard let hold = snapHold else { return [] }
        var lit = Set<DimensionalSubElement>()
        for snap in hold.snaps {
            for landmark in [snap.moving, snap.fixed] {
                if let element = landmark.element { lit.insert(DimensionalSubElement(objectID: landmark.part, element: element)) }
            }
        }
        return lit
    }

    /// The solids to draw fainter: while a thing is moved, those that are
    /// not in the part being worked in, which stay where they are.
    var partsOutsideScope: Set<Int> {
        guard movesThing, let hold = thingHold else { return [] }
        return hold.outside
    }
}

extension DocumentView {
    /// Whether the key that makes a drag from a solid select, as one from
    /// empty canvas does, is down: Shift.
    static var dragSelects: Bool {
        #if os(macOS)
        NSEvent.modifierFlags.contains(.shift)
        #else
        false
        #endif
    }
}

/// What a held thing is lined up by at one place of the pointer, read when
/// the pointer got there, to be worked out off the main actor while the
/// thing goes on being drawn where the pointer has it.
struct SnapAsk: Sendable {
    var query: SnapQuery
    /// The model drawn, to find what is under the pointer behind the thing;
    /// nil where nothing there is to be laid on.
    var model: DimensionalModel?
    var ray: DimensionalRay
    var ignoring: Set<Int>
    var sources: [Int: PartSource]
    /// About where its middle would be, and how near a solid's box has to
    /// come to it for the solid to be lined up with.
    var middle: SIMD3<Float>
    var near: Float
    var boxes: [Int: DimensionalBounds]
    var others: [Int: [Landmark]]
    var owners: [Int: UUID]
    var datums: [UUID: [Landmark]]
    var scopeDatums: [Landmark]

    /// The lining up, and the solid under the pointer.
    func run() -> (SnapResult, over: Int?) {
        var query = query
        if let model, let hit = model.firstFace(hitBy: ray, ignoring: ignoring), let element = hit.element,
           sources[hit.partID] != nil {
            query.over = (hit.partID, element)
        }
        // The solids near where it would be: those whose boxes it reaches.
        var fixed = [Landmark]()
        var about = Set<UUID>()
        for (part, box) in boxes {
            guard part == query.over?.part || simd_distance(box.center, middle) <= box.radius + near else { continue }
            if let landmarks = others[part] { fixed += landmarks }
            if let owner = owners[part] { about.insert(owner) }
        }
        // The origins of the scope and of the things about it, after
        // everything that is of a solid.
        fixed += scopeDatums
        for owner in about.sorted(by: { $0.uuidString < $1.uuidString }) { fixed += datums[owner] ?? [] }
        query.fixed = fixed
        return (Snapping.snap(query), query.over?.part)
    }
}

extension DocumentSession {
    /// How long, in seconds, what a held thing is lined up with keeps it
    /// there while the lining up for where the pointer has got to is being
    /// worked out. Past this it goes where the pointer is until that is in.
    static let snapPatience: CFTimeInterval = 0.1

    /// Works `ask` out off the main actor, one at a time: an ask made while
    /// one is under way waits, and is dropped for any made after it.
    /// `apply` has the result on the main actor, and whether it is for the
    /// latest ask.
    func snapLater(_ ask: SnapAsk, apply: @escaping @MainActor (SnapResult, Int?, Bool) -> Void) {
        snapAsks += 1
        let number = snapAsks
        let start = { [weak self] in
            guard let self else { return }
            snapWork = Task { [weak self] in
                let (result, over) = await Task.detached(priority: .userInitiated) { ask.run() }.value
                guard let self else { return }
                snapWork = nil
                apply(result, over, number == snapAsks)
                if let next = snapWaiting {
                    snapWaiting = nil
                    next()
                }
            }
        }
        if snapWork == nil { start() } else { snapWaiting = start }
    }

    /// Lets go of any lining up still to be worked out.
    func dropSnaps() {
        snapWaiting = nil
        snapAsks += 1
    }
}

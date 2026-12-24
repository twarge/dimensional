// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

// A thing dragged on the canvas, as the app's BodyDrag.swift has it but for lining up with what is
// near and for a part made active: the whole document is always what is worked in.
import DimensionalCore
import Foundation
import simd

/// What was built last, which a drag is of, and the part each node of its picture is of.
nonisolated(unsafe) var built: (contents: DocumentContents, evaluation: Evaluation)?
nonisolated(unsafe) var nodeParts = [Int]()
nonisolated(unsafe) var hold: Hold?

struct Hold {
    var thing: Thing, label: String, base: DocumentContents, known: Things, geometry: MateGeometry
    var placement: Placement, frame: Placement
    var grip: SIMD3<Double>, normal: SIMD3<Double>, size = 1.0
    var kept = [PlacementCondition](), solver: AssemblyDrag?
    var delta = Placement.identity, moves = [Thing: Placement]()
    // The parts drawn moved: its own, those that go along, and the copies a pattern places of either.
    var own = Set<Int>(), carried = [Int: Thing](), repeated = [Int: (of: Thing, about: simd_float4x4, back: simd_float4x4)]()

    var isStill: Bool { solver == nil ? delta.isIdentity : moves.isEmpty }
    var contents: DocumentContents {
        if solver != nil {
            var contents = base.placing(moves, known: known)
            if !geometry.isEmpty { contents.settle(with: geometry) }
            return contents
        }
        var contents = base
        contents.place(thing, at: frame.inverse.then(delta).then(frame).then(placement), known: known)
        if !geometry.isEmpty { contents.settle(since: base, with: geometry) }
        return contents
    }
    /// How far each part drawn has gone, in the document.
    var shown: [Int: simd_float4x4] {
        var shown = [Int: simd_float4x4](), found = [Thing: simd_float4x4]()
        let now = solver == nil && (!carried.isEmpty || repeated.values.contains { $0.of != thing }) ? contents.things : nil
        func move(_ other: Thing) -> simd_float4x4? {
            if solver != nil { return moves[other]?.matrix }
            if other == thing { return delta.matrix }
            if found[other] == nil { found[other] = now.map { $0.standing(of: other).then(known.standing(of: other).inverse).matrix } }
            return found[other]
        }
        for part in own { shown[part] = move(thing) }
        for (part, owner) in carried { shown[part] = move(owner) }
        for (part, copy) in repeated { if let m = move(copy.of) { shown[part] = copy.about * m * copy.back } }
        return shown
    }
}

func mover(of owner: UUID, in scope: UUID?, known: Things) -> Thing? {
    if let thing = known.thing(holding: owner, in: scope) { return thing }
    guard let placed = known.thing(placing: owner, in: scope), !placed.isRepeated else { return nil }
    return placed.thing
}

struct Refused: Error { var why: String? }

/// Takes hold of what the node `node` is of, at `grip`, seen from the way `normal` points.
func take(node: Int, grip: SIMD3<Double>, normal: SIMD3<Double>) throws -> Hold {
    guard let (contents, evaluation) = built, nodeParts.indices.contains(node), let owner = evaluation.featureIDs[nodeParts[node]] else { throw Refused() }
    let known = contents.things, geometry = evaluation.mates, parts = evaluation.model.parts.filter { !$0.isSketch }
    // The thing of the document it belongs to; and where that is alone, what is in it, and so on inward.
    var scope: UUID?
    guard var thing = mover(of: owner, in: nil, known: known) else { throw Refused() }
    while case let .part(part) = thing, let inside = mover(of: owner, in: part, known: known),
          Set(parts.compactMap { evaluation.featureIDs[$0.id].flatMap { mover(of: $0, in: scope, known: known) } }).count == 1 {
        (thing, scope) = (inside, part)
    }
    if let anchor = contents.anchors(in: scope)[thing], let name = contents.feature(anchor)?.label {
        throw Refused(why: "\(known.label(of: thing)) is anchored: delete \(name) to move it.")
    }
    if case let .body(base) = thing, case let .fastener(fastener) = contents.feature(base)?.kind, fastener.seat != nil || fastener.holes != nil {
        throw Refused(why: "\(known.label(of: thing)) goes where the holes it is in go.")
    }
    var hold = Hold(thing: thing, label: known.label(of: thing), base: contents, known: known, geometry: geometry,
                    placement: known.placement(of: thing), frame: known.frame(of: thing), grip: grip, normal: normal)
    let standings = evaluation.states.compactMapValues(\.mate)
    var followers = Set<Thing>()
    if !geometry.isEmpty {
        hold.kept = contents.kept(of: thing, with: geometry, standings: standings)
        followers = contents.followers(of: thing, with: geometry)
    }
    var whole = DimensionalBounds()
    for part in parts where !part.localMesh.vertices.isEmpty {
        if let feature = evaluation.featureIDs[part.id], known.thing(holding: feature, in: scope) == thing { whole.expand(to: part.bounds.min); whole.expand(to: part.bounds.max) }
    }
    hold.size = max(Double(whole.radius), 1e-3)
    if let solver = contents.assemblyDrag(of: thing, at: grip, size: hold.size, with: geometry, standings: standings) {
        hold.solver = solver
        followers.formUnion(solver.things); followers.remove(thing)
    }
    for part in parts {
        guard let feature = evaluation.featureIDs[part.id] else { continue }
        var owner = known.thing(holding: feature, in: scope)
        if owner == nil, let placed = known.thing(placing: feature, in: scope) {
            guard placed.thing == thing || followers.contains(placed.thing) else { continue }
            if placed.isRepeated {
                if let about = evaluation.copyMoves[part.id] { hold.repeated[part.id] = (placed.thing, about.matrix, about.inverse.matrix) }
                continue
            }
            owner = placed.thing
        }
        for _ in 0..<8 {
            guard let rider = owner, rider != thing, !followers.contains(rider), let carrier = known.thing(carrying: rider, in: scope) else { break }
            owner = carrier
        }
        if owner == thing { hold.own.insert(part.id) } else if let owner, followers.contains(owner) { hold.carried[part.id] = owner }
    }
    return hold
}

/// The pointer's line of sight is now this one.
func pull(_ hold: inout Hold, origin: SIMD3<Double>, direction: SIMD3<Double>) {
    let facing = simd_dot(direction, hold.normal)
    guard abs(facing) > 1e-4 else { return }
    if let solver = hold.solver {
        solver.pull(origin: origin, direction: direction)
        hold.moves = solver.moves; hold.delta = solver.moves[hold.thing] ?? .identity
        return
    }
    hold.delta = Placement(position: origin + direction * (simd_dot(hold.grip - origin, hold.normal) / facing) - hold.grip)
    if !hold.kept.isEmpty {
        hold.delta = PlacementSolver.solve(hold.kept, from: hold.delta, anchor: hold.grip,
            pull: PlacementPull(own: hold.grip, origin: origin, direction: direction), size: hold.size).move
    }
}

func tell(_ told: [String: Any]) { said = (try? JSONSerialization.data(withJSONObject: told, options: [.sortedKeys])) ?? Data() }
func three(_ p: UnsafePointer<Double>) -> SIMD3<Double> { SIMD3(p[0], p[1], p[2]) }

@_expose(wasm, "web_grab") @_cdecl("web_grab") public func webGrab(_ node: Int32, _ six: UnsafePointer<Double>) -> Int32 {
    hold = nil
    do {
        let taken = try take(node: Int(node), grip: three(six), normal: simd_normalize(three(six + 3)))
        hold = taken; tell(["held": taken.label, "mated": taken.solver != nil])
        return 1
    } catch { tell((error as? Refused)?.why.map { ["why": $0] } ?? [:]); return 0 }
}
/// `web_said` then has the move of each node that has gone anywhere, by its number.
@_expose(wasm, "web_pull") @_cdecl("web_pull") public func webPull(_ six: UnsafePointer<Double>) {
    guard var held = hold else { return tell([:]) }
    pull(&held, origin: three(six), direction: simd_normalize(three(six + 3))); hold = held
    let shown = held.shown; var moves = [String: Any]()
    for (node, part) in nodeParts.enumerated() { if let m = shown[part] { moves["\(node)"] = (0..<4).flatMap { c in (0..<4).map { m[c][$0] } } } }
    tell(["moves": moves])
}
/// Let go: the document has it there, `web_said` has the files that now read otherwise, and the answer is the new picture.
@_expose(wasm, "web_drop") @_cdecl("web_drop") public func webDrop(_ keeps: Int32) -> Int32 {
    guard let held = hold else { tell([:]); return 0 }
    hold = nil
    guard keeps == 1, !held.isStill else {
        tell(keeps == 1 && held.solver?.reached == false ? ["why": "\(held.label) is held where it is by its mates."] : [:]); return 0
    }
    let changed = held.contents, wrote = DocumentPackage(changed).files, before = DocumentPackage(held.base).files
    var differ = [String: Any]()
    for (path, data) in wrote where before[path] != data {
        let text = String(decoding: data, as: UTF8.self)
        let kept = files[path].flatMap { typed in before[path].flatMap { patched(String(decoding: typed, as: UTF8.self), from: String(decoding: $0, as: UTF8.self), to: text) } }
        differ[path] = kept ?? text; files[path] = Data((kept ?? text).utf8)
    }
    return make(["moved": held.label, "files": differ]) { changed }
}
/// `typed`, with the lines the move changes in the document's own text changed, and the rest, comments and all, left as
/// it was typed. Nil where one of them is not in it just so, once: the document's own text then takes its place.
func patched(_ typed: String, from old: String, to new: String) -> String? {
    var lines = typed.split(separator: "\n", omittingEmptySubsequences: false)
    let was = old.split(separator: "\n", omittingEmptySubsequences: false), now = new.split(separator: "\n", omittingEmptySubsequences: false)
    guard was.count == now.count else { return nil }
    for (a, b) in zip(was, now) where a != b {
        guard let at = lines.firstIndex(of: a), lines.lastIndex(of: a) == at else { return nil }
        lines[at] = b
    }
    return lines.joined(separator: "\n")
}

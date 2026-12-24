// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

private func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>, within tolerance: Double = 1e-6) -> Bool {
    simd_length(a - b) < tolerance
}

/// Mates: what each asks, and held things kept where they put them
/// (Mate.swift).
@Suite struct MateTests {
    /// A base 60 × 40 × 10 at the origin and a lid 30 × 20 × 5 beside it,
    /// and a pin, each a box or a cylinder standing by its own placement.
    private struct Bench {
        var contents = DocumentContents()
        var base: Feature, lid: Feature, pin: Feature

        init() {
            var block = Feature.Box()
            block.length = 60
            block.width = 40
            base = contents.add(.box(block), named: "Base")
            var cover = Feature.Box()
            cover.length = 30
            cover.width = 20
            cover.height = 5
            cover.placement = Placement(position: SIMD3(80, 0, 0))
            lid = contents.add(.box(cover), named: "Lid")
            var peg = Feature.Cylinder()
            peg.radius = 3
            peg.height = 12
            peg.placement = Placement(position: SIMD3(90, 50, 0))
            pin = contents.add(.cylinder(peg), named: "Pin")
        }

        /// A mate between two faces named for the look of it; what it is
        /// between is what the test says its ends are.
        mutating func mate(_ kind: Feature.Mate.Kind, _ held: String, _ target: String, named name: String) -> UUID {
            let mate = Feature.Mate(
                kind: kind, held: Feature.Mate.Reference(.face(FaceReference(held))),
                target: Feature.Mate.Reference(.face(FaceReference(target)))
            )
            return contents.add(.mate(mate), named: name).id
        }

        func place(_ id: UUID) -> Placement { contents.things.placement(of: .body(id)) }
    }

    private let up = SIMD3<Double>(0, 0, 1)
    /// The lid's underside and the base's top, each in its own thing's
    /// coordinates: a box's are those its placement is a move of.
    private var underside: DatumPrimitive { .plane(origin: .zero, normal: -up) }
    private var top: DatumPrimitive { .plane(origin: SIMD3(0, 0, 10), normal: up) }

    @Test func aHeldThingGoesWhereItsMatePutsItAndNoFurther() {
        var bench = Bench()
        let seat = bench.mate(.touching, "Lid.start", "Base.end", named: "Seat")
        let geometry: MateGeometry = [
            seat: MateEnds(held: .body(bench.lid.id), target: .body(bench.base.id), own: underside, onto: top, size: 36),
        ]
        let settled = bench.contents.settling(with: geometry)
        #expect(settled.standings[seat] == .met && settled.moved == [.body(bench.lid.id)])
        // Lifted onto the base, and left where it was otherwise.
        #expect(near(settled.contents.things.placement(of: .body(bench.lid.id)).position, SIMD3(80, 0, 10)))
        #expect(settled.freedom[.body(bench.lid.id)]?.count == 3)
        #expect(settled.contents.things.placement(of: .body(bench.base.id)) == bench.place(bench.base.id))

        // Settled, it is left alone, and so is one a millionth out, which
        // is what a saved number loses.
        let again = settled.contents.settling(with: geometry)
        #expect(!again.changed && again.standings[seat] == .met)
        var rounded = settled.contents
        rounded.place(.body(bench.lid.id), at: Placement(position: SIMD3(80, 0, 10.0000004)))
        #expect(!rounded.settling(with: geometry).changed)

        // A gap is a gap.
        if case var .mate(mate) = bench.contents.feature(seat)?.kind {
            mate.distance = 2
            bench.contents.features[bench.contents.features.firstIndex { $0.id == seat }!].kind = .mate(mate)
        }
        let apart = bench.contents.settling(with: geometry)
        #expect(near(apart.contents.things.placement(of: .body(bench.lid.id)).position, SIMD3(80, 0, 12)))
    }

    /// A lid that can slide on a base goes with the base when the base is
    /// moved, and does not slide back to where it was.
    @Test func whatIsHeldIsCarriedAlongWithWhatItIsHeldTo() {
        var bench = Bench()
        let seat = bench.mate(.touching, "Lid.start", "Base.end", named: "Seat")
        let geometry: MateGeometry = [
            seat: MateEnds(held: .body(bench.lid.id), target: .body(bench.base.id), own: underside, onto: top, size: 36),
        ]
        bench.contents.settle(with: geometry)
        let before = bench.contents
        // The base goes a hundred along and a quarter turn round.
        var moved = before
        moved.place(.body(bench.base.id), at: Placement(position: SIMD3(100, 0, 0), angle: 90))
        let carried = moved.settling(since: before, with: geometry)
        let lid = carried.contents.things.placement(of: .body(bench.lid.id))
        // Where the base's own move takes it: (80, 0, 10) turned about Z
        // and shifted.
        #expect(near(lid.position, SIMD3(100, 80, 10)))
        #expect(abs(lid.angle - 90) < 1e-9)
        // Without the document before, it only has to stay on the face,
        // which lifting does not ask of it at all.
        let left = moved.settling(with: geometry)
        #expect(near(left.contents.things.placement(of: .body(bench.lid.id)).position, SIMD3(80, 0, 10)))
        // Moved itself in the same edit, it is left where it was put.
        var both = moved
        both.place(.body(bench.lid.id), at: Placement(position: SIMD3(100, 20, 10), angle: 90))
        let kept = both.settling(since: before, with: geometry)
        #expect(near(kept.contents.things.placement(of: .body(bench.lid.id)).position, SIMD3(100, 20, 10)))
    }

    /// A pin in a hole and standing on the face about it: one turn left.
    @Test func twoMatesTogetherLeaveWhatBothLeave() {
        var bench = Bench()
        let seat = bench.mate(.touching, "Pin.start", "Base.end", named: "Seat")
        let bore = bench.mate(.coaxial, "Pin.side", "Base.hole", named: "Bore")
        let pin = Thing.body(bench.pin.id), base = Thing.body(bench.base.id)
        let geometry: MateGeometry = [
            seat: MateEnds(held: pin, target: base, own: underside, onto: top, size: 13),
            bore: MateEnds(
                held: pin, target: base, own: .cylinder(origin: .zero, axis: -up, radius: 3, span: nil),
                onto: .cylinder(origin: SIMD3(48, 10, 0), axis: up, radius: 3, span: nil), size: 13
            ),
        ]
        let settled = bench.contents.settling(with: geometry)
        #expect(settled.standings[seat] == .met)
        // Its direction is the one the face gave it already; its place is new.
        #expect(settled.standings[bore] == .met)
        #expect(near(settled.contents.things.placement(of: pin).position, SIMD3(48, 10, 10)))
        #expect(settled.freedom[pin]?.count == 1 && settled.freedom[pin]?.slides.isEmpty == true)
        // Which way round was not said: the nearer, against the hole's
        // axis as it happens, and written down.
        #expect(settled.decided == [bore])
        #expect(settled.contents.feature(bore)?.mate?.isFlipped == true)
        #expect(settled.contents.feature(seat)?.mate?.isFlipped == nil)
    }

    @Test func aMateThatCannotBeMetSaysByHowMuchAndTheOthersHold() {
        var bench = Bench()
        let seat = bench.mate(.touching, "Lid.start", "Base.end", named: "Seat")
        let again = bench.mate(.flush, "Lid.end", "Base.end", named: "Level")
        let lid = Thing.body(bench.lid.id), base = Thing.body(bench.base.id)
        let geometry: MateGeometry = [
            seat: MateEnds(held: lid, target: base, own: underside, onto: top, size: 36),
            // Its top level with the base's top as well: 5 mm it cannot find.
            again: MateEnds(held: lid, target: base, own: .plane(origin: SIMD3(0, 0, 5), normal: up), onto: top, size: 36),
        ]
        let settled = bench.contents.settling(with: geometry)
        #expect(settled.standings[seat] == .met)
        guard case let .conflict(_, distance) = settled.standings[again] else {
            Issue.record("the second is in conflict: \(String(describing: settled.standings[again]))")
            return
        }
        #expect(abs(distance - 5) < 1e-9)
        #expect(settled.standings[again]?.problem?.contains("5 mm out") == true)
        #expect(near(settled.contents.things.placement(of: lid).position, SIMD3(80, 0, 10)))

        // The same asked twice is met by the first.
        let also = bench.mate(.touching, "Lid.start", "Base.end", named: "Seat2")
        let twice: MateGeometry = [seat: geometry[seat]!, also: geometry[seat]!]
        let doubled = bench.contents.settling(with: twice)
        #expect(doubled.standings[seat] == .met && doubled.standings[also] == .redundant)
        #expect(doubled.standings[also]?.problem == nil && doubled.standings[again] == nil)

        // A face on a round one is not what Touching is between.
        let round: MateGeometry = [
            seat: MateEnds(held: lid, target: base, own: underside, onto: .cylinder(origin: .zero, axis: up, radius: 3, span: nil), size: 36),
        ]
        guard case .mismatch = bench.contents.settling(with: round).standings[seat] else {
            Issue.record("a plane on a cylinder is a mismatch")
            return
        }
    }

    /// Each thing after what it is held to; a mate that would have a thing
    /// follow itself round is left out, and says so.
    @Test func thingsAreTakenInOrderAndARingIsRefused() {
        var bench = Bench()
        // Written the wrong way round: the pin on the lid first, then the
        // lid on the base.
        let perch = bench.mate(.touching, "Pin.start", "Lid.end", named: "Perch")
        let seat = bench.mate(.touching, "Lid.start", "Base.end", named: "Seat")
        let pin = Thing.body(bench.pin.id), lid = Thing.body(bench.lid.id), base = Thing.body(bench.base.id)
        var geometry: MateGeometry = [
            perch: MateEnds(held: pin, target: lid, own: underside, onto: .plane(origin: SIMD3(0, 0, 5), normal: up), size: 13),
            seat: MateEnds(held: lid, target: base, own: underside, onto: top, size: 36),
        ]
        let settled = bench.contents.settling(with: geometry)
        #expect(near(settled.contents.things.placement(of: lid).position, SIMD3(80, 0, 10)))
        #expect(near(settled.contents.things.placement(of: pin).position, SIMD3(90, 50, 15)))
        #expect(bench.contents.followers(of: base, with: geometry) == [lid, pin])
        #expect(bench.contents.followers(of: lid, with: geometry) == [pin])
        #expect(bench.contents.followers(of: pin, with: geometry).isEmpty)

        // And the base on the pin: the last written closes the ring.
        let ring = bench.mate(.touching, "Base.start", "Pin.end", named: "Ring")
        geometry[ring] = MateEnds(held: base, target: pin, own: underside, onto: .plane(origin: SIMD3(0, 0, 12), normal: up), size: 73)
        let refused = bench.contents.settling(with: geometry)
        #expect(refused.standings[ring] == .ring)
        #expect(refused.standings[perch] == .met && refused.standings[seat] == .met)
        #expect(refused.contents.things.placement(of: base) == bench.place(bench.base.id))
    }

    @Test func aMateGoesWithEitherOfItsEnds() {
        var bench = Bench()
        let seat = bench.mate(.touching, "Lid.start", "Base.end", named: "Seat")
        let own = Feature.Mate(
            kind: .flush, held: Feature.Mate.Reference(.origin(.xy), of: bench.pin.id), target: Feature.Mate.Reference(.origin(.xy))
        )
        let level = bench.contents.add(.mate(own), named: "Level").id
        // Mates are no bodies and no things, and take nothing from what
        // they name.
        #expect(bench.contents.bodies.count == 3)
        #expect(bench.contents.things.things(in: nil) == [.body(bench.base.id), .body(bench.lid.id), .body(bench.pin.id)])
        #expect(bench.contents.feature(seat)?.inputs.isEmpty == true)

        var without = bench.contents
        without.remove([bench.pin.id])
        #expect(without.feature(level) == nil && without.feature(seat) != nil)
        without.remove([bench.base.id])
        #expect(without.feature(seat) == nil && without.feature(bench.lid.id) != nil)
    }

    /// A pin laid against the base's top: its axis level with the face
    /// and its side on it, by the least turn. And the lid by its
    /// underside against a pin that stays.
    @Test func aRoundThingGoesAgainstAFlatOne() {
        var bench = Bench()
        let rest = bench.mate(.tangent, "Pin.side", "Base.end", named: "Rest")
        var pin = Thing.body(bench.pin.id)
        let base = Thing.body(bench.base.id)
        let side = DatumPrimitive.cylinder(origin: .zero, axis: up, radius: 3, span: nil)
        var geometry: MateGeometry = [rest: MateEnds(held: pin, target: base, own: side, onto: top, size: 12)]
        var settled = bench.contents.settling(with: geometry)
        #expect(settled.standings[rest] == .met && settled.moved == [pin])
        var stands = settled.contents.things.standing(of: pin)
        // Lying down, a radius above the face, and no further along it
        // than it was.
        #expect(abs(stands.zAxis.z) < 1e-9 && near(stands.position, SIMD3(90, 50, 13)))
        // It rolls and slides over the face, and turns on it.
        #expect(settled.freedom[pin]?.count == 4 && settled.freedom[pin]?.slides.count == 2)
        // Settled again it stays; flipped, it is behind the face.
        #expect(!settled.contents.settling(with: geometry).changed)
        var behind = settled.contents
        behind.setMateFlipped(true, of: rest)
        #expect(near(behind.settling(with: geometry).contents.things.standing(of: pin).position, SIMD3(90, 50, 7)))

        // The lid's underside against a pin that lies along X, 20 up: the
        // pin is a radius under the face, which goes up to it.
        bench = Bench()
        pin = Thing.body(bench.pin.id)
        let lid = Thing.body(bench.lid.id)
        let roof = bench.mate(.tangent, "Lid.start", "Pin.side", named: "Roof")
        let along = DatumPrimitive.cylinder(origin: SIMD3(0, 0, 20), axis: SIMD3(1, 0, 0), radius: 3, span: nil)
        geometry = [roof: MateEnds(held: lid, target: pin, own: underside, onto: along, size: 30)]
        settled = bench.contents.settling(with: geometry)
        stands = settled.contents.things.standing(of: lid)
        #expect(settled.standings[roof] == .met && near(stands.position, SIMD3(80, 0, 23)) && near(stands.zAxis, up))
        #expect(settled.freedom[lid]?.count == 4)
        // Tangent is between a round thing and a flat one, and nothing else.
        let mate = Feature.Mate(kind: .tangent, held: .init(.origin(.origin)), target: .init(.origin(.origin)))
        #expect((try? mate.conditions(own: top, onto: underside, flipped: false)) == nil)
        #expect(Feature.Mate.kinds(own: side, onto: top) == [.tangent, .distance])
    }

    @Test func aDistanceKeepsTwoThingsSoFarApart() {
        // The lid's underside 4 above the base's top, facing it.
        var bench = Bench()
        let (base, lid, pin) = (Thing.body(bench.base.id), Thing.body(bench.lid.id), Thing.body(bench.pin.id))
        var gap = Feature.Mate(kind: .distance, held: .init(.face(FaceReference("Lid.start"))), target: .init(.face(FaceReference("Base.end"))))
        gap.distance = 4
        let above = bench.contents.add(.mate(gap), named: "Above").id
        // The pin's axis 5 off the base's top: lying down, on the side of
        // the face it is on, which is behind it.
        var off = Feature.Mate(kind: .distance, held: .init(.face(FaceReference("Pin.side"))), target: .init(.face(FaceReference("Base.end"))))
        off.distance = 5
        let beside = bench.contents.add(.mate(off), named: "Beside").id
        let side = DatumPrimitive.cylinder(origin: .zero, axis: up, radius: 3, span: nil)
        let geometry: MateGeometry = [
            above: MateEnds(held: lid, target: base, own: underside, onto: top, size: 30),
            beside: MateEnds(held: pin, target: base, own: side, onto: top, size: 12),
        ]
        var settled = bench.contents.settling(with: geometry)
        #expect(settled.standings[above] == .met && settled.standings[beside] == .met && settled.decided == [above, beside])
        #expect(near(settled.contents.things.standing(of: lid).position, SIMD3(80, 0, 14)))
        #expect(settled.freedom[lid]?.count == 3 && settled.freedom[pin]?.count == 4)
        var stands = settled.contents.things.standing(of: pin)
        #expect(abs(stands.zAxis.z) < 1e-9 && near(stands.position, SIMD3(90, 50, 5)))
        #expect(settled.contents.feature(above)?.mate?.isFlipped == false && settled.contents.feature(beside)?.mate?.isFlipped == true)
        #expect(!settled.contents.settling(with: geometry).changed)
        // Flipped, the pin is in front of the face, and the lid looks the
        // way the base's top does, its underside still 4 above it.
        var other = settled.contents
        other.setMateFlipped(false, of: beside)
        other.setMateFlipped(true, of: above)
        settled = other.settling(with: geometry)
        stands = settled.contents.things.standing(of: lid)
        #expect(near(settled.contents.things.standing(of: pin).position, SIMD3(90, 50, 15)))
        #expect(near(stands.zAxis, -up) && abs(stands.position.z - 14) < 1e-9)
        // The base held to the lid instead goes as far the other way.
        #expect(gap.turnedAbout(own: underside, onto: top, flipped: true)?.distance == -4)
        #expect(gap.turnedAbout(own: underside, onto: top, flipped: false)?.distance == 4)

        // Two axes run side by side, so far apart; two centers are so far
        // apart; a center is so far from an axis. Each the nearest way.
        let axis = DatumPrimitive.line(origin: .zero, direction: up, ends: nil)
        for (own, onto, freedom, at) in [
            (axis, axis, 3, simd_normalize(SIMD3<Double>(90, 50, 0)) * 15),
            (.point(.zero), .point(.zero), 5, simd_normalize(SIMD3<Double>(90, 50, 0)) * 15),
            (.point(.zero), axis, 5, simd_normalize(SIMD3<Double>(90, 50, 0)) * 15),
        ] as [(DatumPrimitive, DatumPrimitive, Int, SIMD3<Double>)] {
            bench = Bench()
            var apart = Feature.Mate(kind: .distance, held: .init(.origin(.z), of: bench.pin.id), target: .init(.origin(.z), of: bench.base.id))
            apart.distance = 15
            let id = bench.contents.add(.mate(apart), named: "Apart").id
            let pin = Thing.body(bench.pin.id)
            let ends: MateGeometry = [id: MateEnds(held: pin, target: .body(bench.base.id), own: own, onto: onto, size: 12)]
            let settled = bench.contents.settling(with: ends)
            #expect(settled.standings[id] == .met && settled.freedom[pin]?.count == freedom)
            #expect(near(settled.contents.things.standing(of: pin).position, at), "\(own) \(onto)")
            #expect(!settled.contents.settling(with: ends).changed)
        }
        // No way apart is one on the other.
        var none = Feature.Mate(kind: .distance, held: .init(.origin(.z)), target: .init(.origin(.z)))
        none.distance = 0
        #expect((try? none.conditions(own: axis, onto: axis, flipped: false))?.count == 2)
        if case .pointOnLine? = (try? none.conditions(own: axis, onto: axis, flipped: false))?.last {} else { Issue.record("not one line") }
        // What it is between: all but a curve.
        #expect(Feature.Mate.kinds(own: axis, onto: top) == [.distance])
        #expect(Feature.Mate.kinds(own: underside, onto: top) == [.touching, .flush, .parallel, .distance, .angle])
    }

    @Test func anAngleKeepsADirectionAtAnAngleToAnother() {
        // The lid sat on the base, and its long side at 30 degrees to the
        // base's: it turns on the base, the nearer way.
        var bench = Bench()
        let (base, lid) = (Thing.body(bench.base.id), Thing.body(bench.lid.id))
        let seat = bench.mate(.touching, "Lid.start", "Base.end", named: "Seat")
        var lean = Feature.Mate(kind: .angle, held: .init(.face(FaceReference("Lid.e1"))), target: .init(.face(FaceReference("Base.e1"))))
        lean.angle = 30
        let angle = bench.contents.add(.mate(lean), named: "Lean").id
        let front = DatumPrimitive.plane(origin: .zero, normal: SIMD3(0, -1, 0))
        let geometry: MateGeometry = [
            seat: MateEnds(held: lid, target: base, own: underside, onto: top, size: 30),
            angle: MateEnds(held: lid, target: base, own: front, onto: front, size: 30),
        ]
        var settled = bench.contents.settling(with: geometry)
        var stands = settled.contents.things.standing(of: lid)
        #expect(settled.standings[seat] == .met && settled.standings[angle] == .met)
        #expect(near(stands.zAxis, up) && abs(PlacementSolver.angle(stands.yAxis, SIMD3(0, 1, 0)) - .pi / 6) < 1e-9)
        #expect(settled.freedom[lid]?.count == 2 && settled.contents.feature(angle)?.mate?.isFlipped == false)
        #expect(!settled.contents.settling(with: geometry).changed)
        // Flipped, it is 30 degrees from the other way along: 150.
        var other = settled.contents
        other.setMateFlipped(true, of: angle)
        settled = other.settling(with: geometry)
        stands = settled.contents.things.standing(of: lid)
        #expect(abs(PlacementSolver.angle(stands.yAxis, SIMD3(0, 1, 0)) - 5 * .pi / 6) < 1e-9 && near(stands.zAxis, up))
        // A lid that stands nearly end for end is taken to be 30 from the
        // other way, where that has not been said.
        #expect(lean.nearerFlip(own: front.placed(by: Placement(position: .zero, axis: up, angle: 170)), onto: front) == true)
        // An angle is between two faces or two axes, and none at all is
        // one along the other.
        let axis = DatumPrimitive.line(origin: .zero, direction: up, ends: nil)
        #expect((try? lean.conditions(own: axis, onto: front, flipped: false)) == nil)
        lean.angle = 0
        if case .direction? = (try? lean.conditions(own: axis, onto: axis, flipped: false))?.first {} else { Issue.record("not along") }
    }

    @Test func aLockKeepsTwoThingsAsTheyStand() throws {
        var bench = Bench()
        let (base, lid) = (Thing.body(bench.base.id), Thing.body(bench.lid.id))
        let lock = bench.contents.add(.mate(.locked(bench.lid.id, to: bench.base.id)), named: "Lock").id
        let geometry: MateGeometry = [lock: MateEnds(held: lid, target: base, own: .point(.zero), onto: .point(.zero), size: 30)]
        // Made, it moves nothing, and has how they stand written down.
        var settled = bench.contents.settling(with: geometry)
        #expect(settled.standings[lock] == .met && settled.moved.isEmpty && settled.decided == [lock])
        #expect(settled.freedom[lid]?.count == 0)
        let relative = try #require(settled.contents.feature(lock)?.mate?.relative)
        #expect(near(relative.position, SIMD3(80, 0, 0)))
        bench.contents = settled.contents
        #expect(!bench.contents.settling(with: geometry).changed)
        #expect(bench.contents.script.contains("Lock = mateLocked([Lid, Base], position = [80, 0, 0])"))
        // The base moved and turned, the lid goes with it as one.
        let to = Placement(position: SIMD3(5, -20, 25), axis: up, angle: 90)
        bench.contents.place(base, at: to, known: bench.contents.things)
        settled = bench.contents.settling(with: geometry)
        let stands = settled.contents.things.standing(of: lid)
        #expect(settled.moved == [lid] && near(stands.position, SIMD3(5, 60, 25)) && near(stands.xAxis, SIMD3(0, 1, 0)))
        // The other way about it is the base that is kept to the lid, as
        // they stand.
        let turned = try #require(settled.contents.feature(lock)?.mate?.reversed.relative)
        #expect(near(turned.position, SIMD3(-80, 0, 0)))
        // A lock asks nothing of a face.
        #expect((try? Feature.Mate.locked(bench.lid.id, to: bench.base.id).conditions(own: top, onto: top, flipped: false)) == nil)

        // With the lid anchored, the base is the one that goes, and what
        // is written is still where the lid stands by the base.
        bench = Bench()
        let anchor = bench.contents.add(.mate(.anchored(bench.lid.id)), named: "Anchored").id
        let other = bench.contents.add(.mate(.locked(bench.lid.id, to: bench.base.id)), named: "Lock").id
        let ends: MateGeometry = [
            anchor: MateEnds(held: .body(bench.lid.id), target: nil, own: .point(.zero), onto: .point(.zero), size: 30),
            other: MateEnds(held: .body(bench.lid.id), target: .body(bench.base.id), own: .point(.zero), onto: .point(.zero), size: 30),
        ]
        settled = bench.contents.settling(with: ends)
        #expect(settled.standings[other] == .met && settled.moved.isEmpty)
        #expect(settled.contents.feature(other)?.mate?.relative.map { near($0.position, SIMD3(80, 0, 0)) } == true)
        #expect(!settled.contents.settling(with: ends).changed)
    }

    @Test func aWidthCentersOneThingBetweenTwoFaces() throws {
        // The base's long sides, 40 apart, and the lid's, 20 apart: the
        // lid goes to the middle, and no other way.
        var bench = Bench()
        let (base, lid, pin) = (Thing.body(bench.base.id), Thing.body(bench.lid.id), Thing.body(bench.pin.id))
        func side(_ y: Double, _ way: Double) -> DatumPrimitive { .plane(origin: SIMD3(0, y, 0), normal: SIMD3(0, way, 0)) }
        let between = try Feature.Mate.midway(side(0, -1), side(40, 1))
        let tab = try Feature.Mate.midway(side(0, -1), side(20, 1))
        #expect(between == side(20, -1) && tab == side(10, -1))
        #expect((try? Feature.Mate.midway(side(0, -1), top)) == nil)
        var centered = Feature.Mate(kind: .width, held: .init(.face(FaceReference("Lid.e1"))), target: .init(.face(FaceReference("Base.e1"))))
        centered.heldPair = .init(.face(FaceReference("Lid.e3")))
        centered.targetPair = .init(.face(FaceReference("Base.e3")))
        let middle = bench.contents.add(.mate(centered), named: "Middle").id
        // And the pin, by its axis, between the same two.
        var held = Feature.Mate(kind: .width, held: .init(.face(FaceReference("Pin.side"))), target: .init(.face(FaceReference("Base.e1"))))
        held.targetPair = .init(.face(FaceReference("Base.e3")))
        held.distance = 6
        let slot = bench.contents.add(.mate(held), named: "Slot").id
        let geometry: MateGeometry = [
            middle: MateEnds(held: lid, target: base, own: tab, onto: between, size: 30),
            slot: MateEnds(held: pin, target: base, own: .cylinder(origin: .zero, axis: up, radius: 3, span: nil), onto: between, size: 12),
        ]
        var settled = bench.contents.settling(with: geometry)
        #expect(settled.standings[middle] == .met && settled.standings[slot] == .met)
        #expect(near(settled.contents.things.standing(of: lid).position, SIMD3(80, 10, 0)) && settled.freedom[lid]?.count == 3)
        // The pin is 6 off the middle, the way the first wall looks, and
        // may stand or lie along the slot.
        #expect(near(settled.contents.things.standing(of: pin).position, SIMD3(90, 14, 0)) && settled.freedom[pin]?.count == 4)
        #expect(!settled.contents.settling(with: geometry).changed)
        // Flipped, the lid is end for end, and in the middle still.
        var other = settled.contents
        other.setMateFlipped(true, of: middle)
        settled = other.settling(with: geometry)
        let stands = settled.contents.things.standing(of: lid)
        #expect(abs(stands.place(SIMD3(0, 10, 0)).y - 20) < 1e-9 && near(stands.yAxis, SIMD3(0, -1, 0)))
        // It is no kind to change another to, and is changed to none.
        #expect(centered.kinds(between: geometry[middle]!) == [.width])
        #expect(!Feature.Mate.kinds(own: tab, onto: between).contains(.width))
    }

    @Test func aSymmetricMateKeepsTwoThingsMirrorImages() throws {
        // The pin's foot the image of the lid's corner in the part's YZ
        // plane: the lid is at 80 along, so the pin goes to 80 back.
        var bench = Bench()
        let (base, lid, pin) = (Thing.body(bench.base.id), Thing.body(bench.lid.id), Thing.body(bench.pin.id))
        var twin = Feature.Mate(kind: .symmetric, held: .init(.origin(.origin), of: bench.pin.id), target: .init(.origin(.origin), of: bench.lid.id))
        twin.about = .init(.origin(.yz))
        let mirror = bench.contents.add(.mate(twin), named: "Mirror").id
        let across = DatumPrimitive.plane(origin: .zero, normal: SIMD3(1, 0, 0))
        var geometry: MateGeometry = [
            mirror: MateEnds(held: pin, target: lid, own: .point(.zero), onto: .point(.zero), size: 12, about: across),
        ]
        var settled = bench.contents.settling(with: geometry)
        #expect(settled.standings[mirror] == .met && near(settled.contents.things.standing(of: pin).position, SIMD3(-80, 0, 0)))
        #expect(settled.freedom[pin]?.count == 3)
        // In a face of the base, 30 along it, the pin's axis the image of
        // an edge of the lid: one line, with a slide along it and a turn.
        let axis = DatumPrimitive.line(origin: .zero, direction: up, ends: nil)
        geometry[mirror] = MateEnds(
            held: pin, target: lid, own: axis, onto: axis, size: 12, about: .plane(origin: SIMD3(30, 0, 0), normal: SIMD3(1, 0, 0)),
            aboutThing: base
        )
        settled = bench.contents.settling(with: geometry)
        var stands = settled.contents.things.standing(of: pin)
        #expect(settled.standings[mirror] == .met && near(stands.position, SIMD3(-20, 0, 0)) && near(stands.zAxis, up))
        #expect(settled.freedom[pin]?.count == 2 && settled.contents.feature(mirror)?.mate?.isFlipped == false)
        // The base moved, the plane goes with it, and the pin to where
        // the lid is then shown.
        var moved = settled.contents
        moved.place(base, at: Placement(position: SIMD3(10, 0, 0)), known: moved.things)
        settled = moved.settling(with: geometry)
        #expect(settled.moved == [pin] && near(settled.contents.things.standing(of: pin).position, SIMD3(0, 0, 0)))
        // Two faces: the pin's looks the way the lid's is shown to, and
        // lies where that is.
        let face = DatumPrimitive.plane(origin: .zero, normal: SIMD3(-1, 0, 0))
        geometry[mirror] = MateEnds(held: pin, target: lid, own: face, onto: face, size: 12, about: across)
        settled = bench.contents.settling(with: geometry)
        stands = settled.contents.things.standing(of: pin)
        #expect(near(stands.xAxis, SIMD3(-1, 0, 0)) && abs(stands.position.x + 80) < 1e-9 && settled.freedom[pin]?.count == 3)
        // Two of a kind only, and in a flat thing; held to what is held to
        // the thing its plane is of, it is a ring.
        #expect((try? twin.conditions(own: axis, onto: face, flipped: false)) == nil)
        let seat = bench.mate(.touching, "Base.end", "Pin.end", named: "Seat")
        geometry[mirror] = MateEnds(held: pin, target: lid, own: .point(.zero), onto: .point(.zero), size: 12, about: top, aboutThing: base)
        geometry[seat] = MateEnds(held: base, target: pin, own: top, onto: top, size: 60)
        settled = bench.contents.settling(with: geometry)
        #expect(settled.standings.values.contains(.ring))
    }

    @Test func theKindsWithMoreToSayAreWrittenAndReadBack() throws {
        var bench = Bench()
        func face(_ name: String) -> Feature.Mate.Reference { .init(.face(FaceReference(name))) }
        var gap = Feature.Mate(kind: .distance, held: face("Lid.start"), target: face("Base.end"))
        gap.distance = 4
        gap.isFlipped = true
        _ = bench.contents.add(.mate(gap), named: "Gap")
        var lean = Feature.Mate(kind: .angle, held: face("Lid.e1"), target: face("Base.e1"))
        lean.angle = 30
        _ = bench.contents.add(.mate(lean), named: "Lean")
        var middle = Feature.Mate(kind: .width, held: face("Lid.e1"), target: face("Base.e1"))
        middle.heldPair = face("Lid.e3")
        middle.targetPair = face("Base.e3")
        middle.distance = 2
        _ = bench.contents.add(.mate(middle), named: "Middle")
        var slot = Feature.Mate(kind: .width, held: face("Pin.side"), target: face("Base.e1"))
        slot.targetPair = face("Base.e3")
        _ = bench.contents.add(.mate(slot), named: "Slot")
        var twin = Feature.Mate(kind: .symmetric, held: face("Pin.side"), target: .init(.origin(.z), of: bench.lid.id))
        twin.about = .init(.origin(.yz))
        _ = bench.contents.add(.mate(twin), named: "Twin")
        var lock = Feature.Mate.locked(bench.lid.id, to: bench.base.id)
        _ = bench.contents.add(.mate(lock), named: "Loose")
        lock.relative = Placement(position: SIMD3(80, 0, 2), axis: up, angle: 90)
        _ = bench.contents.add(.mate(lock), named: "Lock")

        let script = bench.contents.script
        #expect(script.contains("Gap = mateDistance([Lid.start, Base.end], distance = 4, flipped = true)"))
        #expect(script.contains("Lean = mateAngle([Lid.e1, Base.e1], angle = 30deg)"))
        #expect(script.contains("Middle = mateWidth([[Lid.e1, Lid.e3], [Base.e1, Base.e3]], offset = 2)"))
        #expect(script.contains("Slot = mateWidth([Pin.side, [Base.e1, Base.e3]])"))
        #expect(script.contains("Twin = mateSymmetric([Pin.side, origin(Lid, Z)], about = YZ)"))
        #expect(script.contains("Loose = mateLocked([Lid, Base])"))
        #expect(script.contains("Lock = mateLocked([Lid, Base], position = [80, 0, 2], axis = [0, 0, 1], angle = 90deg)"))

        let read = try DocumentContents(script: script)
        #expect(read.script == script)
        let mates = read.features.compactMap(\.mate)
        #expect(mates.map(\.kind) == [.distance, .angle, .width, .width, .symmetric, .locked, .locked])
        #expect(mates[0].distance == 4 && mates[0].isFlipped == true && mates[1].angle == 30 && mates[1].isFlipped == nil)
        #expect(mates[2].heldPair == face("Lid.e3") && mates[2].targetPair == face("Base.e3") && mates[2].distance == 2)
        #expect(mates[3].heldPair == nil && mates[3].targetPair == face("Base.e3"))
        #expect(mates[4].about == .init(.origin(.yz)))
        #expect(mates[5].relative == nil && mates[6].relative.map { near($0.position, SIMD3(80, 0, 2)) } == true)
        // A width has two faces to hold between, and a mirror its plane.
        #expect(throws: (any Error).self) { try DocumentContents(script: script.replacingOccurrences(of: ", [Base.e1, Base.e3]])", with: ", Base.e1])")) }
        #expect(throws: (any Error).self) { try DocumentContents(script: script.replacingOccurrences(of: ", about = YZ", with: "")) }
    }

    /// An arm pinned at its middle, flat, swings until its end hole is on
    /// the line of a slot, the nearer of the two ways there are; whichever
    /// of the two is asked first.
    @Test func anArmPinnedAtItsMiddleSwingsItsEndOntoALine() {
        let end = SIMD3<Double>(-40, 0, 0), wall = SIMD3<Double>(0, 1, 0)
        let slot: [PlacementCondition] = [
            .directionAcross(own: up, normal: wall), .pointOnPlane(own: end, at: .zero, normal: wall),
        ]
        let pinned: [PlacementCondition] = [
            .direction(own: up, onto: up), .pointOnLine(own: .zero, at: SIMD3(60, 20, 0), way: up),
            .pointOnPlane(own: .zero, at: .zero, normal: up),
        ]
        for conditions in [pinned + slot, slot + pinned] {
            let solution = PlacementSolver.solve(conditions, size: 80)
            #expect(!solution.hasConflict && solution.freedom.count == 0)
            #expect(near(solution.move.place(.zero), SIMD3(60, 20, 0)))
            #expect(near(solution.move.place(end), SIMD3(60 - 40 * (0.75).squareRoot(), 0, 0)))
        }
        // The end hole's axis is the middle's but for what a number
        // loses, and a turn about the pin is not spent on that: it swings.
        let rough: [PlacementCondition] = [
            .directionAcross(own: simd_normalize(SIMD3(3e-8, 2e-8, 1)), normal: wall), .pointOnPlane(own: end, at: .zero, normal: wall),
        ]
        let swung = PlacementSolver.solve(pinned + rough, size: 80)
        #expect(!swung.hasConflict && near(swung.move.place(end), SIMD3(60 - 40 * (0.75).squareRoot(), 0, 0)))
        // A direction a hair off where it is held is turned to it, and
        // the next held along it is met: not told it cannot be.
        let hair = Placement(position: .zero, rotation: simd_quatd(angle: 1.3e-7, axis: SIMD3(1, 0, 0)))
        let twice = PlacementSolver.solve([.direction(own: up, onto: up), .direction(own: -up, onto: -up)], from: hair)
        #expect(twice.states == [.met, .redundant])
        // Too far from the line to reach it, it says by how much.
        let far: [PlacementCondition] = [
            .direction(own: up, onto: up), .pointOnLine(own: .zero, at: SIMD3(60, 50, 0), way: up),
            .pointOnPlane(own: .zero, at: .zero, normal: up),
        ]
        let short = PlacementSolver.solve(far + slot, size: 80)
        #expect(short.states.last == .conflict(angle: 0, distance: 50) && near(short.move.place(.zero), SIMD3(60, 50, 0)))
    }

    @Test func matesAreWrittenAndReadBack() throws {
        var bench = Bench()
        _ = bench.mate(.touching, "Lid.start", "Base.end", named: "Seat")
        var bore = Feature.Mate(
            kind: .coaxial, held: Feature.Mate.Reference(.face(FaceReference("Pin.side"))),
            target: Feature.Mate.Reference(.edge(EdgeReference(a: FaceReference("Base.e1"), b: FaceReference("Base.end"))))
        )
        bore.isFlipped = true
        _ = bench.contents.add(.mate(bore), named: "Bore")
        var stop = Feature.Mate(
            kind: .flush, held: Feature.Mate.Reference(.origin(.yz), of: bench.lid.id), target: Feature.Mate.Reference(.origin(.yz))
        )
        stop.distance = 2.5
        _ = bench.contents.add(.mate(stop), named: "Stop")
        let made = bench.contents.instance(of: bench.lid.id, at: Placement(position: SIMD3(0, 60, 0)))
        let again = try #require(made)
        _ = bench.contents.add(.mate(Feature.Mate(
            kind: .touching, held: Feature.Mate.Reference(.face(FaceReference("Lid.start")), through: [again.id]),
            target: Feature.Mate.Reference(.face(FaceReference("Base.end")))
        )), named: "Seat2")

        let script = bench.contents.script
        #expect(script.contains("@cadmium(version = 1)"))
        #expect(script.contains("Seat = mateTouching([Lid.start, Base.end])"))
        #expect(script.contains("Bore = mateCoaxial([Pin.side, edge(Base.e1, Base.end)], flipped = true)"))
        #expect(script.contains("Stop = mateFlush([origin(Lid, YZ), YZ], offset = 2.5)"))
        #expect(script.contains("Seat2 = mateTouching([through(\(again.name), Lid.start), Base.end])"))

        let read = try DocumentContents(script: script)
        #expect(read.script == script)
        let mates = read.features.compactMap(\.mate)
        #expect(mates.map(\.kind) == [.touching, .coaxial, .flush, .touching])
        #expect(mates[1].isFlipped == true && mates[0].isFlipped == nil && mates[2].distance == 2.5)
        // The ids are the reader's own; what they name is the same.
        let lid = try #require(read.features.first { $0.name == "Lid" })
        #expect(mates[2].held.of == lid.id && mates[2].target.of == nil)
        let shown = try #require(read.features.first { $0.isInstance })
        #expect(mates[3].held.through == [shown.id])

        // A document of the format before has none, and reads as it is.
        let older = script.replacingOccurrences(of: "format = 7", with: "format = 6")
            .split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.contains("mate") }.joined(separator: "\n")
        let before = try DocumentContents(script: older)
        #expect(before.features.count(where: \.isMate) == 0 && before.features.count == read.features.count - 4)
    }

    /// In a part, the mates come after the things they hold, parts and all.
    @Test func inAPartMatesComeAfterWhatTheyName() throws {
        var bench = Bench()
        let fixture = bench.contents.group([bench.base.id, bench.lid.id], named: "Fixture")
        let clamp = bench.contents.group([bench.pin.id], named: "Clamp")
        bench.contents.move([clamp.id], into: fixture.id)
        let mate = Feature.Mate(
            kind: .flush, held: Feature.Mate.Reference(.origin(.xy), of: clamp.id), target: Feature.Mate.Reference(.origin(.xy))
        )
        let made = bench.contents.add(.mate(mate), named: "Level")
        bench.contents.features[bench.contents.features.count - 1].container = fixture.id
        // Put first, as a careless edit might: part order puts it right.
        let last = bench.contents.features.removeLast()
        bench.contents.features.insert(last, at: 0)
        let ordered = bench.contents.inPartOrder()
        let at = try #require(ordered.features.firstIndex { $0.id == made.id })
        #expect(ordered.features.firstIndex { $0.id == clamp.id }! < at)
        #expect(ordered.features.firstIndex { $0.id == fixture.id }! < at)
        #expect(ordered.features.firstIndex { $0.id == bench.pin.id }! < at)
        let read = try DocumentContents(script: ordered.script)
        #expect(read.script == ordered.script)
        #expect(read.features.last?.isMate == true)
    }
}

/// Mates as the evaluator finds them on the model it builds.
@Suite struct MateBuildingTests {
    /// The face of a built box that faces `way`, by name.
    private func face(_ way: SIMD3<Double>, of id: UUID, in evaluator: Evaluator) async throws -> FaceReference {
        let solid = try #require(await evaluator.builtSolid(of: id))
        let faces = try Kernel.landmarks(solid).faces
        let number = try #require(faces.firstIndex {
            if case let .plane(_, normal) = $0 { simd_dot(normal, way) > 0.99 } else { false }
        }) + 1
        return try #require(try Kernel.topology(solid).reference(toFace: number))
    }

    @Test func aLidFollowsTheBaseItSitsOnMadeTaller() async throws {
        var contents = DocumentContents()
        var block = Feature.Box()
        block.length = 60
        block.width = 40
        let base = contents.add(.box(block), named: "Base")
        var cover = Feature.Box()
        cover.length = 30
        cover.width = 20
        cover.height = 5
        cover.placement = Placement(position: SIMD3(80, 0, 0))
        let lid = contents.add(.box(cover), named: "Lid")
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let up = SIMD3<Double>(0, 0, 1)
        let mate = Feature.Mate(
            kind: .touching, held: Feature.Mate.Reference(.face(try await face(-up, of: lid.id, in: evaluator))),
            target: Feature.Mate.Reference(.face(try await face(up, of: base.id, in: evaluator)))
        )
        let seat = contents.add(.mate(mate), named: "Seat")

        // Built, its ends are known, and it is not met where the lid is.
        var built = await evaluator.evaluate(contents)
        #expect(built.states[seat.id]?.error == nil)
        let ends = try #require(built.mates[seat.id])
        #expect(ends.held == .body(lid.id) && ends.target == .body(base.id))
        #expect(built.states[seat.id]?.mate == .met)
        // Nothing is drawn for a mate, and the two boxes are as they were.
        #expect(built.model.parts.count(where: { !$0.isSketch }) == 2)
        contents.settle(with: built.mates)
        // A box stands by its middle: the base's top is at 5, and the lid's
        // middle half its own height above that.
        #expect(simd_length(contents.things.placement(of: .body(lid.id)).position - SIMD3(80, 0, 7.5)) < 1e-9)

        // Settled and built again, nothing more moves.
        built = await evaluator.evaluate(contents)
        #expect(!contents.settling(with: built.mates).changed)
        #expect(built.freedom[.body(lid.id)]?.count == 3)

        // The base made taller: its top is found where it now is, and the
        // lid goes up with it.
        block.height = 25
        contents.features[0].kind = .box(block)
        built = await evaluator.evaluate(contents)
        let lifted = contents.settling(with: built.mates)
        #expect(lifted.moved == [.body(lid.id)])
        #expect(simd_length(lifted.contents.things.placement(of: .body(lid.id)).position - SIMD3(80, 0, 15)) < 1e-9)

        // The base moved in an edit, with what the last build found: the
        // lid goes with it in the same step.
        contents = lifted.contents
        built = await evaluator.evaluate(contents)
        var moved = contents
        moved.place(.body(base.id), at: Placement(position: SIMD3(0, -30, 4)))
        moved.settle(since: contents, with: built.mates)
        #expect(simd_length(moved.things.placement(of: .body(lid.id)).position - SIMD3(80, -30, 19)) < 1e-9)
    }

    /// A base and a lid seated on it, built: the document, the three
    /// features and the evaluator that built them.
    private func seated() async throws -> (contents: DocumentContents, base: Feature, lid: Feature, seat: Feature, evaluator: Evaluator) {
        var contents = DocumentContents()
        var block = Feature.Box()
        block.length = 60
        block.width = 40
        block.corner = .identity
        let base = contents.add(.box(block), named: "Base")
        var cover = Feature.Box()
        cover.length = 30
        cover.width = 20
        cover.height = 5
        cover.corner = Placement(position: SIMD3(10, 10, 0))
        let lid = contents.add(.box(cover), named: "Lid")
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let up = SIMD3<Double>(0, 0, 1)
        let mate = Feature.Mate(
            kind: .touching, held: Feature.Mate.Reference(.face(try await face(-up, of: lid.id, in: evaluator))),
            target: Feature.Mate.Reference(.face(try await face(up, of: base.id, in: evaluator)))
        )
        let seat = contents.add(.mate(mate), named: "Seat")
        contents.settle(with: (await evaluator.evaluate(contents)).mates)
        return (contents, base, lid, seat, evaluator)
    }

    /// A slot cut across the base under the lid cuts the face the lid sits
    /// on in two: the mate is to both halves, which are one plane still.
    @Test func aMateHoldsToAFaceCutInTwo() async throws {
        var (contents, base, lid, seat, evaluator) = try await seated()
        var slot = Feature.Box()
        slot.length = 6
        slot.width = 60
        slot.height = 8
        slot.corner = Placement(position: SIMD3(22, -10, 6))
        let tool = contents.add(.box(slot), named: "Slot")
        let cut = contents.add(.boolean(Feature.Boolean(operation: .cut, target: base.id, tools: [tool.id])), named: "Cut")
        let built = await evaluator.evaluate(contents)
        #expect(built.failures == 0 && built.states[seat.id]?.error == nil)
        #expect(built.states[seat.id]?.references.values.contains(.many(2)) == true)
        let ends = try #require(built.mates[seat.id])
        #expect(ends.held == .body(lid.id) && ends.target == .body(base.id))
        guard case let .plane(origin, normal) = ends.onto else {
            Issue.record("the two halves are one plane: \(ends.onto)")
            return
        }
        #expect(abs(origin.z - 10) < 1e-9 && normal.z > 0.999)
        #expect(!contents.settling(with: built.mates).changed)
        #expect(built.states[seat.id]?.mate == .met)

        // A face the cut left is named after the tool, and is the base's
        // all the same: a mate to it is to the base, and goes where the
        // base goes.
        let solid = try #require(await evaluator.builtSolid(of: cut.id))
        let walls = try Kernel.landmarks(solid).faces
        let wall = try #require(walls.firstIndex {
            if case let .plane(at, normal) = $0 { normal.x > 0.99 && abs(at.x - 22) < 1e-9 } else { false }
        }) + 1
        let named = try #require(try Kernel.topology(solid).reference(toFace: wall))
        #expect(named.names.contains { $0.hasPrefix("Slot.") })
        let side = Feature.Mate(
            kind: .flush, held: Feature.Mate.Reference(.origin(.yz), of: lid.id), target: Feature.Mate.Reference(.face(named))
        )
        let stop = contents.add(.mate(side), named: "Stop")
        let again = await evaluator.evaluate(contents)
        #expect(again.states[stop.id]?.error == nil)
        #expect(again.mates[stop.id]?.target == .body(base.id))
        #expect(contents.followers(of: .body(base.id), with: again.mates) == [.body(lid.id)])
    }

    /// Merged into a document that has the same names, the features are
    /// renamed and given new ids: the mate's faces and things follow.
    @Test func aMateSurvivesItsFeaturesRenamed() async throws {
        var (contents, _, lid, _, evaluator) = try await seated()
        let level = Feature.Mate(
            kind: .flush, held: Feature.Mate.Reference(.origin(.yz), of: lid.id), target: Feature.Mate.Reference(.origin(.yz))
        )
        _ = contents.add(.mate(level), named: "Level")
        var both = contents
        both.merge(contents)
        #expect(both.features.map(\.name) == ["Base", "Lid", "Seat", "Level", "Base 2", "Lid 2", "Seat 2", "Level 2"])
        let second = try #require(both.features.first { $0.name == "Lid 2" })
        let under = try #require(both.features.first { $0.name == "Base 2" })
        let again = try #require(both.features.first { $0.name == "Seat 2" })
        let flat = try #require(both.features.first { $0.name == "Level 2" })
        #expect(again.mate?.sources == ["Lid 2", "Base 2"])
        #expect(flat.mate?.held.of == second.id && second.id != lid.id)

        let built = await evaluator.evaluate(both)
        #expect(built.failures == 0)
        #expect(built.mates[again.id]?.held == .body(second.id) && built.mates[again.id]?.target == .body(under.id))
        #expect(built.mates[flat.id]?.held == .body(second.id) && built.mates[flat.id]?.target == nil)
        // Written and read, each is still of its own.
        let read = try DocumentContents(script: both.script)
        #expect(read.script == both.script)
        // Renamed, what it is held by follows it.
        both.rename(second.id, to: "Cover")
        #expect(both.script.contains("Seat 2 = mateTouching([Cover."))
        #expect((await evaluator.evaluate(both)).mates[again.id]?.held == .body(second.id))
    }

    @Test func aMateWhoseFaceIsGoneIsLostAndHoldsNothing() async throws {
        var contents = DocumentContents()
        let base = contents.add(.box(Feature.Box()), named: "Base")
        var cover = Feature.Box()
        cover.corner = Placement(position: SIMD3(40, 0, 0))
        let lid = contents.add(.box(cover), named: "Lid")
        let mate = Feature.Mate(
            kind: .touching, held: Feature.Mate.Reference(.face(FaceReference("Lid.nowhere"))),
            target: Feature.Mate.Reference(.face(FaceReference("Base.nowhere")))
        )
        let seat = contents.add(.mate(mate), named: "Seat")
        let evaluator = Evaluator()
        let built = await evaluator.evaluate(contents)
        #expect(built.states[seat.id]?.error != nil && built.mates[seat.id] == nil)
        #expect(built.states[seat.id]?.references.values.contains(.lost) == true)
        #expect(!contents.settling(with: built.mates).changed)
        // The boxes are built and drawn all the same.
        #expect(built.states[base.id]?.error == nil && built.states[lid.id]?.error == nil)
        #expect(built.model.parts.count(where: { !$0.isSketch }) == 2)
    }

    /// In a part that stands somewhere turned, a mate is in the part's own
    /// coordinates, and an origin plane is the thing's own.
    @Test func inAPartAMateIsInThePartsCoordinates() async throws {
        var contents = DocumentContents()
        var block = Feature.Box()
        block.length = 60
        block.width = 40
        block.corner = .identity
        let base = contents.add(.box(block), named: "Base")
        var cover = Feature.Box()
        cover.length = 30
        cover.width = 20
        cover.height = 5
        cover.placement = Placement(position: SIMD3(80, 0, 0))
        let lid = contents.add(.box(cover), named: "Lid")
        let fixture = contents.group([base.id, lid.id], named: "Fixture")
        contents.place(.part(fixture.id), at: Placement(position: SIMD3(10, -30, 7), angle: 90))
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let solid = try #require(await evaluator.builtSolid(of: base.id))
        let faces = try Kernel.landmarks(solid).faces
        let number = try #require(faces.firstIndex { if case let .plane(_, n) = $0 { n.z > 0.99 } else { false } }) + 1
        let top = try #require(try Kernel.topology(solid).reference(toFace: number))
        // The lid's own XY plane, which is through its middle, on the base's top.
        let mate = Feature.Mate(
            kind: .touching, held: Feature.Mate.Reference(.origin(.xy), of: lid.id), target: Feature.Mate.Reference(.face(top))
        )
        let seat = contents.add(.mate(mate), named: "Seat")
        contents.features[contents.features.count - 1].container = fixture.id
        let built = await evaluator.evaluate(contents)
        #expect(built.states[seat.id]?.error == nil)
        let settled = contents.settling(with: built.mates)
        // Touching turns the lid's XY plane to face the base's top, so the
        // lid is on its back, its origin on the top: in the part's
        // coordinates, whatever the part's own place.
        let stands = settled.contents.things.placement(of: .body(lid.id))
        #expect(abs(stands.position.z - 10) < 1e-9)
        #expect(abs(simd_dot(stands.rotation.act(SIMD3(0, 0, 1)), SIMD3(0, 0, -1)) - 1) < 1e-9)
        // And flush leaves it the right way up.
        if case var .mate(flush) = contents.feature(seat.id)?.kind {
            flush.kind = .flush
            contents.features[contents.features.count - 1].kind = .mate(flush)
        }
        let level = contents.settling(with: (await evaluator.evaluate(contents)).mates)
        #expect(simd_length(level.contents.things.placement(of: .body(lid.id)).position - SIMD3(80, 0, 10)) < 1e-9)
        #expect(abs(level.contents.things.placement(of: .body(lid.id)).rotation.angle) < 1e-9)
    }

    /// A body begun on a face is kept to the face as it is dragged: slid
    /// over it, it goes all the way, and lifted off it, not at all.
    @Test func aBodyBegunOnAFaceIsDraggedOnlyOverIt() async throws {
        let contents = try DocumentContents(script: """
            Base = body() {
              block = box(length = 60, width = 40, height = 10, position = [30, 20, 5])
            }

            Lid = body(position = [0, 0, 10]) {
              top = sketch(on = Base.block.end) {
                e0 = line(start = [2, 2], end = [6, 2])
                e1 = line(start = [6, 2], end = [6, 6])
                e2 = line(start = [6, 6], end = [2, 6])
                e3 = line(start = [2, 6], end = [2, 2])
              }
              boss = extrude(top, length = 3)
            }
            """)
        func id(_ name: String) throws -> UUID { try #require(contents.features.first { $0.name == name }).id }
        let lid = Thing.body(try id("boss")), base = Thing.body(try id("block"))
        let built = await Evaluator().evaluate(contents)
        let kept = contents.kept(of: lid, with: built.mates, standings: [:])
        #expect(kept.count == 1)
        // Slid over the face it goes all the way, and lifted off it, not
        // at all.
        func goes(_ slide: SIMD3<Double>) -> SIMD3<Double> {
            PlacementSolver.solve(kept, from: Placement(position: slide), anchor: SIMD3(4, 4, 11)).move.position
        }
        #expect(simd_distance(goes(SIMD3(7, -3, 0)), SIMD3(7, -3, 0)) < 1e-9)
        #expect(simd_length(goes(SIMD3(0, 0, 5))) < 1e-9)
        #expect(contents.kept(of: base, with: built.mates, standings: [:]).isEmpty)
    }

    /// A body begun on a face of another stands on that face: its place
    /// is kept there, as a mate would keep it, and nothing built moves.
    @Test func aBodyBegunOnAFaceStandsOnIt() async throws {
        func text(height: Double, lid: String = "") -> String {
            """
            Base = body() {
              block = box(length = 60, width = 40, height = \(height), position = [30, 20, \(height / 2)])
            }

            Lid = body(\(lid)) {
              top = sketch(on = Base.block.end) {
                e0 = line(start = [2, 2], end = [6, 2])
                e1 = line(start = [6, 2], end = [6, 6])
                e2 = line(start = [6, 6], end = [2, 6])
                e3 = line(start = [2, 6], end = [2, 2])
              }
              boss = extrude(top, length = 3)
            }
            """
        }
        var contents = try DocumentContents(script: text(height: 10))
        func id(_ name: String) throws -> UUID { try #require(contents.features.first { $0.name == name }).id }
        let (block, top, boss) = (try id("block"), try id("top"), try id("boss"))
        let evaluator = Evaluator()
        var built = await evaluator.evaluate(contents)
        #expect(built.states[boss]?.error == nil)
        // The sketch on the face is what holds the body: its origin in the
        // plane of the base's top.
        let ends = try #require(built.mates[top])
        #expect(ends.held == .body(boss) && ends.target == .body(block))
        // As built, its origin is 10 under the face.
        #expect(ends.own == .point(SIMD3(0, 0, 10)))
        let before = built.model.bounds
        #expect(abs(Double(before.max.z) - 13) < 1e-4)
        let settled = contents.settling(with: built.mates)
        #expect(settled.moved == [.body(boss)] && settled.standings.isEmpty)
        #expect(simd_length(settled.contents.things.placement(of: .body(boss)).position - SIMD3(0, 0, 10)) < 1e-9)

        // Built where it now stands, the sketch is on the body's own XY
        // plane and the boss is where it was.
        contents = settled.contents
        #expect(contents.script.contains("Lid = body(position = [0, 0, 10])"))
        built = await evaluator.evaluate(contents)
        #expect(!contents.settling(with: built.mates).changed)
        #expect(built.mates[top]?.own == .point(.zero))
        #expect(simd_length(try #require(built.states[top]?.plane).position) < 1e-9)
        #expect(simd_length(built.model.bounds.max - before.max) < 1e-4)
        #expect(simd_length(built.model.bounds.min - before.min) < 1e-4)

        // The base made taller: the body goes up with the face.
        contents = try DocumentContents(script: text(height: 25, lid: "position = [0, 0, 10]"))
        built = await Evaluator().evaluate(contents)
        let lifted = contents.settling(with: built.mates)
        let lid = try #require(contents.features.first { $0.name == "boss" }).id
        #expect(lifted.moved == [.body(lid)])
        #expect(simd_length(lifted.contents.things.placement(of: .body(lid)).position - SIMD3(0, 0, 25)) < 1e-9)

        // Slid over the face it stays where it is put, and lifted off it
        // comes back down.
        var slid = lifted.contents
        slid.place(.body(lid), at: Placement(position: SIMD3(7, -3, 40)))
        slid.settle(with: built.mates)
        #expect(simd_length(slid.things.placement(of: .body(lid)).position - SIMD3(7, -3, 25)) < 1e-9)

        // A mate that would have its origin off the face cannot be met,
        // and says by how much; the sketch that seats it has no fault.
        var held = lifted.contents
        let level = Feature.Mate(
            kind: .flush, held: Feature.Mate.Reference(.origin(.xy), of: lid), target: Feature.Mate.Reference(.origin(.xy))
        )
        let mate = held.add(.mate(level), named: "Level")
        built = await Evaluator().evaluate(held)
        let down = held.settling(with: built.mates)
        if case let .conflict(_, distance)? = down.standings[mate.id] {
            #expect(abs(distance - 25) < 1e-9)
        } else {
            Issue.record("the mate is \(String(describing: down.standings[mate.id]))")
        }
        #expect(abs(down.contents.things.placement(of: .body(lid)).position.z - 25) < 1e-9)
        #expect(built.states[try #require(held.features.first { $0.name == "top" }).id]?.error == nil)
    }

    /// What is held to a face of a body begun on a face is held to the
    /// face where it is: the body's origin going to its seat takes
    /// nothing with it, since nothing built of the body moves.
    @Test func whatIsHeldToASeatedBodyStaysAsItsOriginGoesToItsSeat() async throws {
        var contents = try DocumentContents(script: """
        Base = body() {
          block = box(length = 60, width = 40, height = 10, position = [30, 20, 5])
        }

        Lid = body() {
          top = sketch(on = Base.block.end) {
            e0 = line(start = [2, 2], end = [6, 2])
            e1 = line(start = [6, 2], end = [6, 6])
            e2 = line(start = [6, 6], end = [2, 6])
            e3 = line(start = [2, 6], end = [2, 2])
          }
          boss = extrude(top, length = 3)
        }

        Cap = body(position = [20, 0, 13]) {
          cap = box(length = 4, width = 4, height = 2, position = [2, 2, 1])
        }

        Sits = mateTouching([Cap.cap.start, Lid.boss.end])
        Level = mateFlush([origin(Lid.boss, YZ), YZ])
        """)
        func id(_ name: String) throws -> UUID { try #require(contents.features.first { $0.name == name }).id }
        let (boss, cap, sits, level) = (try id("boss"), try id("cap"), try id("Sits"), try id("Level"))
        var built = await Evaluator().evaluate(contents)
        #expect(built.states[sits]?.error == nil && built.states[level]?.error == nil)
        // The lid's origin goes up onto the base, and the cap, which sits
        // on the lid where the lid was built, is left where it is. The
        // lid's own YZ plane is level with the part's as it was.
        let settled = contents.settling(with: built.mates)
        #expect(settled.moved == [.body(boss)])
        #expect(settled.standings[sits]?.isHolding == true && settled.standings[level]?.isHolding == true)
        #expect(simd_length(settled.contents.things.placement(of: .body(boss)).position - SIMD3(0, 0, 10)) < 1e-9)
        #expect(simd_length(settled.contents.things.placement(of: .body(cap)).position - SIMD3(20, 0, 13)) < 1e-9)
        // Built again, it is settled.
        contents = settled.contents
        built = await Evaluator().evaluate(contents)
        #expect(!contents.settling(with: built.mates).changed)
        #expect(built.states[sits]?.mate?.isHolding == true)

        // The lid slid over the face in an edit takes the cap with it.
        var slid = contents
        slid.place(.body(boss), at: Placement(position: SIMD3(0, 9, 10)))
        slid.settle(since: contents, with: built.mates)
        #expect(simd_length(slid.things.placement(of: .body(boss)).position - SIMD3(0, 9, 10)) < 1e-9)
        #expect(simd_length(slid.things.placement(of: .body(cap)).position - SIMD3(20, 9, 13)) < 1e-9)
    }

    /// A bar with a hole at each end, a peg, and the peg shown again: the
    /// peg goes into one hole and the bar's other hole over the second
    /// peg. The second peg is a thing of its own, where its own placement
    /// has it, so the bar is not sent after a peg that goes wherever the
    /// first one does.
    @Test func anInstanceOfABodyStaysWhereItIsPutAsTheBodyIsMated() async throws {
        var contents = try DocumentContents(script: """
            Linkage = part() {
              Peg = body(position = [0, 0, 20], axis = [1, 0, 0], angle = 90deg) {
                rod = cylinder(radius = 2, height = 10)
              }

              Bar = body(position = [10, 40, 0]) {
                outline = sketch(on = XY) {
                  e0 = line(start = [-10, -5], end = [70, -5])
                  e1 = line(start = [70, -5], end = [70, 5])
                  e2 = line(start = [70, 5], end = [-10, 5])
                  e3 = line(start = [-10, 5], end = [-10, -5])
                  e4 = circle(center = [0, 0], radius = 2)
                  e5 = circle(center = [60, 0], radius = 2)
                }
                bar = extrude(outline, length = 3)
              }

              Second = instance(Peg.rod, position = [30, 0, 0])
              Near = mateCoaxial([Peg.rod.side, Bar.bar.e4])
              Far = mateCoaxial([Bar.bar.e5, through(Second, Peg.rod.side)])
            }
            """)
        func id(_ name: String, in contents: DocumentContents) throws -> UUID {
            try #require(contents.features.first { $0.name == name }).id
        }
        let (peg, bar) = (Thing.body(try id("rod", in: contents)), Thing.body(try id("bar", in: contents)))
        let second = try #require(contents.feature(try id("Second", in: contents)))
        // The second peg is the peg as built, where the instance says,
        // turned as the instance says: not where the first has been put.
        func shown(_ contents: DocumentContents) throws -> Placement {
            try #require(Instances(contents).occurrences(of: second).shown.first).frame
        }
        #expect(try shown(contents) == Placement(position: SIMD3(30, 0, 0)))

        var built = await Evaluator().evaluate(contents)
        let settled = contents.settling(with: built.mates)
        #expect(settled.moved == [peg, bar])
        for name in ["Near", "Far"] { #expect(settled.standings[try id(name, in: contents)] == .met, "\(name)") }
        contents = settled.contents
        // The bar's far hole is over the second peg, which stands along
        // Z through (30, 0), and the first peg is in its near hole.
        let known = contents.things
        let (far, near) = (known.standing(of: bar).place(SIMD3(60, 0, 0)), known.standing(of: bar).place(.zero))
        #expect(abs(far.x - 30) < 1e-9 && abs(far.y) < 1e-9)
        #expect(abs(abs(known.standing(of: bar).zAxis.z) - 1) < 1e-9 && abs(abs(known.standing(of: peg).zAxis.z) - 1) < 1e-9)
        let pegAt = known.standing(of: peg).position
        #expect(abs(pegAt.x - near.x) < 1e-9 && abs(pegAt.y - near.y) < 1e-9)
        // Which moved the first peg and left the second alone, so the
        // model built again asks for nothing more.
        #expect(try shown(contents) == Placement(position: SIMD3(30, 0, 0)))
        built = await Evaluator().evaluate(contents)
        #expect(!contents.settling(with: built.mates).changed)
    }

    /// A lid the text only roughs in, well above the base it sits on, is
    /// built on the base by what builds with no window to settle it, as a
    /// window comes to show it.
    @Test func whatIsBuiltWithNoWindowHasItsHeldThingsWhereTheirMatesPutThem() async throws {
        let contents = try DocumentContents(script: """
            Base = body() {
              block = box(length = 60, width = 40, height = 10, position = [30, 20, 5])
            }

            Lid = body(position = [80, 0, 30]) {
              cover = box(length = 30, width = 20, height = 5, position = [15, 10, 2.5])
            }

            Anchored = anchored(Base)
            Seat = mateTouching([Lid.cover.start, Base.block.end])
            """)
        let cover = try #require(contents.features.first { $0.name == "cover" }).id
        /// How high the lid's underside is drawn.
        func underside(_ evaluation: Evaluation) throws -> Float {
            let ids = Set(evaluation.partIDs(of: cover))
            return try #require(evaluation.model.parts.first { ids.contains($0.id) }).bounds.min.z
        }
        // Built as the text has it, the lid is 20 above the base.
        #expect(abs(try underside(await Evaluator().evaluate(contents)) - 30) < 1e-4)

        let built = await Evaluator().evaluate(settling: contents)
        #expect(built.isSettled && built.moved == [.body(cover)])
        #expect(abs(try underside(built.evaluation) - 10) < 1e-4)
        // The document it hands back has the lid there, and no further
        // across than it was put: what a window would save.
        #expect(simd_distance(built.contents.things.placement(of: .body(cover)).position, SIMD3(80, 0, 10)) < 1e-9)
        #expect(built.evaluation.failures == 0)
        // Which built again moves nothing.
        let again = await Evaluator().evaluate(settling: built.contents)
        #expect(again.isSettled && again.moved.isEmpty && again.contents == built.contents)
        // A document with no mates is built as it always was.
        var loose = contents
        loose.features.removeAll(where: \.isMate)
        let plain = await Evaluator().evaluate(settling: loose)
        #expect(plain.isSettled && plain.moved.isEmpty && plain.contents == loose)
        #expect(abs(try underside(plain.evaluation) - 30) < 1e-4)
    }

    /// A post begun on the lid's underside, and the lid held to the top of
    /// the post: every build puts the post under the lid and the mates then
    /// lift the lid onto it. That is given up on, and said.
    @Test func aHistoryThatNeverSettlesIsGivenUpOn() async throws {
        let contents = try DocumentContents(script: """
            Lid = body(position = [0, 0, 30]) {
              cover = box(length = 30, width = 20, height = 5, position = [15, 10, 2.5])
            }

            Post = body() {
              outline = sketch(on = XY) {
                c = circle(center = [10, 10], radius = 3)
              }
              post = extrude(outline, length = 4, start = Lid.cover.start)
            }

            Rest = mateTouching([Lid.cover.start, Post.post.end])
            """)
        let cover = try #require(contents.features.first { $0.name == "cover" }).id
        let built = await Evaluator().evaluate(settling: contents)
        #expect(!built.isSettled && built.moved == [.body(cover)])
        // As many rounds as a window gives it, each the post's length up.
        let lifted = built.contents.things.placement(of: .body(cover)).position.z
        #expect(abs(lifted - (30 + 4 * Double(DocumentContents.settleRounds))) < 1e-6)
    }

    /// Two arms pinned through their middles, one turning on a hole at the
    /// end of a rail and the other with its end hole kept to the rail's
    /// slot: a scissor. Settled it stands so, and dragged by the end in
    /// the slot both arms go.
    @Test func anEndKeptToASlotMakesAScissor() async throws {
        var contents = try DocumentContents(script: """
            Scissor = part() {
              Rail = body() {
                outline = sketch(on = XY) {
                  e0 = line(start = [0, -6], end = [120, -6])
                  e1 = line(start = [120, -6], end = [120, 6])
                  e2 = line(start = [120, 6], end = [0, 6])
                  e3 = line(start = [0, 6], end = [0, -6])
                  e4 = line(start = [10, -2], end = [70, -2])
                  e5 = line(start = [70, -2], end = [70, 2])
                  e6 = line(start = [70, 2], end = [10, 2])
                  e7 = line(start = [10, 2], end = [10, -2])
                  e8 = circle(center = [100, 0], radius = 2)
                }
                plate = extrude(outline, length = 3)
              }

              Slider = body(position = [60, 25, 8], axis = [0, 0, 1], angle = 20deg) {
                shape = sketch(on = XY) {
                  e0 = line(start = [-45, -5], end = [45, -5])
                  e1 = line(start = [45, -5], end = [45, 5])
                  e2 = line(start = [45, 5], end = [-45, 5])
                  e3 = line(start = [-45, 5], end = [-45, -5])
                  e4 = circle(center = [-40, 0], radius = 2)
                  e5 = circle(center = [0, 0], radius = 2)
                }
                bar = extrude(shape, length = 3)
              }

              Swinger = instance(Slider.bar, position = [70, 25, 4], axis = [0, 0, 1], angle = 140deg)
              Anchored = anchored(Rail)
              Pivot = mateCoaxial([through(Swinger, Slider.bar.e4), Rail.plate.e8])
              Seat = mateTouching([through(Swinger, Slider.bar.start), Rail.plate.end])
              Middle = mateCoaxial([Slider.bar.e5, through(Swinger, Slider.bar.e5)])
              Stack = mateTouching([Slider.bar.start, through(Swinger, Slider.bar.end)])
              Slot = mateTangent([Slider.bar.e4, Rail.plate.e4])
            }
            """)
        func id(_ name: String) throws -> UUID { try #require(contents.features.first { $0.name == name }).id }
        let evaluator = Evaluator()
        let rest = await evaluator.evaluate(settling: contents)
        #expect(rest.isSettled && rest.evaluation.failures == 0)
        contents = rest.contents
        let scope = try id("Scissor")
        let named = Dictionary(uniqueKeysWithValues: contents.things.things(in: scope).map { (contents.things.label(of: $0), $0) })
        let slider = try #require(named["Slider"]), swinger = try #require(named["Swinger"])
        let standings = contents.settling(with: rest.evaluation.mates).standings
        for name in ["Pivot", "Seat", "Middle", "Stack", "Slot"] { #expect(standings[try id(name)]?.isHolding == true, "\(name)") }
        #expect(standings[try id("Slot")] == .met)
        /// The slider's end hole, the two middles, and the swinger's end.
        func holes(_ contents: DocumentContents) -> (end: SIMD3<Double>, middle: SIMD3<Double>, other: SIMD3<Double>, pivot: SIMD3<Double>) {
            let known = contents.things
            let (a, b) = (known.standing(of: slider), known.standing(of: swinger))
            return (a.place(SIMD3(-40, 0, 0)), a.place(.zero), b.place(.zero), b.place(SIMD3(-40, 0, 0)))
        }
        var at = holes(contents)
        // Its end hole is over the middle of the slot, a radius from the
        // wall, the middles are pinned together and the pivot is in its hole.
        #expect(abs(at.end.y) < 1e-6 && abs(at.end.z - 6) < 1e-6)
        #expect(abs(at.middle.x - at.other.x) < 1e-6 && abs(at.middle.y - at.other.y) < 1e-6)
        #expect(abs(at.pivot.x - 100) < 1e-6 && abs(at.pivot.y) < 1e-6)
        // With the swinger where it is, the slider is held fast.
        #expect(rest.evaluation.freedom[slider]?.count == 0 && rest.evaluation.freedom[swinger]?.count == 1)
        // It is written and read as it is.
        #expect(contents.script.contains("Slot = mateTangent([Slider.bar.e4, Rail.plate.e4])"))
        #expect(try DocumentContents(script: contents.script).script == contents.script)

        // Dragged by the end in the slot, along it: both arms go, the end
        // stays over the slot and comes under the pointer.
        let drag = try #require(contents.assemblyDrag(
            of: slider, at: at.end, size: 90, with: rest.evaluation.mates, standings: standings
        ))
        let to = at.end.x > 45 ? 35.0 : 55.0
        #expect(drag.pull(origin: SIMD3(to, 0, 400), direction: SIMD3(0, 0, -1)) && drag.reached)
        #expect(Set(drag.moves.keys) == [slider, swinger])
        var dropped = contents.placing(drag.moves)
        at = holes(dropped)
        #expect(near(at.end, SIMD3(to, 0, 6), within: 1e-5) && near(at.pivot, SIMD3(100, 0, 3), within: 1e-5))
        #expect(simd_distance(at.middle, at.other + SIMD3(0, 0, 3)) < 1e-5)
        // Where it is let go it stays: settling moves nothing.
        #expect(!dropped.settling(with: rest.evaluation.mates).changed)
        // Pulled off the slot's line it does not leave it.
        #expect(drag.pull(origin: SIMD3(to, 30, 400), direction: SIMD3(0, 0, -1)) && !drag.reached)
        dropped = contents.placing(drag.moves)
        #expect(abs(holes(dropped).end.y) < 1e-5)
    }
}

/// Anchored things, and mated things dragged by all of them at once
/// (AssemblyDrag.swift).
@Suite struct AnchoredTests {
    /// A base and a lid beside it, the base held to the lid: written the
    /// way that moves the base.
    private static let bench = """
        Base = body() {
          block = box(length = 60, width = 40, height = 10, position = [30, 20, 5])
        }

        Lid = body(position = [80, 0, 0]) {
          cover = box(length = 30, width = 20, height = 5, position = [15, 10, 2.5])
        }

        Seat = mateTouching([Base.block.end, Lid.cover.start])
        Side = mateFlush([origin(Base.block, YZ), origin(Lid.cover, YZ)], offset = 7)
        """

    private func id(_ name: String, in contents: DocumentContents) throws -> UUID {
        try #require(contents.features.first { $0.name == name }).id
    }

    @Test func anAnchoredThingStaysAndWhatIsMatedToItGoesToIt() async throws {
        // As written, the base goes to the lid.
        let free = try DocumentContents(script: Self.bench)
        let moved = Thing.body(try id("block", in: free))
        var built = await Evaluator().evaluate(free)
        let loose = free.settling(with: built.mates)
        #expect(loose.moved == [moved])
        #expect(near(loose.contents.things.placement(of: moved).position, SIMD3(87, 0, -10)))

        // Anchored, it stays, and the lid comes to it: the same is asked
        // of the two, from the other end.
        let contents = try DocumentContents(script: Self.bench + "\nAnchored = anchored(Base.block)\n")
        let (base, lid) = (Thing.body(try id("block", in: contents)), Thing.body(try id("cover", in: contents)))
        let anchor = try id("Anchored", in: contents)
        #expect(contents.feature(anchor)?.mate == .anchored(base.id))
        // A body is named by its own name, as a pattern of bodies names one.
        #expect(contents.script.contains("Anchored = anchored(Base)"))
        #expect(try DocumentContents(script: contents.script).script == contents.script)
        #expect(contents.anchors(in: nil) == [base: anchor])
        built = await Evaluator().evaluate(contents)
        #expect(built.states[anchor]?.error == nil)
        let settled = contents.settling(with: built.mates)
        #expect(settled.moved == [lid])
        #expect(near(settled.contents.things.placement(of: lid).position, SIMD3(-7, 0, 10)))
        #expect(settled.contents.things.placement(of: base).isIdentity)
        for name in ["Seat", "Side", "Anchored"] {
            #expect(settled.standings[try id(name, in: contents)]?.isHolding == true, "\(name)")
        }
        #expect(settled.freedom[base]?.count == 0)
        // It is kept where it is, whatever asks.
        let kept = contents.kept(of: base, with: built.mates, standings: settled.standings)
        let pulled = PlacementSolver.solve(kept, from: Placement(position: SIMD3(5, 6, 7), axis: SIMD3(1, 0, 0), angle: 30))
        #expect(pulled.move.isIdentity && pulled.freedom.count == 0)
        // No kind of mate between two things is offered as one.
        let seat = try #require(contents.feature(try id("Seat", in: contents))?.mate)
        #expect(!seat.kinds(between: try #require(built.mates[try id("Seat", in: contents)])).contains(.anchored))
    }

    @Test func aMateThatWouldMoveWhatIsAnchoredIsInConflict() async throws {
        // Both anchored, and apart: neither goes to the other.
        let contents = try DocumentContents(script: Self.bench + "\nAnchored = anchored(Base.block)\nAnchored 2 = anchored(Lid.cover)\n")
        let built = await Evaluator().evaluate(contents)
        let settled = contents.settling(with: built.mates)
        #expect(settled.moved.isEmpty)
        guard case .conflict = settled.standings[try id("Seat", in: contents)] else {
            Issue.record("the seat cannot be met: \(String(describing: settled.standings))")
            return
        }
    }

    @Test func matesOfAKindAreNumberedAsBodiesAre() throws {
        var contents = try DocumentContents(script: Self.bench)
        let (base, lid) = (Thing.body(try id("block", in: contents)), Thing.body(try id("cover", in: contents)))
        let made = [contents.anchor(base, in: nil), contents.anchor(lid, in: nil), contents.anchor(lid, in: nil)]
        #expect(made.map(\.feature.name) == ["Anchored", "Anchored 2", "Anchored 3"])
        // Written under those names, and read back under them.
        #expect(contents.script.contains("\nAnchored 2 = anchored(Lid)\n"))
        let read = try DocumentContents(script: contents.script)
        #expect(read.features.filter(\.isMate).map(\.name) == ["Seat", "Side", "Anchored", "Anchored 2", "Anchored 3"])
    }

    @Test func theFirstThingIsAnchoredBeforeTheFirstMate() throws {
        var contents = try DocumentContents(script: """
            Base = body() {
              block = box(length = 60, width = 40, height = 10, position = [30, 20, 5])
            }

            Lid = body(position = [80, 0, 0]) {
              cover = box(length = 30, width = 20, height = 5, position = [15, 10, 2.5])
            }
            """)
        let base = Thing.body(try id("block", in: contents))
        let made = contents.anchorFirst(in: nil)
        let anchor = try #require(made)
        #expect(anchor.ends.held == base && contents.anchors(in: nil) == [base: anchor.feature.id])
        #expect(contents.script.contains("Anchored = anchored(Base)"))
        // Once: with a mate there, even the anchor alone, none is made.
        let again = contents.anchorFirst(in: nil)
        #expect(again == nil)
        // Deleted by whoever would have it free, it stays deleted while
        // there are mates.
        var mated = try DocumentContents(script: Self.bench)
        let late = mated.anchorFirst(in: nil)
        #expect(late == nil && mated.anchors(in: nil).isEmpty)
    }

    @Test func matedThingsAreDraggedByAllOfThemAtOnce() async throws {
        var contents = try DocumentContents(script: Self.bench + "\nAnchored = anchored(Base.block)\n")
        contents.features.removeAll { $0.name == "Side" }
        let (base, lid) = (Thing.body(try id("block", in: contents)), Thing.body(try id("cover", in: contents)))
        var built = await Evaluator().evaluate(contents)
        contents.settle(with: built.mates)
        built = await Evaluator().evaluate(contents)
        var standings = contents.settling(with: built.mates).standings
        let grip = SIMD3<Double>(90, 5, 15)

        // Along the base it goes, and nothing else does.
        var drag = try #require(contents.assemblyDrag(of: lid, at: grip, size: 20, with: built.mates, standings: standings))
        #expect(drag.things == [base, lid])
        #expect(drag.pull(origin: SIMD3(60, -9, 400), direction: SIMD3(0, 0, -1)) && drag.reached)
        #expect(Set(drag.moves.keys) == [lid])
        // The point taken hold of is under the pointer, and it is flat on
        // the base still: it may have swung round on it.
        let slid = try #require(drag.moves[lid])
        #expect(near(slid.place(grip), SIMD3(60, -9, 15), within: 1e-5) && near(slid.zAxis, SIMD3(0, 0, 1)))
        // Straight up off it, it stays, and the anchored base under it.
        #expect(drag.pull(origin: SIMD3(60, -400, 60), direction: SIMD3(0, 1, 0)) && !drag.reached)
        #expect(near(try #require(drag.moves[lid]).place(grip), SIMD3(60, -9, 15), within: 1e-5))
        // Where it was let go is where it is kept, and it is settled there.
        let dropped = contents.placing(drag.moves)
        #expect(abs(dropped.things.placement(of: lid).position.z - 10) < 1e-9)
        #expect(!dropped.settling(with: built.mates).changed)
        // Brought to a place its mates allow, turn and all, it is there;
        // to one they do not, it says so.
        let turned = Placement(position: SIMD3(-20, 3, 0), axis: SIMD3(0, 0, 1), angle: 25)
        #expect(drag.bring(to: turned) && drag.reached)
        #expect(near(try #require(drag.moves[lid]).place(.zero), turned.place(.zero), within: 1e-5))
        #expect(drag.bring(to: Placement(position: SIMD3(-20, 3, 4))) && !drag.reached)

        // With the base held to the part and not anchored, level with its
        // XY plane, it is free to come along: the lid lifted takes it.
        var level = try DocumentContents(script: contents.script.replacingOccurrences(
            of: "Anchored = anchored(Base)", with: "Level = mateFlush([origin(Base.block, XZ), XZ])"
        ))
        built = await Evaluator().evaluate(level)
        level.settle(with: built.mates)
        built = await Evaluator().evaluate(level)
        standings = level.settling(with: built.mates).standings
        let (under, over) = (Thing.body(try id("block", in: level)), Thing.body(try id("cover", in: level)))
        let above = level.things.standing(of: over).place(SIMD3(15, 10, 5))
        drag = try #require(level.assemblyDrag(of: over, at: above, size: 20, with: built.mates, standings: standings))
        #expect(drag.pull(origin: above + SIMD3(0, -400, 30), direction: SIMD3(0, 1, 0)) && drag.reached)
        // The base has gone too, as it has to: the lid cannot leave it.
        let with = try #require(drag.moves[over])
        #expect(drag.moves[under] != nil && abs(with.place(above).z - above.z - 30) < 1e-5)

        // Tied to nothing that stays, the two are adrift, and dragged all
        // the same: the lid lifted takes the base, and they are together
        // still where they are let go.
        contents.features.removeAll { $0.name == "Anchored" }
        built = await Evaluator().evaluate(contents)
        standings = contents.settling(with: built.mates).standings
        drag = try #require(contents.assemblyDrag(of: lid, at: grip, size: 20, with: built.mates, standings: standings))
        #expect(drag.pull(origin: grip + SIMD3(0, -400, 30), direction: SIMD3(0, 1, 0)) && drag.reached)
        let lifted = try #require(drag.moves[lid])
        #expect(drag.moves[base] != nil && abs(lifted.place(grip).z - grip.z - 30) < 1e-5)
        #expect(!contents.placing(drag.moves).settling(with: built.mates).changed)
        // A thing no mate joins to another is not for the solver.
        contents.features.removeAll { $0.name == "Seat" }
        built = await Evaluator().evaluate(contents)
        #expect(contents.assemblyDrag(of: lid, at: grip, size: 20, with: built.mates, standings: [:]) == nil)
    }

    /// A base that stays, a lid that slides on it, and a rider held to the
    /// lid by `mates`: built, settled, and the lid taken hold of.
    private func ridden(_ mates: String) async throws -> (contents: DocumentContents, lid: Thing, rider: Thing, drag: AssemblyDrag, grip: SIMD3<Double>) {
        var contents = try DocumentContents(script: """
            Base = body() {
              block = box(length = 60, width = 40, height = 10, position = [30, 20, 5])
            }

            Lid = body(position = [80, 0, 0]) {
              cover = box(length = 30, width = 20, height = 5, position = [15, 10, 2.5])
            }

            Rider = body(position = [-50, 30, 10]) {
              slab = box(length = 10, width = 10, height = 4, position = [5, 5, 2])
            }

            Seat = mateTouching([Lid.cover.start, Base.block.end])
            \(mates)
            Anchored = anchored(Base.block)
            """)
        var built = await Evaluator().evaluate(contents)
        contents.settle(with: built.mates)
        built = await Evaluator().evaluate(contents)
        let settled = contents.settling(with: built.mates)
        #expect(!settled.changed && settled.standings.values.allSatisfy(\.isHolding), "\(settled.standings)")
        let (lid, rider) = (Thing.body(try id("cover", in: contents)), Thing.body(try id("slab", in: contents)))
        let grip = contents.things.standing(of: lid).place(SIMD3(10, 5, 5))
        let drag = try #require(contents.assemblyDrag(of: lid, at: grip, size: 20, with: built.mates, standings: settled.standings))
        return (contents, lid, rider, drag, grip)
    }

    @Test func aLockADistanceAndAMirrorHoldUnderTheHand() async throws {
        // Locked to the lid, the rider goes as the lid goes, turn and all.
        var (contents, lid, rider, drag, grip) = try await ridden("Lock = mateLocked([Rider, Lid])")
        #expect(contents.script.contains("Lock = mateLocked([Rider, Lid], position = [-130, 30, 0])"), "\(contents.script)")
        #expect(drag.pull(origin: SIMD3(40, 25, 400), direction: SIMD3(0, 0, -1)) && drag.reached)
        var (moved, with) = (try #require(drag.moves[lid]), try #require(drag.moves[rider]))
        #expect(simd_distance(moved.place(grip), SIMD3(40, 25, grip.z)) < 1e-5)
        for point in [SIMD3<Double>(0, 0, 0), SIMD3(100, 0, 0), SIMD3(0, 100, 0), SIMD3(0, 0, 100)] {
            #expect(simd_distance(moved.place(point), with.place(point)) < 1e-5)
        }
        #expect(!contents.placing(drag.moves).settling(with: await Evaluator().evaluate(contents).mates).changed)

        // Its corner 40 from the lid's, and flat on the base: it trails
        // the lid at that.
        (contents, lid, rider, drag, grip) = try await ridden("""
            Rest = mateTouching([Rider.slab.start, Base.block.end])
            Off = mateDistance([origin(Rider.slab, ORIGIN), origin(Lid.cover, ORIGIN)], distance = 40)
            """)
        func corners(_ moves: [Thing: Placement]) -> (lid: SIMD3<Double>, rider: SIMD3<Double>) {
            let stood = (contents.things.standing(of: lid).position, contents.things.standing(of: rider).position)
            return ((moves[lid] ?? .identity).place(stood.0), (moves[rider] ?? .identity).place(stood.1))
        }
        #expect(abs(simd_distance(corners([:]).lid, corners([:]).rider) - 40) < 1e-6)
        // Step by step, as a hand goes.
        for step in 1...20 {
            let to = grip + (SIMD3(-100, 90, grip.z) - grip) * (Double(step) / 20)
            #expect(drag.pull(origin: to + SIMD3(0, 0, 400), direction: SIMD3(0, 0, -1)) && drag.reached, "DBG far \(step) \(drag.reached)")
        }
        var now = corners(drag.moves)
        #expect(abs(simd_distance(now.lid, now.rider) - 40) < 1e-5 && abs(now.rider.z - 10) < 1e-6 && drag.moves[rider] != nil)

        // Its corner the image of the lid's in the part's YZ plane.
        (contents, lid, rider, drag, grip) = try await ridden("""
            Rest = mateTouching([Rider.slab.start, Base.block.end])
            Twin = mateSymmetric([origin(Rider.slab, ORIGIN), origin(Lid.cover, ORIGIN)], about = YZ)
            """)
        #expect(near(corners([:]).rider, SIMD3(-80, 0, 10)))
        for step in 1...20 {
            let to = grip + (SIMD3(55, 31, grip.z) - grip) * (Double(step) / 20)
            #expect(drag.pull(origin: to + SIMD3(0, 0, 400), direction: SIMD3(0, 0, -1)) && drag.reached, "DBG aside \(step) \(drag.reached)")
        }
        now = corners(drag.moves)
        #expect(near(now.rider, now.lid * SIMD3(-1, 1, 1), within: 1e-5) && simd_distance(now.lid, SIMD3(80, 0, 10)) > 10)
        (moved, with) = (try #require(drag.moves[lid]), try #require(drag.moves[rider]))
        _ = (moved, with)
    }
}

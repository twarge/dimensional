// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// A mate made from what is picked: its kind, which thing is held, and why
/// one is refused (MateProposal.swift).
@Suite struct MateProposalTests {
    /// A base 60 × 40 × 10 at the origin and a lid 30 × 20 × 5 beside it,
    /// each a box standing by its own placement.
    struct Bench {
        var contents = DocumentContents()
        var base: Feature, lid: Feature
        var geometry = MateGeometry()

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
        }

        var lidThing: Thing { .body(lid.id) }
        var baseThing: Thing { .body(base.id) }

        /// A flat face of `thing`, where it stands in the document.
        func face(_ name: String, of thing: Thing, at: SIMD3<Double>, normal: SIMD3<Double>) -> MatePick {
            MatePick(
                thing: thing, reference: Feature.Mate.Reference(.face(FaceReference(name))),
                primitive: .plane(origin: at, normal: normal), frame: .identity, size: 36
            )
        }

        /// The lid sat on the base by a mate named Seat, settled.
        mutating func seat() -> UUID {
            let mate = Feature.Mate(
                kind: .touching, held: Feature.Mate.Reference(.face(FaceReference("Lid.start"))),
                target: Feature.Mate.Reference(.face(FaceReference("Base.end")))
            )
            let seat = contents.add(.mate(mate), named: "Seat").id
            geometry[seat] = MateEnds(
                held: lidThing, target: baseThing, own: .plane(origin: .zero, normal: SIMD3(0, 0, -1)),
                onto: .plane(origin: SIMD3(0, 0, 10), normal: SIMD3(0, 0, 1)), size: 36
            )
            contents.settle(with: geometry)
            return seat
        }

        func propose(_ picks: [MatePick], kind: Feature.Mate.Kind? = nil) -> Result<MateProposal, MateRefusal> {
            contents.mateProposal(between: picks, kind: kind, in: nil, geometry: geometry)
        }

        func propose(_ picks: [MatePick], kinds: [Feature.Mate.Kind]) -> Result<MateProposal, MateRefusal> {
            contents.mateProposal(between: picks, kinds: kinds, in: nil, geometry: geometry)
        }

        /// A round face of `thing` about an axis, where it stands.
        func round(_ name: String, of thing: Thing, at: SIMD3<Double>, axis: SIMD3<Double>) -> MatePick {
            MatePick(
                thing: thing, reference: Feature.Mate.Reference(.face(FaceReference(name))),
                primitive: .cylinder(origin: at, axis: axis, radius: 4, span: nil), frame: .identity, size: 36
            )
        }

        /// A ball's face of `thing`, by its center.
        func ball(_ name: String, of thing: Thing, at: SIMD3<Double>) -> MatePick {
            MatePick(
                thing: thing, reference: Feature.Mate.Reference(.face(FaceReference(name))), primitive: .point(at),
                frame: .identity, size: 36
            )
        }

        /// Where the lid stands once what is proposed is made and settled.
        mutating func made(_ proposal: MateProposal) -> Placement {
            for pair in proposal.pairs {
                let id = contents.add(.mate(pair.mate), named: pair.mate.kind.title).id
                geometry[id] = pair.ends
            }
            contents.settle(with: geometry)
            return contents.things.standing(of: lidThing)
        }
    }

    private let up = SIMD3<Double>(0, 0, 1)

    @Test func twoFacesFacingEachOtherAreTouchingTheFirstHeldToTheSecond() throws {
        let bench = Bench()
        let underside = bench.face("Lid.start", of: bench.lidThing, at: SIMD3(80, 0, 0), normal: -up)
        let top = bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up)
        let proposal = try bench.propose([underside, top]).get()
        #expect(proposal.mate.kind == .touching)
        #expect(proposal.ends.held == bench.lidThing && proposal.ends.target == bench.baseThing)
        #expect(proposal.brief == "Touching · Lid to Base")
        #expect(proposal.kinds == [.touching, .flush, .parallel, .distance, .angle, .locked])
        // On the face, it can still slide over it and turn on it.
        #expect(proposal.freedom?.count == 3)
        #expect(!proposal.isRedundant)
        // Picked the other way, the base is what moves.
        let other = try bench.propose([top, underside]).get()
        #expect(other.ends.held == bench.baseThing && other.brief == "Touching · Base to Lid")
    }

    @Test func twoFacesFacingTheSameWayAreLevel() throws {
        let bench = Bench()
        let lidTop = bench.face("Lid.end", of: bench.lidThing, at: SIMD3(80, 0, 5), normal: up)
        let top = bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up)
        let proposal = try bench.propose([lidTop, top]).get()
        #expect(proposal.mate.kind == .flush && proposal.kinds.first == .flush)
    }

    @Test func oneThingTwoPicksOrTooManyAreRefused() {
        let bench = Bench()
        let top = bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up)
        let bottom = bench.face("Base.start", of: bench.baseThing, at: .zero, normal: -up)
        let lid = bench.face("Lid.end", of: bench.lidThing, at: SIMD3(80, 0, 5), normal: up)
        #expect(bench.propose([top]).refusal?.brief == "Pick one more")
        #expect(bench.propose([top, bottom, lid]).refusal?.brief == "Pick as many of each")
        #expect(bench.propose([top, bottom]).refusal?.brief == "Both are of Base")
        #expect(bench.propose([top, bottom, top, bottom]).refusal?.brief == "All are of Base")
    }

    /// A lid sat on the base cannot also have its top level with the
    /// base's: that says which mate it would fight, and by how much.
    @Test func aMateThatConflictsSaysWithWhat() throws {
        var bench = Bench()
        _ = bench.seat()
        let lidTop = bench.face("Lid.end", of: bench.lidThing, at: SIMD3(80, 0, 15), normal: up)
        let top = bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up)
        let refusal = try #require(bench.propose([lidTop, top]).refusal)
        #expect(refusal.brief == "Would conflict with Seat")
        #expect(refusal.reason.contains("5 mm out"))
        #expect(refusal.kinds == [.flush, .touching, .parallel, .distance, .angle, .locked])
        // Parallel they are already: allowed, and said to add nothing.
        let parallel = try bench.propose([lidTop, top], kind: .parallel).get()
        #expect(parallel.isRedundant && parallel.brief.hasSuffix("held so already"))
    }

    /// What is held to the first picked is not held to again: the other
    /// way round is taken, which is no ring.
    @Test func whatFollowsTheFirstIsNotHeldToItTheOtherIsHeldInstead() throws {
        var bench = Bench()
        _ = bench.seat()
        let baseSide = bench.face("Base.e1", of: bench.baseThing, at: SIMD3(60, 0, 5), normal: SIMD3(1, 0, 0))
        let lidSide = bench.face("Lid.e3", of: bench.lidThing, at: SIMD3(80, 0, 12), normal: SIMD3(-1, 0, 0))
        let proposal = try bench.propose([baseSide, lidSide]).get()
        #expect(proposal.ends.held == bench.lidThing && proposal.mate.kind == .touching)
        #expect(proposal.freedom?.count == 1)
    }

    @Test func aMateKeptAlreadyIsNotMadeAgain() {
        var bench = Bench()
        _ = bench.seat()
        let underside = bench.face("Lid.start", of: bench.lidThing, at: SIMD3(80, 0, 10), normal: -up)
        let top = bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up)
        #expect(bench.propose([top, underside]).refusal?.brief == "Held so by Seat")
    }

    /// The part's own origin is only ever what is held to.
    @Test func anOriginPlaneIsWhatTheThingIsHeldTo() throws {
        let bench = Bench()
        let xy = MatePick.origin(.xy, of: nil, frame: .identity)
        let underside = bench.face("Lid.start", of: bench.lidThing, at: SIMD3(80, 0, 0), normal: -up)
        let proposal = try bench.propose([xy, underside]).get()
        #expect(proposal.ends.held == bench.lidThing && proposal.ends.target == nil)
        #expect(proposal.brief == "Touching · Lid to the XY Plane")
        #expect(bench.propose([xy, MatePick.origin(.z, of: nil, frame: .identity)]).refusal?.brief == "Neither is of a thing")
    }

    @Test func whatNoMateIsBetweenIsSaid() {
        let bench = Bench()
        let edge = MatePick(
            thing: bench.lidThing,
            reference: Feature.Mate.Reference(.edge(EdgeReference(a: FaceReference("Lid.end"), b: FaceReference("Lid.e1")))),
            primitive: .line(origin: SIMD3(80, 0, 5), direction: SIMD3(1, 0, 0), ends: nil), frame: .identity, size: 36
        )
        let top = bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up)
        let refusal = bench.propose([edge, top]).refusal
        #expect(refusal?.brief == "No mate between these")
        #expect(refusal?.reason.hasPrefix("No mate holds a straight edge to a flat face.") == true)
    }

    /// A round face of the lid, lying along X, and the base's top: the
    /// lid is laid against the base, and is left to roll and slide on it.
    @Test func aRoundFaceAndAFlatOneAreTangent() throws {
        let bench = Bench()
        let side = MatePick(
            thing: bench.lidThing, reference: Feature.Mate.Reference(.face(FaceReference("Lid.side"))),
            primitive: .cylinder(origin: SIMD3(80, 0, 30), axis: SIMD3(1, 0, 0), radius: 4, span: nil), frame: .identity, size: 36
        )
        let top = bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up)
        let proposal = try bench.propose([side, top]).get()
        #expect(proposal.mate.kind == .tangent && proposal.kinds == [.tangent, .distance, .locked])
        #expect(proposal.ends.held == bench.lidThing && proposal.brief == "Tangent · Lid to Base")
        #expect(proposal.freedom?.count == 4)
        // Picked the other way, the base is brought to the round face.
        let other = try bench.propose([top, side]).get()
        #expect(other.mate.kind == .tangent && other.ends.held == bench.baseThing)
    }

    @Test func theKindIsWhatTheTwoCallFor() {
        let circle = DatumPrimitive.circle(center: .zero, axis: up, radius: 3, start: SIMD3(3, 0, 0), end: SIMD3(3, 0, 0))
        let bore = DatumPrimitive.cylinder(origin: SIMD3(10, 0, 0), axis: up, radius: 3, span: nil)
        let line = DatumPrimitive.line(origin: .zero, direction: up, ends: nil)
        let plane = DatumPrimitive.plane(origin: .zero, normal: up)
        #expect(Feature.Mate.kinds(own: circle, onto: circle).first == .inserted)
        #expect(Feature.Mate.kinds(own: circle, onto: bore).first == .coaxial)
        #expect(Feature.Mate.kinds(own: line, onto: bore) == [.coaxial, .parallel, .distance, .angle])
        #expect(Feature.Mate.kinds(own: .point(.zero), onto: plane) == [.point, .distance])
        // A round face and a flat one, either way about: tangent. A round
        // edge is first its center on the face.
        #expect(Feature.Mate.kinds(own: bore, onto: plane) == [.tangent, .distance])
        #expect(Feature.Mate.kinds(own: plane, onto: bore) == [.tangent, .distance])
        #expect(Feature.Mate.kinds(own: circle, onto: plane) == [.point, .tangent, .distance])
        // A face and an axis: so far apart, and nothing else, not even
        // parallel.
        #expect(Feature.Mate.kinds(own: line, onto: plane) == [.distance])
        #expect(Feature.Mate.kinds(own: plane, onto: line) == [.distance])
    }

    /// A distance and an angle are for the asking between any two that
    /// have one, and begin as the two stand: making one moves nothing.
    @Test func aDistanceOrAnAngleAskedForBeginsAsTheTwoStand() throws {
        var bench = Bench()
        let underside = bench.face("Lid.start", of: bench.lidThing, at: SIMD3(80, 0, 0), normal: -up)
        let top = bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up)
        // The lid's underside is 10 below the base's top, facing it.
        var proposal = try bench.propose([underside, top], kind: .distance).get()
        #expect(proposal.mate.kind == .distance && proposal.mate.distance == -10 && proposal.mate.isFlipped == false)
        #expect(proposal.brief == "Distance · Lid to Base" && proposal.freedom?.count == 3)
        #expect(simd_distance(bench.made(proposal).position, SIMD3(80, 0, 0)) < 1e-9)
        // Its side leans 20 degrees from the base's, and is kept at that.
        bench = Bench()
        let lean = simd_quatd(angle: 20 * .pi / 180, axis: up)
        let side = bench.face("Lid.e1", of: bench.lidThing, at: SIMD3(80, 0, 0), normal: lean.act(SIMD3(0, -1, 0)))
        let front = bench.face("Base.e1", of: bench.baseThing, at: .zero, normal: SIMD3(0, -1, 0))
        proposal = try bench.propose([side, front], kind: .angle).get()
        #expect(proposal.mate.kind == .angle && abs(proposal.mate.angle - 20) < 1e-6 && proposal.freedom?.count == 5)
        #expect(simd_distance(bench.made(proposal).position, SIMD3(80, 0, 0)) < 1e-9)
        // Neither is what two picks make unasked: an edge and a face have
        // no mate but the distance, which is still for the asking.
        bench = Bench()
        let edge = MatePick(
            thing: bench.lidThing, reference: Feature.Mate.Reference(.face(FaceReference("Lid.edge"))),
            primitive: .line(origin: SIMD3(80, 0, 3), direction: SIMD3(1, 0, 0), ends: nil), frame: .identity, size: 36
        )
        let table = bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up)
        let refusal = try #require(bench.propose([edge, table]).refusal)
        #expect(refusal.brief == "No mate between these" && refusal.kinds == [Feature.Mate.Kind.distance, .locked])
        #expect(refusal.reason.hasSuffix("Distance and Locked can be asked for."))
        proposal = try bench.propose([edge, table], kind: .distance).get()
        #expect(proposal.mate.distance == 7 && proposal.mate.isFlipped == true && proposal.freedom?.count == 4)
    }

    @Test func twoThingsAreLockedForTheAsking() throws {
        var bench = Bench()
        let underside = bench.face("Lid.start", of: bench.lidThing, at: SIMD3(80, 0, 0), normal: -up)
        let top = bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up)
        let proposal = try bench.propose([underside, top], kind: .locked).get()
        #expect(proposal.mate.kind == .locked && proposal.mate.held.of == bench.lid.id && proposal.mate.target.of == bench.base.id)
        #expect(proposal.mate.relative?.position == SIMD3(80, 0, 0) && proposal.freedom?.count == 0)
        #expect(proposal.brief == "Locked · Lid to Base")
        #expect(simd_distance(bench.made(proposal).position, SIMD3(80, 0, 0)) < 1e-9)
        // To the part itself there is nothing to lock it to: that is
        // Anchored.
        let floor = MatePick(
            thing: nil, reference: Feature.Mate.Reference(.origin(.xy)), primitive: .plane(origin: .zero, normal: up), frame: .identity, size: 36
        )
        #expect((try? bench.propose([underside, floor], kind: .locked).get()) == nil)
    }

    @Test func twoFacesOfEachOrOneAndTwoAreAWidth() throws {
        // The lid's long sides and the base's: centered for the asking,
        // and offered beside the two mates four faces make.
        var bench = Bench()
        func sides(_ bench: Bench) -> [MatePick] {
            [
                bench.face("Lid.e1", of: bench.lidThing, at: SIMD3(80, 0, 0), normal: SIMD3(0, -1, 0)),
                bench.face("Lid.e3", of: bench.lidThing, at: SIMD3(80, 20, 0), normal: SIMD3(0, 1, 0)),
                bench.face("Base.e1", of: bench.baseThing, at: .zero, normal: SIMD3(0, -1, 0)),
                bench.face("Base.e3", of: bench.baseThing, at: SIMD3(0, 40, 0), normal: SIMD3(0, 1, 0)),
            ]
        }
        var picks = sides(bench)
        let proposal = try bench.propose(picks, kinds: [.width]).get()
        #expect(proposal.mate.kind == .width && proposal.ends.held == bench.lidThing && proposal.pairs.count == 1)
        #expect(proposal.mate.heldPair == picks[1].reference && proposal.mate.targetPair == picks[3].reference)
        #expect(proposal.freedom?.count == 3)
        // Unasked it is what they make too, the lid being narrower than
        // the base: no two mates hold both its sides to the base's.
        let unasked = try bench.contents.mateProposal(between: picks, kinds: nil, in: nil, geometry: bench.geometry).get()
        #expect(unasked.mate.kind == .width && unasked.sets.first == [.width] && unasked.sets.count > 1)
        #expect(simd_distance(bench.made(proposal).position, SIMD3(80, 10, 0)) < 1e-9)
        // A round face and two walls are a width unasked: there is
        // nothing else three such picks make.
        bench = Bench()
        picks = sides(bench)
        let pin = bench.round("Lid.bore", of: bench.lidThing, at: SIMD3(85, 3, 0), axis: up)
        let one = try bench.contents.mateProposal(between: [pin, picks[2], picks[3]], kinds: nil, in: nil, geometry: bench.geometry).get()
        #expect(one.mate.kind == .width && one.mate.heldPair == nil && one.ends.held == bench.lidThing)
        #expect(abs(bench.made(one).position.y - 17) < 1e-9)
        // Walls that do not run alongside each other hold nothing between.
        let top = bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up)
        #expect((try? bench.contents.mateProposal(between: [pin, picks[2], top], kinds: [.width], in: nil, geometry: bench.geometry).get()) == nil)
    }

    @Test func twoPicksAndAPlaneOfAThirdAreMirrorImages() throws {
        // The lid's corner and the base's, and the part's YZ plane picked
        // last: the lid goes to where the base's corner is shown.
        var bench = Bench()
        let lid = bench.ball("Lid.corner", of: bench.lidThing, at: SIMD3(80, 0, 0))
        let base = bench.ball("Base.corner", of: bench.baseThing, at: SIMD3(60, 40, 0))
        let plane = MatePick(
            thing: nil, reference: Feature.Mate.Reference(.origin(.yz)), primitive: .plane(origin: .zero, normal: SIMD3(1, 0, 0)),
            frame: .identity, size: 36
        )
        let proposal = try bench.contents.mateProposal(between: [lid, base, plane], kinds: nil, in: nil, geometry: bench.geometry).get()
        #expect(proposal.mate.kind == .symmetric && proposal.mate.about == plane.reference && proposal.ends.held == bench.lidThing)
        #expect(proposal.ends.aboutThing == nil && proposal.freedom?.count == 3)
        #expect(simd_distance(bench.made(proposal).position, SIMD3(-60, 40, 0)) < 1e-9)
        // Two of a kind only: a corner has no image that is a face.
        let top = bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up)
        #expect((try? bench.contents.mateProposal(between: [lid, top, plane], kinds: [.symmetric], in: nil, geometry: bench.geometry).get()) == nil)
    }
}

/// Two or three of each thing picked, which make as many mates at once, and
/// what each of the usual sets leaves the held thing free to do: a line to
/// slide along, a point to turn about, a face to slide over.
@Suite struct SeveralMatesTests {
    private typealias Bench = MateProposalTests.Bench
    private let up = SIMD3<Double>(0, 0, 1)
    private let along = SIMD3<Double>(1, 0, 0)
    private let across = SIMD3<Double>(0, 1, 0)

    /// The lid's top and a side of it, level with the base's top and a
    /// side of the base: both level, and the lid left a slide along both.
    @Test func twoFacesOfEachLevelLeaveASlideAlongALine() throws {
        var bench = Bench()
        let picks = [
            bench.face("Lid.end", of: bench.lidThing, at: SIMD3(80, 0, 5), normal: up),
            bench.face("Lid.v_max", of: bench.lidThing, at: SIMD3(80, 20, 0), normal: across),
            bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up),
            bench.face("Base.v_max", of: bench.baseThing, at: SIMD3(0, 40, 0), normal: across),
        ]
        let proposal = try bench.propose(picks).get()
        #expect(proposal.pairs.map(\.mate.kind) == [.flush, .flush])
        #expect(proposal.brief == "Flush + Flush · Lid to Base")
        #expect(proposal.action == "Mate Lid to Base")
        #expect(proposal.sets == [[.flush, .flush], [.touching, .flush], [.touching, .touching]])
        #expect(proposal.freedom?.count == 1 && proposal.freedom?.slides == [along])
        // Each of the lid's to the one of the base's it faces as.
        #expect(Set(proposal.pairs.map { [$0.mate.held.what, $0.mate.target.what] }) == [
            [.face(FaceReference("Lid.end")), .face(FaceReference("Base.end"))],
            [.face(FaceReference("Lid.v_max")), .face(FaceReference("Base.v_max"))],
        ])
        // Picked in another order, the same.
        let shuffled = try bench.propose([picks[0], picks[3], picks[2], picks[1]]).get()
        #expect(shuffled.pairs == proposal.pairs)
        let stood = bench.made(proposal)
        #expect(simd_distance(stood.position, SIMD3(80, 20, 5)) < 1e-9)
    }

    /// The lid's underside and a side of it against the base's top and a
    /// wall facing it: both touching, a slide along both left.
    @Test func twoFacesOfEachTouchingLeaveASlideAlongALine() throws {
        var bench = Bench()
        let picks = [
            bench.face("Lid.start", of: bench.lidThing, at: SIMD3(80, 0, 0), normal: -up),
            bench.face("Lid.v_min", of: bench.lidThing, at: SIMD3(80, 0, 0), normal: -across),
            bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up),
            bench.face("Wall.v_max", of: bench.baseThing, at: SIMD3(0, 40, 0), normal: across),
        ]
        let proposal = try bench.propose(picks).get()
        #expect(proposal.pairs.map(\.mate.kind) == [.touching, .touching])
        #expect(proposal.freedom?.count == 1 && proposal.freedom?.slides == [along])
        #expect(simd_distance(bench.made(proposal).position, SIMD3(80, 40, 10)) < 1e-9)
    }

    /// One level and one touching; and each set of kinds can be asked for,
    /// which turns the lid as it needs.
    @Test func oneLevelAndOneTouchingAndTheOthersForTheAsking() throws {
        var bench = Bench()
        let picks = [
            bench.face("Lid.end", of: bench.lidThing, at: SIMD3(80, 0, 5), normal: up),
            bench.face("Lid.v_min", of: bench.lidThing, at: SIMD3(80, 0, 0), normal: -across),
            bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up),
            bench.face("Wall.v_max", of: bench.baseThing, at: SIMD3(0, 40, 0), normal: across),
        ]
        let proposal = try bench.propose(picks).get()
        #expect(proposal.brief == "Touching + Flush · Lid to Base")
        #expect(proposal.freedom?.count == 1 && proposal.freedom?.slides == [along])
        let level = try bench.propose(picks, kinds: [.flush, .flush]).get()
        #expect(level.pairs.map(\.mate.kind) == [.flush, .flush] && level.sets == proposal.sets)
        // Level both ways, the lid is turned half round to face as the
        // wall does.
        let stood = bench.made(level)
        #expect(simd_length(stood.rotation.act(across) + across) < 1e-9)
        #expect(bench.propose(picks, kinds: [.coaxial, .flush]).refusal?.brief == "Not flush + coaxial")
    }

    /// A flat face level and a round one in line, the axis along the face:
    /// a slide along the axis left.
    @Test func oneLevelAndOneInLineLeaveASlideAlongTheAxis() throws {
        var bench = Bench()
        let picks = [
            bench.face("Lid.end", of: bench.lidThing, at: SIMD3(80, 0, 5), normal: up),
            bench.round("Rod.side", of: bench.lidThing, at: SIMD3(80, 10, 5), axis: along),
            bench.round("Groove.side", of: bench.baseThing, at: SIMD3(0, 20, 10), axis: along),
            bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up),
        ]
        let proposal = try bench.propose(picks).get()
        #expect(proposal.brief == "Flush + Coaxial · Lid to Base")
        #expect(proposal.sets == [[.flush, .coaxial], [.touching, .coaxial]])
        #expect(proposal.freedom?.count == 1 && proposal.freedom?.slides == [along])
        #expect(simd_distance(bench.made(proposal).position, SIMD3(80, 10, 5)) < 1e-9)
    }

    /// A round face in line and the ends level: the thing can only turn
    /// about the axis, at a point of it.
    @Test func inLineWithTheEndsLevelLeavesATurn() throws {
        var bench = Bench()
        let picks = [
            bench.round("Rod.side", of: bench.lidThing, at: SIMD3(80, 10, 5), axis: along),
            bench.face("Rod.end", of: bench.lidThing, at: SIMD3(110, 10, 5), normal: along),
            bench.round("Groove.side", of: bench.baseThing, at: SIMD3(0, 20, 10), axis: along),
            bench.face("Base.u_max", of: bench.baseThing, at: SIMD3(60, 0, 0), normal: along),
        ]
        let proposal = try bench.propose(picks).get()
        #expect(proposal.brief == "Flush + Coaxial · Lid to Base")
        #expect(proposal.freedom?.count == 1 && proposal.freedom?.slides.isEmpty == true)
        #expect(proposal.freedom?.turnAxis.map { abs(simd_dot($0, along)) > 1 - 1e-9 } == true)
        #expect(simd_distance(bench.made(proposal).position, SIMD3(30, 10, 5)) < 1e-9)
    }

    /// One mate alone: a face on a face leaves the face to slide over and
    /// a turn on it, an axis in line a slide along it and a spin, and a
    /// ball on a ball every turn and no slide.
    @Test func oneMateLeavesAFaceALineOrAPoint() throws {
        let bench = Bench()
        let level = try bench.propose([
            bench.face("Lid.end", of: bench.lidThing, at: SIMD3(80, 0, 5), normal: up),
            bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up),
        ]).get()
        #expect(level.mate.kind == .flush && level.freedom?.count == 3 && level.freedom?.slides.count == 2)
        let inLine = try bench.propose([
            bench.round("Rod.side", of: bench.lidThing, at: SIMD3(80, 10, 5), axis: along),
            bench.round("Groove.side", of: bench.baseThing, at: SIMD3(0, 20, 10), axis: along),
        ]).get()
        #expect(inLine.mate.kind == .coaxial && inLine.freedom?.count == 2 && inLine.freedom?.slides == [along])
        let joint = try bench.propose([
            bench.ball("Knob.skin", of: bench.lidThing, at: SIMD3(80, 0, 12)),
            bench.ball("Cup.skin", of: bench.baseThing, at: SIMD3(30, 20, 16)),
        ]).get()
        #expect(joint.mate.kind == .point && joint.brief == "Point · Lid to Base")
        #expect(joint.freedom?.count == 3 && joint.freedom?.slides.isEmpty == true)
        #expect(joint.kinds == [.point, .distance, .locked])
    }

    /// A ball is held by its center: to a ball, a corner or an axis, and
    /// to an origin plane, but not into a flat face of a solid.
    @Test func aBallIsNotSunkIntoAFlatFace() throws {
        let bench = Bench()
        let knob = bench.ball("Knob.skin", of: bench.lidThing, at: SIMD3(80, 0, 12))
        let top = bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up)
        let refusal = try #require(bench.propose([knob, top]).refusal)
        #expect(refusal.brief == "No mate between these" && refusal.reason.contains("held by its center"))
        let bore = bench.round("Bore.side", of: bench.baseThing, at: SIMD3(30, 20, 0), axis: up)
        #expect(try bench.propose([knob, bore]).get().mate.kind == .point)
        #expect(try bench.propose([knob, MatePick.origin(.xy, of: nil, frame: .identity)]).get().mate.kind == .point)
    }

    /// What is picked of the one has to stand to itself as what is picked
    /// of the other does.
    @Test func whatCannotAllBeMetSaysByHowMuch() throws {
        let bench = Bench()
        let picks = [
            bench.face("Lid.end", of: bench.lidThing, at: SIMD3(80, 0, 5), normal: up),
            bench.face("Lid.v_max", of: bench.lidThing, at: SIMD3(80, 20, 0), normal: across),
            bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up),
            bench.face("Ramp.e0", of: bench.baseThing, at: SIMD3(0, 40, 0), normal: SIMD3(0, 0.6, 0.8)),
        ]
        let refusal = try #require(bench.propose(picks).refusal)
        #expect(refusal.brief == "Cannot all be met")
        #expect(refusal.reason.contains("53.1°"))
        // Of three things, and more of one than of the other.
        var other = picks[3]
        other.thing = .body(UUID())
        #expect(bench.propose([picks[0], picks[1], picks[2], other]).refusal?.brief == "Of 3 things")
        #expect(bench.propose([picks[0], picks[1], picks[2], picks[2], picks[3]]).refusal?.brief == "Pick as many of each")
    }

    /// With the lid sat on the base already, its top cannot be made level
    /// with the base's as well, whatever goes with it.
    @Test func severalThatConflictWithAMateSayWithWhat() throws {
        var bench = Bench()
        _ = bench.seat()
        let picks = [
            bench.face("Lid.end", of: bench.lidThing, at: SIMD3(80, 0, 15), normal: up),
            bench.face("Lid.v_max", of: bench.lidThing, at: SIMD3(80, 20, 10), normal: across),
            bench.face("Base.end", of: bench.baseThing, at: SIMD3(0, 0, 10), normal: up),
            bench.face("Base.v_max", of: bench.baseThing, at: SIMD3(0, 40, 0), normal: across),
        ]
        let refusal = try #require(bench.propose(picks).refusal)
        #expect(refusal.brief == "Would conflict with Seat")
        #expect(refusal.reason.contains("5 mm out"))
        // The seat again, with a side level besides: only the side is made.
        let again = try bench.propose([
            bench.face("Lid.start", of: bench.lidThing, at: SIMD3(80, 0, 10), normal: -up), picks[1], picks[2], picks[3],
        ]).get()
        #expect(again.pairs.count == 1 && again.mate.kind == .flush && again.freedom?.count == 1)
    }

    /// Two bodies of a part that is not being worked in are mated in the
    /// part; one of them and something outside it, where the part is.
    @Test func theMateGoesInThePartThatHoldsBothPicked() throws {
        let contents = try DocumentContents(script: """
        Base = body() {
          base = box(length = 60, width = 40, height = 10, position = [30, 20, 5])
        }
        Fixture = part(position = [120, 0, 0]) {
          Plate = body() {
            plate = box(length = 40, width = 30, height = 6, position = [20, 15, 3])
          }
          Clamp = part() {
            Jaw = body() {
              jaw = box(length = 10, width = 10, height = 10, position = [5, 5, 5])
            }
            Screw = body(position = [20, 0, 0]) {
              screw = cylinder(radius = 2, height = 12, position = [0, 0, 6])
            }
          }
        }
        """)
        func id(_ name: String) throws -> UUID { try #require(contents.features.first { $0.name == name }?.id) }
        let (base, plate, jaw, screw) = (try id("base"), try id("plate"), try id("jaw"), try id("screw"))
        let (fixture, clamp) = (try id("Fixture"), try id("Clamp"))
        #expect(contents.mateScope(from: nil, solids: [plate, jaw]) == fixture)
        #expect(contents.mateScope(from: nil, solids: [jaw, screw]) == clamp)
        #expect(contents.mateScope(from: fixture, solids: [screw, jaw, jaw, screw]) == clamp)
        #expect(contents.mateScope(from: nil, solids: [base, jaw]) == nil)
        // One pick says nothing yet, and two faces of one body go no
        // further in than the part the body is in.
        #expect(contents.mateScope(from: nil, solids: [jaw]) == nil)
        #expect(contents.mateScope(from: nil, solids: [jaw, jaw]) == clamp)
        // A face and the origin of the part it is in, or a datum of that
        // part; a datum of the document keeps it in the document.
        #expect(contents.mateScope(from: nil, solids: [plate], others: [fixture]) == fixture)
        #expect(contents.mateScope(from: nil, solids: [jaw], others: [fixture]) == fixture)
        #expect(contents.mateScope(from: nil, solids: [jaw], others: [clamp]) == clamp)
        #expect(contents.mateScope(from: nil, solids: [jaw], others: [nil]) == nil)
    }
}

private extension Result {
    var refusal: Failure? {
        if case let .failure(failure) = self { failure } else { nil }
    }
}

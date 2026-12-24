// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

private func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>, within tolerance: Double = 1e-6) -> Bool {
    simd_length(a - b) < tolerance
}

/// Things that stand somewhere, and the part being worked in: what a drag
/// on a solid moves (Standing.swift).
@Suite struct StandingTests {
    /// A bolt in a clamp in a fixture, a base beside the clamp, and a ball
    /// in no part.
    private struct Bench {
        var contents = DocumentContents()
        var bolt: Feature, base: Feature, ball: Feature, clamp: Feature, fixture: Feature

        init() {
            bolt = contents.add(.cylinder(Feature.Cylinder()), named: "Bolt")
            base = contents.add(.box(Feature.Box()), named: "Base")
            ball = contents.add(.sphere(Feature.Sphere()), named: "Ball")
            clamp = contents.group([bolt.id], named: "Clamp")
            fixture = contents.group([clamp.id, base.id], named: "Fixture")
        }
    }

    @Test func aPressFindsTheThingDirectlyInThePartBeingWorkedIn() {
        let bench = Bench()
        let things = bench.contents.things
        #expect(bench.contents.partOf[bench.clamp.id] == bench.fixture.id)

        // With nothing active, the bolt is the fixture's to move.
        #expect(things.thing(holding: bench.bolt.id, in: nil) == .part(bench.fixture.id))
        #expect(things.thing(holding: bench.base.id, in: nil) == .part(bench.fixture.id))
        #expect(things.thing(holding: bench.ball.id, in: nil) == .body(bench.ball.id))
        // In the fixture it is the clamp's, and the base is itself.
        #expect(things.thing(holding: bench.bolt.id, in: bench.fixture.id) == .part(bench.clamp.id))
        #expect(things.thing(holding: bench.base.id, in: bench.fixture.id) == .body(bench.base.id))
        // In the clamp it is the bolt.
        #expect(things.thing(holding: bench.bolt.id, in: bench.clamp.id) == .body(bench.bolt.id))
        // What is outside the part being worked in is no thing of it.
        #expect(things.thing(holding: bench.ball.id, in: bench.fixture.id) == nil)
        #expect(things.thing(holding: bench.base.id, in: bench.clamp.id) == nil)
    }

    @Test func thingsInAScopeAreItsBodiesPartsAndInstancesInOrder() {
        var bench = Bench()
        let again = bench.contents.add(.instance(Feature.Instance(of: bench.fixture.id)), named: "Fixture Again")
        let things = bench.contents.things

        #expect(things.things(in: nil) == [.part(bench.fixture.id), .body(bench.ball.id), .instance(again.id)])
        #expect(things.things(in: bench.fixture.id) == [.part(bench.clamp.id), .body(bench.base.id)])
        #expect(things.things(in: bench.clamp.id) == [.body(bench.bolt.id)])
        #expect(things.scope(of: .part(bench.clamp.id)) == bench.fixture.id)
        #expect(things.scope(of: .instance(again.id)) == nil)
        #expect(things.label(of: .part(bench.clamp.id)) == "Clamp")
    }

    @Test func anInstanceIsAThingWhereItIsAndNotWhereWhatItShowsIs() {
        var bench = Bench()
        let again = bench.contents.add(.instance(Feature.Instance(of: bench.clamp.id)), named: "Clamp Again")
        let shelf = bench.contents.group([again.id], named: "Shelf")
        let things = bench.contents.things

        #expect(things.thing(holding: again.id, in: nil) == .part(shelf.id))
        #expect(things.thing(holding: again.id, in: shelf.id) == .instance(again.id))
        // The clamp it shows is worked in as the original: the instance is
        // outside it.
        #expect(things.thing(holding: again.id, in: bench.clamp.id) == nil)
        #expect(things.features(of: .instance(again.id)) == [again.id])
    }

    @Test func aBodyIsOneThingWhicheverOfItsFeaturesIsPressed() {
        var contents = DocumentContents()
        let block = contents.add(.box(Feature.Box()), named: "Block")
        let round = contents.add(.fillet(Feature.Blend(target: block.id, edges: [])), named: "Fillet")
        let bevel = contents.add(.chamfer(Feature.Blend(target: round.id, edges: [])), named: "Chamfer")
        let other = contents.add(.box(Feature.Box()), named: "Other")
        let things = contents.things

        #expect(things.thing(holding: bevel.id, in: nil) == .body(block.id))
        #expect(things.thing(holding: round.id, in: nil) == .body(block.id))
        #expect(things.features(of: .body(block.id)) == [block.id, round.id, bevel.id])
        #expect(things.things(in: nil) == [.body(block.id), .body(other.id)])
    }

    @Test func whatIsNoSolidOfItsOwnIsNoThing() {
        var contents = DocumentContents()
        let block = contents.add(.box(Feature.Box()), named: "Block")
        let tool = contents.add(.cylinder(Feature.Cylinder()), named: "Drill")
        let cut = contents.add(
            .boolean(Feature.Boolean(operation: .cut, target: block.id, tools: [tool.id])), named: "Cut"
        )
        let outline = contents.add(.sketch(Feature.Sketch()), named: "Outline")
        let things = contents.things

        // The drill went into the block; the sketch is a drawing.
        #expect(things.things(in: nil) == [.body(block.id)])
        #expect(things.thing(holding: outline.id, in: nil) == nil)
        #expect(things.thing(holding: cut.id, in: nil) == .body(block.id))
    }

    @Test func aThingStandsWhereItsPartsAndItsOwnPlacementPutIt() {
        var bench = Bench()
        bench.contents.place(.part(bench.fixture.id), at: Placement(position: SIMD3(100, 0, 0)))
        bench.contents.place(.part(bench.clamp.id), at: Placement(position: SIMD3(0, 20, 0), angle: 90))
        bench.contents.place(.body(bench.bolt.id), at: Placement(position: SIMD3(5, 0, 0)))
        let things = bench.contents.things

        #expect(things.placement(of: .part(bench.clamp.id)).position == SIMD3(0, 20, 0))
        #expect(near(things.frame(of: .part(bench.clamp.id)).position, SIMD3(100, 0, 0)))
        #expect(near(things.standing(of: .part(bench.clamp.id)).position, SIMD3(100, 20, 0)))
        // The bolt is 5 along the clamp's x, which a quarter turn has made
        // the fixture's y.
        #expect(near(things.frame(of: .body(bench.bolt.id)).position, SIMD3(100, 20, 0)))
        #expect(near(things.standing(of: .body(bench.bolt.id)).position, SIMD3(100, 25, 0)))
        #expect(near(things.standing(of: .body(bench.ball.id)).position, .zero))
    }

    @Test func aLonePrimitiveMovesByItsOwnPlacementAndABuiltBodyByTheBodys() {
        var contents = DocumentContents()
        let block = contents.add(.box(Feature.Box()), named: "Block")
        let plate = contents.add(.box(Feature.Box()), named: "Plate")
        let round = contents.add(.fillet(Feature.Blend(target: plate.id, edges: [])), named: "Fillet")
        let there = Placement(position: SIMD3(0, 0, 30))

        contents.place(.body(block.id), at: there)
        contents.place(.body(plate.id), at: there)
        #expect(contents.feature(block.id)?.movablePlacement == there)
        #expect(contents.feature(block.id)?.bodyPlacement == nil)
        // The plate's box is where it was made; the body it starts stands
        // somewhere else, and so does what is built on it.
        #expect(contents.feature(plate.id)?.movablePlacement == .identity)
        #expect(contents.feature(plate.id)?.bodyPlacement == there)
        #expect(contents.frame(of: round.id) == there)
        let things = contents.things
        #expect(things.placement(of: .body(block.id)) == there && things.placement(of: .body(plate.id)) == there)
        #expect(near(things.standing(of: .body(plate.id)).position, SIMD3(0, 0, 30)))

        // Put back, the body says nothing of where it is.
        contents.place(.body(plate.id), at: .identity)
        #expect(contents.feature(plate.id)?.bodyPlacement == nil)
    }

    @Test func aThingPlacedIsDrawnThereAndReadBackThere() async throws {
        var bench = Bench()
        let evaluator = Evaluator()
        let first = await evaluator.evaluate(bench.contents)
        #expect(first.failures == 0)

        // A part moved builds nothing again.
        bench.contents.place(.part(bench.fixture.id), at: Placement(position: SIMD3(100, 0, 0)))
        let stood = await evaluator.evaluate(bench.contents)
        #expect(stood.rebuilt == 0 && stood.failures == 0)

        // The base, 10 square about its middle, slid 40 along y inside the
        // fixture, which stands 100 along x.
        bench.contents.place(.body(bench.base.id), at: Placement(position: SIMD3(0, 40, 0)))
        let moved = await evaluator.evaluate(bench.contents)
        #expect(moved.failures == 0)
        let part = try #require(moved.model.parts.first { $0.id == moved.partID(of: bench.base.id) })
        let bounds = DimensionalBounds(of: part.mesh)
        #expect(near(SIMD3<Double>(bounds.min), SIMD3(95, 35, -5), within: 1e-3))
        #expect(near(SIMD3<Double>(bounds.max), SIMD3(105, 45, 5), within: 1e-3))
        // And it is where the things say it stands.
        #expect(near(bench.contents.things.standing(of: .body(bench.base.id)).position, SIMD3(100, 40, 0)))

        // Written, and read back where it was put.
        let reopened = try DocumentContents(script: bench.contents.script)
        let base = try #require(reopened.features.first { $0.name == bench.base.name })
        #expect(near(reopened.things.standing(of: .body(base.id)).position, SIMD3(100, 40, 0)))
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// What of a solid another can be lined up with, as the kernel says it
/// (Landmarks.swift).
@Suite struct LandmarkTests {
    @Test func aBlockHasSixFacesTwelveEdgesAndEightCorners() async throws {
        var contents = DocumentContents()
        var shape = Feature.Box()
        shape.length = 60
        shape.width = 40
        shape.corner = .identity
        let block = contents.add(.box(shape), named: "Block")
        let evaluator = Evaluator()
        let built = await evaluator.evaluate(contents)
        #expect(built.failures == 0)
        let solid = try #require(await evaluator.builtSolid(of: block.id))
        let marks = try Kernel.landmarks(solid)
        #expect(marks.faces.count == 6 && marks.edges.count == 12 && marks.corners.count == 8)

        // Each face looks out of the block, and the top is the one the
        // topology calls by the same number.
        let middle = SIMD3<Double>(30, 20, 5)
        for face in marks.faces {
            guard case let .plane(at, normal) = face else {
                Issue.record("a block's face is flat: \(face)")
                continue
            }
            #expect(simd_dot(at - middle, normal) > 0 && abs(simd_length(normal) - 1) < 1e-12)
        }
        #expect(try Kernel.topology(solid).faces.count == marks.faces.count)

        let landmarks = marks.landmarks(part: 7)
        #expect(landmarks.count == 26 && landmarks.allSatisfy { $0.part == 7 })
        let tops = landmarks.filter {
            if case let .plane(at, normal) = $0.shape { normal.z > 0.99 && abs(at.z - 10) < 1e-9 } else { false }
        }
        #expect(tops.count == 1)

        // Stood somewhere else, so are they.
        let there = Placement(position: SIMD3(100, 0, 0), angle: 90)
        let placed = marks.placed(by: there).landmarks(part: 7)
        #expect(placed.contains {
            if case let .point(at) = $0.shape { simd_length(at - SIMD3(100, 0, 0)) < 1e-9 } else { false }
        })
        #expect(placed.contains {
            if case let .point(at) = $0.shape { simd_length(at - SIMD3(60, 60, 10)) < 1e-9 } else { false }
        })
    }

    @Test func aHoleIsAnAxisWithTheMaterialOutsideItAndAPinOneWithItInside() async throws {
        var contents = DocumentContents()
        var shape = Feature.Box()
        shape.length = 60
        shape.width = 40
        shape.corner = .identity
        let block = contents.add(.box(shape), named: "Block")
        var round = Feature.Cylinder()
        round.radius = 3
        round.height = 10
        round.base = Placement(position: SIMD3(30, 20, 0))
        let drill = contents.add(.cylinder(round), named: "Drill")
        let plate = contents.add(
            .boolean(Feature.Boolean(operation: .cut, target: block.id, tools: [drill.id])), named: "Plate"
        )
        var peg = Feature.Cylinder()
        peg.radius = 3
        peg.height = 12
        peg.base = .identity
        let pin = contents.add(.cylinder(peg), named: "Pin")
        let evaluator = Evaluator()
        let built = await evaluator.evaluate(contents)
        #expect(built.failures == 0)

        func axes(_ id: UUID) async throws -> [Landmark] {
            let solid = try #require(await evaluator.builtSolid(of: id))
            return try Kernel.landmarks(solid).landmarks(part: 1).filter(\.isAxis)
        }
        // One axis for the hole, however many pieces its wall is in, and
        // none again for its rims.
        let hole = try await axes(plate.id)
        #expect(hole.count == 1)
        guard case let .axis(at, way, radius, isInner) = try #require(hole.first).shape else { return }
        #expect(isInner == true && radius.map { abs($0 - 3) < 1e-9 } == true)
        #expect(abs(abs(way.z) - 1) < 1e-9 && abs(at.x - 30) < 1e-9 && abs(at.y - 20) < 1e-9)

        let shaft = try await axes(pin.id)
        #expect(shaft.count == 1)
        guard case let .axis(_, _, _, inside) = try #require(shaft.first).shape else { return }
        #expect(inside == false)

        // Its points are the middles of its two rims: where a rim closes on
        // itself is no corner to line up, nor is it on the hole's.
        func points(_ id: UUID) async throws -> [SIMD3<Double>] {
            let solid = try #require(await evaluator.builtSolid(of: id))
            return try Kernel.landmarks(solid).landmarks(part: 1).compactMap {
                if case let .point(at) = $0.shape { at } else { nil }
            }
        }
        let ofPin = try await points(pin.id)
        #expect(ofPin.count == 2 && ofPin.allSatisfy { abs($0.x) < 1e-9 && abs($0.y) < 1e-9 }, "\(ofPin)")
        #expect(try await points(plate.id).count == 8 + 2)
    }
}

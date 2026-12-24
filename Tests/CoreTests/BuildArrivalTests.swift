// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import Testing
import os
import simd
@testable import DimensionalCore

/// What a first build tells of each solid as it comes, for a window to draw
/// before the whole model is in (`Evaluator.evaluate`'s `arrivals`).
struct BuildArrivalTests {
    /// Three solids built from nothing, two of them used up by a cut, one
    /// hidden, and one in a part that stands elsewhere.
    private let text = """
    ball = sphere(radius = 10)
    Body = body() {
      block = box(length = 40, width = 20, height = 10, position = [70, 10, 5])
      drill = cylinder(radius = 3, height = 10, position = [70, 10, 5], union = false)
      plate = cut(drill)
    }
    hidden = box(length = 5, width = 5, height = 5, position = [2.5, 52.5, 2.5])
    Moved = part(position = [0, 0, 100]) {
      puck = cylinder(radius = 8, height = 4, position = [0, 0, 2])
    }
    """

    private func contents() throws -> DocumentContents {
        var contents = try DocumentContents(script: text, settling: false)
        let index = try #require(contents.features.firstIndex { $0.name == "hidden" })
        contents.features[index].isHidden = true
        return contents
    }

    private func evaluate(_ contents: DocumentContents) async -> (Evaluation, [BuildArrival]) {
        let told = OSAllocatedUnfairLock(initialState: [BuildArrival]())
        let evaluation = await Evaluator().evaluate(contents, arrivals: { arrival in
            told.withLock { $0.append(arrival) }
        })
        return (evaluation, told.withLock { $0 })
    }

    @Test func eachDrawnSolidArrivesWithTheMeshTheModelDrawsUnderItsNumber() async throws {
        let contents = try contents()
        let (evaluation, arrivals) = await evaluate(contents)
        func id(_ name: String) -> UUID? { contents.features.first { $0.name == name }?.id }
        let drawn = arrivals.filter { $0.mesh != nil }
        // The solids the model draws, and nothing it does not: not what
        // the cut used up, and not the hidden box.
        #expect(Set(drawn.map(\.feature)) == Set(["ball", "plate", "puck"].compactMap(id)))
        #expect(!arrivals.contains { $0.feature == id("block") || $0.feature == id("drill") || $0.feature == id("hidden") })
        for arrival in drawn {
            let part = try #require(evaluation.model.parts.first { $0.id == arrival.partID })
            #expect(evaluation.featureIDs[arrival.partID] == arrival.feature)
            let mesh = try #require(arrival.mesh)
            #expect(mesh.vertices.count == part.mesh.vertices.count)
            #expect(mesh.indices == part.mesh.indices)
            // As it was built, as the model has it, and its box where the
            // model stands it.
            let built = DimensionalBounds(of: part.localMesh), told = DimensionalBounds(of: mesh)
            #expect(isClose(built.min, told.min, tolerance: 1e-3) && isClose(built.max, told.max, tolerance: 1e-3))
            let shown = DimensionalBounds(of: part.mesh)
            #expect(isClose(arrival.low, shown.min, tolerance: 0.5) && isClose(arrival.high, shown.max, tolerance: 0.5))
            #expect(part.object.color == arrival.color)
        }
        // A solid drawn where it was built is drawn under the revision it
        // arrived with, so a window that drew it need not draw it again.
        let ball = try #require(drawn.first { $0.feature == id("ball") })
        #expect(evaluation.model.parts.first { $0.id == ball.partID }?.revision == ball.revision)
        // The one in a part that stands elsewhere arrives as it was built,
        // with where it stands, and its box is there.
        let puck = try #require(drawn.first { $0.feature == id("puck") })
        #expect(puck.low.z > 99)
        #expect(puck.placement?.columns.3.z == 100)
        #expect(DimensionalBounds(of: try #require(puck.mesh)).max.z < 5)
        #expect(ball.placement == nil)
    }

    /// A window keeps the mesh it drew of a part while the part's revision
    /// stays, and only stands it where the part's placement says. So the
    /// picture of a build under way and the model it ends in must agree
    /// on both for a part they draw under the same revision: a mesh that
    /// arrived already moved would be moved again by the model's
    /// placement.
    @Test func whatArrivedIsNotMovedAgainByTheModelThatFollows() async throws {
        let contents = try contents()
        let (evaluation, arrivals) = await evaluate(contents)
        let interim = DimensionalModel(interim: arrivals.filter { $0.mesh != nil })
        #expect(interim.parts.count == 3)
        for shown in interim.parts {
            let part = try #require(evaluation.model.parts.first { $0.id == shown.id })
            // Where the model has it, either way.
            let was = DimensionalBounds(of: shown.mesh), now = DimensionalBounds(of: part.mesh)
            #expect(isClose(was.min, now.min, tolerance: 1e-3) && isClose(was.max, now.max, tolerance: 1e-3))
            guard shown.revision == part.revision else { continue }
            #expect(shown.placement == part.placement)
            #expect(shown.localMesh.vertices.map(\.position) == part.localMesh.vertices.map(\.position))
        }
        // The one in a part that stands elsewhere is drawn there by its
        // placement, under the revision it arrived with.
        let puck = try #require(contents.features.first { $0.name == "puck" }?.id)
        let told = try #require(arrivals.first { $0.feature == puck && $0.mesh != nil })
        let part = try #require(evaluation.model.parts.first { $0.id == told.partID })
        #expect(part.placement != nil && part.revision == told.revision)
    }

    @Test func aSolidBuiltFromOthersArrivesAsABoxBeforeItsMesh() async throws {
        let contents = try contents()
        let (_, arrivals) = await evaluate(contents)
        let plate = try #require(contents.features.first { $0.name == "plate" }?.id)
        let told = arrivals.filter { $0.feature == plate }
        #expect(told.map { $0.mesh != nil } == [false, true])
        let box = try #require(told.first)
        #expect(isClose(box.low, SIMD3(50, 0, 0), tolerance: 1e-3))
        #expect(isClose(box.high, SIMD3(90, 20, 10), tolerance: 1e-3))
    }

    @Test func toldOrNotTheBuildComesOutTheSame() async throws {
        let contents = try contents()
        let plain = await Evaluator().evaluate(contents)
        let (told, _) = await evaluate(contents)
        #expect(plain.featureIDs == told.featureIDs)
        let parts = plain.model.parts.map { [$0.id: $0.mesh.vertices.count] }
        #expect(parts == told.model.parts.map { [$0.id: $0.mesh.vertices.count] })
        #expect(plain.model.parts.map(\.revision) == told.model.parts.map(\.revision))
    }

    @Test func anEditAfterwardsTellsOfWhatItRebuildsOnly() async throws {
        var contents = try contents()
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let told = OSAllocatedUnfairLock(initialState: [BuildArrival]())
        contents.renameBody(try #require(contents.features.first { $0.name == "ball" }).id, to: "Ball")
        _ = await evaluator.evaluate(contents, arrivals: { arrival in told.withLock { $0.append(arrival) } })
        #expect(told.withLock { $0 }.isEmpty)
    }

    @Test func theInterimModelDrawsBoxesUntilMeshesComeAndNeverMistakesOneForTheOther() throws {
        let mesh = DimensionalMesh.box(low: .zero, high: SIMD3(1, 1, 1), color: .one)
        let box = BuildArrival(
            feature: UUID(), partID: 3, label: "Plate", color: .one, low: .zero, high: SIMD3(2, 3, 4), mesh: nil,
            revision: 7
        )
        var drawn = box
        drawn.partID = 4
        drawn.mesh = mesh
        let model = DimensionalModel(interim: [drawn, box])
        #expect(model.parts.map(\.id) == [3, 4])
        #expect(model.parts.map(\.isPlaceholder) == [true, false])
        // A box's revision is none a solid has, so its mesh replaces it.
        #expect(model.parts[0].revision != box.revision)
        #expect(model.parts[1].revision == 7)
        #expect(isClose(model.bounds.max, SIMD3(2, 3, 4)))
        #expect(model.parts[0].mesh.triangleCount == 12 && model.parts[0].mesh.edgeCount == 12)
        // Its faces face out.
        let center = SIMD3<Float>(1, 1.5, 2)
        let placeholder = model.parts[0].mesh
        for corner in stride(from: 0, to: placeholder.indices.count, by: 3) {
            let a = placeholder.vertices[Int(placeholder.indices[corner])].position
            let b = placeholder.vertices[Int(placeholder.indices[corner + 1])].position
            let c = placeholder.vertices[Int(placeholder.indices[corner + 2])].position
            #expect(simd_dot(simd_cross(b - a, c - a), (a + b + c) / 3 - center) > 0)
        }
    }
}

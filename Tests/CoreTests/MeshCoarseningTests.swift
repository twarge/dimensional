// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import Testing
import simd
@testable import DimensionalCore

/// The coarser meshes drawn while the view turns (MeshCoarsening.swift).
struct MeshCoarseningTests {
    private func mesh(_ script: String) async throws -> DimensionalMesh {
        let evaluation = await Evaluator().evaluate(try DocumentContents(script: script))
        return try #require(evaluation.model.parts.first?.mesh)
    }

    /// Every index names a vertex, and no triangle has two corners alike.
    private func isSound(_ mesh: DimensionalMesh) -> Bool {
        let count = UInt32(mesh.vertices.count)
        guard mesh.indices.allSatisfy({ $0 < count }), mesh.edgeIndices.allSatisfy({ $0 < count }) else { return false }
        var corner = 0
        while corner + 2 < mesh.indices.count {
            let a = mesh.indices[corner], b = mesh.indices[corner + 1], c = mesh.indices[corner + 2]
            if a == b || b == c || a == c { return false }
            corner += 3
        }
        return mesh.edgeIDs.isEmpty || mesh.edgeIDs.count == mesh.edgeCount
    }

    @Test func aSphereComesOutWithFewerTrianglesAndTheSameSize() async throws {
        let fine = try await mesh("ball = sphere(radius = 10)")
        let target = fine.triangleCount / 8
        let coarse = try #require(fine.coarsened(toward: target))
        #expect(coarse.triangleCount <= target)
        #expect(coarse.triangleCount > target / 8)
        #expect(isSound(coarse))
        let before = DimensionalBounds(of: fine), after = DimensionalBounds(of: coarse)
        // Gathering pulls a vertex in, by no more than a cell.
        #expect(simd_length(before.extents - after.extents) < simd_length(before.extents) * 0.2)
        #expect(simd_length(before.center - after.center) < 0.5)
        // Its normals still point out of it.
        let outward = coarse.vertices.filter { simd_dot($0.normal, $0.position - after.center) > 0 }.count
        #expect(Double(outward) > Double(coarse.vertices.count) * 0.95)
    }

    @Test func facesAndEdgesKeepTheirNumbers() async throws {
        let fine = try await mesh("""
        Body = body() {
          block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])
          drill = cylinder(radius = 3, height = 10, position = [20, 10, 5], union = false)
          plate = cut(drill)
        }
        """)
        // Small enough to be gathered at all.
        guard let coarse = fine.coarsened(toward: max(fine.triangleCount / 3, 8)) else {
            Issue.record("the plate was not made coarser")
            return
        }
        #expect(isSound(coarse))
        let faces = Set(fine.vertices.map(\.faceID)), kept = Set(coarse.vertices.map(\.faceID))
        #expect(kept.isSubset(of: faces))
        // The flat faces of a block are too big to vanish into a cell.
        #expect(kept.count >= faces.count - 2)
        #expect(Set(coarse.edgeIDs).isSubset(of: Set(fine.edgeIDs)))
    }

    @Test func aMeshThatIsSmallEnoughIsLeftAlone() async throws {
        let fine = try await mesh("block = box(length = 10, width = 10, height = 10, position = [5, 5, 5])")
        #expect(fine.coarsened(toward: fine.triangleCount) == nil)
        #expect(fine.coarsened(toward: 0) == nil)
        #expect(DimensionalMesh(vertices: [], indices: []).coarsened(toward: 10) == nil)
    }
}

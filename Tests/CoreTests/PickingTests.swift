// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// What is under the pointer all the way through the model, which a
/// right-click lists: `DimensionalModel.everything(under:)`.
struct PickingTests {
    /// A square of side 10 square to Z at height `z`, as one face, with
    /// its four sides as edges numbered from `edge`.
    private func plate(at z: Float, face: UInt32, edge: UInt32) -> DimensionalMesh {
        let corners = [SIMD3<Float>(0, 0, z), SIMD3(10, 0, z), SIMD3(10, 10, z), SIMD3(0, 10, z)]
        return DimensionalMesh(
            vertices: corners.map { DimensionalVertex(position: $0, normal: SIMD3(0, 0, 1), faceID: face) },
            indices: [0, 1, 2, 0, 2, 3],
            edgeIndices: [0, 1, 1, 2, 2, 3, 3, 0],
            edgeIDs: [edge, edge + 1, edge + 2, edge + 3]
        )
    }

    private func model(_ meshes: [DimensionalMesh]) -> DimensionalModel {
        let parts = meshes.enumerated().map { index, mesh in
            DimensionalPart(id: index + 1, object: DimensionalObject(name: "p\(index + 1)", label: "P\(index + 1)"), mesh: mesh)
        }
        return DimensionalModel(fileName: "test", mesh: DimensionalMesh(vertices: [], indices: []), bounds: DimensionalBounds(), parts: parts)
    }

    /// Looking straight down Z from above, a point of the screen for each
    /// millimeter.
    private let project: (SIMD3<Float>) -> SIMD2<Float>? = { SIMD2($0.x, $0.y) }

    private func down(at x: Float, _ y: Float) -> DimensionalRay {
        DimensionalRay(origin: SIMD3(x, y, 100), direction: SIMD3(0, 0, -1))
    }

    @Test func everyFaceTheRayGoesThroughNearestFirst() {
        // Three plates one over another, the second the top and bottom of
        // one part.
        var middle = plate(at: 5, face: 1, edge: 1)
        let under = plate(at: 2, face: 2, edge: 5)
        middle.indices += under.indices.map { $0 + 4 }
        middle.vertices += under.vertices
        let stacked = model([plate(at: 8, face: 1, edge: 1), middle])
        let hits = stacked.everything(under: down(at: 5, 5), pointer: SIMD2(5, 5), edgeTolerance: 0.5, project: project)
        #expect(hits.map(\.subElement) == [
            DimensionalSubElement(objectID: 1, element: .face(1)),
            DimensionalSubElement(objectID: 2, element: .face(1)),
            DimensionalSubElement(objectID: 2, element: .face(2)),
        ])
        #expect(zip(hits.map(\.distance), [92, 95, 98]).allSatisfy { abs($0 - $1) < 1e-3 })
        // What a click picks is the first of them.
        #expect(stacked.firstFace(hitBy: down(at: 5, 5)) == hits.first)
        // Off the plates there is nothing.
        #expect(stacked.everything(under: down(at: 20, 5), pointer: SIMD2(20, 5), edgeTolerance: 0.5, project: project).isEmpty)
    }

    @Test func edgesNearThePointerSeenOrHidden() {
        let stacked = model([plate(at: 8, face: 1, edge: 1), plate(at: 5, face: 1, edge: 1)])
        // Just inside the first side of each: the edge and the face it is
        // on, the upper plate's before the lower's, which is behind it.
        let hits = stacked.everything(under: down(at: 5, 0.2), pointer: SIMD2(5, 0.2), edgeTolerance: 0.5, project: project)
        #expect(hits.map(\.partID) == [1, 1, 2, 2])
        #expect(Set(hits.prefix(2).map(\.element)) == [.edge(1), .face(1)])
        #expect(Set(hits.suffix(2).map(\.element)) == [.edge(1), .face(1)])
        // With the solids' edges not drawn, only the faces are there.
        let faces = stacked.everything(
            under: down(at: 5, 0.2), pointer: SIMD2(5, 0.2), edgeTolerance: 0.5, solidEdges: false, project: project
        )
        #expect(faces.map(\.element) == [.face(1), .face(1)])
    }

    /// A click in a wireframe: a face where there is no edge, and the edge
    /// behind it where that is drawn.
    @Test func aFaceIsPickedAndTheEdgeBehindItOnlyWhenThatShows() {
        // The lower plate's first side runs behind the upper plate.
        var lower = plate(at: 5, face: 1, edge: 1)
        for index in lower.vertices.indices { lower.vertices[index].position.y += 4 }
        let stacked = model([plate(at: 8, face: 1, edge: 1), lower])
        func click(_ y: Float, hidden: Bool, ignoring: Set<Int> = []) -> DimensionalSubElement? {
            stacked.pick(
                down(at: 5, y), pointer: SIMD2(5, y), edgeTolerance: 0.5, depthSlack: 0.01,
                hiddenEdges: hidden, ignoring: ignoring, project: project, rayToward: { down(at: $0.x, $0.y) }
            )?.subElement
        }
        let face = DimensionalSubElement(objectID: 1, element: .face(1))
        #expect(click(2, hidden: true) == face)
        #expect(click(4.2, hidden: true) == DimensionalSubElement(objectID: 2, element: .edge(1)))
        #expect(click(4.2, hidden: false) == face)
        // What is not drawn is looked through.
        #expect(click(6, hidden: true, ignoring: [1]) == DimensionalSubElement(objectID: 2, element: .face(1)))
    }

    @Test func aMeshThatNamesNoFaceIsStruckAsItself() {
        // A sketch's tint: triangles on no face, and its lines.
        var tint = plate(at: 3, face: 0, edge: 1)
        let through = model([tint])
        let hits = through.everything(under: down(at: 5, 5), pointer: SIMD2(5, 5), edgeTolerance: 0.5, project: project)
        #expect(hits.count == 1 && hits[0].partID == 1 && hits[0].element == nil)
        // A wire alone, with nothing to strike, still has its lines; they
        // are offered whether the solids' edges are drawn or not.
        tint.indices = []
        let wire = model([tint]).everything(
            under: down(at: 5, 0.2), pointer: SIMD2(5, 0.2), edgeTolerance: 0.5, solidEdges: false, project: project
        )
        #expect(wire.map(\.element) == [.edge(1)])
    }

    @Test func whatIsOnlyLookedAtIsLeftOut() {
        var ghost = model([plate(at: 8, face: 1, edge: 1), plate(at: 5, face: 1, edge: 1)])
        ghost.parts[0].isUnpicked = true
        let hits = ghost.everything(under: down(at: 5, 5), pointer: SIMD2(5, 5), edgeTolerance: 0.5, project: project)
        #expect(hits.map(\.partID) == [2])
    }

    /// A pick that passes parts and triangles over by their boxes picks
    /// what trying every triangle and every edge does, to the last bit of
    /// the distance: among parts in every direction, some the same part over
    /// again where another is, some with two triangles in one place, seen
    /// through a perspective camera and square to the axes through a
    /// parallel one, from outside the parts and from inside them.
    @Test func aPickByBoxesIsAPickOfEveryTriangle() {
        var random = Scrambler(seed: 7)
        let parts = cylinders(count: 60, around: 16, rows: 3, spread: 40, random: &random, doubled: true)
        let crowd = model(parts)
        let cameras = [
            Camera(eye: SIMD3(70, -90, 60), target: SIMD3(20, 20, 0), orthographic: nil),
            Camera(eye: SIMD3(20, 20, 120), target: SIMD3(20, 20, 0), orthographic: 35),
            Camera(eye: SIMD3(5, 5, 2), target: SIMD3(40, 30, 1), orthographic: nil),
        ]
        var compared = 0, struck = 0, edges = 0
        for camera in cameras {
            for _ in 0..<50 {
                let pointer = camera.pointer(in: parts, random: &random)
                let ray = camera.ray(through: pointer)
                let ignoring: Set<Int> = [Int.random(in: 1...60, using: &random), Int.random(in: 1...60, using: &random)]
                func everyWay() -> [String] {
                    var said = [String]()
                    said.append("\(String(describing: crowd.firstFace(hitBy: ray)))")
                    said.append("\(String(describing: crowd.firstFace(hitBy: ray, ignoring: ignoring)))")
                    for (hiddenEdges, solidEdges) in [(false, true), (true, true), (false, false)] {
                        let hit = crowd.pick(
                            ray, pointer: pointer, edgeTolerance: 5, depthSlack: 0.01,
                            hiddenEdges: hiddenEdges, solidEdges: solidEdges,
                            project: camera.project, rayToward: camera.ray(toward:)
                        )
                        said.append("\(String(describing: hit))")
                    }
                    let all = crowd.everything(under: ray, pointer: pointer, edgeTolerance: 5, project: camera.project)
                    said.append("\(all)")
                    return said
                }
                let byBoxes = everyWay()
                let byEvery = MeshPickIndex.$triesEvery.withValue(true) { everyWay() }
                #expect(byBoxes == byEvery)
                compared += 1
                if crowd.firstFace(hitBy: ray) != nil { struck += 1 }
                if case .edge? = crowd.pick(ray, pointer: pointer, edgeTolerance: 5, depthSlack: 0.01,
                                            project: camera.project, rayToward: camera.ray(toward:))?.element { edges += 1 }
            }
        }
        // Enough of the rays strike something, and enough an edge, for the
        // comparison to say something.
        #expect(compared == 150)
        #expect(struck > 50)
        #expect(edges > 20)
    }

    /// `count` closed cylinders standing up at random across `spread`, each
    /// `around` sides by `rows` rows: the side face 1, the top 2 and the
    /// bottom 3; the top's rim edge 1, the bottom's 2 and the seam 3. With
    /// `doubled`, every fifth is the one before it again, and every third
    /// has its top twice over, the second time as face 4.
    private func cylinders(
        count: Int, around: Int, rows: Int, spread: Float, random: inout Scrambler, doubled: Bool
    ) -> [DimensionalMesh] {
        var meshes = [DimensionalMesh]()
        for index in 0..<count {
            if doubled, index % 5 == 4 {
                meshes.append(meshes[index - 1])
                continue
            }
            let center = SIMD3(Float.random(in: 0...spread, using: &random), Float.random(in: 0...spread, using: &random),
                               Float.random(in: -spread / 20...spread / 20, using: &random))
            let radius = Float.random(in: 2...6, using: &random), height = Float.random(in: 3...12, using: &random)
            var vertices = [DimensionalVertex](), indices = [UInt32](), edgeIndices = [UInt32](), edgeIDs = [UInt32]()
            func ring(_ z: Float, face: UInt32) -> UInt32 {
                let first = UInt32(vertices.count)
                for step in 0..<around {
                    let angle = Float(step) / Float(around) * 2 * .pi
                    let offset = SIMD3(cos(angle), sin(angle), 0)
                    vertices.append(DimensionalVertex(position: center + offset * radius + SIMD3(0, 0, z), normal: offset, faceID: face))
                }
                return first
            }
            func next(_ first: UInt32, _ step: Int) -> UInt32 { first + UInt32((step + 1) % around) }
            // The side, row on row.
            var rings = [UInt32]()
            for row in 0...rows { rings.append(ring(height * Float(row) / Float(rows), face: 1)) }
            for row in 0..<rows {
                for step in 0..<around {
                    let (a, b) = (rings[row] + UInt32(step), next(rings[row], step))
                    let (c, d) = (rings[row + 1] + UInt32(step), next(rings[row + 1], step))
                    indices += [a, b, d, a, d, c]
                }
            }
            // The rims and the seam.
            for step in 0..<around {
                edgeIndices += [rings[rows] + UInt32(step), next(rings[rows], step)]
                edgeIDs.append(1)
                edgeIndices += [rings[0] + UInt32(step), next(rings[0], step)]
                edgeIDs.append(2)
            }
            for row in 0..<rows {
                edgeIndices += [rings[row], rings[row + 1]]
                edgeIDs.append(3)
            }
            // The caps, as fans.
            func cap(_ z: Float, face: UInt32) {
                let rim = ring(z, face: face)
                vertices.append(DimensionalVertex(position: center + SIMD3(0, 0, z), normal: SIMD3(0, 0, 1), faceID: face))
                let middle = UInt32(vertices.count - 1)
                for step in 0..<around { indices += [middle, rim + UInt32(step), next(rim, step)] }
            }
            cap(height, face: 2)
            cap(0, face: 3)
            if doubled, index % 3 == 0 { cap(height, face: 4) }
            meshes.append(DimensionalMesh(vertices: vertices, indices: indices, edgeIndices: edgeIndices, edgeIDs: edgeIDs))
        }
        return meshes
    }
}

/// The canvas's camera (`ScreenProjection`), on a screen 800 by 600.
private struct Camera {
    var eye: SIMD3<Float>
    var forward: SIMD3<Float>
    var right: SIMD3<Float>
    var up: SIMD3<Float>
    var size = SIMD2<Float>(800, 600)
    var orthographic: Float?
    var half: Float = tan(Float.pi / 8)

    init(eye: SIMD3<Float>, target: SIMD3<Float>, orthographic: Float?) {
        self.eye = eye
        forward = simd_normalize(target - eye)
        let sideways = abs(forward.z) > 0.99 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(0, 0, 1)
        right = simd_normalize(simd_cross(forward, sideways))
        up = simd_cross(right, forward)
        self.orthographic = orthographic
    }

    var aspect: Float { size.x / size.y }

    /// Anywhere on the screen for half of them; for the rest, within a few
    /// points of where the end of an edge's segment lands, which is where a
    /// pick has edges to choose between.
    func pointer(in meshes: [DimensionalMesh], random: inout Scrambler) -> SIMD2<Float> {
        if Bool.random(using: &random), let mesh = meshes.randomElement(using: &random),
           let end = mesh.edgeIndices.randomElement(using: &random),
           let landed = project(mesh.vertices[Int(end)].position),
           landed.x >= 0, landed.y >= 0, landed.x <= size.x, landed.y <= size.y {
            return landed + SIMD2(Float.random(in: -4...4, using: &random), Float.random(in: -4...4, using: &random))
        }
        return SIMD2(Float.random(in: 0...size.x, using: &random), Float.random(in: 0...size.y, using: &random))
    }

    func project(_ point: SIMD3<Float>) -> SIMD2<Float>? {
        let offset = point - eye
        let ndcX: Float, ndcY: Float
        if let orthographic {
            ndcX = simd_dot(offset, right) / (orthographic * aspect)
            ndcY = simd_dot(offset, up) / orthographic
        } else {
            let depth = simd_dot(offset, forward)
            guard depth > 1e-6 else { return nil }
            ndcX = simd_dot(offset, right) / (depth * half * aspect)
            ndcY = simd_dot(offset, up) / (depth * half)
        }
        return SIMD2((ndcX + 1) / 2 * size.x, (1 - ndcY) / 2 * size.y)
    }

    func ray(through pointer: SIMD2<Float>) -> DimensionalRay {
        let ndcX = pointer.x / size.x * 2 - 1, ndcY = 1 - pointer.y / size.y * 2
        if let orthographic {
            return DimensionalRay(origin: eye + right * ndcX * orthographic * aspect + up * ndcY * orthographic, direction: forward)
        }
        return DimensionalRay(origin: eye, direction: forward + right * ndcX * half * aspect + up * ndcY * half)
    }

    func ray(toward point: SIMD3<Float>) -> DimensionalRay {
        if orthographic != nil {
            return DimensionalRay(origin: point - forward * simd_dot(point - eye, forward), direction: forward)
        }
        return DimensionalRay(origin: eye, direction: point - eye)
    }
}

/// SplitMix64: the same numbers every run.
private struct Scrambler: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE5_E9B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

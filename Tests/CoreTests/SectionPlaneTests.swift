// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// Section planes that face any way, as a sketch's plane does, and the cut
/// a sketch being drawn makes of the model.
struct SectionPlaneTests {
    /// The default box: ten each way, from the origin.
    private func box() -> DocumentContents {
        var contents = DocumentContents()
        contents.add(.box(.cornered), named: "Box")
        return contents
    }

    private func area(_ mesh: DimensionalMesh) -> Float {
        var total: Float = 0
        for i in stride(from: 0, to: mesh.indices.count - 2, by: 3) {
            let a = mesh.vertices[Int(mesh.indices[i])].position
            let b = mesh.vertices[Int(mesh.indices[i + 1])].position
            let c = mesh.vertices[Int(mesh.indices[i + 2])].position
            total += simd_length(simd_cross(b - a, c - a)) / 2
        }
        return total
    }

    /// A sketch's plane through `origin`, its normal `normal`.
    private func sketchPlane(through origin: SIMD3<Float>, normal: SIMD3<Float>) -> SketchPlane {
        let normal = simd_normalize(normal)
        let across = abs(normal.z) > 0.9 ? SIMD3<Float>(1, 0, 0) : SIMD3<Float>(0, 0, 1)
        let x = simd_normalize(simd_cross(across, normal))
        return SketchPlane(origin: origin, xAxis: x, yAxis: simd_cross(normal, x))
    }

    @Test func aSlantedPlaneDrawsWhatIsBehindItAndTheCut() async throws {
        let contents = box()
        let evaluator = Evaluator()
        let whole = await evaluator.evaluate(contents)
        // Corner to corner across the top, through the middle: x + y = 10.
        let plane = SectionPlane(origin: SIMD3(5, 5, 5), normal: SIMD3(1, 1, 0))
        #expect(abs(simd_length(plane.normal) - 1) < 1e-12)
        #expect(plane.squareAxis == nil)
        let cut = await evaluator.evaluate(contents, section: plane)
        #expect(cut.rebuilt == 0)
        #expect(cut.model.warnings.isEmpty)

        let id = contents.features[0].id
        let solid = try #require(cut.model.parts.first { $0.id == cut.partID(of: id) })
        let cap = try #require(cut.model.parts.first { $0.isSectionCap })
        #expect(cut.featureIDs[cap.id] == id)
        // The cut face lies on the plane, and looks out of what is kept.
        let normal = SIMD3<Float>(plane.normal)
        let across = Float(10 / 2.0.squareRoot())
        #expect(cap.mesh.vertices.allSatisfy { vertex in abs(simd_dot(vertex.position, normal) - across) < 1e-3 })
        let faced = cap.mesh.vertices.filter { $0.normal != .zero }
        #expect(!faced.isEmpty && faced.allSatisfy { vertex in simd_distance(vertex.normal, normal) < 1e-6 })
        // A rectangle as long as the top's diagonal and as tall as the box.
        let diagonal = Float(10 * 2.0.squareRoot())
        #expect(abs(area(cap.mesh) - diagonal * 10) < 1e-2)
        // What is drawn of the box is behind the plane: half of it.
        #expect(solid.mesh.vertices.allSatisfy { plane.distance(to: SIMD3<Double>($0.position)) < 1e-3 })
        // Two whole sides, half of top and bottom, and the cut.
        #expect(abs(area(solid.mesh) - (2 * 100 + 2 * 50)) < 0.1)
        // Its outline is drawn and cannot be picked; the faces kept keep
        // their numbers.
        #expect(!cap.mesh.edgeIndices.isEmpty && cap.mesh.edgeIDs.isEmpty)
        #expect(Set(solid.mesh.vertices.map(\.faceID)).isSubset(of: Set(whole.model.parts[0].mesh.vertices.map(\.faceID))))
        // The solid itself, and what the camera frames, are whole.
        #expect(cut.states[id]?.info?.volume == whole.states[id]?.info?.volume)
        #expect(abs(cut.model.bounds.max.x - 10) < 1e-4)

        // The other way round, the other half.
        let other = await evaluator.evaluate(contents, section: plane.flipped)
        let rest = try #require(other.model.parts.first { $0.id == other.partID(of: id) })
        #expect(rest.mesh.vertices.allSatisfy { plane.distance(to: SIMD3<Double>($0.position)) > -1e-3 })
        #expect(abs(area(rest.mesh) - (2 * 100 + 2 * 50)) < 0.1)
    }

    @Test func aSlantedCutGoesRoundAHole() async throws {
        // The bored plate, cut at 45° across its length through the bore:
        // the cut is a slanted band less the slanted slot through the bore.
        var contents = DocumentContents()
        var plate = Feature.Box()
        plate.length = 60
        plate.width = 40
        plate.height = 8
        plate.corner = .identity
        let base = contents.add(.box(plate), named: "Plate")
        var cylinder = Feature.Cylinder()
        cylinder.radius = 6
        cylinder.height = 10
        cylinder.base = Placement(position: SIMD3(30, 20, -1))
        let bore = contents.add(.cylinder(cylinder), named: "Bore")
        contents.add(.boolean(Feature.Boolean(operation: .cut, target: base.id, tools: [bore.id])), named: "Cut")
        // Square to the plate's top, turned 45° about Z, through the bore's axis.
        let plane = SectionPlane(origin: SIMD3(30, 20, 4), normal: SIMD3(1, 1, 0))
        let evaluation = await Evaluator().evaluate(contents, section: plane)
        let cap = try #require(evaluation.model.parts.first { $0.isSectionCap })
        // Across the plate the line x + y = 50 runs from (10, 40) to (50, 0):
        // 40√2 long, less the bore's 12, and 8 deep.
        let expected = (40 * 2.0.squareRoot() - 12) * 8
        #expect(abs(Double(area(cap.mesh)) - expected) < 1)
    }

    @Test func aPlaneSquareToAnAxisIsCutAsTheSectionBarCutsIt() async throws {
        let contents = box()
        let evaluator = Evaluator()
        // A normal a whisker off X, as a sketch plane worked out in floats
        // has, and a point well off the axis: the same plane as the bar's.
        let near = SectionPlane(origin: SIMD3(4, 3, 7), normal: SIMD3(1, 1e-9, -1e-10))
        #expect(near.normal == SIMD3(1, 0, 0))
        #expect(near.squareAxis == .x && near.axis == .x && near.position == 4 && !near.isFlipped)
        let bar = SectionPlane(axis: .x, position: 4)
        let a = await evaluator.evaluate(contents, section: near)
        let b = await evaluator.evaluate(contents, section: bar)
        let capA = try #require(a.model.parts.first { $0.isSectionCap })
        let capB = try #require(b.model.parts.first { $0.isSectionCap })
        #expect(capA.mesh.vertices.map(\.position) == capB.mesh.vertices.map(\.position))
        #expect(capA.mesh.vertices.allSatisfy { $0.position.x == capB.mesh.vertices[0].position.x })
    }

    /// The way from what a turntable view looks at to its eye.
    private func toEye(azimuth: Float, elevation: Float) -> SIMD3<Double> {
        SIMD3<Double>(Turntable(azimuth: azimuth, elevation: elevation, roll: 0).direction)
    }

    @Test func theFirstCutFacesTheEye() {
        let middle = SIMD3<Double>(3, -4, 5)
        // The Dimetric view, in front of the model and a little to the
        // right and above: square to Y, drawing what is behind the plane.
        let dimetric = SectionPlane(facing: toEye(azimuth: 0.361367, elevation: 0.339836), through: middle)
        #expect(dimetric == SectionPlane(axis: .y, position: -4, isFlipped: true))
        #expect(dimetric.normal == SIMD3(0, -1, 0))
        // Square on, from each side: the cut face looks back at the eye.
        #expect(SectionPlane(facing: SIMD3(0, -1, 0), through: middle) == SectionPlane(axis: .y, position: -4, isFlipped: true))
        #expect(SectionPlane(facing: SIMD3(0, 1, 0), through: middle) == SectionPlane(axis: .y, position: -4))
        #expect(SectionPlane(facing: SIMD3(1, 0, 0), through: middle) == SectionPlane(axis: .x, position: 3))
        #expect(SectionPlane(facing: SIMD3(-1, 0, 0), through: middle) == SectionPlane(axis: .x, position: 3, isFlipped: true))
        #expect(SectionPlane(facing: SIMD3(0, 0, 1), through: middle) == SectionPlane(axis: .z, position: 5))
        #expect(SectionPlane(facing: SIMD3(0, 0, -1), through: middle) == SectionPlane(axis: .z, position: 5, isFlipped: true))
        // From mostly above, and from mostly the left and below.
        #expect(SectionPlane(facing: SIMD3(0.3, -0.5, 0.8), through: middle).normal == SIMD3(0, 0, 1))
        #expect(SectionPlane(facing: SIMD3(-0.9, -0.3, -0.3), through: middle).normal == SIMD3(-1, 0, 0))
        // However long the way to the eye is.
        #expect(SectionPlane(facing: SIMD3(0.3, -0.5, 0.8) * 4000, through: middle).normal == SIMD3(0, 0, 1))
        // Whatever faces the eye, the cut face is turned to it.
        for azimuth in stride(from: Float(-3), through: 3, by: 0.37) {
            for elevation in stride(from: Float(-1.5), through: 1.5, by: 0.29) {
                let eye = toEye(azimuth: azimuth, elevation: elevation)
                let plane = SectionPlane(facing: eye, through: middle)
                #expect(simd_dot(plane.normal, eye) >= 0.577, "from \(azimuth), \(elevation)")
                #expect(plane.squareAxis != nil && plane.position == middle[plane.axis.index])
            }
        }
    }

    @Test func axesAsNearTheEyeAreTakenInOrder() {
        // The Isometric view looks as nearly along all three, as its
        // rounded angles have it: the front, Y.
        let isometric = SectionPlane(facing: toEye(azimuth: 0.785398, elevation: 0.615480), through: .zero)
        #expect(isometric == SectionPlane(axis: .y, isFlipped: true))
        // From behind and below as well.
        #expect(SectionPlane(facing: SIMD3(-1, 1, -1), through: .zero) == SectionPlane(axis: .y))
        // X before Z, where Y is further off.
        #expect(SectionPlane(facing: SIMD3(1, 0.2, 1), through: .zero) == SectionPlane(axis: .x))
        #expect(SectionPlane(facing: SIMD3(-1, 0.2, 1.0005), through: .zero) == SectionPlane(axis: .x, isFlipped: true))
        // An axis clearly nearer is taken over one before it.
        #expect(SectionPlane(facing: SIMD3(1, -0.98, 0.5), through: .zero) == SectionPlane(axis: .x))
        #expect(SectionPlane(facing: SIMD3(0.98, -0.98, 1), through: .zero) == SectionPlane(axis: .z))
        // With no way to the eye at all, the front.
        #expect(SectionPlane(facing: .zero, through: .zero) == SectionPlane(axis: .y, isFlipped: true))
    }

    @Test func theBarsAxisPositionAndSideReadBack() {
        let plane = SectionPlane(axis: .y, position: 7.25, isFlipped: true)
        #expect(plane.axis == .y && plane.position == 7.25 && plane.isFlipped)
        #expect(plane.normal == SIMD3(0, -1, 0))
        let back = plane.flipped
        #expect(back.axis == .y && back.position == 7.25 && !back.isFlipped)
        #expect(back.flipped == plane)
        #expect(plane.distance(to: SIMD3(0, 10, 0)) < 0 && plane.distance(to: SIMD3(0, 5, 0)) > 0)
        // Slanted, it reads as the axis it is nearest square to.
        let slanted = SectionPlane(origin: SIMD3(0, 0, 3), normal: SIMD3(0.2, 0.1, -1))
        #expect(slanted.squareAxis == nil && slanted.axis == .z && slanted.isFlipped)
        #expect(abs(slanted.position - 3) < 1e-12)
    }

    @Test func aSketchCutsAwayWhatIsInFrontOfIt() async throws {
        // A sketch on a slanted plane through the box's middle, facing up
        // and out along X: what is above it is in front, and goes.
        let sketch = sketchPlane(through: SIMD3(5, 5, 5), normal: SIMD3(1, 0, 1))
        let plane = SectionPlane(sketch: sketch)
        #expect(simd_distance(plane.normal, SIMD3<Double>(sketch.normal)) < 1e-6)
        #expect(plane.distance(to: SIMD3(10, 5, 10)) > 0)
        #expect(plane.distance(to: SIMD3(0, 5, 0)) < 0)

        let contents = box()
        let cut = await Evaluator().evaluate(contents, section: plane)
        let cap = try #require(cut.model.parts.first { $0.isSectionCap })
        // The sketch lies on the cut face, a hair behind it at most.
        #expect(cap.mesh.vertices.allSatisfy { abs(plane.distance(to: SIMD3<Double>($0.position))) < 1e-3 })
        let solid = try #require(cut.model.parts.first { !$0.isSectionCap })
        #expect(solid.mesh.vertices.allSatisfy { plane.distance(to: SIMD3<Double>($0.position)) < 1e-3 })
    }

    @Test func whatIsShownWhileASketchIsOpen() {
        var bounds = DimensionalBounds()
        bounds.expand(to: SIMD3(0, 0, 0))
        bounds.expand(to: SIMD3(10, 10, 10))
        let chosen = SectionPlane(axis: .y, position: 3)
        let through = sketchPlane(through: SIMD3(5, 5, 5), normal: SIMD3(1, 0, 1))

        // No sketch: the bar's, or nothing.
        #expect(SectionPlane.shown(chosen: chosen, sketch: nil, cutsAtSketch: true, model: bounds) == chosen)
        #expect(SectionPlane.shown(chosen: nil, sketch: nil, cutsAtSketch: true, model: bounds) == nil)
        // A sketch through the model: its plane, over the bar's.
        #expect(SectionPlane.shown(chosen: chosen, sketch: through, cutsAtSketch: true, model: bounds) == SectionPlane(sketch: through))
        #expect(SectionPlane.shown(chosen: nil, sketch: through, cutsAtSketch: true, model: bounds) == SectionPlane(sketch: through))
        // Turned off: the view as it was.
        #expect(SectionPlane.shown(chosen: chosen, sketch: through, cutsAtSketch: false, model: bounds) == chosen)
        #expect(SectionPlane.shown(chosen: nil, sketch: through, cutsAtSketch: false, model: bounds) == nil)
        // Nothing to cut.
        #expect(SectionPlane.shown(chosen: nil, sketch: through, cutsAtSketch: true, model: DimensionalBounds()) == nil)

        // On the plane the box stands on, facing into it, as the plane it
        // was padded from does: all of it is in front, and none is cut away.
        let under = sketchPlane(through: SIMD3(2, 3, 0), normal: SIMD3(0, 0, 1))
        #expect(SectionPlane.shown(chosen: chosen, sketch: under, cutsAtSketch: true, model: bounds) == chosen)
        #expect(SectionPlane.shown(chosen: nil, sketch: under, cutsAtSketch: true, model: bounds) == nil)
        // On its top, facing out of it: all of it is behind, and the cut,
        // a hair in front of the face, leaves it whole.
        let top = sketchPlane(through: SIMD3(2, 3, 10), normal: SIMD3(0, 0, 1))
        #expect(SectionPlane.shown(chosen: nil, sketch: top, cutsAtSketch: true, model: bounds) == SectionPlane(sketch: top))
    }

    @Test func aSketchOnAFaceLeavesTheSolidWhole() async throws {
        let contents = box()
        let evaluator = Evaluator()
        let whole = await evaluator.evaluate(contents)
        // The box's slanted-free top, as a sketch begun on it has it.
        let top = SectionPlane(sketch: sketchPlane(through: SIMD3(5, 5, 10), normal: SIMD3(0, 0, 1)))
        let onTop = await evaluator.evaluate(contents, section: top)
        #expect(onTop.model.parts.count == 1)
        #expect(onTop.model.parts[0].revision == whole.model.parts[0].revision)
    }

    @Test func meshesAreCutAtAnyPlane() {
        // A single square, two triangles, standing in the XZ plane, with
        // its bottom edge numbered.
        var mesh = DimensionalMesh(vertices: [
            DimensionalVertex(position: SIMD3(0, 0, 0), normal: SIMD3(0, -1, 0), faceID: 1),
            DimensionalVertex(position: SIMD3(10, 0, 0), normal: SIMD3(0, -1, 0), faceID: 1),
            DimensionalVertex(position: SIMD3(10, 0, 10), normal: SIMD3(0, -1, 0), faceID: 1),
            DimensionalVertex(position: SIMD3(0, 0, 10), normal: SIMD3(0, -1, 0), faceID: 1),
        ], indices: [0, 1, 2, 0, 2, 3])
        mesh.edgeIndices = [0, 1]
        mesh.edgeIDs = [7]
        // Keeps x + z <= 10: the lower left half of the square.
        let normal = simd_normalize(SIMD3<Float>(1, 0, 1))
        let offset = Float(10 / 2.0.squareRoot())
        let result = MeshSection.cut(mesh, normal: normal, offset: offset, capColor: .zero)
        #expect(abs(area(result.mesh) - 50) < 1e-3)
        #expect(result.mesh.vertices.allSatisfy { vertex in simd_dot(vertex.position, normal) <= offset + 1e-4 })
        // The bottom edge is cut where the plane crosses it, and keeps its number.
        #expect(result.mesh.edgeIDs == [7])
        let ends = result.mesh.edgeIndices.map { result.mesh.vertices[Int($0)].position }
        #expect(ends.contains { simd_distance($0, SIMD3(10, 0, 0)) < 1e-4 } && ends.contains { $0 == SIMD3(0, 0, 0) })
        // A flat sheet encloses nothing, so there is no cut face to fill.
        #expect(result.cap == nil)
    }
}

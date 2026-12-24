// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// Mass properties against what they are known to be, and measurements
/// between picks in the model.
@Suite struct MeasureTests {
    private func near(_ a: Double, _ b: Double, _ tolerance: Double = 1e-6) -> Bool {
        abs(a - b) <= tolerance * max(abs(b), 1)
    }

    private func block(_ size: SIMD3<Double>, at origin: SIMD3<Double> = .zero) throws -> KernelSolid {
        try Kernel.run([
            "op": "block", "frame": Placement(position: origin).frame,
            "size": [size.x, size.y, size.z], "name": "b",
        ])
    }

    /// Aluminum, kg/m³.
    private let density = PartMaterial.aluminum.properties.density

    @Test func aBoxWeighsAndTurnsAsABoxDoes() throws {
        let info = try Kernel.info(block(SIMD3(10, 20, 30)))
        let mass = try #require(MassProperties(info, density: density))
        let m = 6000 * density * 1e-9
        #expect(near(mass.mass, m))
        #expect(simd_distance(mass.center, SIMD3(5, 10, 15)) < 1e-9)
        #expect(near(mass.inertia[0][0], m * (400 + 900) / 12))
        #expect(near(mass.inertia[1][1], m * (100 + 900) / 12))
        #expect(near(mass.inertia[2][2], m * (100 + 400) / 12))
        #expect(abs(mass.inertia[1][0]) < 1e-9)
        // About the origin the parallel axis theorem adds m·d².
        let origin = mass.inertiaAboutOrigin
        #expect(near(origin[2][2], m * (100 + 400) / 12 + m * (25 + 100)))
        // The product of inertia about the origin: −m·x·y.
        #expect(near(origin[1][0], -m * 5 * 10))
        // Principal moments, least first: about the longest side, z.
        let (moments, axes) = mass.principal
        #expect(near(moments.x, m * 500 / 12) && near(moments.z, m * 1300 / 12))
        #expect(abs(abs(axes[0].z) - 1) < 1e-9)
    }

    @Test func aCylinderWeighsAndTurnsAsACylinderDoes() throws {
        let (r, h) = (5.0, 20.0)
        let rod = try Kernel.run(["op": "cylinder", "frame": Placement.identity.frame, "radius": r, "height": h, "name": "rod"])
        let mass = try #require(MassProperties(try Kernel.info(rod), density: 1000))
        let m = Double.pi * r * r * h * 1e-6
        #expect(near(mass.mass, m))
        #expect(near(mass.center.z, h / 2))
        #expect(near(mass.inertia[2][2], m * r * r / 2))
        #expect(near(mass.inertia[0][0], m * (3 * r * r + h * h) / 12))
    }

    @Test func aBallAwayFromTheOriginTurnsAboutItsCenter() throws {
        let r = 3.0
        let ball = try Kernel.run([
            "op": "sphere", "frame": Placement(position: SIMD3(10, -4, 7)).frame, "radius": r, "name": "ball",
        ])
        let mass = try #require(MassProperties(try Kernel.info(ball), density: 1000))
        let m = 4.0 / 3.0 * .pi * r * r * r * 1e-6
        #expect(simd_distance(mass.center, SIMD3(10, -4, 7)) < 1e-6)
        for i in 0..<3 { #expect(near(mass.inertia[i][i], 0.4 * m * r * r)) }
        // About the origin: m·(|d|² − dᵢdⱼ) added.
        let d = SIMD3<Double>(10, -4, 7)
        #expect(near(mass.inertiaAboutOrigin[0][0], 0.4 * m * r * r + m * (d.y * d.y + d.z * d.z)))
        #expect(near(mass.inertiaAboutOrigin[1][0], -m * d.x * d.y))
    }

    /// A solid placed elsewhere, turned, weighs the same about its own
    /// center turned with it; two together are one body.
    @Test func placedAndCombinedSolidsAreOneBody() throws {
        let info = try Kernel.info(block(SIMD3(10, 20, 30)))
        let turned = Placement(position: SIMD3(100, 0, 0), axis: SIMD3(0, 0, 1), angle: 90)
        let moved = try #require(MassProperties(info, density: 1000, placement: turned))
        // The box's 20 along y now lies along x.
        #expect(simd_distance(moved.center, SIMD3(90, 5, 15)) < 1e-9)
        let still = try #require(MassProperties(info, density: 1000))
        #expect(near(moved.inertia[0][0], still.inertia[1][1]))
        #expect(near(moved.inertia[1][1], still.inertia[0][0]))

        // Two boxes side by side are the box they make.
        let half = try Kernel.info(block(SIMD3(10, 20, 15)))
        let lower = try #require(MassProperties(half, density: 1000))
        let upper = try #require(MassProperties(half, density: 1000, placement: Placement(position: SIMD3(0, 0, 15))))
        let both = try #require(MassProperties(combining: [lower, upper]))
        #expect(near(both.mass, still.mass))
        #expect(simd_distance(both.center, still.center) < 1e-9)
        for i in 0..<3 { for j in 0..<3 { #expect(abs(both.inertia[i][j] - still.inertia[i][j]) < 1e-9 * still.inertia[0][0]) } }
    }

    @Test func principalAxesOfATiltedTensorAreFound() {
        // diag(1, 2, 3) turned about z by 30°.
        let turn = simd_double3x3(simd_quatd(angle: .pi / 6, axis: SIMD3(0, 0, 1)))
        let tensor = turn * simd_double3x3(diagonal: SIMD3(1, 2, 3)) * turn.transpose
        let (moments, axes) = MassProperties.eigen(tensor)
        #expect(near(moments.x, 1) && near(moments.y, 2) && near(moments.z, 3))
        #expect(abs(abs(simd_dot(axes[0], turn * SIMD3(1, 0, 0))) - 1) < 1e-9)
        #expect(simd_dot(simd_cross(axes[0], axes[1]), axes[2]) > 0)
    }

    // MARK: Measuring

    /// Of a block's faces, the one whose plane faces `normal`.
    private func face(of solid: KernelSolid, facing normal: SIMD3<Double>) throws -> Int {
        let topology = try Kernel.topology(solid)
        for face in topology.faces {
            guard let id = face.id else { continue }
            let found = try Kernel.measure([MeasurePick(solid: 0, faces: [id])], of: [solid])
            if case let .plane(_, n, _, _) = found.picks[0][0], simd_distance(n, normal) < 1e-9 { return id }
        }
        throw KernelError("no face faces that way")
    }

    @Test func twoFacingFacesAreAsFarApartAsTheirPlanes() throws {
        let a = try block(SIMD3(10, 10, 10))
        let right = try face(of: a, facing: SIMD3(1, 0, 0))
        let left = try face(of: a, facing: SIMD3(-1, 0, 0))
        // The second copy stands 25 along x and 3 up: its left face is 15
        // from the first's right face, though nowhere nearer than that.
        let measured = try Kernel.measure([
            MeasurePick(solid: 0, faces: [right]),
            MeasurePick(solid: 0, faces: [left], placement: Placement(position: SIMD3(25, 0, 3))),
        ], of: [a])
        let rows = Dictionary(uniqueKeysWithValues: measured.rows.map { ($0.title, $0.value) })
        #expect(near(rows["Distance"] ?? 0, 15))
        #expect(near(rows["Between planes"] ?? 0, 15))
        #expect(near(rows["ΔX"] ?? 0, 15))
        #expect(measured.line(unit: .millimeter)?.label == "15 mm")
        #expect(measured.text(unit: .inch).contains("Distance: 0.5906 in"))
    }

    @Test func twoFacesAtAnAngleSayIt() throws {
        let a = try block(SIMD3(10, 10, 10))
        let top = try face(of: a, facing: SIMD3(0, 0, 1))
        let side = try face(of: a, facing: SIMD3(1, 0, 0))
        let measured = try Kernel.measure([MeasurePick(solid: 0, faces: [top]), MeasurePick(solid: 0, faces: [side])], of: [a])
        #expect(measured.rows.contains { $0.title == "Angle" && near($0.value, 90) })
        #expect(near(measured.closest?.distance ?? 1, 0))
    }

    @Test func circlesMeasureCenterToCenterAndAloneTheirSize() throws {
        let rod = try Kernel.run(["op": "cylinder", "frame": Placement.identity.frame, "radius": 4.0, "height": 10.0, "name": "rod"])
        let drawn = try Kernel.mesh(rod, linear: 0.1, color: SIMD3(1, 1, 1))
        // The rims, by the kernel's numbers for them.
        let rims = drawn.topology.edges.compactMap(\.id)
        let rim = try Kernel.measure([MeasurePick(solid: 0, edges: [rims[0]])], of: [rod])
        let alone = Dictionary(uniqueKeysWithValues: rim.rows.map { ($0.title, $0.value) })
        #expect(near(alone["Radius"] ?? 0, 4) && near(alone["Diameter"] ?? 0, 8))
        #expect(near(alone["Circumference"] ?? 0, 8 * .pi))
        // The same rim of a second rod 30 along: center to center is 30.
        let pair = try Kernel.measure([
            MeasurePick(solid: 0, edges: [rims[0]]),
            MeasurePick(solid: 0, edges: [rims[0]], placement: Placement(position: SIMD3(30, 0, 0))),
        ], of: [rod])
        #expect(pair.rows.contains { $0.title == "Center to center" && near($0.value, 30) })
        #expect(pair.rows.contains { $0.title == "Distance" && near($0.value, 22) })
    }

    @Test func lengthsFollowTheUnitChosen() {
        #expect(LengthUnit.millimeter.format(length: 12.5) == "12.5 mm")
        #expect(LengthUnit.inch.format(length: 25.4) == "1 in")
        #expect(LengthUnit.centimeter.format(area: 100) == "1 cm²")
        #expect(LengthUnit.meter.format(volume: 1e9) == "1 m³")
    }
}

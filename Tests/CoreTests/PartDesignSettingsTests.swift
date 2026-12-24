// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

private func fixture(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures").appendingPathComponent(name)
    return try Data(contentsOf: url)
}

private func feature(_ name: String, in contents: DocumentContents) throws -> Feature {
    try #require(contents.features.first { $0.name == name }, "\(name) is missing")
}

private func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool { simd_length(a - b) < 1e-3 }

private func volume(_ contents: DocumentContents, of name: String) async throws -> Double {
    let evaluation = await Evaluator().evaluate(contents)
    let made = try feature(name, in: contents)
    return try #require(evaluation.states[made.id]?.infoInBody?.volume, "\(name): \(evaluation.states[made.id]?.error ?? "not built")")
}

/// `PartDesign2.FCStd` (see `Tests/Fixtures/partdesign2.py`, which prints
/// what FreeCAD measures): PartDesign features whose settings ask more of
/// the features here than a plain length or angle does.
@Suite struct FCStdPartDesignSettingsTests {
    static let imported = Result { try FCStdImport(data: try fixture("PartDesign2.FCStd")) }
    /// It built, once for every test that changes nothing in it.
    static let built = Task { await Evaluator().evaluate(try imported.get().contents) }

    /// What comes across as features, by name: its kind here, and what
    /// FreeCAD measures it at in its body, volume and extent.
    static let translated: [(String, String, Double, (SIMD3<Double>, SIMD3<Double>))] = [
        // Pads and pockets.
        ("Flared", "Pad", 287.7928, (SIMD3(-0.7053, -0.7053, 0), SIMD3(10.7053, 6.7053, 4))),
        ("Dish", "Pocket", 7512.2072, (SIMD3(-10, -10, 0), SIMD3(20, 16, 10))),
        ("Flange", "Pad", 568.6872, (SIMD3(-0.7053, -0.7053, -2), SIMD3(10.7053, 10.7053, 4))),
        ("Waist", "Pad", 386.1651, (SIMD3(0, 0, -2), SIMD3(10, 10, 2))),
        ("Leaning", "Pad", 240, (SIMD3(0, 0, 0), SIMD3(14, 6, 4))),
        ("Raked", "Pocket", 5844.1154, (SIMD3(-5, -5, 0), SIMD3(25, 15, 10))),
        ("Ledge", "Pad", 1325, (SIMD3(0, 0, 0), SIMD3(20, 10, 10))),
        ("Pillar", "Pad", 1824, (SIMD3(0, 0, -5), SIMD3(20, 10, 12))),
        ("Stem", "Pad", 1860, (SIMD3(0, 0, -5), SIMD3(20, 10, 12))),
        ("Well", "Pocket", 1842, (SIMD3(0, 0, -5), SIMD3(20, 10, 12))),
        ("Kept", "Intersection", 240, (SIMD3(0, 0, 6), SIMD3(10, 6, 10))),
        ("Bridged", "Pad", 908, (SIMD3(0, 0, 0), SIMD3(20, 10, 7))),
        ("Floating", "Pad", 240, (SIMD3(0, 0, 2), SIMD3(10, 6, 6))),
        ("Shaped", "Pad", 1344, (SIMD3(0, 0, 0), SIMD3(20, 10, 12))),
        // Tapered 10 degrees along (1, 0, 1): 4 up and 4 along, and at the
        // top wider all round by the taper of the 5.657 it ran.
        ("Skewed", "Pad", 309.1434, (SIMD3(0, -0.9975, 0), SIMD3(14.9975, 6.9975, 4))),
        // Revolutions and grooves.
        ("Quarter", "Revolution", 91.8916, (SIMD3(0, 0, 0), SIMD3(8, 8, 3))),
        ("Swung", "Revolution", 122.5221, (SIMD3(0, -4, 0), SIMD3(8, 8, 3))),
        ("Arched", "Revolution", 107.2068, (SIMD3(2.5, -5.6569, 0), SIMD3(8, 6.9282, 3))),
        ("Fanned", "Revolution", 122.5221, (SIMD3(2.5, -6.9282, 0), SIMD3(8, 6.9282, 3))),
        ("Met", "Revolution", 581.2611, (SIMD3(-10, -10, 0), SIMD3(10, 11.3923, 4))),
        ("Passed", "Revolution", 624.2065, (SIMD3(-10, -10, 0), SIMD3(10, 11.3923, 4))),
        ("Backed", "Revolution", 747.9897, (SIMD3(-10, -10, 0), SIMD3(10, 11.3923, 4))),
        ("Faced", "Revolution", 624.2065, (SIMD3(-10, -10, 0), SIMD3(10, 11.3923, 4))),
        ("Trench", "Groove", 1632.4337, (SIMD3(-10, -10, 0), SIMD3(10, 10, 5))),
        ("Notched", "Groove", 1877.4779, (SIMD3(-10, -10, 0), SIMD3(10, 10, 5))),
        ("Gouged", "Groove", 1849.0424, (SIMD3(-10, -10, 0), SIMD3(10, 10, 5))),
        // Holes, in a block 20 square and 10 high.
        ("Pointed", "Hole", 3796.4032, (SIMD3(-10, -10, 0), SIMD3(10, 10, 10))),
        ("Deep", "Hole", 3947.2357, (SIMD3(-10, -10, 0), SIMD3(10, 10, 10))),
        ("Counterbored", "Hole", 3872.7655, (SIMD3(-10, -10, 0), SIMD3(10, 10, 10))),
        ("Countersunk", "Hole", 3840.826, (SIMD3(-10, -10, 0), SIMD3(10, 10, 10))),
        ("Counterdrilled", "Hole", 3850.0603, (SIMD3(-10, -10, 0), SIMD3(10, 10, 10))),
        ("Tapering", "Hole", 3959.2217, (SIMD3(-10, -10, 0), SIMD3(10, 10, 10))),
        ("Threaded", "Hole", 3891.9937, (SIMD3(-10, -10, 0), SIMD3(10, 10, 10))),
        ("Beveled", "Chamfer", 1145.3333, (SIMD3(0, 0, 0), SIMD3(20, 10, 6))),
        ("Flipped", "Chamfer", 1194, (SIMD3(0, 0, 0), SIMD3(20, 10, 6))),
        ("Angled", "Chamfer", 1198.2679, (SIMD3(0, 0, 0), SIMD3(20, 10, 6))),
        ("Tilted", "Chamfer", 1152.0385, (SIMD3(0, 0, 0), SIMD3(20, 10, 6))),
        ("Cornered", "Chamfer", 1166, (SIMD3(0, 0, 0), SIMD3(20, 10, 6))),
        ("Coned", "Chamfer", 462.519, (SIMD3(-5, -5, 0), SIMD3(5, 5, 6))),
        ("Rimmed", "Fillet", 1187.5074, (SIMD3(0, 0, 0), SIMD3(20, 10, 6))),
        ("Crowned", "Chamfer", 1171.3333, (SIMD3(0, 0, 0), SIMD3(20, 10, 6))),
        ("Brimmed", "Chamfer", 1145.3333, (SIMD3(0, 0, 0), SIMD3(20, 10, 6))),
        ("Ringed", "Fillet", 1120.7188, (SIMD3(0, 0, 0), SIMD3(20, 10, 6))),
        ("Banded", "Chamfer", 441.9174, (SIMD3(-5, -5, 0), SIMD3(5, 5, 6))),
        ("Spaced", "Linear Pattern", 1348, (SIMD3(-5, 0, 0), SIMD3(60, 10, 5))),
        ("Rhythm", "Linear Pattern", 1360, (SIMD3(-5, 0, 0), SIMD3(60, 10, 5))),
        ("Splayed", "Circular Pattern", 7248, (SIMD3(-30, -30, 0), SIMD3(30, 30, 5))),
        ("Stacked", "Linear Pattern", 436, (SIMD3(0, 0, 0), SIMD3(20, 10, 5))),
        ("Hubbed", "Circular Pattern", 848, (SIMD3(-10, -10, 0), SIMD3(10, 10, 5))),
        ("Twinned", "Mirrored", 424, (SIMD3(-10, 0, 0), SIMD3(10, 10, 5))),
        ("Scattered", "Linear Pattern", 424, (SIMD3(0, 0, 0), SIMD3(30, 10, 5))),
        ("Tiled", "Linear Pattern", 648, (SIMD3(-10, 0, 0), SIMD3(10, 15, 5))),
        ("Ovoid", "Pad", 75.3982, (SIMD3(-2.2915, -2.4641, 0), SIMD3(8.2915, 4.4641, 2))),
        ("Eyed", "Pad", 289.7522, (SIMD3(-8, -6, 0), SIMD3(8, 6, 2))),
    ]

    /// What comes across as a feature with something said of it: words
    /// what is said has.
    static let said: [(String, [String])] = [
        // The solver here has no ellipses: what constrains one is left out.
        ("OvalSketch", ["6 of its 6 constraints were not carried over", "InternalAlignment"]),
    ]

    /// What stands as its stored shape: words its reason has, and the
    /// volume FreeCAD measures.
    static let standing: [(String, [String], Double)] = [
        ("Leaned", ["does not hold the axis"], 747.9897),
        ("Doubled", ["second side", "up to the first face"], 778.6202),
        ("Delayed", ["starts 20° round"], 91.8916),
        ("Spread", ["both ways", "up to the first face"], 624.2065),
        ("Cored", ["Common"], 67.8656),
        ("Wedged", ["one angle"], 597.8521),
    ]

    /// `PartDesign4.FCStd` (see `Tests/Fixtures/partdesign4.py`): pads and
    /// pockets whose second side has an extent of its own, that go both
    /// ways up to a face, and that start off their sketch's plane or at a
    /// face or a datum plane: its name, its kind here, and what FreeCAD
    /// measures it at in its body.
    static let sided: [(String, String, Double, (SIMD3<Double>, SIMD3<Double>))] = [
        ("Rested", "Pad", 744, (SIMD3(0, 0, 0), SIMD3(20, 10, 9))),
        ("Dropped", "Pad", 816, (SIMD3(0, 0, 0), SIMD3(20, 10, 9))),
        ("Reached", "Pad", 816, (SIMD3(0, 0, 0), SIMD3(20, 10, 9))),
        ("Short", "Pad", 744, (SIMD3(0, 0, 0), SIMD3(20, 10, 9))),
        ("Drilled", "Pocket", 1784, (SIMD3(0, 0, 0), SIMD3(20, 10, 10))),
        ("Opened", "Pocket", 1784, (SIMD3(0, 0, 0), SIMD3(20, 10, 10))),
        ("Mirrored", "Pad", 1380, (SIMD3(0, 0, 0), SIMD3(20, 10, 12))),
        ("Echoed", "Pad", 1344, (SIMD3(0, 0, 0), SIMD3(20, 10, 12))),
        ("Inner", "Pocket", 1892, (SIMD3(0, 0, 0), SIMD3(20, 10, 10))),
        ("Behind", "Pad", 144, (SIMD3(2, 2, -1), SIMD3(8, 8, 3))),
        ("Perched", "Pad", 908, (SIMD3(0, 0, 0), SIMD3(20, 10, 7))),
        ("Sunken", "Pocket", 728, (SIMD3(0, 0, 0), SIMD3(20, 10, 4))),
        ("Shelved", "Pad", 72, (SIMD3(2, 2, 6), SIMD3(8, 8, 8))),
        ("Draped", "Pad", 1488, (SIMD3(0, 0, 0), SIMD3(20, 10, 12))),
        ("Raised", "Pad", 324, (SIMD3(2, 2, 0), SIMD3(8, 8, 9))),
        ("Spanned", "Pad", 180, (SIMD3(2, 2, -3), SIMD3(8, 8, 2))),
        ("Leant", "Pad", 1416, (SIMD3(0, 0, 0), SIMD3(20, 10, 12))),
        ("Tipped", "Pad", 1416, (SIMD3(0, 0, 0), SIMD3(20, 10, 12))),
    ]

    @Test func sidesAndStartsComeInLiveAndMeasureAsFreeCADs() async throws {
        let imported = try FCStdImport(data: try fixture("PartDesign4.FCStd"))
        let contents = imported.contents
        #expect(imported.skipped.isEmpty, "\(imported.skipped)")
        #expect(imported.approximated.isEmpty, "\(imported.approximated)")
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        for (name, kind, volume, (low, high)) in Self.sided {
            let made = try feature(name, in: contents)
            #expect(made.kindTitle == kind, "\(name) is a \(made.kindTitle)")
            let info = try #require(evaluation.states[made.id]?.infoInBody, "\(name) is not built")
            #expect(abs(info.volume - volume) < 1e-3, "\(name) measures \(info.volume)")
            #expect(near(info.min, low) && near(info.max, high), "\(name) is at \(info.min) … \(info.max)")
        }
        func extrude(_ name: String) throws -> Feature.Extrude {
            guard case let .extrude(extrude) = try feature(name, in: contents).kind else {
                throw KernelError("\(name) is not an extrusion")
            }
            return extrude
        }
        // The second side: FreeCAD's Type2, with its Offset2 and UpToFace2.
        #expect(try extrude("Rested").extentBehind == .toFirst)
        #expect(try extrude("Dropped").extentBehind == .toLast)
        if case .toFace = try extrude("Reached").extentBehind {} else {
            Issue.record("Reached's second side goes \(String(describing: try extrude("Reached").extentBehind))")
        }
        let short = try extrude("Short")
        #expect(short.extentBehind == .toFirst && short.offsetBehind == 1)
        #expect(try extrude("Drilled").extentBehind == .throughAll)
        #expect(try extrude("Opened").extentBehind == .toFirst)
        // Symmetric up to a face: as far the other way.
        let mirrored = try extrude("Mirrored")
        if case .toFace = mirrored.extent {} else { Issue.record("Mirrored goes \(mirrored.extent)") }
        #expect(mirrored.isSymmetric)
        let echoed = try extrude("Echoed")
        #expect(echoed.isSymmetric && echoed.extent == .toFirst)
        // Where it starts: FreeCAD's StartType, StartOffset and StartReference.
        #expect(try extrude("Inner").startOffset == 2)
        #expect(try extrude("Behind").startOffset == -1)
        let perched = try extrude("Perched")
        #expect(perched.startFace != nil && perched.startOffset == 0)
        let sunken = try extrude("Sunken")
        #expect(sunken.startFace != nil && sunken.startOffset == 1)
        let shelved = try extrude("Shelved")
        #expect(shelved.startPlane != nil && shelved.startFace == nil)
        // Up to the shape of the body itself: its foot lies on the slab
        // and on the riser.
        #expect(try extrude("Draped").extent == .toShape)
        // Up to a datum plane, which comes as the plane itself.
        #expect(try extrude("Raised").extent == .toPlane && extrude("Raised").endPlane != nil)
        #expect(try extrude("Spanned").extentBehind == .toPlane && extrude("Spanned").behindPlane != nil)
        // Up to a face along a direction of its own.
        #expect(try extrude("Leant").extent == .toFirst && extrude("Leant").direction != nil)
        if case .toFace = try extrude("Tipped").extent {} else { Issue.record("Tipped goes \(try extrude("Tipped").extent)") }
        #expect(try extrude("Tipped").direction != nil)
        // And it is written and read back as it is.
        let saved = contents.script
        #expect(try DocumentContents(script: saved).script == saved)
    }

    @Test func settingsWithACounterpartComeInLiveAndMeasureAsFreeCADs() async throws {
        let imported = try Self.imported.get()
        let contents = imported.contents
        #expect(imported.skipped.isEmpty, "\(imported.skipped)")
        #expect(
            Set(imported.approximated.map(\.object)) == Set(Self.standing.map(\.0) + Self.said.map(\.0)),
            "\(imported.approximated)"
        )
        for (name, words) in Self.said {
            let entry = try #require(imported.report.first { $0.object == name })
            guard case let .approximated(why) = entry.outcome else {
                Issue.record("\(name) is \(entry.outcome)")
                continue
            }
            #expect(words.allSatisfy(why.contains), "\(name): \(why)")
        }

        let evaluation = try await Self.built.value
        #expect(evaluation.failures == 0)
        for (name, kind, volume, (low, high)) in Self.translated {
            let made = try feature(name, in: contents)
            #expect(made.kindTitle == kind, "\(name) is a \(made.kindTitle)")
            let info = try #require(evaluation.states[made.id]?.infoInBody, "\(name) is not built")
            #expect(abs(info.volume - volume) < 1e-3, "\(name) measures \(info.volume)")
            #expect(near(info.min, low) && near(info.max, high), "\(name) is at \(info.min) … \(info.max)")
        }

        // Each says what FreeCAD's did.
        func extrude(_ name: String) throws -> Feature.Extrude {
            guard case let .extrude(extrude) = try feature(name, in: contents).kind else {
                throw KernelError("\(name) is not an extrusion")
            }
            return extrude
        }
        #expect(try extrude("Flared").taper == 10)
        let flange = try extrude("Flange")
        #expect(flange.taper == 10 && flange.taperBehind == 5 && flange.lengthBehind == 2)
        let waist = try extrude("Waist")
        #expect(waist.isSymmetric && waist.taper == -5)
        let leaning = try extrude("Leaning")
        #expect(leaning.direction.map { near($0, simd_normalize(SIMD3(1, 0, 1))) } == true && !leaning.isLengthAlongDirection)
        #expect(try extrude("Raked").isLengthAlongDirection)
        #expect(try extrude("Pillar").extent == .toLast)
        let stem = try extrude("Stem")
        #expect(stem.extent == .toFirst && stem.offset == 1)
        #expect(try extrude("Ledge").offset == 1)
        // A second side up to the first face the other way, and a start
        // off the sketch's plane.
        let bridged = try extrude("Bridged")
        #expect(bridged.extentBehind == .toFirst && bridged.lengthBehind == 0)
        #expect(try extrude("Floating").startOffset == 2)
        // Up to a shape that is one face is up to that face.
        if case .toFace = try extrude("Shaped").extent {} else { Issue.record("Shaped goes \(try extrude("Shaped").extent)") }
        // A pocket that keeps what it meets is its extrusion as a solid of
        // its own, in the body, and the body intersected with that.
        if case let .boolean(shared) = try feature("Kept", in: contents).kind {
            let tool = try feature("KeptTool", in: contents)
            #expect(shared.operation == .intersect && shared.tools == [tool.id])
            #expect(try extrude("KeptTool").operation == .new)
            #expect(contents.bodyMembership[tool.id] == contents.bodyMembership[shared.target])
        } else {
            Issue.record("Kept is not an intersection")
        }

        func revolve(_ name: String) throws -> Feature.Revolve {
            guard case let .revolve(revolve) = try feature(name, in: contents).kind else {
                throw KernelError("\(name) is not a revolution")
            }
            return revolve
        }
        #expect(try revolve("Quarter").angle == 90)
        let swung = try revolve("Swung")
        #expect(swung.angle == 90 && swung.angleBehind == 30)
        let arched = try revolve("Arched")
        #expect(arched.angle == 60 && arched.angleBehind == 45)
        #expect(try revolve("Fanned").isSymmetric)
        #expect(try revolve("Met").upTo == .first)
        #expect(try revolve("Passed").upTo == .last)
        #expect(try revolve("Backed").upTo == .first)
        if case .face = try revolve("Faced").upTo {} else { Issue.record("Faced goes up to \(String(describing: try revolve("Faced").upTo))") }
        #expect(try revolve("Trench").angle == 360)
        #expect(try revolve("Notched").angleBehind == 30)
        #expect(try revolve("Gouged").upTo == .first)

        func hole(_ name: String) throws -> Feature.Hole {
            guard case let .hole(hole) = try feature(name, in: contents).kind else {
                throw KernelError("\(name) is not a hole")
            }
            return hole
        }
        let pointed = try hole("Pointed")
        #expect(pointed.diameter == 4 && pointed.depth == 5 && pointed.point == 118 && pointed.mouth == .plain)
        // To the point's tip, 5 deep: its side 2 / tan 59° less.
        #expect(abs((try hole("Deep").depth ?? 0) - (5 - 2 / tan(59 * Double.pi / 180))) < 1e-9)
        let counterbored = try hole("Counterbored")
        #expect(counterbored.mouth == .counterbore(diameter: 7, depth: 2) && counterbored.point == nil)
        let countersunk = try hole("Countersunk")
        #expect(countersunk.mouth == .countersink(diameter: 8, angle: 90) && countersunk.depth == nil)
        #expect(try hole("Counterdrilled").mouth == .counterdrill(diameter: 7, depth: 2, angle: 90))
        #expect(abs(try hole("Tapering").taper - 10) < 1e-9)
        // Cut at its tap drill, the thread known by its size.
        let threaded = try hole("Threaded")
        #expect(threaded.diameter == 5)
        // Of FreeCAD's own class, 4G, which it saves by its place in a list.
        #expect(threaded.thread == HoleThread(size: "M6x1", tolerance: "4G"))

        func chamfer(_ name: String) throws -> Feature.Blend {
            guard case let .chamfer(chamfer) = try feature(name, in: contents).kind else {
                throw KernelError("\(name) is not a chamfer")
            }
            return chamfer
        }
        let beveled = try chamfer("Beveled")
        #expect(beveled.size == 1 && beveled.secondSize == 2 && beveled.angle == nil && beveled.edges.count == 4)
        #expect(try chamfer("Angled").angle == 30)
        #expect(try chamfer("Coned").angle == 30)
        // By a face: the face itself, and none of its edges listed (see
        // `aBlendOfAFaceComesInAsTheFace`).
        #expect(try chamfer("Crowned").faces.count == 1 && chamfer("Crowned").edges.isEmpty)

        // Spaced as FreeCAD's were, and of the whole solid.
        func linear(_ name: String) throws -> Feature.LinearPattern {
            guard case let .linearPattern(pattern) = try feature(name, in: contents).kind else {
                throw KernelError("\(name) is not a linear pattern")
            }
            return pattern
        }
        #expect(try linear("Spaced").first.spacings == [5, 20, 10])
        #expect(try linear("Rhythm").first.spacings == [5, 15, 5, 15])
        guard case let .polarPattern(splayed) = try feature("Splayed", in: contents).kind else {
            throw KernelError("Splayed is not a polar pattern")
        }
        #expect(splayed.angles == [10, 30, 50])
        let stacked = try linear("Stacked")
        #expect(stacked.isWholeSolid && stacked.sources.isEmpty && stacked.first.spacings == nil)
        #expect(try linear("Tiled").isWholeSolid)

        // Each ellipse turned as FreeCAD had it, whichever way its normal
        // was written.
        func ellipse(in name: String) throws -> SketchGeometry {
            guard case let .sketch(sketch) = try feature(name, in: contents).kind,
                  let found = sketch.geometry.first(where: { $0.kind == .ellipse })
            else { throw KernelError("\(name) has no ellipse") }
            return found
        }
        func turned(_ piece: SketchGeometry, _ degrees: Double) -> Bool {
            let off = (piece.startAngle - degrees * .pi / 180).truncatingRemainder(dividingBy: .pi)
            return min(abs(off), .pi - abs(off)) < 1e-9
        }
        let oval = try ellipse(in: "OvalSketch"), eye = try ellipse(in: "EyeSketch")
        #expect(turned(oval, 30) && oval.radius == 6 && oval.minorRadius == 2, "\(oval)")
        #expect(turned(eye, 20) && eye.radius == 5 && eye.minorRadius == 3, "\(eye)")
    }

    private func blend(_ name: String, in contents: DocumentContents) throws -> Feature.Blend {
        switch try feature(name, in: contents).kind {
        case let .fillet(blend), let .chamfer(blend): return blend
        default: throw KernelError("\(name) is not a fillet or a chamfer")
        }
    }

    /// A fillet or a chamfer FreeCAD has of a face (`Face6`) is of the face
    /// here too, said by its name with none of its edges listed: they are
    /// taken as the blend is built, as FreeCAD takes them at each recompute.
    @Test func aBlendOfAFaceComesInAsTheFace() async throws {
        let contents = try Self.imported.get().contents
        // The top of a block, and of one with a hole through it.
        for (name, block, written) in [
            ("Rimmed", "RimBlock", "Rimmed = fillet(radius = 1, faces = [RimBlock.end])"),
            ("Crowned", "CrownBlock", "Crowned = chamfer(length = 1, faces = [CrownBlock.end])"),
            ("Ringed", "RingBlock", "Ringed = fillet(radius = 0.5, faces = [RingBlock.end])"),
        ] {
            let made = try blend(name, in: contents)
            #expect(made.faces == [FaceReference("\(block).end")] && made.edges.isEmpty, "\(name): \(made.faces), \(made.edges)")
            #expect(contents.script.contains(written), "\(name) is not written as \(written)")
        }
        // The round side of a disc, which has no corners to be found by:
        // the face both its rims are round.
        let banded = try blend("Banded", in: contents)
        #expect(banded.faces.count == 1 && banded.edges.isEmpty, "\(banded.faces), \(banded.edges)")
        #expect(banded.faces.first?.source == "BandDrum")
        #expect(!contents.script.contains("edge(BandDrum"))
        // 1 down the sides and 2 across the top: FreeCAD measures the first
        // on each edge's lower-numbered face, a side, and a face named has
        // it on the face. So this one is of the face with the two changed
        // over, FreeCAD's Size2 its first distance and Size its second,
        // which is the same chamfer.
        let brimmed = try blend("Brimmed", in: contents)
        #expect(brimmed.faces == [FaceReference("BrimBlock.end")] && brimmed.edges.isEmpty, "\(brimmed.faces), \(brimmed.edges)")
        #expect(brimmed.size == 2 && brimmed.secondSize == 1 && brimmed.angle == nil)
        #expect(contents.script.contains("Brimmed = chamfer(length = 2, secondLength = 1, faces = [BrimBlock.end])"))
        let numbers = Dictionary(try feature("Brimmed", in: contents).numbers.map { ($0.key, $0.value) }) { first, _ in first }
        #expect(numbers["length"] == 2 && numbers["secondLength"] == 1, "\(numbers)")

        // Built, each takes the edges FreeCAD's face had, a seam not among
        // them, and measures as FreeCAD's does.
        let evaluation = try await Self.built.value
        var bench = Evaluator.Bench()
        for (name, edges) in [("Rimmed", 4), ("Crowned", 4), ("Ringed", 5), ("Banded", 2), ("Brimmed", 4)] {
            let made = try blend(name, in: contents)
            let topology = try Kernel.topology(try bench.solid(of: made.target, in: contents.features))
            #expect(made.resolved(on: topology).edges.count == edges, "\(name)")
            let state = try #require(evaluation.states[try feature(name, in: contents).id])
            #expect(state.error == nil && state.warning == nil, "\(name): \(state.error ?? state.warning ?? "")")
            let volume = try #require(Self.translated.first { $0.0 == name }?.2)
            #expect(abs(try #require(state.infoInBody).volume - volume) < 1e-3, "\(name)")
        }

        // And it comes back from the text as it was written.
        #expect(try DocumentContents(data: contents.encoded()).script == contents.script)
    }

    /// Brimmed said in FreeCAD as 1 down the sides at the angle that takes
    /// it 2 across the top, which is the shape stored for it: an angle is
    /// measured on the face the distance is on and has nothing to change
    /// over, so the face is not taken, and its edges are listed, each from
    /// its side.
    @Test func aChamferAtAnAngleFromTheFacesBesideAFaceKeepsItsEdges() async throws {
        let archive = try ZipArchive(data: try fixture("PartDesign2.FCStd"))
        var xml = String(decoding: try #require(try archive.contents(ofEntryNamed: "Document.xml")), as: UTF8.self)
        let from = try #require(xml.range(of: "<Object name=\"Brimmed\" Extensions=\"True\">"))
        let to = try #require(xml.range(of: "</Object>", range: from.upperBound..<xml.endIndex))
        var own = String(xml[from.lowerBound..<to.lowerBound])
        func put(_ value: String, in property: String) throws {
            let named = try #require(own.range(of: "<Property name=\"\(property)\""))
            let open = try #require(own.range(of: "value=\"", range: named.upperBound..<own.endIndex))
            let close = try #require(own.range(of: "\"", range: open.upperBound..<own.endIndex))
            own.replaceSubrange(open.upperBound..<close.lowerBound, with: value)
        }
        // Distance and Angle; the angle whose tangent is 2.
        try put("2", in: "ChamferType")
        try put("63.43494882292201", in: "Angle")
        xml.replaceSubrange(from.lowerBound..<to.lowerBound, with: own)
        let imported = try FCStdImport(documentXML: Data(xml.utf8)) { file in
            (try? archive.contents(ofEntryNamed: file)) ?? nil
        }
        let contents = imported.contents
        guard case let .chamfer(brimmed) = try feature("Brimmed", in: contents).kind else {
            Issue.record("Brimmed is \(String(describing: imported.report.first { $0.object == "Brimmed" }?.outcome))")
            return
        }
        #expect(brimmed.faces.isEmpty && brimmed.edges.count == 4, "\(brimmed.faces), \(brimmed.edges)")
        #expect(brimmed.size == 1 && brimmed.secondSize == nil && abs((brimmed.angle ?? 0) - 63.43494882292201) < 1e-9)
        #expect(brimmed.edges.allSatisfy { $0.b == FaceReference("BrimBlock.end") }, "\(brimmed.edges)")
        #expect(abs(try await volume(contents, of: "Brimmed") - 1145.3333) < 1e-3)
    }

    /// A fillet's radius and a chamfer's distances and angle that followed
    /// a spreadsheet's cells in FreeCAD follow the values here. Where a
    /// chamfer of a face came in with its two distances changed over,
    /// FreeCAD's Size is its second distance and Size2 its first, and each
    /// calculation goes with its distance.
    @Test func aBlendsSizesFollowWhatTheyFollowedInFreeCAD() async throws {
        let archive = try ZipArchive(data: try fixture("PartDesign2.FCStd"))
        var xml = String(decoding: try #require(try archive.contents(ofEntryNamed: "Document.xml")), as: UTF8.self)
        func insert(_ text: String, before mark: String) throws {
            xml.insert(contentsOf: text, at: try #require(xml.range(of: mark)).lowerBound)
        }
        // A sheet of what the blends are to follow.
        try insert("<Object type=\"Spreadsheet::Sheet\" name=\"Spreadsheet\" id=\"9999\" />", before: "</Objects>")
        try insert(
            "<Object name=\"Spreadsheet\"><Properties><Property name=\"Label\"><String value=\"Params\"/></Property>"
                + "<Property name=\"cells\"><Cells Count=\"4\">"
                + "<Cell address=\"B1\" content=\"1\" alias=\"drop\"/><Cell address=\"B2\" content=\"2\" alias=\"reach\"/>"
                + "<Cell address=\"B3\" content=\"1\" alias=\"rim\"/><Cell address=\"B4\" content=\"30 deg\" alias=\"tilt\"/>"
                + "</Cells></Property></Properties></Object>",
            before: "</ObjectData>"
        )
        func follow(_ name: String, _ expressions: [(String, String)]) throws {
            let from = try #require(xml.range(of: "<Object name=\"\(name)\" Extensions=\"True\">"))
            let open = try #require(xml.range(of: "<ExpressionEngine count=\"0\">", range: from.upperBound..<xml.endIndex))
            let close = try #require(xml.range(of: "</ExpressionEngine>", range: open.upperBound..<xml.endIndex))
            xml.replaceSubrange(
                open.lowerBound..<close.upperBound,
                with: "<ExpressionEngine count=\"\(expressions.count)\">"
                    + expressions.map { "<Expression path=\"\($0.0)\" expression=\"\($0.1)\"/>" }.joined() + "</ExpressionEngine>"
            )
        }
        try follow("Rimmed", [("Radius", "Spreadsheet.rim")])
        try follow("Crowned", [("Size", "Spreadsheet.drop")])
        try follow("Angled", [("Size", "Spreadsheet.drop"), ("Angle", "Spreadsheet.tilt")])
        // 1 down the sides and 2 across the top, of the top's edges and of
        // the top itself.
        try follow("Beveled", [("Size", "Spreadsheet.drop"), ("Size2", "Spreadsheet.reach")])
        try follow("Brimmed", [("Size", "Spreadsheet.drop"), ("Size2", "Spreadsheet.reach")])
        let imported = try FCStdImport(documentXML: Data(xml.utf8)) { file in
            (try? archive.contents(ofEntryNamed: file)) ?? nil
        }
        var contents = imported.contents
        func formulas(_ name: String) throws -> [String: String] { try feature(name, in: contents).formulas }

        #expect(try formulas("Rimmed") == ["radius": "rim"])
        #expect(try formulas("Crowned") == ["length": "drop"])
        #expect(try formulas("Angled") == ["length": "drop", "angle": "tilt"])
        #expect(try formulas("Beveled") == ["length": "drop", "secondLength": "reach"])
        // Of the face, the two are changed over, and so is what they follow.
        let brimmed = try blend("Brimmed", in: contents)
        #expect(brimmed.faces == [FaceReference("BrimBlock.end")] && brimmed.size == 2 && brimmed.secondSize == 1)
        #expect(try formulas("Brimmed") == ["length": "reach", "secondLength": "drop"])
        // Nothing is said against any of them.
        for name in ["Rimmed", "Crowned", "Angled", "Beveled", "Brimmed"] {
            #expect(imported.report.first { $0.object == name }?.outcome == .translated, "\(name)")
        }

        // Nothing moves as it comes in, and each follows from then on: 3
        // across the top is the first distance of the one and the second of
        // the other, and the same chamfer.
        let before = contents
        contents.resolveValues()
        #expect(contents == before)
        contents.values = contents.values.replacingOccurrences(of: "reach = 2", with: "reach = 3")
        contents.resolveValues()
        let wider = try blend("Brimmed", in: contents), listed = try blend("Beveled", in: contents)
        #expect(wider.size == 3 && wider.secondSize == 1 && listed.size == 1 && listed.secondSize == 3)
        // A block 20 x 10 x 6, its top 1 mm a slab from 20 x 10 up to 14 x 4.
        let slab = (200.0 + 4 * 17 * 7 + 56) / 6
        #expect(abs(try await volume(contents, of: "Brimmed") - (1000 + slab)) < 1e-3)
        #expect(abs(try await volume(contents, of: "Beveled") - (1000 + slab)) < 1e-3)
    }

    /// The fillet is of the block's top, not of the edges the top had when
    /// it came in: with a corner cut off the block under it, the edge the
    /// top gains is rounded too.
    @Test func anImportedBlendOfAFaceTakesAnEdgeTheFaceGains() async throws {
        var contents = try Self.imported.get().contents
        let block = try feature("RimBlock", in: contents)
        let index = try #require(contents.features.firstIndex { $0.name == "Rimmed" })
        guard case var .fillet(rimmed) = contents.features[index].kind else {
            Issue.record("Rimmed is not a fillet")
            return
        }
        // One upright edge of the block: between two of the sides its top meets.
        var bench = Evaluator.Bench()
        let before = try Kernel.topology(try bench.solid(of: block.id, in: contents.features))
        let top = try #require(before.resolve(FaceReference("RimBlock.end")).numbers.first)
        let sides = Set(before.edges.filter { $0.faces.contains(top) }.flatMap(\.faces)).subtracting([top])
        let place = try #require(before.edges.firstIndex {
            $0.faces.count == 2 && $0.faces[0] != $0.faces[1] && sides.isSuperset(of: $0.faces)
        })
        let upright = try #require(before.references().edges[place])
        let cut = Feature(name: "Cut", kind: .chamfer(Feature.Blend(target: block.id, edges: [upright], size: 3)))
        contents.features.insert(cut, at: index)
        rimmed.target = cut.id
        contents.features[index + 1].kind = .fillet(rimmed)

        let evaluation = await Evaluator().evaluate(contents)
        let state = try #require(evaluation.states[contents.features[index + 1].id])
        #expect(state.error == nil, "\(state.error ?? "")")
        // Each round is called by the edge it is along: the four the top
        // had, and the one along the cut.
        let rounds = Set(try #require(state.topology).faces.flatMap(\.names).filter { $0.hasPrefix("Rimmed.round_") })
        #expect(rounds.count == 5, "\(rounds.sorted())")
        #expect(rounds.contains { $0.contains("Cut") }, "\(rounds.sorted())")
    }

    @Test func whatHasNoCounterpartStandsAsItsStoredShape() async throws {
        let imported = try Self.imported.get()
        let contents = imported.contents
        let evaluation = try await Self.built.value
        for (name, words, volume) in Self.standing {
            let stood = try feature(name, in: contents)
            #expect(stood.kindTitle == "STEP Import", "\(name) is a \(stood.kindTitle)")
            let entry = try #require(imported.report.first { $0.object == name })
            guard case let .approximated(why) = entry.outcome else {
                Issue.record("\(name) is \(entry.outcome)")
                continue
            }
            #expect(words.allSatisfy(why.contains) && why.contains("stands in"), "\(name): \(why)")
            let info = try #require(evaluation.states[stood.id]?.infoInBody, "\(name) is not built")
            #expect(abs(info.volume - volume) < 1e-3, "\(name) measures \(info.volume)")
        }
    }
}

/// The settings an extrusion has beyond a length: they are written and
/// read back as they were, and build what they say.
@Suite struct ExtrudeSettingsTests {
    @Test func tapersDirectionsAndFacesToGoUpToAreWrittenAndReadBack() async throws {
        let text = """
        outline = sketch(on = XY) {
          a = line(start = [0, 0], end = [10, 0])
          b = line(start = [10, 0], end = [10, 6])
          c = line(start = [10, 6], end = [0, 6])
          d = line(start = [0, 6], end = [0, 0])
        }
        Body = body() {
          flared = extrude(outline, length = 4, lengthBehind = 2, taper = 10deg, taperBehind = 5deg)
          lid = sketch(on = offsetPlane(XY, offset = 10)) {
            a = line(start = [-5, -5], end = [20, -5])
            b = line(start = [20, -5], end = [20, 15])
            c = line(start = [20, 15], end = [-5, 15])
            d = line(start = [-5, 15], end = [-5, -5])
          }
          roof = extrude(lid, length = 2)
          first = extrude(post, extent = toFirst, offset = 1)
        }
        post = sketch(on = offsetPlane(XY, offset = 5)) {
          c = circle(center = [5, 3], radius = 1)
        }
        Body 2 = body(from = Body.roof) {
          last = extrudeCut(post, extent = toLast, reversed = false)
        }
        leaning = extrude(outline, length = 4, direction = [1, 0, 1], alongDirection = true)
        """
        let contents = try DocumentContents(script: text)
        let saved = contents.script
        #expect(saved.contains("flared = extrude(outline, length = 4, lengthBehind = 2, taper = 10deg, taperBehind = 5deg)"), "\(saved)")
        #expect(saved.contains("first = extrude(post, extent = toFirst, offset = 1)"), "\(saved)")
        #expect(saved.contains("Body 2 = body(from = Body.roof) {\n  last = extrudeCut(Body.post, extent = toLast, reversed = false)\n}"), "\(saved)")
        #expect(saved.contains("leaning = extrude(Body.outline, length = 4, direction = [1, 0, 1], alongDirection = true)"), "\(saved)")
        #expect(try DocumentContents(script: saved).script == saved)

        // 10 × 6, 4 up at 10° and 2 down at 5°: FreeCAD measures 413.4737.
        #expect(abs(try await volume(contents, of: "flared") - 413.4737) < 1e-3)
        // From 5 up to the lid's underside at 10, and 1 into it.
        let pin = Double.pi
        let roof = try await volume(contents, of: "roof")
        #expect(abs(try await volume(contents, of: "first") - (roof + pin * 5)) < 1e-3)
        // On up to the lid's top, at 12, through the lid.
        #expect(abs(try await volume(contents, of: "last") - (roof - pin * 2)) < 1e-3)
        // 4 along (1, 0, 1) is 4 / √2 high.
        #expect(abs(try await volume(contents, of: "leaning") - 60 * 4 / 2.0.squareRoot()) < 1e-6)
    }

    @Test func whatDoesNotGoTogetherIsSaid() async throws {
        #expect(throws: ScriptError.self) {
            try DocumentContents(script: """
            s = sketch(on = XY) {
              c = circle(center = [0, 0], radius = 1)
            }
            e = extrude(s, length = 2, offset = 1)
            """)
        }
        let text = """
        s = sketch(on = XY) {
          c = circle(center = [0, 0], radius = 1)
        }
        e = extrude(s, to = { origin = [0, 0, 5], normal = [0, 0, 1] }, taper = 5deg)
        f = extrude(s, length = 2, taper = 5deg, direction = [1, 0, 1])
        """
        let contents = try DocumentContents(script: text)
        let evaluation = await Evaluator().evaluate(contents)
        // Up to something its sides are straight; along a direction of its
        // own they may lean.
        #expect(evaluation.states[contents.features[1].id]?.error?.contains("straight sides") == true)
        #expect(evaluation.states[contents.features[2].id]?.error == nil)
    }
}

/// The settings a revolution has beyond an angle: a second angle, and the
/// faces it turns up to.
@Suite struct RevolveSettingsTests {
    static let text = """
    Body = body() {
      floor = sketch(on = XY) {
        a = line(start = [-10, -10], end = [10, -10])
        b = line(start = [10, -10], end = [10, 10])
        c = line(start = [10, 10], end = [-10, 10])
        d = line(start = [-10, 10], end = [-10, -10])
      }
      plate = extrude(floor, length = 1)
      north = sketch(on = offsetPlane(XY, offset = 1)) {
        a = line(start = [-2, 2], end = [0, 2])
        b = line(start = [0, 2], end = [0, 12])
        c = line(start = [0, 12], end = [-2, 12])
        d = line(start = [-2, 12], end = [-2, 2])
      }
      wall = extrude(north, length = 3)
      met = revolve(ring, axis = Y, extent = toFirst)
    }
    ring = sketch(on = XZ) {
      a = line(start = [5, 1], end = [8, 1])
      b = line(start = [8, 1], end = [8, 4])
      c = line(start = [8, 4], end = [5, 4])
      d = line(start = [5, 4], end = [5, 1])
    }
    faced = revolve(ring, axis = Y, to = Body.wall.b)
    swung = revolve(ring, axis = Y, angle = 90deg, angleBehind = 30deg)
    """

    @Test func secondAnglesAndFacesToTurnUpToAreWrittenAndReadBack() async throws {
        let contents = try DocumentContents(script: Self.text)
        let saved = contents.script
        #expect(saved.contains("  met = revolve(ring, axis = Y, extent = toFirst)\n}"), "\(saved)")
        #expect(saved.contains("faced = revolve(Body.ring, axis = Y, to = Body.wall.b)"), "\(saved)")
        #expect(saved.contains("swung = revolve(Body.ring, axis = Y, angle = 90deg, angleBehind = 30deg)"), "\(saved)")
        #expect(try DocumentContents(script: saved).script == saved)

        // A quarter turn, 117π a whole one, from +X round to the wall's face
        // on the Y axis: joined to the plate and the wall, or on its own.
        let quarter = 117 * Double.pi / 4
        #expect(abs(try await volume(contents, of: "met") - (400 + 60 + quarter)) < 1e-6)
        #expect(abs(try await volume(contents, of: "faced") - quarter) < 1e-6)
        // 90° one way and 30° the other.
        #expect(abs(try await volume(contents, of: "swung") - 117 * Double.pi / 3) < 1e-6)

        // Up to the last face: with one wall, the same.
        let last = Self.text.replacingOccurrences(of: "toFirst", with: "toLast")
        let lasting = try DocumentContents(script: last)
        #expect(lasting.script.contains("  met = revolve(ring, axis = Y, extent = toLast)\n}"))
        #expect(abs(try await volume(lasting, of: "met") - (400 + 60 + quarter)) < 1e-6)
    }

    @Test func upToAFaceItTurnsOneWay() async throws {
        let text = Self.text.replacingOccurrences(of: "extent = toFirst", with: "extent = toFirst, symmetric = true")
        let contents = try DocumentContents(script: text)
        let evaluation = await Evaluator().evaluate(contents)
        let met = try feature("met", in: contents)
        #expect(evaluation.states[met.id]?.error?.contains("turns one way") == true, "\(String(describing: evaluation.states[met.id]?.error))")
    }
}

/// A hole: its diameter and depth, the drill's point, what is at its mouth
/// and its taper are written and read back, and each builds FreeCAD's
/// shape (`a_hole_is_its_section_turned_about_each_center` has the same).
@Suite struct HoleTests {
    static let text = """
    Body = body() {
      floor = sketch(on = XY) {
        a = line(start = [-10, -10], end = [10, -10])
        b = line(start = [10, -10], end = [10, 10])
        c = line(start = [10, 10], end = [-10, 10])
        d = line(start = [-10, 10], end = [-10, -10])
      }
      block = extrude(floor, length = 10)
      marks = sketch(on = offsetPlane(XY, offset = 10)) {
        c = circle(center = [-5, -5], radius = 1)
        p = point(at = [5, 5])
      }
      pointed = hole(marks, diameter = 4, depth = 5, point = 118deg)
    }
    bored = body(from = Body.block) {
      bored = hole(Body.marks, diameter = 4, depth = 5, point = 118deg, counterbore = { diameter = 7, depth = 2 })
    }
    sunk = body(from = Body.block) {
      sunk = hole(Body.marks, diameter = 4, extent = throughAll, countersink = { diameter = 7, angle = 90deg })
    }
    drilled = body(from = Body.block) {
      drilled = hole(Body.marks, diameter = 4, depth = 5, point = 118deg, counterdrill = { diameter = 7, depth = 2, angle = 90deg })
    }
    tapered = body(from = Body.block) {
      tapered = hole(Body.marks, diameter = 4, depth = 5, point = 118deg, taper = 10deg)
    }
    """

    @Test func everyPartOfAHoleIsWrittenAndReadBack() async throws {
        let contents = try DocumentContents(script: Self.text)
        let saved = contents.script
        for line in Self.text.split(separator: "\n") where line.contains("hole(") {
            #expect(saved.contains(line), "\(line) is not in \(saved)")
        }
        #expect(try DocumentContents(script: saved).script == saved)

        // Two of each, at the circle's center and the point, as FreeCAD's
        // Hole measures them.
        for (name, taken) in [
            ("pointed", 67.8656), ("bored", 119.7019), ("drilled", 137.3733), ("tapered", 40.7783),
        ] {
            #expect(abs(try await volume(contents, of: name) - (4000 - 2 * taken)) < 1e-3, "\(name)")
        }
        // Right through: a cone 1.5 deep down to the hole, then the hole.
        let cone = Double.pi * 1.5 / 3 * (3.5 * 3.5 + 3.5 * 2 + 2 * 2)
        #expect(abs(try await volume(contents, of: "sunk") - (4000 - 2 * (cone + Double.pi * 4 * 8.5))) < 1e-6)
    }

    @Test func whatCannotBeDrilledIsSaid() async throws {
        let wide = Self.text.replacingOccurrences(of: "counterbore = { diameter = 7", with: "counterbore = { diameter = 3")
        let contents = try DocumentContents(script: wide)
        let evaluation = await Evaluator().evaluate(contents)
        let bored = try feature("bored", in: contents)
        #expect(evaluation.states[bored.id]?.error?.contains("not wider than the hole") == true)
        #expect(throws: ScriptError.self) {
            try DocumentContents(script: Self.text.replacingOccurrences(
                of: "counterbore = { diameter = 7, depth = 2 }",
                with: "counterbore = { diameter = 7, depth = 2 }, countersink = { diameter = 7, angle = 90deg }"
            ))
        }
    }
}

/// A chamfer of two distances, the first down each edge's first face, and
/// one of a distance and an angle to that face: written and read back, and
/// measured as springrep makes them (`a_chamfer_takes_two_distances_or_a_
/// distance_and_an_angle` has the same).
@Suite struct ChamferTests {
    static let text = """
    Body = body() {
      floor = sketch(on = XY) {
        a = line(start = [-10, -10], end = [10, -10])
        b = line(start = [10, -10], end = [10, 10])
        c = line(start = [10, 10], end = [-10, 10])
        d = line(start = [-10, 10], end = [-10, -10])
      }
      block = extrude(floor, length = 10)
      two = chamfer(length = 1, secondLength = 2, edges = [edge(block.a, block.end)])
    }
    angled = body(from = Body.block) {
      angled = chamfer(length = 1, angle = 60deg, edges = [edge(Body.block.a, Body.block.end)])
    }
    """

    @Test func secondDistancesAndAnglesAreWrittenAndReadBack() async throws {
        let contents = try DocumentContents(script: Self.text)
        let saved = contents.script
        for line in Self.text.split(separator: "\n") where line.contains("chamfer(") {
            #expect(saved.contains(line), "\(line) is not in \(saved)")
        }
        #expect(try DocumentContents(script: saved).script == saved)

        let evaluation = await Evaluator().evaluate(contents)
        let two = try #require(evaluation.states[try feature("two", in: contents).id]?.infoInBody)
        #expect(abs(two.volume - 3980) < 1e-6, "\(two.volume)")
        // A triangle 1 down the side and 2 in across the top, centered a
        // third of each from its corner, taken from the block's middle.
        #expect(abs(two.center.y - 20 * (10 - 2.0 / 3) / 3980) < 1e-6, "\(two.center)")
        let angled = try #require(evaluation.states[try feature("angled", in: contents).id]?.infoInBody)
        #expect(abs(angled.volume - (4000 - 10 * tan(Double.pi / 3))) < 1e-6, "\(angled.volume)")
    }

    @Test func aSecondDistanceAndAnAngleAreNotBothTaken() {
        #expect(throws: ScriptError.self) {
            try DocumentContents(script: Self.text.replacingOccurrences(
                of: "secondLength = 2", with: "secondLength = 2, angle = 30deg"
            ))
        }
    }
}

/// Patterns that space their copies unevenly, and that repeat the whole
/// solid: written and read back, and built.
@Suite struct PatternSettingsTests {
    static let text = """
    Body = body() {
      floor = sketch(on = XY) {
        a = line(start = [-5, 0], end = [60, 0])
        b = line(start = [60, 0], end = [60, 10])
        c = line(start = [60, 10], end = [-5, 10])
        d = line(start = [-5, 10], end = [-5, 0])
      }
      base = extrude(floor, length = 2)
      top = sketch(on = offsetPlane(XY, offset = 2)) {
        a = line(start = [20, 0], end = [22, 0])
        b = line(start = [22, 0], end = [22, 2])
        c = line(start = [22, 2], end = [20, 2])
        d = line(start = [20, 2], end = [20, 0])
      }
      knob = extrude(top, length = 3)
      spaced = linearPattern([knob], instances = 4, spacings = [5, 20, 10], axis = [1, 0, 0])
    }
    Splayed = body(from = Body.knob) {
      splayed = circularPattern([Body.knob], instances = 3, angles = [10deg, 30deg], axis = [0, 0, 1], center = [0, 0, 0])
    }
    Stacked = body(from = Body.knob) {
      stacked = linearPattern(instances = 3, spacing = 5, axis = [1, 0, 0])
    }
    Twinned = body(from = Body.knob) {
      twinned = mirrorFeatures(origin = [-5, 0, 0], normal = [1, 0, 0])
    }
    """

    @Test func unevenSpacingAndWholeSolidsAreWrittenAndReadBack() async throws {
        let contents = try DocumentContents(script: Self.text)
        let saved = contents.script
        #expect(saved.contains("spacings = [5, 20, 10]") && saved.contains("angles = [10deg, 30deg]"), "\(saved)")
        #expect(saved.contains("Stacked = body(from = Body.knob) {\n  stacked = linearPattern(instances = 3"), "\(saved)")
        #expect(saved.contains("Twinned = body(from = Body.knob) {\n  twinned = mirrorFeatures(origin"), "\(saved)")
        #expect(try DocumentContents(script: saved).script == saved)

        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        func info(_ name: String) throws -> SolidInfo {
            try #require(evaluation.states[try feature(name, in: contents).id]?.infoInBody, "\(name) is not built")
        }
        // Knobs 21, 26, 46 and 56 along, on a floor centered at 27.5.
        let spaced = try info("spaced")
        #expect(abs(spaced.volume - 1348) < 1e-6)
        #expect(abs(spaced.center.x - (1300 * 27.5 + 12 * (21 + 26 + 46 + 56)) / 1348) < 1e-6, "\(spaced.center)")
        #expect(abs(try info("splayed").volume - 1336) < 1e-6)
        // The floor and its knob, three times 5 apart; and mirrored.
        #expect(abs(try info("stacked").volume - (75 * 10 * 2 + 3 * 12)) < 1e-6)
        let twinned = try info("twinned")
        #expect(abs(twinned.volume - 2 * 1312) < 1e-6 && abs(twinned.min.x + 70) < 1e-9, "\(twinned.volume) \(twinned.min)")
    }

    @Test func spacingsMustBeOneBeforeEachCopy() {
        #expect(throws: ScriptError.self) {
            try DocumentContents(script: Self.text.replacingOccurrences(of: "spacings = [5, 20, 10]", with: "spacings = [5, 20]"))
        }
        #expect(throws: ScriptError.self) {
            try DocumentContents(script: Self.text.replacingOccurrences(
                of: "stacked = linearPattern(", with: "stacked = linearPattern(Body.knob, "
            ))
        }
    }
}

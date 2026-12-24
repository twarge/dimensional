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

private func info(_ contents: DocumentContents, of name: String) async throws -> SolidInfo {
    let evaluation = await Evaluator().evaluate(contents)
    let made = try feature(name, in: contents)
    return try #require(evaluation.states[made.id]?.infoInBody, "\(name): \(evaluation.states[made.id]?.error ?? "not built")")
}

/// `PartDesign3.FCStd` (see `Tests/Fixtures/partdesign3.py`, which prints
/// what FreeCAD measures): PartDesign features that had no counterpart here
/// before the helix, the wedge, the ellipsoid and the binders.
@Suite struct FCStdPartDesign3Tests {
    static let imported = Result { try FCStdImport(data: try fixture("PartDesign3.FCStd")) }

    /// It built, once for every test here. Without `Leaned`, whose stored
    /// shape springrep spends most of a minute failing to draw: that it
    /// reads, and what it measures, is the kernel's
    /// `the_binormal_pipe_freecad_stored_reads_but_does_not_draw`.
    static let built = Task {
        var contents = try imported.get().contents
        contents.features.removeAll { $0.name == "Leaned" }
        return await Evaluator().evaluate(contents)
    }

    /// What comes across as features, by name: its kind here, and what
    /// FreeCAD measures it at in its body, volume and extent.
    static let translated: [(String, String, Double, (SIMD3<Double>, SIMD3<Double>))] = [
        ("Coiled", "Helix", 86.3939, (SIMD3(-6, -6, 0), SIMD3(6, 6, 11))),
        ("Threaded", "Subtractive Helix", 591.4649, (SIMD3(-4, -4, 0), SIMD3(4, 4, 12))),
        ("Sprung", "Helix", 95.0332, (SIMD3(-6, -6, 0), SIMD3(6, 6, 13))),
        ("Sunk", "Helix", 25.9181, (SIMD3(-6, -6, -3), SIMD3(6, 6, 1))),
        ("Wound", "Helix", 25.9181, (SIMD3(-6, -6, -3), SIMD3(6, 6, 1))),
        ("Spun", "Helix", 51.8363, (SIMD3(-6, -6, 0), SIMD3(6, 6, 7))),
        ("Ridged", "Helix", 348.812, (SIMD3(-4, -4, 0), SIMD3(4, 4, 12))),
        ("Twisted", "Helix", 5, (SIMD3(-6.0828, -1, 0), SIMD3(6, 6.0828, 5))),
        ("Kept", "Subtractive Helix", 599.2788, (SIMD3(-4, -4, 0), SIMD3(4, 4, 12))),
        // Wedges and ellipsoids. FreeCAD measures an ellipsoid short; these
        // are what each is exactly.
        ("Ramped", "Wedge", 150, (SIMD3(2, -3, 2), SIMD3(13.6603, 7.1962, 6))),
        ("Notched", "Wedge", 120, (SIMD3(7, 0, 4), SIMD3(13, 10, 8))),
        ("Notched 2", "Cut", 1480, (SIMD3(0, 0, 0), SIMD3(20, 10, 8))),
        ("Peaked", "Wedge", 80, (SIMD3(0, 0, 0), SIMD3(10, 6, 4))),
        ("Egged", "Ellipsoid", 201.0619, (SIMD3(-3, -3.2915, -0.4641), SIMD3(5, 7.2915, 6.4641))),
        ("Dented 2", "Cut", 1162.3009, (SIMD3(0, 0, 0), SIMD3(20, 10, 6))),
        ("Shim", "Wedge", 653.3333, (SIMD3(150, 0, 30), SIMD3(160, 10, 40))),
        ("Bead", "Ellipsoid", 16.7552, (SIMD3(178, -2, 29), SIMD3(182, 2, 31))),
        // Pads of binders, and up to faces of them.
        ("Borrowed", "Pad", 24, (SIMD3(-21.5, 0.684, 0.3068), SIMD3(-16.5359, 5.6889, 3.7588))),
        ("Copied", "Pad", 36, (SIMD3(0, 0, 2), SIMD3(4, 3, 5))),
        ("Traced", "Pad", 12, (SIMD3(-58.8868, 0, -18.8151), SIMD3(-53.833, 4.5981, -16.5644))),
        ("Shifted", "Pad", 24, (SIMD3(-58.4663, -54.5685, 5), SIMD3(-54.5333, -49.9284, 7))),
        ("Reached", "Pad", 26, (SIMD3(-7, 0, 0), SIMD3(-2, 4, 7))),
        ("Climbed", "Pad", 7, (SIMD3(-4.5, 1.5, 0), SIMD3(-3.5, 2.5, 7))),
        ("Held", "Binder", 60, (SIMD3(1.5446, -19.6962, 2), SIMD3(6.5371, -14.8269, 7))),
        ("Outside", "Pad", 12, (SIMD3(-10, -1.0261, 0), SIMD3(-6.4969, 1.8794, 2))),
        // Pipes along Part helices, in Frenet mode: helices here.
        ("Tapped", "Subtractive Helix", 599.2788, (SIMD3(-4, -4, 0), SIMD3(4, 4, 12))),
        ("Wrapped", "Helix", 67.8755, (SIMD3(-4.003, -6.311, 0), SIMD3(6.003, 4.7516, 10.9182))),
        ("Followed", "Helix", 51.8363, (SIMD3(-6, -6, 0), SIMD3(6, 6, 7))),
        // Scaled patterns: on their own, after a linear pattern in a
        // MultiTransform, and before one.
        ("Bulged", "Scaled Pattern", 944, (SIMD3(0, 0, 0), SIMD3(20, 20, 5))),
        ("Tapered", "Scaled Pattern", 2517.75, (SIMD3(0, 0, 0), SIMD3(60, 20, 6.5))),
        ("Paired", "Linear Pattern", 1696, (SIMD3(0, 0, 0), SIMD3(40, 20, 5))),
        // Faces taken off: a pocket filled, a rounded edge made sharp.
        ("Smoothed", "Defeature", 1600, (SIMD3(0, 0, 0), SIMD3(20, 20, 4))),
        ("Sharpened", "Defeature", 1000, (SIMD3(0, 0, 0), SIMD3(10, 10, 10))),
    ]

    /// What stands as its stored shape: words its reason has, and the
    /// volume FreeCAD measures, where it is built here (see `built`).
    static let standing: [(String, [String], Double?)] = [
        ("Flared", ["cone angle of 10°", "springrep"], 100.2419),
        ("Grown", ["grows 1 mm out", "springrep"], 81.6808),
        // The ellipsoid's stored face is a B-spline, which FreeCAD measures
        // short; the kernel here measures it as it is.
        ("Domed", ["Angle1 is 0°"], 67.0206),
        // Pads of binders that are not translated.
        ("Unbound", ["not a whole sketch or a binder of one"], 12),
        ("Widened", ["not a whole sketch or a binder of one"], 19.7854),
        // Pipes whose profile turns in a way not made here.
        ("Drifted", ["Standard mode", "springrep"], 80.9891),
        ("Lagged", ["340° along", "starts from its profile"], 86.3938),
        ("Spiralled", ["cone angle of 10°", "springrep"], 100.0906),
        ("Leaned", ["Binormal"], nil),
        ("Morphed", ["1 more section"], 41.6593),
        // Patterns FreeCAD makes in ways not made here.
        ("Staired", ["first 2 of the 4", "keeps none of them"], 2453),
        ("Puffed", ["whole solid", "center of mass"], 144),
        ("Dotted", ["point pattern", "springrep needs nothing new"], 3224),
        ("Tracked", ["path pattern", "springrep needs nothing new"], 3232),
        // One wall of a pocket: nothing round it closes the gap alone.
        ("Chipped", ["could not be made here", "do not close it alone"], 1568),
    ]

    /// Part helices that pipes follow, and a binder of one: curves, which
    /// are no solids here.
    static let curves = ["TapHelix", "WrapHelix", "LeftHelix", "HelixBinder", "DriftHelix", "LagHelix", "SpiralHelix"]

    /// Binders that are not translated, and why. What each binds is a
    /// face, so no solid of it stands in; the pads of them do.
    static let unbound: [(String, String)] = [
        ("LooseBinder", "not Relative"),
        ("WideBinder", "offsets what it binds by 0.5 mm"),
    ]

    @Test func whatHasACounterpartNowComesInLiveAndMeasuresAsFreeCADs() async throws {
        let imported = try Self.imported.get()
        let contents = imported.contents
        // Binders that are not translated bind faces, and have no solid to
        // stand in; Part helices, and a binder of one, are curves.
        #expect(Set(imported.skipped.map(\.object)) == Set(Self.unbound.map(\.0) + Self.curves), "\(imported.skipped)")
        for name in Self.curves {
            let entry = try #require(imported.report.first { $0.object == name })
            guard case let .skipped(why) = entry.outcome, why.contains("a curve") else {
                Issue.record("\(name) is \(entry.outcome)")
                continue
            }
        }
        #expect(Set(imported.approximated.map(\.object)) == Set(Self.standing.map(\.0)), "\(imported.approximated)")

        let evaluation = try await Self.built.value
        #expect(evaluation.failures == 0)
        for (name, kind, volume, (low, high)) in Self.translated {
            let made = try feature(name, in: contents)
            #expect(made.kindTitle == kind, "\(name) is a \(made.kindTitle)")
            let info = try #require(evaluation.states[made.id]?.infoInBody, "\(name) is not built")
            #expect(abs(info.volume - volume) < 1e-3, "\(name) measures \(info.volume)")
            #expect(near(info.min, low) && near(info.max, high), "\(name) is at \(info.min) … \(info.max)")
        }

        // Each helix says what FreeCAD's did, whichever two of pitch,
        // height and turns it was given.
        func helix(_ name: String) throws -> Feature.Helix {
            guard case let .helix(helix) = try feature(name, in: contents).kind else {
                throw KernelError("\(name) is not a helix")
            }
            return helix
        }
        let coiled = try helix("Coiled")
        #expect(coiled.pitch == 4 && coiled.turns == 2.5 && coiled.axis == .sketchY && coiled.operation == .new)
        let threaded = try helix("Threaded")
        #expect(threaded.pitch == 3 && threaded.turns == 3 && threaded.operation == .cut)
        let sprung = try helix("Sprung")
        #expect(abs(sprung.pitch - 12 / 2.75) < 1e-12 && sprung.turns == 2.75 && sprung.isLeftHanded && !sprung.isReversed)
        #expect(try helix("Sunk").isReversed)
        let wound = try helix("Wound")
        #expect(wound.isReversed && wound.isLeftHanded)
        guard case let .line(origin, direction) = try helix("Spun").axis else {
            throw KernelError("Spun turns about \(try helix("Spun").axis)")
        }
        #expect(near(origin, .zero) && near(direction, SIMD3(0, 0, 1)))
        #expect(try helix("Ridged").operation == .add)
        // A pipe along a Part helix in Frenet mode is that helix's screw.
        let tapped = try helix("Tapped")
        #expect(tapped.pitch == 3 && tapped.turns == 1 && tapped.operation == .cut && !tapped.isLeftHanded)
        #expect(try helix("Followed").isLeftHanded)
        guard case let .line(_, tilted) = try helix("Wrapped").axis else {
            throw KernelError("Wrapped turns about \(try helix("Wrapped").axis)")
        }
        let ten = 10 * Double.pi / 180
        #expect(near(tilted, SIMD3(0, -sin(ten), cos(ten))), "\(tilted)")

        // Each primitive with the numbers FreeCAD's had.
        guard case let .wedge(ramped) = try feature("Ramped", in: contents).kind,
              case let .wedge(peaked) = try feature("Peaked", in: contents).kind,
              case let .ellipsoid(egged) = try feature("Egged", in: contents).kind,
              case let .ellipsoid(bead) = try feature("Bead", in: contents).kind
        else { throw KernelError("a wedge or an ellipsoid did not come across as one") }
        #expect(ramped.yMax == 6 && ramped.z2Max == 1 && ramped.x2Max == 10 && abs(ramped.placement.angle - 30) < 1e-9)
        #expect(peaked.x2Min == 5 && peaked.x2Max == 5 && peaked.z2Min == 2 && peaked.z2Max == 2)
        #expect(egged.xRadius == 4 && egged.yRadius == 6 && egged.zRadius == 2)
        // Radius3 nothing: as Radius2.
        #expect(bead.xRadius == 2 && bead.yRadius == 2 && bead.zRadius == 1)

        // Faces taken off are named, so that they are found on a solid of
        // another size: the round, by the edge it is along.
        guard case let .defeature(sharpened) = try feature("Sharpened", in: contents).kind else {
            throw KernelError("Sharpened is not a defeature")
        }
        #expect(sharpened.faces.count == 1 && sharpened.faces.allSatisfy(\.isPlain), "\(sharpened.faces)")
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
            guard let volume else { continue }
            let info = try #require(evaluation.states[stood.id]?.infoInBody, "\(name) is not built")
            #expect(abs(info.volume - volume) < 1e-3, "\(name) measures \(info.volume)")
        }
    }

    /// A pipe standing as its stored shape keeps the sketches it was made
    /// from under it in the tree, profile first, so the one at fault can be
    /// found and opened; and keeps them through being written out and read.
    @Test func aStoredPipeHasItsSketchesUnderIt() throws {
        let contents = try Self.imported.get().contents
        func names(_ ids: [UUID], in contents: DocumentContents) -> [String] {
            ids.compactMap { id in contents.features.first { $0.id == id }?.name }
        }
        func madeFrom(_ name: String, in contents: DocumentContents) throws -> [String] {
            guard case let .step(step) = try feature(name, in: contents).kind else {
                throw KernelError("\(name) is no stored shape")
            }
            return names(step.madeFrom, in: contents)
        }
        let wanted = [
            "Leaned": ["LeanedSketch", "LeanedPath"],
            "Morphed": ["MorphedSketch", "MorphedPath", "MorphedEnd"],
        ]
        func rows(_ nodes: [FeatureNode]) -> [FeatureNode] { nodes + nodes.flatMap { rows($0.children) } }
        for (name, sketches) in wanted {
            #expect(try madeFrom(name, in: contents) == sketches)
            let row = try #require(rows(contents.tree).first { $0.id == (try? feature(name, in: contents))?.id.uuidString })
            #expect(names(row.children.map(\.featureID), in: contents) == sketches, "\(name) has \(row.children)")
        }
        let reread = try DocumentContents(script: contents.script)
        for (name, sketches) in wanted { #expect(try madeFrom(name, in: reread) == sketches) }
    }

    /// A binder refers to what another body made and puts it where
    /// FreeCAD's does; it is not drawn and uses none of it up.
    @Test func bindersReferToWhatTheyBindAndPutItWhereFreeCADDoes() async throws {
        let imported = try Self.imported.get()
        let contents = imported.contents
        for (name, words) in Self.unbound {
            let entry = try #require(imported.report.first { $0.object == name }, "\(name) is not reported")
            let why: String
            switch entry.outcome {
            case let .skipped(said), let .approximated(said): why = said
            default: why = "\(entry.outcome)"
            }
            #expect(why.contains(words), "\(name): \(why)")
            #expect(contents.features.first { $0.name == name }?.isBinder != true)
        }
        func binder(_ name: String) throws -> Feature.Binder {
            guard case let .binder(binder) = try feature(name, in: contents).kind else {
                throw KernelError("\(name) is not a binder")
            }
            return binder
        }
        let sketch = try feature("LentSketch", in: contents)
        // A SubShapeBinder through Lend: from Lend's coordinates to
        // Borrow's.
        let lend = Placement(position: SIMD3(0, 80, 0), rotation: simd_quatd(angle: .pi / 6, axis: SIMD3(0, 0, 1)))
        let borrow = Placement(position: SIMD3(20, 80, 0), rotation: simd_quatd(angle: .pi / 9, axis: SIMD3(1, 0, 0)))
        let lent = try binder("LentBinder")
        #expect(lent.source == sketch.id)
        let wanted = borrow.inverse.then(lend)
        #expect(near(lent.placement.position, wanted.position) && abs(simd_dot(lent.placement.rotation.vector, wanted.rotation.vector)) > 1 - 1e-12)
        // A ShapeBinder that does not trace takes the numbers as they are.
        #expect(try binder("CopyBinder").placement.isIdentity && binder("CopyBinder").source == sketch.id)
        // A face is said first by the binder's name.
        guard case let .extrude(reached) = try feature("Reached", in: contents).kind,
              case let .toFace(face) = reached.extent
        else { throw KernelError("Reached does not go up to a face") }
        #expect(face.name == "TopBinder.bound" && face.isBound, "\(face.names)")
        #expect(reached.operation == .add)

        let evaluation = try await Self.built.value
        let binders = contents.features.filter(\.isBinder)
        #expect(binders.count == 8, "\(binders.map(\.name))")
        let drawn = Set(evaluation.model.parts.compactMap { evaluation.featureIDs[$0.id] })
        for binder in binders {
            #expect(!drawn.contains(binder.id), "\(binder.name) is drawn")
            #expect(contents.body(containing: binder.id) == nil, "\(binder.name) is in a body")
        }
        // What is bound stays in its own body, drawn.
        let lendBody = try #require(contents.bodies.first { $0.label == "Lend" })
        #expect(drawn.contains(lendBody.tip))
        #expect(evaluation.states[lendBody.tip]?.isConsumed == false)
    }
}

/// A helix written and read back, and built as it says.
@Suite struct HelixScriptTests {
    static let text = """
    square = sketch(on = XZ) {
      a = line(start = [5, 0], end = [6, 0])
      b = line(start = [6, 0], end = [6, 1])
      c = line(start = [6, 1], end = [5, 1])
      d = line(start = [5, 1], end = [5, 0])
    }
    coil = helix(square, axis = Y, pitch = 4, turns = 0.25)
    left = helix(square, axis = Y, pitch = 4, turns = 0.25, leftHanded = true, reversed = true)
    tall = helix(square, axis = { origin = [0, 0, 0], direction = [0, 0, 1] }, pitch = 4, turns = 2.5)
    Body 4 = body() {
      bar = sketch(on = XY) {
        c = circle(center = [0, 0], radius = 4)
      }
      rod = extrude(bar, length = 12)
      vee = sketch(on = XZ) {
        a = line(start = [4.5, 1], end = [3.4, 1.5])
        b = line(start = [3.4, 1.5], end = [4.5, 2])
        c = line(start = [4.5, 2], end = [4.5, 1])
      }
      thread = helixCut(vee, axis = Y, pitch = 3, turns = 3)
    }
    """

    @Test func helicesAreWrittenAndReadBackAndBuildWhatTheySay() async throws {
        let contents = try DocumentContents(script: Self.text)
        let saved = contents.script
        #expect(saved.contains("coil = helix(square, axis = Y, pitch = 4, turns = 0.25)"), "\(saved)")
        #expect(saved.contains("left = helix(square, axis = Y, pitch = 4, turns = 0.25, leftHanded = true, reversed = true)"), "\(saved)")
        // A height is written as the turns it takes.
        #expect(saved.contains("tall = helix(square, axis = { origin = [0, 0, 0], direction = [0, 0, 1] }, pitch = 4, turns = 2.5)"), "\(saved)")
        #expect(saved.contains("thread = helixCut(vee, axis = Y, pitch = 3, turns = 3)"), "\(saved)")
        #expect(try DocumentContents(script: saved).script == saved)

        // A quarter turn right-handed about +Z goes towards +Y, rising a
        // quarter of the pitch; left-handed and reversed, towards +Y too,
        // and down.
        let coil = try await info(contents, of: "coil")
        #expect(abs(coil.volume - 5.5 * Double.pi / 2) < 1e-4)
        #expect(near(coil.min, SIMD3(0, 0, 0)) && near(coil.max, SIMD3(6, 6, 2)), "\(coil.min) … \(coil.max)")
        let left = try await info(contents, of: "left")
        #expect(near(left.min, SIMD3(0, 0, -1)) && near(left.max, SIMD3(6, 6, 1)), "\(left.min) … \(left.max)")
        // What FreeCAD measures of the same: Coiled and Threaded.
        #expect(abs(try await info(contents, of: "tall").volume - 86.3939) < 1e-3)
        #expect(abs(try await info(contents, of: "thread").volume - 591.4649) < 1e-3)
    }

    @Test func aHelixNeedsItsPitchAndItsTurns() throws {
        let sketch = """
        s = sketch(on = XZ) {
          c = circle(center = [5, 0], radius = 1)
        }
        """
        #expect(throws: ScriptError.self) { try DocumentContents(script: sketch + "\nh = helix(s, pitch = 4)") }
        #expect(throws: ScriptError.self) { try DocumentContents(script: sketch + "\nh = helix(s, turns = 2)") }
    }
}

/// A wedge and an ellipsoid written and read back, and built as they say.
@Suite struct WedgeAndEllipsoidScriptTests {
    @Test func wedgesAndEllipsoidsAreWrittenAndReadBackAndBuildWhatTheySay() async throws {
        let text = """
        ramp = wedge(xMin = 0, yMin = 0, zMin = 0, xMax = 10, yMax = 6, zMax = 4, x2Min = 0, z2Min = 0, x2Max = 10, z2Max = 1, position = [5, -3, 2])
        plain = wedge()
        egg = ellipsoid(xRadius = 4, yRadius = 6, zRadius = 2, axis = [1, 0, 0], angle = 30deg)
        """
        let contents = try DocumentContents(script: text)
        let saved = contents.script
        // Only what differs from a new wedge is written, which is 10 each
        // way about where it is placed, under a top of 6.
        #expect(saved.contains("ramp = wedge(xMin = 0, yMin = 0, zMin = 0, xMax = 10, yMax = 6, zMax = 4, x2Min = 0, z2Min = 0, x2Max = 10, z2Max = 1, position = [5, -3, 2])"), "\(saved)")
        #expect(saved.contains("plain = wedge()"), "\(saved)")
        #expect(saved.contains("egg = ellipsoid(xRadius = 4, yRadius = 6, zRadius = 2, axis = [1, 0, 0], angle = 30deg)"), "\(saved)")
        #expect(try DocumentContents(script: saved).script == saved)

        // A base 10 × 4 and a top 10 × 1, 6 apart: a prismatoid.
        let ramp = try await info(contents, of: "ramp")
        #expect(abs(ramp.volume - 6.0 / 6 * (40 + 4 * 25 + 10)) < 1e-6)
        #expect(near(ramp.min, SIMD3(5, -3, 2)) && near(ramp.max, SIMD3(15, 3, 6)), "\(ramp.min) … \(ramp.max)")
        let plain = try await info(contents, of: "plain")
        #expect(abs(plain.volume - 653.3333) < 1e-3)
        #expect(near(plain.min, SIMD3(-5, -5, -5)) && near(plain.max, SIMD3(5, 5, 5)), "\(plain.min) … \(plain.max)")
        let egg = try await info(contents, of: "egg")
        #expect(abs(egg.volume - 4.0 / 3 * Double.pi * 48) < 1e-3)
        #expect(near(egg.min, SIMD3(-4, -5.2915, -3.4641)) && near(egg.max, SIMD3(4, 5.2915, 3.4641)), "\(egg.min) … \(egg.max)")
    }
}

/// Every primitive stands about where it is placed, and the regular solids
/// a box is not are written by the length of an edge and built as they say.
@Suite struct CenteredPrimitiveTests {
    @Test func aBoxACylinderAndAConeReachHalfTheirSizeEitherSideOfWhereTheyArePlaced() async throws {
        let contents = try DocumentContents(script: """
        block = box(length = 20, width = 10, height = 6)
        moved = box(length = 20, width = 10, height = 6, position = [100, 0, 0], axis = [0, 0, 1], angle = 90deg)
        post = cylinder(radius = 3, height = 8, position = [0, 50, 0])
        lying = cylinder(radius = 3, height = 8, position = [0, 80, 0], axis = [0, 1, 0], angle = 90deg)
        spike = cone(bottomRadius = 4, topRadius = 1, height = 10, position = [0, 0, 40])
        """)
        let block = try await info(contents, of: "block")
        #expect(near(block.min, SIMD3(-10, -5, -3)) && near(block.max, SIMD3(10, 5, 3)), "\(block.min) … \(block.max)")
        // Turned where it is: its length now runs along Y, about the same middle.
        let moved = try await info(contents, of: "moved")
        #expect(near(moved.min, SIMD3(95, -10, -3)) && near(moved.max, SIMD3(105, 10, 3)), "\(moved.min) … \(moved.max)")
        #expect(near(moved.center, SIMD3(100, 0, 0)))
        let post = try await info(contents, of: "post")
        #expect(near(post.min, SIMD3(-3, 47, -4)) && near(post.max, SIMD3(3, 53, 4)), "\(post.min) … \(post.max)")
        let lying = try await info(contents, of: "lying")
        #expect(near(lying.min, SIMD3(-4, 77, -3)) && near(lying.max, SIMD3(4, 83, 3)), "\(lying.min) … \(lying.max)")
        let spike = try await info(contents, of: "spike")
        #expect(near(spike.min, SIMD3(-4, -4, 35)) && near(spike.max, SIMD3(4, 4, 45)), "\(spike.min) … \(spike.max)")
        // One at the origin says nothing of where it is.
        #expect(contents.script.contains("block = box(length = 20, width = 10, height = 6)\n"), "\(contents.script)")
    }

    @Test func whereFreeCADPlacesABoxIsItsCornerAndACylinderItsBase() {
        var box = Feature.Box()
        (box.length, box.width, box.height) = (20, 10, 6)
        box.corner = Placement(position: SIMD3(1, 2, 3))
        #expect(near(box.placement.position, SIMD3(11, 7, 6)) && near(box.corner.position, SIMD3(1, 2, 3)))
        // Turned a quarter about Z, its length runs along Y from the corner.
        box.corner = Placement(position: SIMD3(1, 2, 3), axis: SIMD3(0, 0, 1), angle: 90)
        #expect(near(box.placement.position, SIMD3(-4, 12, 6)) && box.placement.angle == 90)
        var cylinder = Feature.Cylinder()
        cylinder.height = 8
        cylinder.base = Placement(position: SIMD3(0, 0, 5), axis: SIMD3(0, 1, 0), angle: 90)
        #expect(near(cylinder.placement.position, SIMD3(4, 0, 5)) && near(cylinder.base.position, SIMD3(0, 0, 5)))
        var cone = Feature.Cone()
        cone.height = 10
        cone.base = Placement(position: SIMD3(0, 0, -2))
        #expect(near(cone.placement.position, SIMD3(0, 0, 3)))
    }

    @Test func theRegularSolidsAreWrittenAndReadBackAndBuildWhatTheySay() async throws {
        let text = """
        four = tetrahedron(edge = 12)
        eight = octahedron(edge = 12, position = [40, 0, 0])
        twelve = dodecahedron(edge = 6, position = [0, 40, 0], axis = [0, 0, 1], angle = 30deg)
        twenty = icosahedron(edge = 8, position = [0, 0, 40])
        plain = icosahedron()
        """
        let contents = try DocumentContents(script: text)
        let saved = contents.script
        for line in text.split(separator: "\n").dropLast() { #expect(saved.contains(line), "\(line) in \(saved)") }
        // A new one has an edge of 10, which is written all the same: it is its one size.
        #expect(saved.contains("plain = icosahedron(edge = 10)"), "\(saved)")
        #expect(try DocumentContents(script: saved).script == saved)
        #expect(throws: ScriptError.self) { try DocumentContents(script: "four = tetrahedron(radius = 3)") }

        let evaluation = await Evaluator().evaluate(contents)
        for made in contents.features {
            guard case let .polyhedron(solid) = made.kind else { continue }
            let info = try #require(evaluation.states[made.id]?.infoInBody, "\(made.name): \(evaluation.states[made.id]?.error ?? "not built")")
            #expect(info.faces == solid.shape.faceCount, "\(made.name) has \(info.faces) faces")
            #expect(abs(info.volume - solid.volume) < 1e-6 * solid.volume, "\(made.name) measures \(info.volume)")
            // About where it is placed.
            #expect(near(info.center, solid.placement.position), "\(made.name) is about \(info.center)")
            #expect(made.kindTitle == solid.shape.title && made.number("edge")?.value == solid.edge)
        }
        // A tetrahedron stands on a face, a quarter of its height under its middle.
        let four = try #require(evaluation.states[try feature("four", in: contents).id]?.infoInBody)
        let height = 12 * (2.0 / 3).squareRoot()
        #expect(abs(four.min.z + height / 4) < 1e-9 && abs(four.max.z - height * 3 / 4) < 1e-9 && abs(four.max.x - 12 / 3.0.squareRoot()) < 1e-9)
        // An octahedron's corners are on its axes; the other two are the same either side of each plane.
        let eight = try #require(evaluation.states[try feature("eight", in: contents).id]?.infoInBody)
        let reach = 12 / 2.0.squareRoot()
        #expect(near(eight.min, SIMD3(40 - reach, -reach, -reach)) && near(eight.max, SIMD3(40 + reach, reach, reach)))
        let twenty = try #require(evaluation.states[try feature("twenty", in: contents).id]?.infoInBody)
        #expect(near(twenty.min + twenty.max, SIMD3(0, 0, 80)))
    }

    @Test func aRegularSolidsFacesAreNamedFromTheTopDown() throws {
        for shape in Feature.Polyhedron.Shape.allCases {
            var solid = Feature.Polyhedron(shape)
            let faces = solid.faces, corners = solid.corners
            #expect(faces.count == shape.faceCount)
            let sides = shape == .dodecahedron ? 5 : 3
            #expect(faces.allSatisfy { $0.count == sides }, "\(shape)")
            // Every edge is as long as it says, and every corner is on as many faces as the others.
            for face in faces {
                for (index, corner) in face.enumerated() {
                    let next = face[(index + 1) % face.count]
                    #expect(abs(simd_length(corners[corner] - corners[next]) - solid.edge) < 1e-9, "\(shape)")
                }
            }
            // From the top down: no face looks further up than the one before it.
            let heights = faces.map { face -> Double in
                let normal = simd_normalize(simd_cross(corners[face[1]] - corners[face[0]], corners[face[2]] - corners[face[0]]))
                return normal.z
            }
            #expect(zip(heights, heights.dropFirst()).allSatisfy { $0 >= $1 - 1e-6 }, "\(shape): \(heights)")
            // The same faces in the same order at any size, so that their names stay.
            solid.edge = 3.7
            #expect(solid.faces == faces)
        }
        // A tetrahedron's last face is the one it stands on.
        let four = Feature.Polyhedron(.tetrahedron)
        #expect(Set(four.faces[3]) == [0, 1, 2])
    }
}

/// A binder written and read back, and built as it says.
@Suite struct BinderScriptTests {
    static let text = """
    outline = sketch(on = XY) {
      a = line(start = [0, 0], end = [4, 0])
      b = line(start = [4, 0], end = [4, 3])
      c = line(start = [4, 3], end = [0, 3])
      d = line(start = [0, 3], end = [0, 0])
    }
    block = extrude(outline, length = 5)
    copy = bind(outline, axis = Z, angle = 90deg, by = [10, 0, 0])
    slab = extrude(copy, length = 2)
    top = bind(block, by = [0, 20, 0])
    footing = sketch(on = XY) {
      a = line(start = [1, 21], end = [2, 21])
      b = line(start = [2, 21], end = [2, 22])
      c = line(start = [2, 22], end = [1, 22])
      d = line(start = [1, 22], end = [1, 21])
    }
    post = extrude(footing, to = face(top.bound, block.end))
    Body 4 = body() {
      ground = sketch(on = XY) {
        a = line(start = [0, 20], end = [4, 20])
        b = line(start = [4, 20], end = [4, 23])
        c = line(start = [4, 23], end = [0, 23])
        d = line(start = [0, 23], end = [0, 20])
      }
      floor = extrude(ground, length = 1)
      standing = extrude(footing, to = face(top.bound, block.end))
    }
    """

    @Test func bindersAreWrittenAndReadBackAndBuildWhatTheySay() async throws {
        let contents = try DocumentContents(script: Self.text)
        let saved = contents.script
        #expect(saved.contains("copy = bind(outline, axis = Z, angle = 90deg, by = [10, 0, 0])"), "\(saved)")
        #expect(saved.contains("top = bind(block, by = [0, 20, 0])"), "\(saved)")
        #expect(saved.contains("standing = extrude(footing, to = face(top.bound, block.end))"), "\(saved)")
        #expect(try DocumentContents(script: saved).script == saved)

        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        // The block stays, drawn, with what is bound from it.
        let block = try feature("block", in: contents)
        #expect(evaluation.states[block.id]?.isConsumed == false)
        // The outline turned a quarter about Z and moved 10 along X.
        let slab = try await info(contents, of: "slab")
        #expect(abs(slab.volume - 24) < 1e-9)
        #expect(near(slab.min, SIMD3(7, 0, 0)) && near(slab.max, SIMD3(10, 4, 2)), "\(slab.min) … \(slab.max)")
        // Up to the block's end where the binder puts it: 5 high.
        #expect(abs(try await info(contents, of: "post").volume - 5) < 1e-9)
        #expect(abs(try await info(contents, of: "standing").volume - 16) < 1e-9)
        // The bound solid is measured where it is put, and not drawn.
        let top = try await info(contents, of: "top")
        #expect(near(top.min, SIMD3(0, 20, 0)) && near(top.max, SIMD3(4, 23, 5)))
        let drawn = Set(evaluation.model.parts.compactMap { evaluation.featureIDs[$0.id] })
        #expect(!drawn.contains(try feature("top", in: contents).id))
    }

    @Test func aBinderBindsSomethingBeforeIt() throws {
        #expect(throws: ScriptError.self) { try DocumentContents(script: "b = bind(nothing)") }
    }
}

/// A scaled pattern in the text: of features, of a pattern's copies in
/// runs, and repeated by a pattern after it.
@Suite struct ScaledPatternScriptTests {
    static let text = """
    Body = body() {
      floor = sketch(on = XY) {
        a = line(start = [0, 0], end = [60, 0])
        b = line(start = [60, 0], end = [60, 20])
        c = line(start = [60, 20], end = [0, 20])
        d = line(start = [0, 20], end = [0, 0])
      }
      base = extrude(floor, length = 2)
      top = sketch(on = offsetPlane(XY, offset = 2)) {
        a = line(start = [2, 8], end = [4, 8])
        b = line(start = [4, 8], end = [4, 10])
        c = line(start = [4, 10], end = [2, 10])
        d = line(start = [2, 10], end = [2, 8])
      }
      post = extrude(top, length = 3)
      grown = scaledPattern([post], instances = 3, factor = 2)
    }
    Row = body(from = Body.post) {
      row = linearPattern([Body.post], instances = 3, spacing = 15, axis = [1, 0, 0])
    }
    Tapered = body(from = Body.post) {
      tapered = scaledPattern([Row.row], instances = 3, factor = 2)
    }
    Pairs = body(from = Body.post) {
      pair = scaledPattern([Body.post], instances = 2, factor = 2)
      pairs = linearPattern([pair], instances = 2, spacing = 20, axis = [1, 0, 0])
    }
    """

    @Test func scaledPatternsAreWrittenAndReadBackAndBuildWhatTheySay() async throws {
        let contents = try DocumentContents(script: Self.text)
        let saved = contents.script
        #expect(saved.contains("grown = scaledPattern([post], instances = 3, factor = 2)"), "\(saved)")
        #expect(saved.contains("Tapered = body(from = Body.post) {\n  tapered = scaledPattern([Row.row], instances = 3, factor = 2)\n}"), "\(saved)")
        #expect(try DocumentContents(script: saved).script == saved)

        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        // 60 × 20 × 2, and the post 2 × 2 × 3 at last twice as large about
        // its center, 4 × 4 × 6 standing from 0.5 to 6.5: 4 × 4 × 4.5 of
        // it above the floor.
        let grown = try await info(contents, of: "grown")
        #expect(abs(grown.volume - (2400 + 72)) < 1e-6, "\(grown.volume)")
        #expect(abs(grown.max.z - 6.5) < 1e-9)
        // Each copy of the row larger than the last about its own center:
        // 12, 3 × 3 × 3.75 and 4 × 4 × 4.5 above the floor.
        let tapered = try await info(contents, of: "tapered")
        #expect(abs(tapered.volume - 2517.75) < 1e-6, "\(tapered.volume)")
        #expect(near(tapered.max, SIMD3(60, 20, 6.5)))
        // The pair, the post with one twice its size about it, repeated.
        #expect(abs(try await info(contents, of: "pairs").volume - (2400 + 2 * 72)) < 1e-6)
    }

    @Test func aScaledPatternMakesCopies() throws {
        let start = Self.text.components(separatedBy: "grown =")[0]
        #expect(throws: ScriptError.self) {
            try DocumentContents(script: start + "g = scaledPattern([post], instances = 1, factor = 2)\n}")
        }
        #expect(throws: ScriptError.self) {
            try DocumentContents(script: start + "g = scaledPattern([post], instances = 2, factor = 0)\n}")
        }
    }

    /// Copies a scaled pattern cannot share evenly into its sizes are an
    /// error, not a guess.
    @Test func aPatternsCopiesShareEvenlyIntoTheSizes() async throws {
        let start = Self.text.components(separatedBy: "grown =")[0]
        let contents = try DocumentContents(script: start + """
        row = linearPattern([post], instances = 3, spacing = 15, axis = [1, 0, 0])
        }
        Uneven = body(from = Body.post) {
          uneven = scaledPattern([Body.row], instances = 2, factor = 2)
        }
        """)
        let evaluation = await Evaluator().evaluate(contents)
        let uneven = try feature("uneven", in: contents)
        #expect(evaluation.states[uneven.id]?.error?.contains("share evenly") == true, "\(String(describing: evaluation.states[uneven.id]?.error))")
    }
}

/// Faces taken off in the text, and in an import, following what they are
/// on.
@Suite struct DefeatureTests {
    static let text = """
    Body = body() {
      floor = sketch(on = XY) {
        a = line(start = [0, 0], end = [20, 0])
        b = line(start = [20, 0], end = [20, 20])
        c = line(start = [20, 20], end = [0, 20])
        d = line(start = [0, 20], end = [0, 0])
      }
      plate = extrude(floor, length = 4)
      mark = sketch(on = offsetPlane(XY, offset = 4)) {
        a = line(start = [5, 5], end = [9, 5])
        b = line(start = [9, 5], end = [9, 9])
        c = line(start = [9, 9], end = [5, 9])
        d = line(start = [5, 9], end = [5, 5])
      }
      dent = extrudeCut(mark, length = 2)
      filled = defeature(faces = [dent.a, dent.b, dent.c, dent.d, dent.start])
    }
    """

    @Test func faceTakenOffAreWrittenAndReadBackAndCloseTheGap() async throws {
        let contents = try DocumentContents(script: Self.text)
        let saved = contents.script
        #expect(saved.contains("filled = defeature(faces = [dent.a, dent.b, dent.c, dent.d, dent.start])"), "\(saved)")
        #expect(try DocumentContents(script: saved).script == saved)
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        #expect(abs(try await info(contents, of: "dent").volume - 1568) < 1e-6)
        let filled = try await info(contents, of: "filled")
        #expect(abs(filled.volume - 1600) < 1e-6 && filled.faces == 6, "\(filled.volume), \(filled.faces) faces")
        #expect(throws: ScriptError.self) { try DocumentContents(script: Self.text + "\nnone = defeature(dent, faces = [])") }
    }
}

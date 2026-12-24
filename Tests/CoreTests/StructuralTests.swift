// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing

@testable import DimensionalCore

/// The structural study from the document's side: how it is written and
/// read, how fixtures and loads find their faces, and what comes back for
/// shapes with answers in closed form. The kernel's own tests check the
/// solver harder (Kernel/src/structural/tests.rs).
@Suite struct StructuralTests {
    @Test func aStudyItsFixturesAndLoadsAreReadBackAsWritten() throws {
        let text = """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "steel")
        Study = stress(resolution = 64, acceleration = [0, 0, -9.81], show = displacement, exaggeration = 50) {
          Wall = fixture(Beam, faces = [Beam.u_min])
          Slide = fixture(Beam, faces = [Beam.start], kind = roller)
          Tip = load(Beam, faces = [Beam.u_max], force = [0, 0, -100])
          Squeeze = load(Beam, faces = [Beam.end], pressure = 2.5)
        }
        """
        let contents = try DocumentContents(script: text)
        let beam = contents.features[0].id
        guard case let .structural(.study(study)) = contents.features[1].kind,
              case let .structural(.fixture(wall)) = contents.features[2].kind,
              case let .structural(.fixture(slide)) = contents.features[3].kind,
              case let .structural(.load(tip)) = contents.features[4].kind,
              case let .structural(.load(squeeze)) = contents.features[5].kind
        else {
            Issue.record("the study, fixtures and loads were read as something else")
            return
        }
        #expect(study.resolution == 64)
        #expect(study.acceleration == SIMD3(0, 0, -9.81))
        #expect(study.quantity == .displacement)
        #expect(study.exaggeration == 50)
        #expect(wall == Feature.Fixture(part: beam, faces: [FaceReference("Beam.u_min")]))
        #expect(slide.kind == .roller)
        #expect(tip == Feature.Load(part: beam, faces: [FaceReference("Beam.u_max")], kind: .force(SIMD3(0, 0, -100))))
        #expect(squeeze.kind == .pressure(2.5))
        #expect(contents.features[2].isStructural && contents.features[2].isStudy)

        let saved = contents.script
        #expect(saved.contains("Wall = fixture(Beam, faces = [Beam.u_min])\n"))
        #expect(saved.contains("Slide = fixture(Beam, faces = [Beam.start], kind = roller)\n"))
        #expect(saved.contains("Tip = load(Beam, faces = [Beam.u_max], force = [0, 0, -100])\n"))
        #expect(saved.contains("Squeeze = load(Beam, faces = [Beam.end], pressure = 2.5)\n"))
        let back = try DocumentContents(script: saved)
        #expect(back.script == saved)
        #expect(back.features[1].kind == contents.features[1].kind)
    }

    /// A fixture or a load is on a list of parts: a part alone is all of
    /// it, and `faces` after a part are those faces of it. A study that is
    /// not of every part says which, and one that is says nothing.
    @Test func whatAConditionIsOnAndWhatAStudyIsOfAreReadBackAsWritten() throws {
        let text = """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "steel")
        Post = box(length = 10, width = 10, height = 40, position = [5, 5, 30], material = "steel")
        Loose = box(length = 10, width = 10, height = 10, position = [205, 5, 5])
        Study = stress(of = [Beam, Post], resolution = 32) {
          Wall = fixture(Beam, faces = [Beam.u_min], Post, kind = roller)
          Push = load(Post, faces = [Post.end], Beam, faces = [Beam.u_max, Beam.end], force = [0, 0, -100])
          Weight = load(Post, Beam, pressure = 1.5)
        }
        Every = stress(resolution = 32, hidden = true)
        Warm = thermal(of = [Post]) {
          Chip = heat(Post, faces = [Post.end], Post, power = 2)
        }
        """
        let contents = try DocumentContents(script: text)
        let id = { (name: String) in contents.features.first { $0.name == name }!.id }
        let (beam, post) = (id("Beam"), id("Post"))
        func kind(_ name: String) -> Feature.Kind { contents.features.first { $0.name == name }!.kind }
        guard case let .structural(.study(study)) = kind("Study"),
              case let .structural(.study(every)) = kind("Every"),
              case let .structural(.fixture(wall)) = kind("Wall"),
              case let .structural(.load(push)) = kind("Push"),
              case let .structural(.load(weight)) = kind("Weight"),
              case let .thermal(warm) = kind("Warm"),
              case let .heat(chip) = kind("Chip")
        else {
            Issue.record("the studies and what is in them were read as something else")
            return
        }
        #expect(study.parts == [beam, post] && every.parts.isEmpty && warm.parts == [post])
        #expect(wall.on == [
            Feature.Loaded(part: beam, faces: [FaceReference("Beam.u_min")]), Feature.Loaded(part: post),
        ])
        #expect(wall.kind == .roller)
        #expect(push.on == [
            Feature.Loaded(part: post, faces: [FaceReference("Post.end")]),
            Feature.Loaded(part: beam, faces: [FaceReference("Beam.u_max"), FaceReference("Beam.end")]),
        ])
        #expect(weight.on == [Feature.Loaded(part: post), Feature.Loaded(part: beam)])
        #expect(weight.on.allSatisfy { $0.isWhole } && !push.on.contains { $0.isWhole })
        #expect(chip.on == [Feature.Loaded(part: post, faces: [FaceReference("Post.end")]), Feature.Loaded(part: post)])
        #expect(contents.features.first { $0.name == "Wall" }?.inStudy == id("Study"))

        let saved = contents.script
        #expect(saved.contains("Study = stress(of = [Beam, Post], resolution = 32) {\n"), "\(saved)")
        #expect(saved.contains("  Wall = fixture(Beam, faces = [Beam.u_min], Post, kind = roller)\n"), "\(saved)")
        #expect(saved.contains(
            "  Push = load(Post, faces = [Post.end], Beam, faces = [Beam.u_max, Beam.end], force = [0, 0, -100])\n"
        ), "\(saved)")
        #expect(saved.contains("  Weight = load(Post, Beam, pressure = 1.5)\n"), "\(saved)")
        #expect(saved.contains("Every = stress(resolution = 32, hidden = true)"), "\(saved)")
        #expect(saved.contains("Warm = thermal(of = [Post]"), "\(saved)")
        #expect(saved.contains("  Chip = heat(Post, faces = [Post.end], Post, power = 2)\n"), "\(saved)")
        let back = try DocumentContents(script: saved)
        #expect(back.script == saved)

        // Faces that come before any part are of nothing, and are refused.
        #expect(throws: ScriptError.self) {
            try DocumentContents(script: """
            Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5])
            Study = stress() {
              Wall = fixture(faces = [Beam.u_min], Beam)
            }
            """)
        }

        // A part of the study that is deleted is no longer one of its
        // parts, and the study whose last part goes is of every part again.
        var fewer = contents
        fewer.remove([beam])
        guard case let .structural(.study(left)) = fewer.features.first(where: { $0.name == "Study" })?.kind,
              case let .structural(.load(pushed)) = fewer.features.first(where: { $0.name == "Push" })?.kind
        else {
            Issue.record("the study did not outlive one of its parts")
            return
        }
        #expect(left.parts == [post])
        #expect(pushed.on == [Feature.Loaded(part: post, faces: [FaceReference("Post.end")])])
    }

    /// A study of some of the parts meshes and solves those and no others:
    /// a part that would otherwise be loose is not in it, a condition on a
    /// part that is not in it says so, and with no faces a fixture holds
    /// every face of its part.
    @Test func aStudyOfSomePartsSolvesOnlyThose() async throws {
        let model = """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "steel")
        Loose = box(length = 10, width = 10, height = 10, position = [205, 5, 5])
        Foot = box(length = 10, width = 10, height = 10, position = [5, 5, -5], material = "steel")

        """
        let conditions = """
          Wall = fixture(Foot)
          Tip = load(Beam, faces = [Beam.u_max], force = [0, 0, -100])
        }
        """
        // Of every part, the loose block stops the study.
        let whole = try #require(await Evaluator().evaluate(
            try DocumentContents(script: model + "Study = stress(resolution = 32) {\n" + conditions)
        ).structural)
        #expect(whole.problem?.contains("Loose is not held") == true, "\(whole.problem ?? "")")
        #expect(whole.leftOut.isEmpty)

        // Of the beam and its foot, it is solved, and of those two alone.
        let contents = try DocumentContents(script: model + "Study = stress(of = [Beam, Foot], resolution = 32) {\n" + conditions)
        let evaluation = await Evaluator().evaluate(contents)
        let analysis = try #require(evaluation.structural)
        #expect(analysis.problem == nil, "\(analysis.problem ?? "")")
        #expect(analysis.bodies.map(\.label).sorted() == ["Beam", "Foot"])
        #expect(analysis.bodies.allSatisfy { $0.isHeld })
        #expect(evaluation.failures == 0)
        // The foot is held all over, so nothing of it moves, and the beam bends.
        let foot = try #require(analysis.point(at: SIMD3(5, 5, -5)))
        #expect(simd_length(foot.displacement) < 1e-9, "\(foot.displacement)")
        let tip = try #require(analysis.point(at: SIMD3(98, 5, 5)))
        #expect(tip.displacement.z < 0)
        #expect(analysis.point(at: SIMD3(205, 5, 5)) == nil)
        // What is left out is drawn, faintly, and is told apart.
        #expect(analysis.leftOut.count == 1)
        let faint = evaluation.model.parts.filter { analysis.leftOut.contains($0.id) }
        #expect(faint.count == 1 && faint.allSatisfy { ($0.object.opacity ?? 1) <= 0.12 })

        // A condition on a part the study is not of is said to be.
        let outside = try DocumentContents(script: model + "Study = stress(of = [Beam, Foot], resolution = 32) {\n"
            + "  Stray = fixture(Loose)\n" + conditions)
        let stray = try #require(outside.features.first { $0.name == "Stray" })
        let third = await Evaluator().evaluate(outside)
        let said = third.states[stray.id]?.error ?? ""
        #expect(said.contains("is not one of the parts the study is of"), "\(said)")
        #expect(third.structural?.problem == nil, "\(third.structural?.problem ?? "")")
    }

    /// A study of how the parts move is written as its own kind of study,
    /// each with what moves the parts, and read back as written.
    @Test func studiesOfHowThePartsMoveAreReadBackAsWritten() throws {
        let text = """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "aluminum")
        Ringing = modes(resolution = 32, modeCount = 6, mode = 2, damping = 0.03, temperature = 60) {
          Wall = fixture(Beam, faces = [Beam.u_min])
        }
        Knock = shock(resolution = 32, direction = [1, 0, 0], damping = 0.05, pulse = haversine, peak = 100, duration = 2.5, time = 1.2, show = peak)
        Ring = shock(resolution = 32, spectrum = [[100, 20], [2000, 500], [10000, 500]], show = acceleration)
        Shake = vibration(resolution = 32, modeCount = 12, psd = [[20, 0.02], [2000, 0.02]])
        Fall = drop(resolution = 24, height = 1500, down = [0, -1, 0], animates = false, show = peak)
        """
        let contents = try DocumentContents(script: text)
        func study(_ name: String) throws -> Feature.StructuralStudy {
            let feature = try #require(contents.features.first { $0.name == name })
            guard case let .structural(.study(study)) = feature.kind else { throw CancellationError() }
            return study
        }
        let ringing = try study("Ringing")
        #expect(ringing.analysis == .modes && ringing.modeCount == 6 && ringing.mode == 2 && ringing.resolution == 32 && ringing.damping == 0.03)
        #expect(ringing.temperature == 60 && Feature.StructuralStudy(.modes).temperature == 20)
        #expect(contents.conditions(of: try #require(contents.features.first { $0.name == "Ringing" }).id).count == 1)
        let knock = try study("Knock")
        #expect(knock.analysis == .shock && knock.pulse == .haversine && knock.peak == 100 && knock.duration == 2.5)
        #expect(knock.direction == SIMD3(1, 0, 0) && knock.damping == 0.05 && knock.time == 1.2 && knock.quantity == .peak)
        let ring = try study("Ring")
        #expect(ring.spectrum == [SIMD2(100, 20), SIMD2(2000, 500), SIMD2(10000, 500)] && ring.quantity == .acceleration)
        let shake = try study("Shake")
        // Not told what to show, each kind shows what it shows first.
        #expect(shake.analysis == .vibration && shake.modeCount == 12 && shake.psd == [SIMD2(20, 0.02), SIMD2(2000, 0.02)] && shake.quantity == .peak)
        #expect(ringing.quantity == .displacement)
        let fall = try study("Fall")
        #expect(fall.analysis == .drop && fall.height == 1500 && fall.down == SIMD3(0, -1, 0) && !fall.animates)

        let saved = contents.script
        #expect(saved.contains("Ringing = modes(resolution = 32, modeCount = 6, mode = 2, damping = 0.03, temperature = 60) {\n"))
        // Every kind adds 2 % of critical damping unless told otherwise.
        #expect(Feature.StructuralStudy(.modes).damping == 0.02 && Feature.StructuralStudy(.shock).damping == 0.02)
        // One study is open at a time: the rest are written hidden.
        #expect(saved.contains("Fall = drop(resolution = 24, height = 1500, down = [0, -1, 0], animates = false, hidden = true)\n"))
        #expect(saved.contains("Knock = shock(resolution = 32, direction = [1, 0, 0], damping = 0.05, pulse = haversine, peak = 100, duration = 2.5, time = 1.2, hidden = true)\n"))
        let back = try DocumentContents(script: saved)
        #expect(back.script == saved)
        for (one, other) in zip(back.features, contents.features) where one.isStudyHead { #expect(one.kind == other.kind) }

        // What a study is not moved by is no part of it.
        #expect(throws: (any Error).self) { try DocumentContents(script: "B = box(length = 10, width = 10, height = 10, position = [5, 5, 5])\nF = drop() {\n  W = fixture(B, faces = [B.u_min])\n}\n") }
        #expect(throws: (any Error).self) { try DocumentContents(script: "B = box(length = 10, width = 10, height = 10, position = [5, 5, 5])\nV = vibration(show = vonMises)\n") }
    }

    /// A cantilever rings, takes a shock, is shaken and is dropped, each as
    /// the kernel works it out, laid out over the parts as a stress study's
    /// results are.
    @Test func aCantileverRingsTakesAShockIsShakenAndIsDropped() async throws {
        let beam = """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "aluminum")
        """
        func evaluate(_ study: String, held: Bool = true) async throws -> StructuralAnalysis {
            let text = beam + "\n" + study + (held ? " {\n  Wall = fixture(Beam, faces = [Beam.u_min])\n}\n" : "\n")
            let contents = try DocumentContents(script: text)
            let evaluation = await Evaluator().evaluate(contents)
            let analysis = try #require(evaluation.structural)
            #expect(analysis.problem == nil, "\(analysis.problem ?? "")")
            return analysis
        }
        // Euler–Bernoulli: (1.875)²/(2πL²) √(EI/ρA), with the box's own
        // aluminum.
        let material = PartMaterial.aluminum
        let e = material.properties.youngsModulus * 1e9, rho = material.properties.density
        let first = 1.8751 * 1.8751 / (2 * .pi * 0.01) * (e / rho * 1e-4 / 12).squareRoot()

        let modes = try await evaluate("Ringing = modes(resolution = 40, modeCount = 4)")
        let found = try #require(modes.dynamics)
        #expect(found.modes.count == 4)
        #expect(abs(found.modes[0].frequency - first) < 0.05 * first, "\(found.modes[0].frequency) for \(first)")
        #expect(abs(found.modes[1].frequency - found.modes[0].frequency) < 0.01 * first)
        // Shown as a stress study's results are: the shape, at most one.
        #expect(modes.maxDisplacement == 1 && modes.isShown)
        // Bending, it is most stressed at its root.
        #expect((modes.maxStress ?? 0) > 0 && (modes.maxStressAt?.x ?? 100) < 10, "\(String(describing: modes.maxStressAt))")
        let tip = try #require(modes.point(at: SIMD3(100, 5, 5)))
        #expect(simd_length(tip.displacement) > 0.9, "\(tip.displacement)")
        let mesh = DimensionalMesh(vertices: [DimensionalVertex(position: SIMD3(100, 5, 5), normal: SIMD3(1, 0, 0))], indices: [])
        var study = Feature.StructuralStudy(.modes)
        study.resolution = 40
        let motion = try #require(modes.motion(of: mesh, study: study))
        #expect(motion.swings && motion.shapes.count == 1 && simd_length(motion.shapes[0][0]) > 0)

        // Of aluminum, with the 2 % of critical damping added that a study
        // adds unless told otherwise, each mode rings with
        // 1/(η + η_heat + 0.04); with none added, 1/(η + η_heat).
        let mass = rho * 1e-5
        #expect(abs(found.mass - mass) < 1e-3 * mass, "\(found.mass) for \(mass)")
        let damped = found
        let q = 1 / (material.lossFactor + (damped.modes[0].thermoelastic ?? 0) + 0.04)
        for mode in damped.modes {
            let q = 1 / (material.lossFactor + (mode.thermoelastic ?? 0) + 0.04)
            #expect(abs((mode.quality ?? 0) - q) < 1e-6 * q, "\(mode.quality ?? 0) for \(q)")
        }
        let bare = try #require(try await evaluate("Ringing = modes(resolution = 40, modeCount = 4, damping = 0)").dynamics)
        for mode in bare.modes { #expect(abs((mode.quality ?? 0) * (material.lossFactor + (mode.thermoelastic ?? 0)) - 1) < 1e-9, "\(mode.quality ?? 0)") }
        // The heat flowing across it as it bends loses about what Zener
        // says of a beam 10 mm deep, Δ (6/ξ² − 6/ξ³) when ξ = h√(ω/2χ) is
        // large, and some more: at the root the fixture keeps it from
        // narrowing as it stretches, so that its squeezed side warms up to
        // (1 + ν)/(1 − ν) times as much, where it bends most. (A bar
        // nothing holds loses what Zener says: the kernel's tests.)
        let p = material.properties
        let delta = e * p.thermalExpansion * p.thermalExpansion * 1e-12 * 293.15 / (rho * p.specificHeat)
        let xi = 0.01 * (2 * .pi * found.modes[0].frequency * rho * p.specificHeat / (2 * p.thermalConductivity)).squareRoot()
        let zener = delta * (6 / (xi * xi) - 6 / (xi * xi * xi))
        let heat = found.modes[0].thermoelastic ?? 0
        #expect(heat > 0.9 * zener && heat < 1.5 * zener, "\(heat) for \(zener)")
        // What the base feels: slow, the beam's mass; at the first bending,
        // the pair's effective mass along z times its Q.
        #expect(abs(damped.apparentMass(at: 1, along: 2) - mass) < 1e-3 * mass)
        let pair = damped.modes[0].effectiveMass.z + damped.modes[1].effectiveMass.z
        let peak = damped.apparentMass(at: damped.modes[0].frequency, along: 2)
        #expect(abs(peak - pair * q) < 0.05 * pair * q, "\(peak) for \(pair * q)")
        let spectrum = damped.spectrum
        #expect(spectrum.count > 300 && zip(spectrum, spectrum.dropFirst()).allSatisfy { $0.hz < $1.hz })
        #expect(spectrum.contains { $0.hz == damped.modes[0].frequency })

        let shock = try await evaluate("Knock = shock(resolution = 40, modeCount = 4, peak = 100, duration = 50, show = peak)")
        // A shock far longer than the beam rings for moves it as the same
        // acceleration held steady does: wL⁴/8EI under 100 g.
        let w = rho * 1e-4 * 100 * 9.80665, i = 1e-8 / 12
        let steady = w * 1e-4 / (8 * e * i) * 1000
        let knocked = try #require(shock.maxDisplacement)
        #expect(knocked > 0.9 * steady && knocked < 1.25 * steady, "\(knocked) for \(steady)")
        #expect((shock.dynamics?.frames.count ?? 0) > 100 && shock.dynamics?.peak != nil)
        #expect(shock.quantity == .peak && (shock.maxStress ?? 0) > 0)
        #expect((shock.dynamics?.maxAcceleration ?? 0) > 50, "\(shock.dynamics?.maxAcceleration ?? 0)")

        let shaken = try await evaluate("Shake = vibration(resolution = 40, modeCount = 4)")
        let vibration = try #require(shaken.dynamics)
        #expect(abs(vibration.inputRMS - 6.06) < 0.1, "\(vibration.inputRMS)")
        #expect((vibration.maxAcceleration ?? 0) > vibration.inputRMS && vibration.response.count > 10)
        // Each mode is damped by its aluminum and the 2 % added, as a modes
        // study's is.
        let lost = { (mode: StructuralAnalysis.Dynamics.Mode) in PartMaterial.aluminum.lossFactor + (mode.thermoelastic ?? 0) + 0.04 }
        #expect(!vibration.modes.isEmpty && vibration.modes.allSatisfy { abs(($0.quality ?? 0) * lost($0) - 1) < 1e-6 && ($0.thermoelastic ?? 0) > 0 })
        #expect(shock.dynamics?.modes.allSatisfy { abs(($0.quality ?? 0) * lost($0) - 1) < 1e-6 } == true)
        let near = try #require(shaken.point(at: SIMD3(1, 5, 10)))
        #expect((near.envelope ?? 0) > 0 && shaken.exaggeration == nil)

        let dropped = try await evaluate("Fall = drop(resolution = 40, height = 1000, down = [-1, 0, 0])", held: false)
        let fall = try #require(dropped.dynamics)
        let contact = try #require(fall.contact)
        // On the floor for the time a wave takes up the bar and back.
        let c = (e / rho).squareRoot()
        #expect(abs((contact.upperBound - contact.lowerBound) - 0.2 / c) < 0.3 * 0.2 / c, "\(contact)")
        #expect(fall.rebound > 0.7 * fall.speed && (dropped.maxStress ?? 0) > 20)
    }

    /// The materials say how they thin and where they yield.
    /// Every plastic is its Young's modulus strained once a second at
    /// 23 °C, stiffer strained faster as its loss says it must be
    /// (Kramers–Kronig: d ln E′/d ln f ≈ 2η/π), and softer warmer. PMMA
    /// loses most at its glass transition; PTFE loses much at room
    /// temperature, between its crystals' transitions at 19 and 30 °C.
    @Test func plasticsStiffenWithFrequencyAsTheirLossSaysAndSoftenWarm() {
        for material in PartMaterial.allCases where material.group == "Plastics" {
            let model = try! #require(material.viscoelasticity)
            let calibrated = model.response(hz: 1, celsius: 23)
            #expect(abs(calibrated.storage - 1) < 1e-12, "\(material)")
            let slow = model.response(hz: 1, celsius: 20), fast = model.response(hz: 10_000, celsius: 20)
            #expect(fast.storage > model.response(hz: 100, celsius: 20).storage && model.response(hz: 100, celsius: 20).storage > slow.storage)
            let (below, above) = (model.response(hz: 80, celsius: 20), model.response(hz: 125, celsius: 20))
            let slope = Foundation.log(above.storage / below.storage) / Foundation.log(125.0 / 80)
            let kramers = 2 / Double.pi * model.response(hz: 100, celsius: 20).loss
            #expect(abs(slope / kramers - 1) < 0.1, "\(material): \(slope) for \(kramers)")
            #expect(model.response(hz: 1, celsius: 80).storage < slow.storage && slow.storage < model.response(hz: 1, celsius: 0).storage)
            #expect(material.lossFactor == model.response(hz: 1000, celsius: 20).loss)
            #expect(material.response(hz: 500, celsius: 40) == model.response(hz: 500, celsius: 40))
        }
        let pmma = PartMaterial.pmma.viscoelasticity!
        let hottest = stride(from: 80.0, through: 160, by: 0.5).max { pmma.response(hz: 1, celsius: $0).loss < pmma.response(hz: 1, celsius: $1).loss }!
        #expect(hottest > 110 && hottest < 135 && pmma.response(hz: 1, celsius: hottest).loss > 0.5, "\(hottest)")
        #expect(PartMaterial.ptfe.response(hz: 1000, celsius: 23).loss > 0.03)
        // What barely changes is as it is at every frequency.
        #expect(PartMaterial.aluminum.response(hz: 5000, celsius: 80) == (1, PartMaterial.aluminum.lossFactor))
    }

    /// A Delrin cantilever rings where Delrin's stiffness at its frequency
    /// and its frequency agree, losing what Delrin loses there; warmer, it
    /// rings lower and duller. What the base feels is still its mass when
    /// slow.
    @Test func aDelrinCantileverRingsAsStiffAsDelrinIsAtItsFrequency() async throws {
        func evaluate(_ study: String) async throws -> StructuralAnalysis {
            let text = "Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = \"delrin\")\n" + study
                + " {\n  Wall = fixture(Beam, faces = [Beam.u_min])\n}\n"
            let evaluation = await Evaluator().evaluate(try DocumentContents(script: text))
            let analysis = try #require(evaluation.structural)
            #expect(analysis.problem == nil, "\(analysis.problem ?? "")")
            return analysis
        }
        let delrin = PartMaterial.delrin
        let room = try #require(try await evaluate("Ringing = modes(resolution = 40, modeCount = 2)").dynamics)
        let warm = try #require(try await evaluate("Ringing = modes(resolution = 40, modeCount = 2, temperature = 80)").dynamics)
        for (mode, hot) in zip(room.modes, warm.modes) {
            let solved = try #require(mode.solved)
            let (storage, loss) = delrin.response(hz: mode.frequency, celsius: 20)
            #expect(abs(mode.frequency - solved * storage.squareRoot()) < 1e-5 * mode.frequency, "\(mode.frequency) from \(solved)")
            // Strained at its 245 Hz rather than once a second, Delrin is
            // 5 % stiffer. The kernel reads its loss from a table ten
            // points to a decade.
            #expect(mode.frequency > 1.02 * solved)
            #expect(abs((mode.loss ?? 0) - loss) < 1e-3 * loss, "\(mode.loss ?? 0) for \(loss)")
            let q = 1 / (loss + (mode.thermoelastic ?? 0) + 0.04)
            #expect(abs((mode.quality ?? 0) - q) < 1e-3 * q)
            // At 80 °C, near its crystals' transition, it is softer and
            // loses four times as much, though far less softer than strained
            // slowly: 0.97 of its modulus at 235 Hz, 0.72 at 1 Hz.
            #expect(hot.frequency < 0.97 * mode.frequency && (hot.loss ?? 0) > 3 * loss, "\(hot.frequency) for \(mode.frequency)")
        }
        #expect(abs(room.apparentMass(at: 0.01, along: 2) - room.mass) < 1e-3 * room.mass)
        let peak = room.apparentMass(at: room.modes[0].frequency, along: 2)
        #expect(peak > 10 * room.mass, "\(peak)")
    }

    @Test func everyMaterialHasAPoissonsRatioAndAStrength() {
        for material in PartMaterial.allCases {
            #expect(material.poissonsRatio > 0 && material.poissonsRatio < 0.5, "\(material)")
            #expect(material.yieldStrength > 0, "\(material)")
        }
        #expect(PartMaterial.aluminum.yieldStrength == 276)
    }

    /// How parts touch, what warms them and from what temperature, and a
    /// contact of two parts' own, are read back as written, and only what
    /// differs from bonded, cold and the heat study's ambient is written.
    @Test func contactsAndWarmthAreReadBackAsWritten() throws {
        let text = """
        Window = box(length = 20, width = 20, height = 2, position = [10, 10, 1], material = "glass")
        Holder = box(length = 20, width = 20, height = 5, position = [10, 10, -2.5], material = "aluminum")
        Heat = thermal(medium = "air", ambient = 25, boundary = fixed, margin = 20mm, resolution = 32) {
          Warm = heat(Holder, temperature = 80)
        }
        Study = stress(resolution = 48, contact = frictionless, temperatures = Heat, stressFreeAt = 20) {
          Seat = fixture(Holder, faces = [Holder.start])
          Glued = contact(Window, Holder, kind = noTension)
          Plain = contact(Holder, Window)
        }
        """
        let contents = try DocumentContents(script: text)
        let study = try #require(contents.features.first { $0.name == "Study" })
        let heat = try #require(contents.features.first { $0.name == "Heat" })
        guard case let .structural(.study(settings)) = study.kind else { throw CancellationError() }
        #expect(settings.contact == .frictionless && settings.heat == heat.id && settings.stressFreeAt == 20)
        let glued = try #require(contents.features.first { $0.name == "Glued" })
        guard case let .structural(.contact(contact)) = glued.kind else { throw CancellationError() }
        #expect(contact.parts == [contents.features[0].id, contents.features[1].id] && contact.kind == .noTension)
        #expect(glued.inStudy == study.id)
        #expect(contents.conditions(of: study.id).count == 3)

        let saved = contents.script
        #expect(saved.contains("Study = stress(resolution = 48, contact = frictionless, temperatures = Heat, stressFreeAt = 20"), "\(saved)")
        #expect(saved.contains("  Glued = contact(Window, Holder, kind = noTension)\n"))
        #expect(saved.contains("  Plain = contact(Holder, Window)\n"))
        let back = try DocumentContents(script: saved)
        #expect(back.script == saved)

        // Bonded, cold, and from the heat study's ambient: none of it said.
        let plain = try DocumentContents(script: "B = box(length = 10, width = 10, height = 10, position = [5, 5, 5])\nS = stress(resolution = 32)\n")
        #expect(plain.script.contains("S = stress(resolution = 32)\n"))
        #expect(throws: (any Error).self) {
            try DocumentContents(script: "B = box(length = 10, width = 10, height = 10, position = [5, 5, 5])\nS = stress(contact = glued)\n")
        }
        #expect(throws: (any Error).self) {
            try DocumentContents(script: "B = box(length = 10, width = 10, height = 10, position = [5, 5, 5])\nS = stress() {\n  C = contact(B)\n}\n")
        }
    }

    /// A glass beam held at one end and pushed at the other is judged by
    /// the most it is pulled, its largest principal stress, against glass's
    /// strength, and that is 6P(L − x)/(b t²) along its top.
    @Test func glassIsJudgedByItsLargestPrincipalStress() async throws {
        let text = """
        Plate = box(length = 60, width = 20, height = 4, position = [30, 10, 2], material = "glass")
        Study = stress(resolution = 120) {
          Wall = fixture(Plate, faces = [Plate.u_min])
          Push = load(Plate, faces = [Plate.u_max], force = [0, 0, -20])
        }
        """
        let analysis = try #require(await Evaluator().evaluate(try DocumentContents(script: text)).structural)
        #expect(analysis.problem == nil, "\(analysis.problem ?? "")")
        let body = try #require(analysis.bodies.first)
        #expect(body.isBrittle && body.yieldStrength == 40)
        let pulled = try #require(body.maxPrincipal)
        #expect(abs((body.minSafety ?? 0) - 40 / pulled) < 1e-6 * 40 / pulled)
        for x in [15.0, 30.0, 45.0] {
            let top = try #require(analysis.point(at: SIMD3(x, 10, 4)))
            let want = 6 * 20 * (60 - x) / (20 * 16)
            #expect(abs(top.principal.0 - want) < 0.05 * want, "σ₁ \(top.principal.0) for \(want) at \(x)")
            // Its factor of safety there is its strength over that.
            let safety = StructuralAnalysis.value(.safety, of: top, strength: body.strength)
            #expect(abs(safety - 40 / top.principal.0) < 1e-9 * safety)
        }
        // Along its bottom it is squeezed as hard, which glass bears.
        let bottom = try #require(analysis.point(at: SIMD3(30, 10, 0)))
        #expect(bottom.vonMises > 5 && StructuralAnalysis.value(.safety, of: bottom, strength: body.strength) > 100)
    }

    /// A bimetal strip, steel under aluminum, each a millimeter thick,
    /// warmed from 25 °C to 125 °C by a heat study that holds both there,
    /// curls toward the steel as Timoshenko says.
    @Test func aBimetalStripWarmedByAHeatStudyCurls() async throws {
        let text = """
        Steel = box(length = 60, width = 2, height = 1, position = [30, 1, 0.5], material = "steel")
        Brass = box(length = 60, width = 2, height = 1, position = [30, 1, 1.5], material = "aluminum")
        Heat = thermal(medium = "air", ambient = 25, boundary = fixed, margin = 5mm, resolution = 64) {
          Low = heat(Steel, temperature = 125)
          High = heat(Brass, temperature = 125)
        }
        Study = stress(resolution = 240, temperatures = Heat) {
          Wall = fixture(Steel, faces = [Steel.u_min])
          Wall2 = fixture(Brass, faces = [Brass.u_min])
        }
        """
        let contents = try DocumentContents(script: text)
        let analysis = try #require(await Evaluator().evaluate(contents).structural)
        #expect(analysis.problem == nil, "\(analysis.problem ?? "")")
        #expect(analysis.notes.isEmpty, "\(analysis.notes)")
        func rise(_ x: Double) throws -> Double { try #require(analysis.point(at: SIMD3(x, 1, 1))).displacement.z }
        let found = (try rise(60) - 2 * (try rise(40)) + (try rise(20))) / 400 * 1000 // 1/m
        let (e1, e2) = (PartMaterial.steel.properties.youngsModulus, PartMaterial.aluminum.properties.youngsModulus)
        let (a1, a2) = (PartMaterial.steel.properties.thermalExpansion * 1e-6, PartMaterial.aluminum.properties.thermalExpansion * 1e-6)
        let n = e1 / e2
        let kappa = 6 * (a2 - a1) * 100 * 4 / (0.002 * (3 * 4 + (1 + n) * (1 + 1 / n)))
        #expect(found < 0 && abs(-found - kappa) < 0.05 * kappa, "κ \(found) for \(kappa)")
    }

    /// Two blocks, aluminum under PEEK, on planes of symmetry. Pressed
    /// together and frictionless, the PEEK spreads by its own Poisson's
    /// ratio where bonded it is held back; pulled, it comes away, and the
    /// study says so.
    @Test func blocksThatOnlyTouchBearAndComeApart() async throws {
        func study(_ contact: String, _ force: Double) -> String {
            """
            Lower = box(length = 10, width = 10, height = 10, position = [5, 5, 5], material = "aluminum")
            Upper = box(length = 10, width = 10, height = 10, position = [5, 5, 15], material = "PEEK")
            Study = stress(resolution = 20\(contact)) {
              Floor = fixture(Lower, faces = [Lower.start], kind = roller)
              A = fixture(Lower, faces = [Lower.u_min], kind = roller)
              B = fixture(Lower, faces = [Lower.v_min], kind = roller)
              C = fixture(Upper, faces = [Upper.u_min], kind = roller)
              D = fixture(Upper, faces = [Upper.v_min], kind = roller)
              Press = load(Upper, faces = [Upper.end], force = [0, 0, \(force)])
            }
            """
        }
        let free = try #require(await Evaluator().evaluate(try DocumentContents(script: study(", contact = frictionless", -100))).structural)
        #expect(free.problem == nil, "\(free.problem ?? "")")
        let bonded = try #require(await Evaluator().evaluate(try DocumentContents(script: study("", -100))).structural)
        let peek = PartMaterial(.peek)
        let want = peek.poissonsRatio * 1 * 10 / (peek.properties.youngsModulus * 1e3)
        let spread = try #require(free.point(at: SIMD3(10, 5, 11))).displacement.x
        let held = try #require(bonded.point(at: SIMD3(10, 5, 11))).displacement.x
        #expect(abs(spread - want) < 0.03 * want, "\(spread) for \(want)")
        #expect(held < 0.9 * want)

        let pulled = try #require(await Evaluator().evaluate(try DocumentContents(script: study(", contact = noTension", 100))).structural)
        #expect(pulled.problem?.contains("Upper comes away") == true, "\(pulled.problem ?? "")")
        // A contact of the pair's own bonds them again.
        let glued = study(", contact = noTension", 100).replacingOccurrences(
            of: "  Press =", with: "  Glue = contact(Lower, Upper, kind = bonded)\n  Press ="
        )
        let stuck = try #require(await Evaluator().evaluate(try DocumentContents(script: glued)).structural)
        #expect(stuck.problem == nil, "\(stuck.problem ?? "")")
    }

    /// Solved apart from the build, a stress study warmed by a heat study
    /// waits for the heat study's temperatures: only the heat study is
    /// wanted first, and once its answer is taken, the stress study is,
    /// keyed by those temperatures.
    @Test func aWarmedStudyWaitsForItsTemperatures() async throws {
        let text = """
        Bar = box(length = 40, width = 8, height = 8, position = [20, 4, 4], material = "steel")
        Heat = thermal(medium = "air", ambient = 20, boundary = fixed, margin = 5mm, resolution = 32) {
          Warm = heat(Bar, temperature = 120)
        }
        Study = stress(resolution = 40, temperatures = Heat) {
          Ends = fixture(Bar, faces = [Bar.u_min, Bar.u_max], kind = roller)
          Side = fixture(Bar, faces = [Bar.v_min], kind = roller)
          Floor = fixture(Bar, faces = [Bar.start], kind = roller)
        }
        """
        let contents = try DocumentContents(script: text)
        let evaluator = Evaluator()
        let first = await evaluator.evaluate(contents, solving: .apart)
        #expect(first.studyWork.map(\.kind) == [.heat], "\(first.studyWork.map(\.kind))")
        #expect(first.structural?.isSolved == false && first.structural?.notes.first?.contains("Heat") == true)
        let heat = try #require(first.studyWork.first?.solve(solvesAnew: true, handle: StudyHandle(urgency: .utility)))
        await evaluator.take(heat)
        let second = await evaluator.evaluate(contents, solving: .apart)
        let work = try #require(second.studyWork.first)
        #expect(second.studyWork.count == 1 && work.kind == .stress)
        let answer = try #require(work.solve(solvesAnew: true, handle: StudyHandle(urgency: .utility)))
        await evaluator.take(answer)
        let solved = try #require(await evaluator.evaluate(contents, solving: .apart).structural)
        #expect(solved.isSolved && solved.problem == nil, "\(solved.problem ?? "")")
        // Held at both ends and warmed 100 K, steel is squeezed by E α ΔT.
        let steel = PartMaterial.steel.properties
        let want = -steel.youngsModulus * 1e3 * steel.thermalExpansion * 1e-6 * 100
        let middle = try #require(solved.point(at: SIMD3(20, 4, 4)))
        #expect(abs(middle.stress[0] - want) < 0.02 * abs(want), "σxx \(middle.stress[0]) for \(want)")
        // The same solved in the build.
        let itself = try #require(await Evaluator().evaluate(contents).structural)
        #expect(itself.maxStress == solved.maxStress)
    }

    /// Principal stresses of a stress whose axes are not x, y and z.
    @Test func principalStressesAreTheEigenvalues() {
        // 10 along (1, 1, 0)/√2, −4 along (1, −1, 0)/√2, 3 along z.
        let point = StructuralAnalysis.Point(displacement: .zero, stress: [3, 3, 3, 0, 0, 7])
        let (a, b, c) = point.principal
        #expect(abs(a - 10) < 1e-9 && abs(b - 3) < 1e-9 && abs(c + 4) < 1e-9)
        let uniaxial = StructuralAnalysis.Point(displacement: .zero, stress: [10, 0, 0, 0, 0, 0])
        #expect(abs(uniaxial.vonMises - 10) < 1e-12)
    }

    /// A steel cantilever 100 × 10 × 10 mm fixed at one end, 100 N down at
    /// the other: the tip moves PL³/3EI and a bit for shear, and the top is
    /// stressed Mc/I along it.
    @Test func aCantileverBendsAsBeamTheorySays() async throws {
        let text = """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "steel")
        Study = stress(resolution = 80) {
          Wall = fixture(Beam, faces = [Beam.u_min])
          Tip = load(Beam, faces = [Beam.u_max], force = [0, 0, -100])
        }
        """
        let contents = try DocumentContents(script: text)
        let evaluation = await Evaluator().evaluate(contents)
        let analysis = try #require(evaluation.structural)
        #expect(analysis.problem == nil, "\(analysis.problem ?? "")")
        #expect(analysis.converged)
        #expect(analysis.notes.isEmpty, "\(analysis.notes)")
        // The fixture pushes back with the load.
        #expect(simd_length(analysis.applied + analysis.reaction) < 1e-3)
        #expect(abs(analysis.applied.z + 100) < 1e-6)

        let e = PartMaterial.steel.properties.youngsModulus * 1e3 // N/mm²
        let g = e / (2 * (1 + PartMaterial.steel.poissonsRatio))
        let i = 1e4 / 12
        let want = 100 * 1e6 / (3 * e * i) + 100 * 100 / (5.0 / 6 * g * 100)
        let tip = try #require(analysis.point(at: SIMD3(100, 5, 5)))
        #expect(abs(-tip.displacement.z - want) < 0.03 * want, "\(tip.displacement.z) for \(want)")
        for x in [30.0, 60.0] {
            let top = try #require(analysis.point(at: SIMD3(x, 5, 10)))
            let bending = 100 * (100 - x) * 5 / i
            #expect(abs(top.stress[0] - bending) < 0.04 * bending, "σxx \(top.stress[0]) for \(bending) at \(x)")
        }
        // Steel yields at 370 MPa; the largest stress is at the wall.
        let safety = try #require(analysis.minSafety)
        #expect(abs(safety - 370 / (analysis.maxStress ?? 1)) < 1e-6)
        #expect(analysis.exaggeration != nil)
        // Drawn moved and colored: the beam's mesh is bent down at the tip.
        let part = try #require(evaluation.model.parts.first { evaluation.featureIDs[$0.id] == contents.features[0].id })
        #expect(part.warmth.count == part.mesh.vertices.count)
        let lowest = part.mesh.vertices.map(\.position.z).min() ?? 0
        #expect(lowest < -1, "\(lowest)")
        // A load and a fixture drawn, and the beam as it was before it
        // moved, which is looked at and never picked; the largest is ringed
        // on the beam, with no marker of its own.
        #expect(evaluation.model.parts.filter(\.isStudyGlyph).count == 3)
        let ghost = try #require(evaluation.model.parts.first { $0.isUnpicked })
        #expect((ghost.mesh.vertices.map(\.position.z).min() ?? -9) > -0.01 && ghost.object.shownOpacity < 0.5)
        #expect(!evaluation.model.parts.contains { $0.object.name.hasSuffix(".min") })
    }

    /// What of a part is at the worst end of what it is colored by, solid
    /// inside it: bounded by the surface where that share of it begins and
    /// by its own faces beyond. The part is see-through for it, and how
    /// much is picked out, a tenth unless it is set, is written with the
    /// study; with the solid off, that much is ringed.
    @Test func whatIsPickedOutIsSolidInsideAPart() async throws {
        let text = """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "steel")
        Study = stress(resolution = 60, show = displacement, ghost = false, isosurface = true) {
          Wall = fixture(Beam, faces = [Beam.u_min])
          Tip = load(Beam, faces = [Beam.u_max], force = [0, 0, -100])
        }
        """
        var contents = try DocumentContents(script: text)
        #expect(contents.script.contains("ghost = false, isosurface = true) {"), "\(contents.script)")
        let evaluator = Evaluator()
        var evaluation = await evaluator.evaluate(contents)
        var analysis = try #require(evaluation.structural)
        let range = try #require(analysis.range)
        // A tenth of the beam's nodes are beyond where it begins.
        let shade = try #require(analysis.highestShade)
        let from = try #require(analysis.highestFrom)
        #expect(analysis.highestShare == 0.1 && abs(analysis.share(beyondShade: shade) - 0.1) < 0.005)
        #expect(analysis.showsVolume && !analysis.ringsHighest && analysis.picksHighest)
        // One solid, at the tip, which moves most; the beam see-through,
        // and no ghost of it.
        func volume(of mesh: DimensionalMesh) -> Double {
            stride(from: 0, to: mesh.indices.count - 2, by: 3).reduce(0) { sum, start in
                let p = (0..<3).map { SIMD3<Double>(mesh.vertices[Int(mesh.indices[start + $0])].position) }
                return sum + simd_dot(p[0], simd_cross(p[1], p[2])) / 6
            }
        }
        var solids = evaluation.model.parts.filter { $0.object.name.hasSuffix(".volume") }
        #expect(solids.count == 1)
        let solid = try #require(solids.first)
        #expect(solid.isUnpicked && solid.isStudyGlyph && solid.object.shownOpacity == 1 && solid.warmth.count == solid.mesh.vertices.count)
        #expect(solid.warmth.allSatisfy { $0 >= shade - 1e-4 })
        #expect(solid.mesh.vertices.allSatisfy { $0.position.x > 75 }, "\(solid.mesh.vertices.map(\.position.x).min() ?? 0)")
        let tenth = volume(of: solid.mesh)
        #expect(tenth > 500 && tenth < 2000, "\(tenth) of 10000 mm³")
        let beamID = contents.features[0].id
        let beam = try #require(evaluation.model.parts.first { evaluation.featureIDs[$0.id] == beamID && !$0.isStudyGlyph })
        #expect(beam.object.shownOpacity < 0.5 && beam.warmth.isEmpty && beam.highest.isEmpty)
        #expect(!evaluation.model.parts.contains { $0.object.name.contains(".ghost.") })
        // On the surface inside, the beam has moved by where it begins.
        let surface = analysis.isosurface(at: from)
        #expect(surface.triangleCount > 20)
        for vertex in surface.vertices {
            let found = try #require(analysis.point(at: SIMD3<Double>(vertex.position)))
            #expect(abs(simd_length(found.displacement) - from) < 0.02 * (range.upperBound - range.lowerBound), "\(found.displacement) for \(from)")
        }
        // A quarter of it, written as it differs from a tenth, is more.
        guard case var .structural(.study(study)) = contents.features[1].kind else { Issue.record("no study"); return }
        study.highest = 0.25
        contents.features[1].kind = .structural(.study(study))
        #expect(contents.script.contains("ghost = false, isosurface = true, highest = 0.25) {"), "\(contents.script)")
        let back = try DocumentContents(script: contents.script)
        #expect(back.script == contents.script)
        evaluation = await evaluator.evaluate(contents)
        analysis = try #require(evaluation.structural)
        solids = evaluation.model.parts.filter { $0.object.name.hasSuffix(".volume") }
        #expect(analysis.highestShare == 0.25 && solids.count == 1)
        #expect((solids.first.map { volume(of: $0.mesh) } ?? 0) > tenth * 1.8)
        // Isosurfaces as they were once written are not read: the level
        // one said would be dropped.
        for old in ["isosurfaces = true", "level = 0.3"] {
            #expect(throws: ScriptError.self) {
                try DocumentContents(script: text.replacingOccurrences(of: "isosurface = true", with: old))
            }
        }
        // Off, and colored by the stress, the beam is colored and alone,
        // with a quarter of it ringed.
        study.isosurface = false
        study.quantity = .vonMises
        contents.features[1].kind = .structural(.study(study))
        evaluation = await evaluator.evaluate(contents)
        analysis = try #require(evaluation.structural)
        #expect(!evaluation.model.parts.contains { $0.isUnpicked })
        let colored = try #require(evaluation.model.parts.first { !$0.isStudyGlyph && !$0.warmth.isEmpty })
        #expect(analysis.ringsHighest && colored.highest.count == colored.mesh.vertices.count)
        #expect(colored.highest.contains { $0 >= 1 } && colored.highest.contains { $0 < 1 })
    }

    /// A part nothing holds is said by name, and nothing is solved.
    @Test func aPartNothingHoldsIsNamed() async throws {
        let text = """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "steel")
        Loose = box(length = 10, width = 10, height = 10, position = [205, 5, 5])
        Study = stress(resolution = 32) {
          Wall = fixture(Beam, faces = [Beam.u_min])
          Tip = load(Beam, faces = [Beam.u_max], force = [0, 0, -100])
        }
        """
        let analysis = try #require(await Evaluator().evaluate(try DocumentContents(script: text)).structural)
        #expect(analysis.problem?.contains("Loose is not held") == true, "\(analysis.problem ?? "")")
    }

    /// Two parts that touch are bonded where they touch: a beam in two
    /// pieces bends as one.
    @Test func touchingPartsAreBonded() async throws {
        let text = """
        Root = box(length = 50, width = 10, height = 10, position = [25, 5, 5], material = "aluminum")
        Tip = box(length = 50, width = 10, height = 10, position = [75, 5, 5], material = "aluminum")
        Study = stress(resolution = 80) {
          Wall = fixture(Root, faces = [Root.u_min])
          Force = load(Tip, faces = [Tip.u_max], force = [0, 0, -50])
        }
        """
        let analysis = try #require(await Evaluator().evaluate(try DocumentContents(script: text)).structural)
        #expect(analysis.problem == nil, "\(analysis.problem ?? "")")
        #expect(analysis.bodies.allSatisfy { $0.isHeld })
        let e = PartMaterial.aluminum.properties.youngsModulus * 1e3
        let want = 50 * 1e6 / (3 * e * 1e4 / 12)
        let tip = try #require(analysis.point(at: SIMD3(100, 5, 5)))
        #expect(abs(-tip.displacement.z - want) < 0.05 * want, "\(tip.displacement.z) for \(want)")
    }

    /// The bracket of `docs/design/stress.md`: bolted through two
    /// holes, 200 N on the top of its arm. The arm is a cantilever, so its
    /// bending stress is M c / I wherever it is away from its root.
    @Test func theBracketExampleMatchesItsHandCalculation() async throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/Bracket-Stress.dimensional")
        let contents = try DocumentContents.open(url).contents
        let analysis = try #require(await Evaluator().evaluate(contents).structural)
        #expect(analysis.problem == nil, "\(analysis.problem ?? "")")
        #expect(analysis.notes.isEmpty, "\(analysis.notes)")
        #expect(abs(analysis.applied.x + 200) < 1e-6)
        #expect(simd_length(analysis.applied + analysis.reaction) < 1e-3)
        let i = 20 * 1728.0 / 12
        for z in [26.0, 46.0] {
            // The +x face of the arm is in tension as its top is pushed to −x.
            let point = try #require(analysis.point(at: SIMD3(36, 25, z)))
            let want = 200 * (86 - z) * 6 / i
            #expect(abs(point.stress[2] - want) < 0.06 * want, "σzz \(point.stress[2]) for \(want) at z = \(z)")
        }
        let safety = try #require(analysis.minSafety)
        #expect(safety > 1)
    }

    /// A flat face in two triangles, cut until no side is longer than
    /// asked: the same area on the same face, nothing opened between the
    /// triangles, and the edges cut to match.
    @Test func aMeshIsCutFineWithoutGapsOrLostFaces() {
        let corners: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(10, 0, 0), SIMD3(10, 10, 0), SIMD3(0, 10, 0)]
        let mesh = DimensionalMesh(
            vertices: corners.map { DimensionalVertex(position: $0, normal: SIMD3(0, 0, 1), faceID: 7) },
            indices: [0, 1, 2, 0, 2, 3], edgeIndices: [0, 1, 1, 2, 2, 3, 3, 0], edgeIDs: [1, 2, 3, 4]
        )
        let fine = mesh.refined(toEdge: 1.5)
        #expect(fine.triangleCount > 60)
        var area: Float = 0
        var uses = [[UInt32]: Int]()
        for start in stride(from: 0, to: fine.indices.count, by: 3) {
            let ids = (0..<3).map { fine.indices[start + $0] }
            let p = ids.map { fine.vertices[Int($0)].position }
            let normal = simd_cross(p[1] - p[0], p[2] - p[0])
            // Each the way round the face was, and none longer than asked.
            #expect(normal.z > 0)
            area += simd_length(normal) / 2
            for side in 0..<3 {
                #expect(simd_distance(p[side], p[(side + 1) % 3]) <= 1.5 + 1e-4)
                uses[[ids[side], ids[(side + 1) % 3]].sorted(), default: 0] += 1
            }
        }
        #expect(abs(area - 100) < 1e-2, "\(area)")
        #expect(fine.vertices.allSatisfy { $0.faceID == 7 && $0.normal == SIMD3(0, 0, 1) })
        // A side is between two triangles, or on the rim, which is as long
        // as it was: nothing is left hanging part-way along a neighbor.
        #expect(uses.values.allSatisfy { $0 == 1 || $0 == 2 })
        let rim = uses.filter { $0.value == 1 }.keys.reduce(Float(0)) {
            $0 + simd_distance(fine.vertices[Int($1[0])].position, fine.vertices[Int($1[1])].position)
        }
        #expect(abs(rim - 40) < 1e-2, "\(rim)")
        // The edges: as long in all, in pieces no longer, each still its edge.
        #expect(fine.edgeIDs.count == fine.edgeCount)
        var lengths = [UInt32: Float]()
        for segment in 0..<fine.edgeCount {
            let a = fine.vertices[Int(fine.edgeIndices[2 * segment])].position
            let b = fine.vertices[Int(fine.edgeIndices[2 * segment + 1])].position
            #expect(simd_distance(a, b) <= 1.5 + 1e-4)
            lengths[fine.edgeIDs[segment], default: 0] += simd_distance(a, b)
        }
        #expect(lengths.count == 4 && lengths.values.allSatisfy { abs($0 - 10) < 1e-3 }, "\(lengths)")
        // Fine already, it is left as it is.
        #expect(fine.refined(toEdge: 1.5).triangleCount == fine.triangleCount)
        #expect(mesh.refined(toEdge: 20).triangleCount == 2)
    }

    /// A steel cantilever with ten times the load it bears: past yield at
    /// the wall and not at the tip, which the parts say vertex by vertex —
    /// on the face a section cuts too — in triangles fine enough to say it.
    @Test func whereItIsPastYieldIsMarked() async throws {
        let text = """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "steel")
        Study = stress(resolution = 80) {
          Wall = fixture(Beam, faces = [Beam.u_min])
          Tip = load(Beam, faces = [Beam.u_max], force = [0, 0, -1000])
        }
        """
        let contents = try DocumentContents(script: text)
        let evaluator = Evaluator()
        let evaluation = await evaluator.evaluate(contents)
        let analysis = try #require(evaluation.structural)
        #expect(analysis.problem == nil, "\(analysis.problem ?? "")")
        #expect(analysis.marksYield)
        let part = try #require(evaluation.model.parts.first { evaluation.featureIDs[$0.id] == contents.features[0].id })
        #expect(part.yielding.count == part.mesh.vertices.count && part.warmth.count == part.mesh.vertices.count)
        // No side of a triangle longer than two cells, give or take what it
        // was moved by.
        let longest = Float(analysis.grid.spacing * 2) * 1.5
        for start in stride(from: 0, to: part.mesh.indices.count, by: 3) {
            let p = (0..<3).map { part.mesh.vertices[Int(part.mesh.indices[start + $0])].position }
            #expect((0..<3).allSatisfy { simd_distance(p[$0], p[($0 + 1) % 3]) <= longest })
        }
        // Mc/I on the top is 600 MPa at the wall and steel yields at 370:
        // past yield out to about 38 mm, and nowhere near it at 80.
        func yielding(near x: Float, on mesh: DimensionalPart) -> Float {
            let undrawn = zip(mesh.mesh.vertices, mesh.yielding).filter {
                abs(Float(analysis.undeformed(SIMD3<Double>($0.0.position)).x) - x) < 1.5 && $0.0.normal.z > 0.9
            }
            return undrawn.map(\.1).max() ?? -1
        }
        #expect(yielding(near: 15, on: part) > 1.2, "\(yielding(near: 15, on: part))")
        #expect(yielding(near: 30, on: part) > 1, "\(yielding(near: 30, on: part))")
        let far = yielding(near: 80, on: part)
        #expect(far > 0 && far < 0.5, "\(far)")

        // Cut along its length, the cut face is the study's too: colored,
        // moved with the beam, and past yield near its top and bottom at
        // the wall and not at its middle.
        let cut = await evaluator.evaluate(contents, section: SectionPlane(axis: .y, position: 5))
        let cap = try #require(cut.model.parts.first { $0.isSectionCap })
        #expect(cap.warmth.count == cap.mesh.vertices.count && cap.yielding.count == cap.mesh.vertices.count)
        #expect(cap.mesh.vertices.count > 500)
        #expect((cap.mesh.vertices.map(\.position.z).min() ?? 0) < -1)
        func onCap(x: Double, z: Double) -> Float {
            zip(cap.mesh.vertices, cap.yielding).min { a, b in
                func off(_ v: DimensionalVertex) -> Double {
                    let at = analysis.undeformed(SIMD3<Double>(v.position))
                    return hypot(at.x - x, at.z - z)
                }
                return off(a.0) < off(b.0)
            }?.1 ?? -1
        }
        #expect(onCap(x: 15, z: 9.5) > 1, "\(onCap(x: 15, z: 9.5))")
        #expect(onCap(x: 15, z: 5) < 0.5, "\(onCap(x: 15, z: 5))")

        // Not marked, the colors are as they were and nothing says yield;
        // and the document says so.
        var plain = contents
        if case var .structural(.study(study)) = plain.features[1].kind {
            study.marksYield = false
            plain.features[1].kind = .structural(.study(study))
        }
        #expect(plain.script.contains("Study = stress(resolution = 80, markYield = false) {\n"))
        #expect(!contents.script.contains("markYield"))
        let back = try DocumentContents(script: plain.script)
        if case let .structural(.study(study)) = back.features[1].kind { #expect(!study.marksYield) } else { Issue.record("no study") }
        let unmarked = await evaluator.evaluate(plain)
        #expect(unmarked.structural?.marksYield == false)
        let bare = try #require(unmarked.model.parts.first { unmarked.featureIDs[$0.id] == plain.features[0].id })
        #expect(bare.yielding.isEmpty && bare.warmth == part.warmth)
    }

    /// A factor of safety to keep: a part is marked where it is stressed
    /// past its yield over that, which is further along a cantilever than
    /// where it yields; and what is asked is in the document.
    @Test func aFactorOfSafetyToKeepMarksMoreThanYieldDoes() async throws {
        let text = """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "steel")
        Study = stress(resolution = 80) {
          Wall = fixture(Beam, faces = [Beam.u_min])
          Tip = load(Beam, faces = [Beam.u_max], force = [0, 0, -100])
        }
        """
        var contents = try DocumentContents(script: text)
        let evaluator = Evaluator()
        let first = await evaluator.evaluate(contents)
        let plain = try #require(first.structural)
        // Mc/I is 60 MPa at the wall, and steel yields at 370: nothing
        // yields, and nothing is marked, the corner at the wall aside.
        #expect(plain.safetyFactor == 1 && !plain.isOverstressed)
        let before = try #require(first.model.parts.first { first.featureIDs[$0.id] == contents.features[0].id })

        guard case var .structural(.study(study)) = contents.features[1].kind else {
            Issue.record("no study")
            return
        }
        study.safetyFactor = 10
        contents.features[1].kind = .structural(.study(study))
        #expect(contents.script.contains("Study = stress(resolution = 80, safetyFactor = 10) {\n"))
        if case let .structural(.study(back)) = try DocumentContents(script: contents.script).features[1].kind {
            #expect(back.safetyFactor == 10)
        } else {
            Issue.record("no study read back")
        }
        // Under one would call a part that yields safe: it is refused.
        #expect(throws: ScriptError(line: 2, "A safety factor is 1 or more.")) {
            try DocumentContents(script: text.replacingOccurrences(of: "resolution = 80", with: "resolution = 80, safetyFactor = 0.5"))
        }

        let second = await evaluator.evaluate(contents)
        let kept = try #require(second.structural)
        // The same solution, shown against what is asked.
        #expect(kept.safetyFactor == 10 && kept.maxStress == plain.maxStress && kept.minSafety == plain.minSafety)
        #expect(kept.isOverstressed && kept.isMarked)
        let after = try #require(second.model.parts.first { second.featureIDs[$0.id] == contents.features[0].id })
        #expect(after.yielding.count == before.yielding.count && after.warmth == before.warmth)
        // Each vertex ten times as much of what it may bear, up to the cap.
        #expect(zip(before.yielding, after.yielding).allSatisfy { abs(min($0 * 10, 4) - $1) < 1e-3 })
        // 37 MPa allowed: the top is over it out to about 38 mm from the
        // wall, and under it at 80.
        func most(near x: Float) -> Float {
            zip(after.mesh.vertices, after.yielding).filter {
                abs(Float(kept.undeformed(SIMD3<Double>($0.0.position)).x) - x) < 1.5 && $0.0.normal.z > 0.9
            }.map(\.1).max() ?? -1
        }
        #expect(most(near: 20) > 1.1, "\(most(near: 20))")
        let far = most(near: 80)
        #expect(far > 0 && far < 0.5, "\(far)")
    }

    /// One stress study is open at a time: the one that is not hidden.
    /// One opened shuts the rest, the open one is the one solved, and with
    /// none open the first is solved and kept off the parts.
    @Test func oneStressStudyIsOpenAtATime() async throws {
        let before = try DocumentContents(script: """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "steel")
        Coarse = stress(resolution = 24) {
          Wall = fixture(Beam, faces = [Beam.u_min])
          Tip = load(Beam, faces = [Beam.u_max], force = [0, 0, -100])
        }
        """)
        let coarse = before.features[1].id
        #expect(before.openStressStudy?.id == coarse && before.stressStudy?.id == coarse)

        // A second study added is the one open, and the first is shut.
        var contents = before
        var study = Feature.StructuralStudy()
        study.resolution = 32
        let fine = contents.add(.structural(.study(study)), named: "Fine").id
        #expect(contents.features.filter { $0.isStressStudy && !$0.isHidden }.count == 2)
        contents.keepOneStudyOpen(since: before)
        #expect(contents.openStressStudy?.id == fine && contents.feature(coarse)?.isHidden == true)
        // Held and loaded in its own way: what is added goes to the study that is open.
        let beam = contents.features[0].id
        _ = contents.add(.structural(.fixture(Feature.Fixture(part: beam, faces: [FaceReference(names: ["Beam.u_min"])]))), named: "Held")
        _ = contents.add(
            .structural(.load(Feature.Load(part: beam, faces: [FaceReference(names: ["Beam.u_max"])], kind: .force(SIMD3(0, 0, -50))))),
            named: "Push"
        )
        contents.keepConditionsInStudies()
        #expect(contents.conditions(of: fine).map(\.name) == ["Held", "Push"] && contents.conditions(of: coarse).count == 2)
        // Which the document says, and reads back.
        let read = try DocumentContents(script: contents.script)
        #expect(read.openStressStudy?.name == "Fine" && read.features.filter(\.isStressStudy).count == 2)

        let evaluator = Evaluator()
        let first = await evaluator.evaluate(contents)
        #expect(first.structural?.study == fine && first.structural?.isShown == true)
        let fineSpacing = try #require(first.structural?.grid.spacing)

        // The first opened again shuts the second, and is the one solved.
        contents.openStressStudy(coarse)
        #expect(contents.openStressStudy?.id == coarse && contents.feature(fine)?.isHidden == true)
        let second = await evaluator.evaluate(contents)
        #expect(second.structural?.study == coarse && second.structural?.isShown == true)
        // On its own, coarser, grid.
        let coarseSpacing = try #require(second.structural?.grid.spacing)
        #expect(coarseSpacing > fineSpacing * 1.2, "\(coarseSpacing) against \(fineSpacing)")

        // With none open the first is solved, and nothing is on the parts.
        contents.openStressStudy(nil)
        #expect(contents.openStressStudy == nil && contents.stressStudy?.id == coarse)
        let third = await evaluator.evaluate(contents)
        #expect(third.structural?.study == coarse && third.structural?.isShown == false)
        #expect(third.model.parts.allSatisfy { $0.warmth.isEmpty && !$0.isStudyGlyph })

        // A suppressed study is neither open nor solved.
        var suppressed = contents
        suppressed.openStressStudy(coarse)
        if let index = suppressed.features.firstIndex(where: { $0.id == coarse }) { suppressed.features[index].isSuppressed = true }
        #expect(suppressed.openStressStudy == nil && suppressed.stressStudy?.id == fine)
    }

    /// A window's build solves no study (StudySolving.swift), nor sets one
    /// up: it is over with the model, the parts in their own colors, and
    /// hands back what to solve. Set up apart and taken, the next build
    /// draws its fixtures and loads; solved apart and taken, it draws the
    /// study and wants nothing more,
    /// the same as a build that solves it itself. Stopped, before or
    /// partway, it hands back nothing; shut and its part changed, it is
    /// wanting again, and nothing of it is drawn.
    @Test func aStudyIsSolvedApartFromTheBuild() async throws {
        let contents = try DocumentContents(script: """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "steel")
        Study = stress(resolution = 32) {
          Wall = fixture(Beam, faces = [Beam.u_min])
          Tip = load(Beam, faces = [Beam.u_max], force = [0, 0, -100])
        }
        """)
        let study = try #require(contents.openStressStudy?.id)
        let evaluator = Evaluator()
        let built = await evaluator.evaluate(contents, solving: .apart)
        let unsolved = try #require(built.structural)
        #expect(unsolved.study == study && !unsolved.isSolved && !unsolved.isShown && unsolved.maxStress == nil)
        #expect(built.model.parts.allSatisfy { $0.warmth.isEmpty })
        #expect(built.model.parts.allSatisfy { !$0.isStudyGlyph }, "set up apart too")
        let work = try #require(built.studyWork.first)
        #expect(built.studyWork.count == 1 && work.study == study && work.kind == .stress && work.isOpen && work.needsSetUp)

        // Set up on the way to being looked for, which it is not, with
        // nowhere answers are kept: taken, the fixture and the load are
        // drawn, and it is wanted set up.
        var setUps = [StudyAnswer]()
        #expect(work.solve(solvesAnew: false, handle: StudyHandle(urgency: .utility), setUp: { setUps.append($0) }) == nil)
        let setUp = try #require(setUps.first)
        #expect(setUps.count == 1 && setUp.key == work.key && setUp.study == study)
        await evaluator.take(setUp)
        let drawn = await evaluator.evaluate(contents, solving: .apart)
        #expect(drawn.model.parts.filter(\.isStudyGlyph).count == 2, "the fixture and the load are drawn")
        #expect(drawn.structural?.isSolved == false && drawn.model.parts.allSatisfy { $0.warmth.isEmpty })
        // Built again as it is, it wants the same.
        #expect(drawn.studyWork.map(\.key) == [work.key] && drawn.studyWork.first?.needsSetUp == false)

        // Stopped before it begins, or at the first word of how far it has
        // got, it hands back nothing; nor does looking for it with nowhere
        // answers are kept.
        let before = StudyHandle(urgency: .utility)
        before.stop()
        #expect(work.solve(solvesAnew: true, handle: before) == nil)
        let partway = StudyHandle(urgency: .utility)
        var told = 0
        #expect(work.solve(solvesAnew: true, handle: partway) { _ in told += 1; partway.stop() } == nil)
        #expect(told == 1)
        #expect(work.solve(solvesAnew: false, handle: StudyHandle(urgency: .utility)) == nil)

        // Solved and taken: drawn, and nothing more wanted.
        let answer = try #require(work.solve(solvesAnew: true, handle: StudyHandle(urgency: .background)))
        #expect(answer.study == study && answer.key == work.key)
        await evaluator.take(answer)
        let colored = await evaluator.evaluate(contents, solving: .apart)
        let solved = try #require(colored.structural)
        #expect(colored.studyWork.isEmpty && solved.isSolved && solved.isShown && solved.problem == nil)
        #expect(colored.model.parts.contains { !$0.warmth.isEmpty })
        let itself = try #require(await Evaluator().evaluate(contents).structural)
        #expect(solved.maxStress != nil && solved.maxStress == itself.maxStress && solved.maxDisplacement == itself.maxDisplacement)
        // Drawn in one pass, each vertex looked up once, on several
        // threads: the same as each look-up on its own.
        let grid = itself.grid
        let points = DimensionalMesh(vertices: (0..<6000).map { i in
            let share = SIMD3<Double>(Double(i % 20) / 19, Double(i / 20 % 15) / 14, Double(i / 300) / 19)
            return DimensionalVertex(position: SIMD3<Float>(grid.origin + grid.size * share), normal: SIMD3(0, 0, 1))
        }, indices: [])
        let drawing = itself.drawing(of: points, body: 1, marksYield: true)
        #expect(itself.ringsHighest && (itself.exaggeration ?? 0) > 0)
        #expect(drawing.shades == itself.shades(of: points, body: 1) && drawing.shades.contains(-1) && drawing.shades.contains { $0 > 0 })
        #expect(drawing.yielding == itself.yielding(of: points, body: 1) && drawing.highest == itself.highest(of: points, body: 1))
        #expect(drawing.mesh.vertices.map(\.position) == itself.deformed(points).vertices.map(\.position))

        // Shut, with its beam longer: wanted again, not open, and nothing
        // of it drawn meanwhile.
        let longer = try DocumentContents(script: """
        Beam = box(length = 120, width = 10, height = 10, position = [60, 5, 5], material = "steel")
        Study = stress(resolution = 32, hidden = true) {
          Wall = fixture(Beam, faces = [Beam.u_min])
          Tip = load(Beam, faces = [Beam.u_max], force = [0, 0, -100])
        }
        """)
        let shut = await evaluator.evaluate(longer, solving: .apart)
        #expect(shut.studyWork.count == 1 && shut.studyWork.first?.isOpen == false && shut.studyWork.first?.key != work.key)
        #expect(shut.structural?.isSolved == false && shut.model.parts.allSatisfy { $0.warmth.isEmpty && !$0.isStudyGlyph })
    }

    /// What a study is solved with is its own, written in its braces: two
    /// studies of the same beam are held and loaded each in its own way.
    @Test func aStudysFixturesAndLoadsAreItsOwn() async throws {
        let contents = try DocumentContents(script: """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "steel")
        Down = stress(resolution = 24) {
          Wall = fixture(Beam, faces = [Beam.u_min])
          Tip = load(Beam, faces = [Beam.u_max], force = [0, 0, -100])
        }
        Across = stress(resolution = 24, hidden = true) {
          Held = fixture(Beam, faces = [Beam.u_min])
          Side = load(Beam, faces = [Beam.u_max], force = [0, -300, 0])
        }
        """)
        let down = try #require(contents.features.first { $0.name == "Down" })
        let across = try #require(contents.features.first { $0.name == "Across" })
        #expect(contents.conditions(of: down.id).map(\.name) == ["Wall", "Tip"])
        #expect(contents.conditions(of: across.id).map(\.name) == ["Held", "Side"])
        #expect(contents.openStudy?.id == down.id)
        // Written back in braces, and read the same.
        let text = contents.script
        #expect(text.contains("Down = stress(resolution = 24) {\n  Wall = fixture("), "\(text)")
        #expect(text.contains("  Side = load("), "\(text)")
        let read = try DocumentContents(script: text)
        #expect(read.script == text)
        #expect(read.features.first { $0.name == "Side" }?.inStudy == read.features.first { $0.name == "Across" }?.id)

        // In a package each study is a file of its own, named after it,
        // and the model's file says nothing of them. Read back and
        // written again, the files are the same.
        let package = DocumentPackage(contents)
        let file = try #require(package.files["Studies/Across.cadmium"].flatMap { String(data: $0, encoding: .utf8) })
        #expect(file.contains("Across = stress(resolution = 24, hidden = true) {\n  Held = fixture("), "\(file)")
        #expect(package.files["Studies/Down.cadmium"] != nil)
        let model = try #require(package.files[DocumentPackage.modelFile].flatMap { String(data: $0, encoding: .utf8) })
        #expect(!model.contains("structural") && !model.contains("fixture"), "\(model)")
        let opened = try package.contents()
        // The studies' files are read in the order of their paths, after the model.
        #expect(opened.features.map(\.name) == ["Beam", "Across", "Held", "Side", "Down", "Wall", "Tip"])
        #expect(opened.openStudy?.name == "Down")
        #expect(DocumentPackage(opened).files == package.files)
        // Renamed, a study's file is named after what it is called now.
        var renamed = opened
        renamed.rename(try #require(renamed.features.first { $0.name == "Across" }).id, to: "Sideways")
        #expect(DocumentPackage(renamed).files.keys.contains("Studies/Sideways.cadmium"))
        #expect(!DocumentPackage(renamed).files.keys.contains("Studies/Across.cadmium"))

        // Each is solved with its own: the beam goes down in one, across in the other.
        let evaluator = Evaluator()
        let first = await evaluator.evaluate(contents)
        #expect(first.structural?.study == down.id && first.structural?.problem == nil)
        let downward = try #require(first.structural?.maxDisplacement)
        var other = contents
        other.openStudy(across.id)
        let second = await evaluator.evaluate(other)
        #expect(second.structural?.study == across.id && second.structural?.problem == nil)
        let sideways = try #require(second.structural?.maxDisplacement)
        #expect(sideways > downward * 2, "\(sideways) against \(downward)")

        // One added in no study goes to the study that is open, after its others.
        var added = other
        let more = added.add(.structural(.load(Feature.Load(part: contents.features[0].id, faces: []))), named: "More").id
        added.keepConditionsInStudies()
        #expect(added.feature(more)?.inStudy == across.id)
        #expect(added.conditions(of: across.id).map(\.name) == ["Held", "Side", "More"])

        // A study deleted takes what is its own, and leaves the other's.
        var fewer = contents
        fewer.remove([down.id])
        #expect(fewer.features.map(\.name) == ["Beam", "Across", "Held", "Side"])

        // What was written before studies had braces is the first study's.
        let flat = try DocumentContents(script: """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "steel")
        Study = stress(resolution = 24) {
          Wall = fixture(Beam, faces = [Beam.u_min])
          Tip = load(Beam, faces = [Beam.u_max], force = [0, 0, -100])
        }
        """)
        #expect(flat.conditions(of: flat.features[1].id).count == 2)
        #expect(flat.script.contains("Study = stress(resolution = 24) {"))

        // Heat is its heat study's, the same way; and a fixture is none of a heat study's.
        let warm = try DocumentContents(script: """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "steel")
        Thermal = thermal() {
          Heat = heat(Beam, power = 2)
        }
        """)
        #expect(warm.conditions(of: warm.features[1].id).map(\.name) == ["Heat"])
        #expect(try DocumentContents(script: warm.script).script == warm.script)
        #expect(throws: (any Error).self) {
            try DocumentContents(script: """
            Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5])
            Thermal = thermal() {
              Wall = fixture(Beam, faces = [Beam.u_min])
            }
            """)
        }
    }

    /// The study that is open is solved first and waits behind no other
    /// (StudySolver.swift): of what a build leaves to solve, the open
    /// stress study comes before the heat study, which is not open, and the
    /// heat study, under way when the stress study is opened, is set aside
    /// for it. It goes on where it is the one open, where the open one
    /// cannot be taken up yet, or where none is open; and is stopped once
    /// the builds no longer want it.
    @Test func theOpenStudyIsSolvedFirst() async throws {
        var contents = try DocumentContents(script: """
        Beam = box(length = 100, width = 10, height = 10, position = [50, 5, 5], material = "steel")
        Thermal = thermal(resolution = 16) {
          Heat = heat(Beam, power = 2)
        }
        Study = stress(resolution = 16) {
          Wall = fixture(Beam, faces = [Beam.u_min])
          Tip = load(Beam, faces = [Beam.u_max], force = [0, 0, -100])
        }
        """)
        let thermal = contents.features[1].id
        let stress = try #require(contents.features.first { $0.isStressStudy }?.id)
        let evaluator = Evaluator()
        func work() async -> (heat: StudyWork?, stress: StudyWork?, all: [StudyWork]) {
            let all = await evaluator.evaluate(contents, solving: .apart).studyWork
            return (all.first { $0.kind == .heat }, all.first { $0.kind == .stress }, all)
        }

        // None open: both wanted, as the builds left them, and the heat
        // study under way goes on.
        contents.openStudy(nil)
        let shut = await work()
        let heat = try #require(shut.heat)
        #expect(shut.all.count == 2 && shut.all.allSatisfy { !$0.isOpen } && shut.stress != nil)
        #expect(StudyWork.queue(shut.all).map(\.kind) == shut.all.map(\.kind))
        #expect(!StudyWork.setsAside(heat.key, for: shut.all, takes: { _ in true }))

        // The stress study opened: first, and the heat study gives way to
        // it, unless it cannot be taken up yet.
        contents.openStudy(stress)
        let opened = await work()
        #expect(opened.heat?.key == heat.key && opened.heat?.isOpen == false && opened.stress?.isOpen == true)
        #expect(StudyWork.queue(opened.all).map(\.study) == [stress, thermal])
        #expect(StudyWork.setsAside(heat.key, for: opened.all, takes: { _ in true }))
        #expect(!StudyWork.setsAside(heat.key, for: opened.all, takes: { $0.study != stress }))
        // The stress study under way is never set aside for the heat study.
        let open = try #require(opened.stress)
        #expect(!StudyWork.setsAside(open.key, for: opened.all, takes: { _ in true }))

        // The heat study opened instead: it is the open one, and goes on.
        contents.openStudy(thermal)
        let warm = await work()
        #expect(warm.heat?.key == heat.key && warm.heat?.isOpen == true && warm.stress?.isOpen == false)
        #expect(StudyWork.queue(warm.all).first?.study == thermal)
        #expect(!StudyWork.setsAside(heat.key, for: warm.all, takes: { _ in true }))

        // No longer wanted: stopped.
        #expect(StudyWork.setsAside("gone", for: warm.all, takes: { _ in true }))
    }

    /// A part fewer than three cells thick is said to be, with how thick,
    /// and the resolution that makes it three, or that it is to be studied
    /// on its own where no resolution would: its volume is followed well
    /// all the same, and nothing else says so.
    @Test func aPartTooThinForTheCellsIsSaidToBe() async throws {
        func study(resolution: Int) async throws -> StructuralAnalysis {
            let contents = try DocumentContents(script: """
            Plate = box(length = 40, width = 10, height = 1, position = [20, 5, 0.5], material = "steel")
            Study = stress(resolution = \(resolution)) {
              Wall = fixture(Plate, faces = [Plate.u_min])
              Tip = load(Plate, faces = [Plate.u_max], force = [0, 0, -1])
            }
            """)
            return try #require(await Evaluator().evaluate(contents).structural)
        }
        let coarse = try await study(resolution: 64)
        let note = try #require(coarse.notes.first { $0.hasPrefix("Plate is") }, "\(coarse.notes)")
        #expect(note.hasPrefix("Plate is about 1.") && note.contains(" cells thick where it is thin, fewer than the 3 its stresses can be trusted at; raise the resolution to "), "\(note)")
        #expect(coarse.notes.allSatisfy { !$0.contains("too fine") }, "\(coarse.notes)")
        let fine = try await study(resolution: 160)
        #expect(fine.problem == nil && !fine.notes.contains { $0.hasPrefix("Plate is") }, "\(fine.notes)")
        #expect(Structural.thinNote("Window", across: 1.5, resolution: 96, what: "frequencies")
            == "Window is about 1.5 cells thick where it is thin, fewer than the 3 its frequencies can be trusted at; raise the resolution to 192.")
        #expect(Structural.thinNote("Window", across: 0.5, resolution: 96, what: "stresses")
            == "Window is about 0.5 cells thick where it is thin, fewer than the 3 its stresses can be trusted at; the finest resolution would not make it 3 beside the rest: study it on its own, or with fewer parts about it.")
        #expect(Structural.thinNote("Window", across: 3.2, resolution: 96, what: "stresses") == nil)
    }
}

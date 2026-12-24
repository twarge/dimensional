// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing

@testable import DimensionalCore

@Suite struct ThermalTests {
    /// An aluminum ball in the middle of a cube of air whose sides are
    /// held at 25 °C, making a twentieth of a watt.
    private static let ball = """
    Ball = sphere(radius = 6, material = "aluminum")
    Study = thermal(medium = "air", ambient = 25, boundary = fixed, margin = 20mm, resolution = 64) {
      Heater = heat(Ball, power = 0.05)
    }
    """

    @Test func aStudyAndItsLoadsAreReadBackAsWritten() throws {
        let text = """
        Plate = box(length = 40, width = 30, height = 3, position = [20, 15, 1.5], material = "copper")
        Chip = box(length = 5, width = 5, height = 1, position = [12.5, 12.5, 3.5])
        Study = thermal(medium = "air", ambient = 25, boundary = convection, film = 10, margin = 20mm, resolution = 128) {
          Power = heat(Chip, power = 2.5)
          Sink = heat(Plate, temperature = 20)
        }
        """
        let contents = try DocumentContents(script: text)
        guard case let .thermal(study) = contents.features[2].kind,
              case let .heat(power) = contents.features[3].kind,
              case let .heat(sink) = contents.features[4].kind
        else {
            Issue.record("the study and its loads were read as something else")
            return
        }
        #expect(study == Feature.ThermalStudy())
        #expect(power == Feature.Heat(part: contents.features[1].id, load: .power(2.5)))
        #expect(sink == Feature.Heat(part: contents.features[0].id, load: .temperature(20)))

        let saved = contents.script
        #expect(saved.contains(
            "Study = thermal(medium = \"air\", ambient = 25, boundary = convection, film = 10, margin = 20, resolution = 128) {\n"
        ))
        #expect(saved.contains("Power = heat(Chip, power = 2.5)\n"))
        #expect(saved.contains("Sink = heat(Plate, temperature = 20)\n"))
        // Read again, the loads are on the same parts, which have new ids.
        let back = try DocumentContents(script: saved)
        #expect(back.features[2].kind == contents.features[2].kind)
        #expect(back.features[4].kind == .heat(Feature.Heat(part: back.features[0].id, load: .temperature(20))))
        #expect(back.script == saved)

        // Everything a study can say, and the other mediums and boundaries.
        var changed = Feature.ThermalStudy()
        changed.medium = .water
        changed.ambient = -40.5
        changed.boundary = .insulated
        changed.margin = 2.5
        changed.resolution = 48
        changed.contact = 2.5e-5
        changed.slice = .y
        changed.slicePosition = -3.25
        var other = DocumentContents()
        _ = other.add(.thermal(changed), named: "Study")
        let again = try DocumentContents(script: other.script)
        #expect(again.features.map(\.kind) == [.thermal(changed)])
        #expect(try DocumentContents(script: "S = thermal(medium = \"vacuum\", boundary = fixed)").features[0].kind
            == .thermal({ var s = Feature.ThermalStudy(); s.medium = .vacuum; s.boundary = .fixed; return s }()))
    }

    @Test func whatAStudyCannotMeanIsSaid() {
        #expect(throws: ScriptError.self) { try DocumentContents(script: "S = thermal(medium = \"oil\")") }
        #expect(throws: ScriptError.self) { try DocumentContents(script: "S = thermal(boundary = open)") }
        // The notation's own words are bare, and a name in quotes.
        #expect(throws: ScriptError(line: 1, "'boundary' is one of surfaces, convection, fixed, insulated, written without quotes.")) {
            try DocumentContents(script: "S = thermal(boundary = \"surfaces\")")
        }
        #expect(throws: ScriptError(line: 1, "'medium' is written in quotes: medium = \"air\".")) {
            try DocumentContents(script: "S = thermal(medium = air)")
        }
        #expect(throws: ScriptError.self) { try DocumentContents(script: "B = box()\nH = heat(B)") }
        #expect(throws: ScriptError.self) {
            try DocumentContents(script: "B = box(position = [5, 5, 5])\nH = heat(B, power = 1, temperature = 20)")
        }
        #expect(throws: ScriptError.self) { try DocumentContents(script: "H = heat(Nothing, power = 1)") }
    }

    @Test func theMediumsAreWhatTheHandbookSays() {
        #expect(Medium.air.thermalConductivity == 0.026 && Medium.air.density == 1.18 && Medium.air.specificHeat == 1005)
        #expect(Medium.water.thermalConductivity > Medium.air.thermalConductivity)
        #expect(Medium.vacuum.thermalConductivity == 0)
        #expect(Medium(rawValue: "air") == .air && Medium(rawValue: "steam") == nil)
    }

    /// A study calls a solid by the body it is the end of, and an
    /// instance's by the instance and that; and before it is solved it says
    /// what solving it takes in, as the study does.
    @Test func aStudyNamesBodiesAndSaysWhatItTakesInBeforeItIsSolved() async throws {
        let contents = try DocumentContents(script: """
        Holder = body(material = "aluminum") {
          block = box(length = 10, width = 10, height = 10, position = [5, 5, 5])
          drill = cylinder(radius = 2, height = 10, position = [5, 5, 5], union = false)
          bored = cut(drill)
        }
        Copy = instance(Holder.bored, position = [0, 30, 0])
        Study = thermal(medium = "air", ambient = 25, boundary = fixed, margin = 10mm, resolution = 32, radiation = true) {
          Heater = heat(Holder.bored, power = 0.5)
        }
        """)
        let solved = try #require(await Evaluator().evaluate(contents).thermal)
        #expect(solved.bodies.map(\.label).sorted() == ["Copy: Holder", "Holder"], "\(solved.bodies.map(\.label))")
        let waiting = try #require(await Evaluator().evaluate(contents, solving: .apart).thermal)
        #expect(!waiting.isSolved && waiting.radiates && !waiting.convectsFromSurfaces)
    }

    /// A heat study of some of the parts takes in those and no others, a
    /// body in braces is written by its own name, and heat on a part the
    /// study is not of says so.
    @Test func aStudyOfSomePartsTakesInOnlyThose() async throws {
        let contents = try DocumentContents(script: """
        Holder = body(material = "aluminum") {
          block = box(length = 10, width = 10, height = 10, position = [5, 5, 5])
          drill = cylinder(radius = 2, height = 10, position = [5, 5, 5], union = false)
          bored = cut(drill)
        }
        Lid = box(length = 10, width = 10, height = 2, position = [5, 5, 11], material = "copper")
        Far = box(length = 10, width = 10, height = 10, position = [45, 5, 5])
        Study = thermal(of = [Holder, Lid], boundary = fixed, margin = 10mm, resolution = 32) {
          Heater = heat(Holder.bored, Lid, faces = [Lid.end], power = 0.5)
          Stray = heat(Far, power = 1)
        }
        """)
        let saved = contents.script
        #expect(saved.contains("Study = thermal(of = [Holder, Lid], "), "\(saved)")
        #expect(saved.contains("  Heater = heat(Holder, Lid, faces = [Lid.end], power = 0.5)\n"), "\(saved)")
        #expect(try DocumentContents(script: saved).script == saved)

        let evaluation = await Evaluator().evaluate(contents)
        let analysis = try #require(evaluation.thermal)
        #expect(analysis.bodies.map(\.label).sorted() == ["Holder", "Lid"], "\(analysis.bodies.map(\.label))")
        #expect(analysis.leftOut.count == 1)
        let stray = try #require(contents.features.first { $0.name == "Stray" })
        let said = evaluation.states[stray.id]?.error ?? ""
        #expect(said.contains("is not one of the parts the study is of"), "\(said)")
        // Half a watt goes in, between the holder as a whole and the lid's face.
        #expect(abs(analysis.bodies.reduce(0) { $0 + $1.power } - 0.5) < 0.02, "\(analysis.bodies.map(\.power))")

        // Of every part, the far block is in it too.
        var every = contents
        let at = try #require(every.features.firstIndex { $0.name == "Study" })
        every.features[at].studiedParts = []
        #expect(!every.script.contains("of = ["), "\(every.script)")
        let all = try #require(await Evaluator().evaluate(every).thermal)
        #expect(all.bodies.count == 3 && all.leftOut.isEmpty)
    }

    /// Heat put into an instance goes into what it shows, where it shows
    /// it; a power is shared among its solids by their volume.
    @Test func anInstanceTakesHeat() async throws {
        let contents = try DocumentContents(script: """
        Holder = part() {
          Ball = sphere(radius = 4, material = "aluminum")
          Pin = box(length = 4, width = 4, height = 8, position = [12, 2, 4], material = "aluminum")
        }
        Copy = instance(Holder, position = [0, 30, 0])
        Study = thermal(medium = "air", ambient = 25, boundary = fixed, margin = 10mm, resolution = 48) {
          Heater = heat(Copy, power = 0.5)
        }
        """)
        let evaluation = await Evaluator().evaluate(contents)
        let heater = try #require(contents.features.first { $0.name == "Heater" })
        #expect(evaluation.states[heater.id]?.error == nil, "\(evaluation.states[heater.id]?.error ?? "")")
        let analysis = try #require(evaluation.thermal)
        #expect(analysis.problem == nil)
        #expect(abs(analysis.powerIn - 0.5) < 1e-9, "\(analysis.powerIn)")
    }

    /// ΔT = P/(4πk) · (1/R − 1/R₀) for a ball in a round hollow of radius
    /// R₀. The hollow here is a cube, which is somewhere between the ball
    /// that fits inside it and the one it fits inside.
    @Test func aHeatedBallInAirRisesByWhatConductionSays() async throws {
        let contents = try DocumentContents(script: Self.ball)
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        let analysis = try #require(evaluation.thermal)
        #expect(analysis.problem == nil && analysis.notes.isEmpty)
        #expect(analysis.converged && analysis.isBalanced)
        #expect(abs(analysis.powerIn - 0.05) < 1e-9)
        #expect(abs(analysis.powerOut - 0.05) < 0.05 * 1e-3)
        #expect(analysis.grid.cells == SIMD3(64, 64, 64) && abs(analysis.grid.spacing - 52.0 / 64) < 1e-12)

        let body = try #require(analysis.body(contents.features[0].id))
        #expect(body.material == .aluminum && body.conductivity == 167 && body.load == .power(0.05))
        let (min, mean, max) = (try #require(body.min), try #require(body.mean), try #require(body.max))
        let rise = { (hollow: Double) in 0.05 / (4 * .pi * 0.026) * (1 / 6e-3 - 1 / hollow) }
        #expect(mean - 25 > rise(26e-3) * 0.97 && mean - 25 < rise(26e-3 * 3.0.squareRoot()) * 1.03)
        // Aluminum in air is all at one temperature, near enough.
        #expect(max - min < 0.01 * (mean - 25) && min <= mean && mean <= max)
        #expect(abs(body.power - 0.05) < 1e-4)

        // All of it goes into the air, and from the air out.
        let ball = ThermalAnalysis.Flow.End.body(contents.features[0].id)
        let intoAir = try #require(analysis.flows.first { $0.from == ball && $0.to == .medium })
        let out = try #require(analysis.flows.first { $0.from == .medium && $0.to == .surroundings })
        #expect(abs(intoAir.watts - 0.05) < 1e-4 && abs(out.watts - 0.05) < 1e-4)
        let air = try #require(analysis.mediumRange)
        #expect(air.min >= 25 - 1e-6 && air.max <= max + 1e-6)

        // In the middle it is the ball's temperature; in a corner, the surroundings'.
        let middle = try #require(analysis.temperature(at: .zero))
        #expect(abs(middle - mean) < 0.01 * (mean - 25))
        let corner = try #require(analysis.temperature(at: SIMD3(repeating: -25.5)))
        #expect(corner - 25 < 0.02 * (mean - 25))
        #expect(analysis.range == air.min...max)
    }

    /// Heat, as stress is, is solved apart from a window's build
    /// (StudySolving.swift): the build has none of its temperatures and
    /// hands back what to solve, and once that is solved and taken the next
    /// build has them, as a build that solves them itself does.
    @Test func heatIsSolvedApartFromTheBuild() async throws {
        let contents = try DocumentContents(script: Self.ball)
        let evaluator = Evaluator()
        let built = await evaluator.evaluate(contents, solving: .apart)
        #expect(built.thermal?.isSolved == false && built.model.parts.allSatisfy { $0.warmth.isEmpty })
        let work = try #require(built.studyWork.first)
        #expect(built.studyWork.count == 1 && work.kind == .heat)
        let answer = try #require(work.solve(solvesAnew: true, handle: StudyHandle(urgency: .utility)))
        await evaluator.take(answer)
        let drawn = await evaluator.evaluate(contents, solving: .apart)
        let solved = try #require(drawn.thermal)
        let itself = try #require(await Evaluator().evaluate(contents).thermal)
        #expect(drawn.studyWork.isEmpty && solved.isSolved && solved.problem == nil)
        #expect(solved.range != nil && solved.range == itself.range)
    }

    @Test func heatGoesFromAHeaterIntoWhatItSitsOn() async throws {
        let text = """
        Plate = box(length = 30, width = 30, height = 4, position = [15, 15, 2], material = "aluminum")
        Chip = box(length = 6, width = 6, height = 2, position = [15, 15, 5], material = "alumina")
        Study = thermal(boundary = insulated, margin = 6mm, resolution = 42) {
          Power = heat(Chip, power = 2)
          Sink = heat(Plate, temperature = 20)
        }
        """
        let contents = try DocumentContents(script: text)
        let evaluator = Evaluator()
        let analysis = try #require(await evaluator.evaluate(contents).thermal)
        #expect(analysis.problem == nil && analysis.isBalanced)
        // The air far from the chip is at the plate's 20 °C to within what
        // the solver stops at, and gives or takes a few millionths of the heat.
        #expect(abs(analysis.powerIn - 2) < 1e-5 && abs(analysis.powerOut - 2) < 2e-3)
        let plate = try #require(analysis.body(contents.features[0].id))
        let chip = try #require(analysis.body(contents.features[1].id))
        #expect(plate.min == 20 && plate.max == 20 && plate.load == .temperature(20))
        #expect(abs(plate.power + 2) < 2e-3 && abs(chip.power - 2) < 2e-3)
        // Nearly all of it straight into the plate; air carries next to none.
        let direct = try #require(analysis.flows.first {
            $0.from == .body(contents.features[1].id) && $0.to == .body(contents.features[0].id)
        })
        #expect(direct.watts > 1.98 && direct.watts <= 2)
        // Through the chip's own thickness: about P·t/(2kA) above the plate at
        // its middle, with its heat made evenly through it.
        let rise = try #require(chip.mean) - 20
        #expect(rise > 0 && rise < 2 * 2 * 2e-3 / (30 * 36e-6))

        // A joint that is not perfect makes the chip hotter by P·R″/A.
        var jointed = contents
        guard case var .thermal(study) = jointed.features[2].kind else { return }
        study.contact = 1e-4
        jointed.features[2].kind = .thermal(study)
        let hotter = try #require(await evaluator.evaluate(jointed).thermal?.body(contents.features[1].id)?.mean)
        let step = 2 * 1e-4 / 36e-6
        #expect(abs(hotter - 20 - rise - step) < 0.05 * step)
    }

    @Test func aStrapThinnerThanACellCarriesHeatByItsThickness() async throws {
        // Two blocks 10 mm apart in a vacuum, joined by a strap a tenth of
        // a millimeter thick, in cells of a millimeter.
        let text = """
        Hot = box(length = 4, width = 6, height = 5, position = [2, 3, 2.5], material = "aluminum")
        Cold = box(length = 4, width = 6, height = 5, position = [16, 3, 2.5], material = "aluminum")
        Strap = box(length = 10, width = 6, height = 0.1, position = [9, 3, 2.35], material = "copper")
        Study = thermal(medium = "vacuum", boundary = insulated, margin = 3mm, resolution = 24) {
          Source = heat(Hot, temperature = 100)
          Sink = heat(Cold, temperature = 0)
        }
        """
        let contents = try DocumentContents(script: text)
        let analysis = try #require(await Evaluator().evaluate(contents).thermal)
        #expect(analysis.problem == nil && analysis.isBalanced)
        #expect(analysis.mediumRange == nil, "a vacuum has no temperature of its own")
        let strap = try #require(analysis.body(contents.features[2].id))
        #expect(strap.isThin && strap.unsettled == 0)
        #expect(!analysis.notes.contains { $0.contains("Strap") })
        // k·t·w·ΔT/L, and half way between the two in the middle.
        let want = strap.conductivity * 0.1e-3 * 6e-3 * 100 / 10e-3
        #expect(abs(analysis.powerIn - want) < 0.05 * want)
        let mean = try #require(strap.mean)
        #expect(abs(mean - 50) < 3)
        let hot = try #require(analysis.body(contents.features[0].id))
        #expect(!hot.isThin && abs(hot.power - want) < 0.05 * want)
    }

    @Test func aHeatedPartInAVacuumRadiatesWhatItMakes() async throws {
        // Anodized, so it radiates well; and bare, so it hardly does.
        let text = """
        Ball = sphere(radius = 6, material = "aluminum", emissivity = 0.8)
        Study = thermal(medium = "vacuum", ambient = 25, boundary = insulated, margin = 4mm, resolution = 40, radiation = true) {
          Heater = heat(Ball, power = 0.05)
        }
        """
        let contents = try DocumentContents(script: text)
        #expect(contents.features[0].emissivity == 0.8)
        guard case let .thermal(study) = contents.features[1].kind else { Issue.record("not a study"); return }
        #expect(study.radiation)
        let again = try DocumentContents(script: contents.script)
        #expect(again.features[0].emissivity == 0.8 && again.features[1].kind == contents.features[1].kind)

        let evaluator = Evaluator()
        let analysis = try #require(await evaluator.evaluate(contents).thermal)
        #expect(analysis.problem == nil && analysis.isBalanced && analysis.radiates && analysis.notes.isEmpty)
        let ball = try #require(analysis.body(contents.features[0].id))
        // P = εσA(T⁴ − T₀⁴).
        let sigma = 5.670374419e-8, area = 4 * Double.pi * 36e-6
        func settles(_ emissivity: Double) -> Double { pow(0.05 / (emissivity * sigma * area) + pow(298.15, 4), 0.25) - 273.15 }
        let mean = try #require(ball.mean)
        #expect(abs(mean - settles(0.8)) < 0.02 * (settles(0.8) - 25))
        #expect(ball.emissivity == 0.8 && abs(ball.radiated - 0.05) < 1e-4)
        #expect(analysis.flows.contains { $0.from == .body(ball.id) && $0.to == .surroundings && abs($0.watts - 0.05) < 1e-4 })

        var bare = contents
        bare.features[0].emissivity = nil
        let hotter = try #require(await evaluator.evaluate(bare).thermal?.body(ball.id))
        let hot = try #require(hotter.mean)
        #expect(hotter.emissivity == PartMaterial.aluminum.emissivity && abs(hot - settles(0.09)) < 0.02 * (settles(0.09) - 25))

        #expect(throws: ScriptError.self) { try DocumentContents(script: "Ball = sphere(radius = 6, emissivity = 2)") }
    }

    @Test func aHeatedPartInAVacuumHasNowhereToSendItsHeat() async throws {
        let text = Self.ball.replacingOccurrences(of: "\"air\"", with: "\"vacuum\"")
        let contents = try DocumentContents(script: text)
        let analysis = try #require(await Evaluator().evaluate(contents).thermal)
        let body = try #require(analysis.body(contents.features[0].id))
        #expect(body.mean == nil && body.unsettled == body.cells && body.cells > 0)
        #expect(analysis.notes.contains { $0.contains("nowhere to send its heat") })
        #expect(analysis.range == nil)
    }

    @Test func aLoadFollowsItsPartThroughWhatIsBuiltOnIt() async throws {
        let text = """
        Body = body() {
          Block = box(length = 10, width = 10, height = 10, position = [5, 5, 5])
          Moved = move(by = [5, 0, 0])
          Bored = cut(Tool)
        }
        Tool = cylinder(radius = 2, height = 20, position = [10, 5, 5])
        Study = thermal(boundary = fixed, margin = 5mm, resolution = 24) {
          Power = heat(Body.Block, power = 0.01)
          Gone = heat(Tool, temperature = 30)
        }
        """
        var contents = try DocumentContents(script: text)
        let evaluator = Evaluator()
        var evaluation = await evaluator.evaluate(contents)
        var analysis = try #require(evaluation.thermal)
        // One part, the bored block, heated by what was said of the box
        // and held by what was said of the cutter that went into it. It
        // is called what its body is, as the sidebar calls it, and not by
        // the feature that was last to change it.
        #expect(analysis.bodies.map(\.label) == ["Body"])
        #expect(analysis.bodies[0].load == .temperature(30))
        #expect(analysis.notes.contains { $0.contains("no material") })
        // The cutter is read before the body that is cut with it.
        #expect(contents.features.map(\.name) == ["Tool", "Block", "Moved", "Bored", "Study", "Power", "Gone"])
        func at(_ name: String) throws -> Int { try #require(contents.features.firstIndex { $0.name == name }) }
        let moved = contents.features[try at("Moved")].id
        #expect(evaluation.states[moved]?.error == nil)

        // With no study there is nothing found; with the part gone, the load says so.
        contents.features[try at("Gone")].isSuppressed = true
        analysis = try #require(await evaluator.evaluate(contents).thermal)
        #expect(analysis.bodies[0].load == .power(0.01) && analysis.isBalanced)
        contents.features[try at("Block")].isSuppressed = true
        evaluation = await evaluator.evaluate(contents)
        #expect(evaluation.states[moved]?.error != nil)
        contents.features[try at("Study")].isSuppressed = true
        #expect(await evaluator.evaluate(contents).thermal == nil)
    }

    @Test func partsAreDrawnByTheirTemperatureUntilTheStudyIsHidden() async throws {
        var contents = try DocumentContents(script: Self.ball.replacingOccurrences(of: "resolution = 64", with: "resolution = 24"))
        let evaluator = Evaluator()
        var evaluation = await evaluator.evaluate(contents)
        let ballID = try #require(evaluation.partID(of: contents.features[0].id))
        var part = try #require(evaluation.model.parts.first { $0.id == ballID })
        #expect(part.warmth.count == part.mesh.vertices.count)
        // The ball is the warmest thing there is.
        #expect(part.warmth.allSatisfy { $0 > 0.95 && $0 <= 1 })
        let colored = part.revision
        #expect(evaluation.model.parts.count == 1)

        // A slice through the middle: warm in the ball, cool at the edge.
        guard case var .thermal(study) = contents.features[1].kind else { return }
        study.slice = .z
        contents.features[1].kind = .thermal(study)
        evaluation = await evaluator.evaluate(contents)
        let sheet = try #require(evaluation.model.parts.first { $0.id != ballID })
        #expect(evaluation.featureIDs[sheet.id] == contents.features[1].id)
        #expect(sheet.warmth.count == sheet.mesh.vertices.count && sheet.mesh.vertices.count == 24 * 24)
        #expect(sheet.mesh.indices.count == 23 * 23 * 6)
        #expect(sheet.warmth.max()! > 0.95 && sheet.warmth[0] < 0.1)
        #expect(sheet.mesh.vertices.allSatisfy { $0.position.z == 0 })
        // The ball is as it was, and is not sent to be drawn again.
        #expect(evaluation.model.parts.first { $0.id == ballID }?.revision == colored)
        let sliced = sheet.revision
        study.slicePosition = 10
        contents.features[1].kind = .thermal(study)
        evaluation = await evaluator.evaluate(contents)
        #expect(evaluation.model.parts.first { $0.id == sheet.id }?.revision != sliced)

        contents.features[1].isHidden = true
        evaluation = await evaluator.evaluate(contents)
        part = try #require(evaluation.model.parts.first { $0.id == ballID })
        #expect(part.warmth.isEmpty && part.revision != colored && evaluation.model.parts.count == 1)
        #expect(evaluation.thermal?.isBalanced == true)
    }

    @Test func aTemperatureIsReadBetweenTheMiddlesOfCells() {
        var analysis = ThermalAnalysis(study: UUID(), medium: .air, ambient: 0)
        analysis.grid = ThermalAnalysis.Grid(origin: SIMD3(0, 0, 0), spacing: 2, cells: SIMD3(2, 2, 1))
        analysis.temperatures = [0, 10, 20, .nan]
        analysis.cellBodies = [0, 1, 1, 1]
        analysis.range = 0...20
        #expect(analysis.temperature(at: SIMD3(1, 1, 1)) == 0)
        #expect(analysis.temperature(at: SIMD3(2, 1, 1)) == 5)
        // Past the last middle it is the last cell's.
        #expect(analysis.temperature(at: SIMD3(-5, 1, 9)) == 0)
        // A cell nothing settles is left out, and only the part asked for is read.
        #expect(analysis.temperature(at: SIMD3(2, 2, 1)) == 10)
        #expect(analysis.temperature(at: SIMD3(2, 1, 1), in: 1) == 10)
        #expect(analysis.shade(5) == 0.25 && analysis.shade(99) == 1)
        #expect(isClose(ThermalAnalysis.color(shade: 0), ThermalAnalysis.ramp[0]))
        #expect(isClose(ThermalAnalysis.color(shade: 1), ThermalAnalysis.ramp[5]))
        #expect(isClose(ThermalAnalysis.color(shade: 0.5), (ThermalAnalysis.ramp[2] + ThermalAnalysis.ramp[3]) / 2))
    }
}

/// Studies whose parts' surfaces convect (`boundary = surfaces`), held to
/// what a page of hand working says.
@Suite struct SurfaceConvectionTests {
    private func analysis(_ script: String) async throws -> (DocumentContents, ThermalAnalysis) {
        let contents = try DocumentContents(script: script)
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        let analysis = try #require(evaluation.thermal)
        #expect(analysis.problem == nil, "\(analysis.problem ?? "")")
        #expect(analysis.converged && analysis.isBalanced, "\(analysis.notes)")
        #expect(analysis.convectsFromSurfaces)
        return (contents, analysis)
    }

    @Test func aFilmAndTheBoundaryAreReadBackAsWritten() throws {
        let text = """
        Standoff = box(length = 4, width = 4, height = 20, position = [2, 2, 10], material = "nylon", film = 0)
        Study = thermal(medium = "air", ambient = 25, boundary = surfaces, film = 8, resolution = 96)
        """
        let contents = try DocumentContents(script: text)
        #expect(contents.features[0].film == 0 && contents.features[0].material == .nylon)
        guard case let .thermal(study) = contents.features[1].kind else {
            Issue.record("not a study")
            return
        }
        #expect(study.boundary == .surfaces && study.h == 8 && study.resolution == 96)
        // No margin: it is not needed where the air is not solved for.
        #expect(contents.script.contains(
            "Study = thermal(medium = \"air\", ambient = 25, boundary = surfaces, film = 8, resolution = 96)\n"
        ))
        #expect(contents.script.contains("material = \"nylon\", film = 0)"))
        #expect(try DocumentContents(script: contents.script).script == contents.script)
        #expect(throws: ScriptError.self) { try DocumentContents(script: "B = box(film = -1)") }
        // What a study added from the menu starts as.
        #expect(Feature.ThermalStudy.inAir.boundary == .surfaces && Feature.ThermalStudy.inAir.h == 8)
        for name in ["nylon", "ABS", "teflon", "steel", "stainless", "Stainless Steel"] {
            #expect(PartMaterial(scriptName: name) != nil, "\(name)")
        }
    }

    /// A nylon rod between two blocks held at 100 and 0 °C, nothing
    /// convecting: Q = kAΔT/L, and the rod's middle half way between.
    @Test func aRodBetweenTwoHeldBlocksCarriesKADeltaTOverL() async throws {
        let (contents, analysis) = try await analysis("""
        Hot = box(length = 10, width = 10, height = 10, position = [5, 5, 5], film = 0)
        Rod = box(length = 4, width = 4, height = 30, position = [5, 5, 25], material = "nylon", film = 0)
        Cold = box(length = 10, width = 10, height = 10, position = [5, 5, 45], film = 0)
        Study = thermal(boundary = surfaces, film = 8, resolution = 128) {
          Heater = heat(Hot, temperature = 100)
          Sink = heat(Cold, temperature = 0)
        }
        """)
        let want = 0.25 * 16e-6 * 100 / 30e-3
        let hot = try #require(analysis.body(contents.features[0].id))
        #expect(abs(hot.power - want) < 0.02 * want, "\(hot.power) for \(want)")
        let rod = try #require(analysis.body(contents.features[1].id))
        #expect(abs(try #require(rod.mean) - 50) < 1, "\(rod.mean ?? .nan)")
        #expect(rod.film == 0)
        let middle = try #require(analysis.temperature(at: SIMD3(5, 5, 25), in: 2))
        #expect(abs(middle - 50) < 1.5, "\(middle)")
    }

    /// A block held at 150 °C on a nylon standoff whose sides pass nothing,
    /// on an aluminum plate in air: the plate rises by
    /// ΔT · R_plate / (R_standoff + R_plate), R_standoff = L/(kA) and
    /// R_plate = 1/(hA), as resistances in series do.
    @Test func aStandoffAndAPlateInAirAreResistancesInSeries() async throws {
        let (contents, analysis) = try await analysis("""
        Plate = box(length = 60, width = 60, height = 3, position = [30, 30, 1.5], material = "aluminum")
        Standoff = box(length = 4, width = 4, height = 20, position = [30, 30, 13], material = "nylon", film = 0)
        Hot = box(length = 10, width = 10, height = 10, position = [30, 30, 28], film = 0)
        Study = thermal(boundary = surfaces, film = 8, resolution = 160) {
          Heater = heat(Hot, temperature = 150)
        }
        """)
        let standoff = 20e-3 / (0.25 * 16e-6)
        let plateArea = (2 * 60 * 60 + 4 * 60 * 3 - 16) * 1e-6
        let plate = 1 / (8 * plateArea)
        let watts = 125 / (standoff + plate)
        let rise = 125 * plate / (standoff + plate)
        let found = try #require(analysis.body(contents.features[0].id))
        #expect(abs(try #require(found.mean) - 25 - rise) < 0.03 * rise, "\(found.mean ?? .nan) for \(25 + rise)")
        #expect(abs(analysis.powerIn - watts) < 0.03 * watts, "\(analysis.powerIn) for \(watts)")
        // All the heat leaves the plate to the room.
        let out = try #require(analysis.flows.first { $0.from == .body(contents.features[0].id) && $0.to == .surroundings })
        #expect(abs(out.watts - watts) < 0.03 * watts)
    }

    /// A stainless pin from a block held at 125 °C into air at 25 °C: a fin,
    /// losing √(hPkA)·θ·tanh(mL_c), with L_c = L + A/P for its tip.
    @Test func aPinInAirLosesWhatAFinDoes() async throws {
        let (contents, analysis) = try await analysis("""
        Base = box(length = 12, width = 12, height = 6, position = [6, 6, 3], film = 0)
        Pin = box(length = 4, width = 4, height = 40, position = [6, 6, 26], material = "stainless steel")
        Study = thermal(boundary = surfaces, film = 8, resolution = 160) {
          Heater = heat(Base, temperature = 125)
        }
        """)
        let (h, k, perimeter, area) = (8.0, 16.2, 16e-3, 16e-6)
        let m = (h * perimeter / (k * area)).squareRoot()
        let want = (h * perimeter * k * area).squareRoot() * 100 * tanh(m * (40e-3 + area / perimeter))
        let base = try #require(analysis.body(contents.features[0].id))
        #expect(abs(base.power - want) < 0.03 * want, "\(base.power) for \(want)")
        // Its tip is cooler than its root, as much as the fin says.
        let pin = try #require(analysis.body(contents.features[1].id))
        // With an adiabatic tip; the real one, losing heat too, is a little cooler.
        let tip = 100 / cosh(m * 40e-3)
        let coolest = try #require(pin.min) - 25
        #expect(coolest < tip && coolest > 0.85 * tip, "\(coolest) for \(tip)")
    }
}

/// The example of `docs/design/thermal.md`: a heater held at 150 °C on a
/// nylon standoff inside a closed aluminum box in air at 25 °C.
@Suite struct ThermalExampleTests {
    @Test func theBoxComesOutAsWarmAsTheHandCalculationSays() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/Thermal.dimensional/model.cadmium")
        let contents = try DocumentContents(script: try String(contentsOf: url, encoding: .utf8))
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        let analysis = try #require(evaluation.thermal)
        #expect(analysis.problem == nil && analysis.converged && analysis.isBalanced, "\(analysis.notes)")
        func body(_ label: String) throws -> ThermalAnalysis.Body {
            try #require(analysis.bodies.first { $0.label == label }, "\(analysis.bodies.map(\.label))")
        }
        let (enclosure, standoff, heater) = (try body("Enclosure"), try body("Standoff"), try body("Heater"))
        let air = try #require(analysis.mediumRange)
        print("Thermal example: box \(enclosure.min!)…\(enclosure.mean!)…\(enclosure.max!) °C, air inside \(air.mean) °C,"
            + " standoff \(standoff.min!)…\(standoff.max!) °C, heater gives \(heater.power) W,"
            + " cells \(analysis.grid.cells) of \(analysis.grid.spacing) mm, \(analysis.iterations) steps")
        // By hand (docs/design/thermal.md): the box 30.99 °C, the air in it
        // 37.42 °C and the heater giving 1.629 W, the standoff a fin
        // between the heater and the box.
        #expect(abs(try #require(enclosure.mean) - 30.99) < 0.05 * 5.99, "\(enclosure.mean ?? .nan)")
        #expect(abs(air.mean - 37.42) < 0.05 * 12.42, "\(air.mean)")
        #expect(abs(heater.power - 1.629) < 0.05 * 1.629, "\(heater.power)")
        // Aluminum spreads it: the box is all within a fraction of a degree.
        let (boxMin, boxMax) = (try #require(enclosure.min), try #require(enclosure.max))
        #expect(boxMax - boxMin < 0.5)
        #expect(standoff.material == .nylon && enclosure.material == .aluminum)
    }
}

/// Heat loads on single faces of a part: held, heated, or given a film.
@Suite struct FaceLoadTests {
    @Test func aFaceLoadIsReadBackAsWritten() throws {
        let text = """
        Bar = box(length = 4, width = 4, height = 30, position = [2, 2, 15], material = "stainless steel")
        Study = thermal(boundary = surfaces, film = 8, resolution = 128) {
          Hot = heat(Bar, faces = [Bar.start], temperature = 100)
          Fan = heat(Bar, faces = [Bar.end, Bar.u_max], film = 50)
          Whole = heat(Bar, film = 0)
        }
        """
        let contents = try DocumentContents(script: text)
        guard case let .heat(hot) = contents.features[2].kind, case let .heat(fan) = contents.features[3].kind,
              case let .heat(whole) = contents.features[4].kind
        else {
            Issue.record("not heat loads")
            return
        }
        #expect(hot.faces.map(\.title) == ["Bar.start"] && hot.load == .temperature(100))
        #expect(fan.faces.count == 2 && fan.load == .film(50))
        #expect(whole.faces.isEmpty && whole.load == .film(0))
        #expect(contents.script.contains("Hot = heat(Bar, faces = [Bar.start], temperature = 100)\n"))
        #expect(contents.script.contains("Fan = heat(Bar, faces = [Bar.end, Bar.u_max], film = 50)\n"))
        #expect(try DocumentContents(script: contents.script).script == contents.script)
        #expect(contents.features[2].faceReferenceList.map(\.title) == ["Bar.start"])
        #expect(throws: ScriptError.self) { try DocumentContents(script: "B = box()\nH = heat(B, film = -2)") }
    }

    /// A stainless bar whose end faces are held at 100 and 0 °C and whose
    /// sides pass nothing: kAΔT/L, L between the middles of the end cells.
    @Test func aBarHeldAtItsEndFacesCarriesKADeltaTOverL() async throws {
        let contents = try DocumentContents(script: """
        Bar = box(length = 4, width = 4, height = 30, position = [2, 2, 15], material = "stainless steel", film = 0)
        Study = thermal(boundary = surfaces, film = 8, resolution = 128) {
          Hot = heat(Bar, faces = [Bar.start], temperature = 100)
          Cold = heat(Bar, faces = [Bar.end], temperature = 0)
        }
        """)
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        for feature in contents.features { #expect(evaluation.states[feature.id]?.error == nil, "\(feature.label)") }
        let analysis = try #require(evaluation.thermal)
        #expect(analysis.problem == nil && analysis.converged && analysis.notes.isEmpty, "\(analysis.notes)")
        let hot = try #require(analysis.face(contents.features[2].id))
        let cold = try #require(analysis.face(contents.features[3].id))
        let length = 30 - analysis.grid.spacing
        let want = 16.2 * 16e-6 * 100 / (length * 1e-3)
        #expect(abs(hot.area - 16) < 0.05 && hot.sides > 0, "\(hot.area)")
        #expect(abs(hot.watts - want) < 0.01 * want && abs(cold.watts + want) < 0.01 * want, "\(hot.watts), \(cold.watts) for \(want)")
        let (hotMean, coldMean) = (try #require(hot.mean), try #require(cold.mean))
        #expect(abs(hotMean - 100) < 1e-9 && abs(coldMean) < 1e-9)
        let bar = try #require(analysis.body(contents.features[0].id))
        #expect(abs(try #require(bar.mean) - 50) < 0.5)
    }

    /// Two watts into the bottom of an aluminum block whose only face that
    /// convects is its top, by a film of its own: ΔT = P/(hA) of the top.
    @Test func powerIntoOneFaceLeavesByTheFaceWithAFilm() async throws {
        let contents = try DocumentContents(script: """
        Block = box(length = 20, width = 20, height = 5, position = [10, 10, 2.5], material = "aluminum", film = 0)
        Study = thermal(ambient = 20, boundary = surfaces, film = 8, resolution = 64) {
          Heater = heat(Block, faces = [Block.start], power = 2)
          Fan = heat(Block, faces = [Block.end], film = 25)
        }
        """)
        let evaluation = await Evaluator().evaluate(contents)
        let analysis = try #require(evaluation.thermal)
        #expect(analysis.problem == nil && analysis.isBalanced, "\(analysis.notes)")
        let block = try #require(analysis.body(contents.features[0].id))
        let want = 20 + 2 / (25 * 400e-6)
        #expect(abs(try #require(block.mean) - want) < 0.01 * (want - 20), "\(block.mean ?? .nan) for \(want)")
        let fan = try #require(analysis.face(contents.features[3].id))
        #expect(abs(fan.watts - 2) < 0.02, "\(fan.watts)")
        #expect(analysis.face(contents.features[2].id)?.watts == 2)
    }

    @Test func aFaceThatIsGoneIsSaid() async throws {
        let contents = try DocumentContents(script: """
        Block = box(length = 20, width = 20, height = 5, position = [10, 10, 2.5])
        Study = thermal(boundary = surfaces) {
          Heater = heat(Block, faces = [Block.nowhere], power = 2)
        }
        """)
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.states[contents.features[2].id]?.error?.contains("no longer a face") == true)
    }
}

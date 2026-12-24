// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

@testable import DimensionalCore
import Foundation
import simd
import Testing

/// The Hole and Pattern tools' own reckoning: a hole said by its standard
/// and size, and a pattern set up from what is selected with numbers that
/// fit what it repeats.
@Suite struct FeatureToolTests {
    // MARK: Holes

    @Test func aRecipeIsCutAsItsTablesSay() throws {
        var hole = Feature.Hole(sketch: UUID(), target: UUID())

        // Clearance for M6, through: ISO 273 medium.
        HoleRecipe(standard: .isoMetric, size: "M6x1", fit: .clearance).apply(to: &hole)
        #expect(hole.diameter == 6.6)
        #expect(hole.depth == nil && hole.point == nil && hole.thread == nil)

        // Tapped M6, 12 deep: the tap drill, the drill's point, and the
        // thread one and a half diameters deep.
        HoleRecipe(standard: .isoMetric, size: "M6x1", fit: .tapped, depth: 12).apply(to: &hole)
        #expect(hole.diameter == 5)
        #expect(hole.depth == 12 && hole.point == 118)
        #expect(hole.thread?.designation == "M6×1-6H")
        #expect(hole.thread?.depth == 9)
        // No cosmetic thread: only the tap drill.
        HoleRecipe(standard: .isoMetric, size: "M6x1", fit: .tapped, depth: 12, cosmeticThread: false).apply(to: &hole)
        #expect(hole.thread == nil && hole.diameter == 5)

        // Counterbored for an M6 socket head: DIN 974-1.
        HoleRecipe(standard: .isoMetric, size: "M6x1", fit: .clearance, mouth: .counterbore).apply(to: &hole)
        guard case let .counterbore(diameter, depth) = hole.mouth else { Issue.record("\(hole.mouth)"); return }
        #expect(diameter == 11 && abs(depth - 6.4) < 1e-9)

        // Countersunk for a 1/4-20 flat head: ASME B18.2.8's normal fit,
        // 9/32, and 82° as wide as ASME B18.3.2's head, inches made
        // millimeters.
        HoleRecipe(standard: .unifiedCoarse, size: "1/4-20 UNC", fit: .clearance, mouth: .countersink).apply(to: &hole)
        #expect(abs(hole.diameter - 0.28125 * 25.4) < 1e-9)
        guard case let .countersink(across, angle) = hole.mouth else { Issue.record("\(hole.mouth)"); return }
        let head = try #require(FastenerCatalog.asmeB18_3_2.size("1/4-20")).width
        #expect(angle == 82 && across >= head && across - head < 0.0254, "\(across / 25.4)")

        // A custom hole is its own diameter.
        HoleRecipe(standard: .custom, drill: 4.2, depth: 8).apply(to: &hole)
        #expect(hole.diameter == 4.2 && hole.depth == 8 && hole.mouth == .plain && hole.thread == nil)
    }

    @Test func aHoleReadsBackAsTheRecipeItWasMadeFrom() {
        let recipes = [
            HoleRecipe(standard: .isoMetric, size: "M6x1", fit: .clearance),
            HoleRecipe(standard: .isoMetric, size: "M8x1.25", fit: .tapped, depth: 16),
            HoleRecipe(standard: .isoMetric, size: "M10x1.25", fit: .tapped, depth: 20),
            HoleRecipe(standard: .unifiedCoarse, size: "1/4-20 UNC", fit: .clearance, mouth: .counterbore),
            HoleRecipe(standard: .unifiedFine, size: "#10-32 UNF", fit: .tapped, depth: 10),
            HoleRecipe(standard: .isoMetric, size: "M4x0.7", fit: .clearance, mouth: .countersink, depth: 5),
            HoleRecipe(standard: .custom, size: "", drill: 3.7, depth: 10),
            // Custom at an M6's clearance is not an M6's hole.
            HoleRecipe(standard: .custom, size: "", drill: 6.6),
        ]
        for recipe in recipes {
            var hole = Feature.Hole(sketch: UUID(), target: UUID())
            recipe.apply(to: &hole)
            let read = HoleRecipe(hole: hole)
            #expect(read.standard == recipe.standard, "\(recipe)")
            #expect(read.size == recipe.size, "\(recipe)")
            #expect(read.fit == recipe.fit, "\(recipe)")
            #expect(read.mouth == recipe.mouth, "\(recipe)")
            #expect(read.depth == recipe.depth, "\(recipe)")
            #expect(abs(read.diameter - recipe.diameter) < 1e-9, "\(recipe)")
        }
    }

    @Test func aHoleKeepsItsMouthSizesAndModeledThread() {
        var recipe = HoleRecipe(standard: .isoMetric, size: "M6x1", fit: .tapped, mouth: .counterdrill, depth: 12)
        recipe.mouthDiameter = 12
        recipe.modeledThread = true
        var hole = Feature.Hole(sketch: UUID(), target: UUID())
        recipe.apply(to: &hole)
        // The diameter given by hand, the standard's depth and angle.
        guard case let .counterdrill(diameter, depth, angle) = hole.mouth else { Issue.record("\(hole.mouth)"); return }
        #expect(diameter == 12 && depth == 6.4 && angle == 90)
        #expect(hole.thread?.isModeled == true)
        let read = HoleRecipe(hole: hole)
        #expect(read.mouth == .counterdrill && read.mouthDiameter == 12 && read.mouthDepth == nil && read.mouthAngle == nil)
        #expect(read.modeledThread)
        // Another size takes the standard's mouth again, and keeps the
        // thread modeled.
        let bigger = read.changed { $0.size = "M8x1.25" }
        #expect(bigger.mouthDiameter == nil && bigger.mouthSizes.diameter == 15)
        var again = hole
        bigger.apply(to: &again)
        #expect(again.thread?.size == "M8x1.25" && again.thread?.isModeled == true)
        // A thread's class and hand stay while it is the same thread.
        hole.thread?.tolerance = "4H"
        hole.thread?.isLeftHanded = true
        HoleRecipe(hole: hole).changed { $0.depth = 20 }.apply(to: &hole)
        #expect(hole.thread?.tolerance == "4H" && hole.thread?.isLeftHanded == true)
    }

    @Test func aHoleMadeCustomIsTheHoleItWasWithEverySizeItsOwn() {
        var hole = Feature.Hole(sketch: UUID(), target: UUID())
        HoleRecipe(standard: .isoMetric, size: "M6x1", fit: .tapped, mouth: .counterbore, depth: 17).apply(to: &hole)
        let tapped = hole
        let custom = HoleRecipe(hole: hole).changed { $0.standard = .custom }
        custom.apply(to: &hole)
        #expect(hole.thread == nil && hole.clearance == nil)
        #expect(hole.diameter == tapped.diameter && hole.depth == 17 && hole.mouth == tapped.mouth && hole.point == tapped.point)
        // Another diameter leaves the rest, unless the mouth is no wider.
        let wider = HoleRecipe(hole: hole).changed { $0.drill = 7.3 }
        #expect(wider.isCustom && wider.diameter == 7.3 && wider.mouthSizes.diameter == 11)
        #expect(wider.changed { $0.drill = 12 }.mouthSizes.diameter == 12 * 1.8)

        // One made for a pin, too.
        let pin = HoleRecipe(standard: .isoMetric, size: "M6x1").changed { $0.make(for: .pin) }
        let loose = pin.changed { $0.take(standard: HoleStandard.custom.id) }
        #expect(loose.isCustom && loose.takes == nil && loose.diameter == pin.diameter && loose.depth == pin.depth)
    }

    @Test func aDiameterGivenByHandStaysWhileTheScrewDoes() {
        var hole = Feature.Hole(sketch: UUID(), target: UUID())
        HoleRecipe(standard: .isoMetric, size: "M6x1", fit: .clearance).apply(to: &hole)
        hole.diameter = 6.8
        let read = HoleRecipe(hole: hole)
        #expect(read.size == "M6x1" && read.changed { $0.depth = 9 }.diameter == 6.8)
        #expect(read.changed { $0.size = "M8x1.25" }.diameter == 9)
        #expect(read.changed { $0.standard = .custom }.diameter == 6.8)
    }

    @Test func theHoleToolSetsTaperReversedAndPoint() {
        var recipe = HoleRecipe(standard: .isoMetric, size: "M6x1", fit: .clearance, mouth: .plain, depth: 12)
        recipe.taper = 3
        recipe.isReversed = true
        recipe.point = nil
        var hole = Feature.Hole(sketch: UUID(), target: UUID())
        recipe.apply(to: &hole)
        #expect(hole.taper == 3 && hole.isReversed && hole.point == nil)
        let read = HoleRecipe(hole: hole)
        #expect(read.taper == 3 && read.isReversed && read.point == nil)
        // Through all, it has no point; made blind again, a drill's.
        var through = read
        through.depth = nil
        through.apply(to: &hole)
        #expect(hole.point == nil)
        #expect(HoleRecipe(hole: hole).point == 118)
        recipe.point = 90
        recipe.apply(to: &hole)
        #expect(hole.point == 90 && HoleRecipe(hole: hole).point == 90)
    }

    @Test func changingWhatAHoleIsForSetsAUsualDepth() {
        let clearance = HoleRecipe(standard: .isoMetric, size: "M8x1.25", fit: .clearance)
        // Tapped holes are blind, two diameters deep.
        let tapped = clearance.changed { $0.fit = .tapped }
        #expect(tapped.depth == 16)
        // Back to clearance goes through.
        #expect(tapped.changed { $0.fit = .clearance }.depth == nil)
        // Another standard takes its nearest size.
        let inch = clearance.changed { $0.standard = .unifiedCoarse }
        #expect(inch.size == "5/16-18 UNC")
        // A size alone keeps the depth that was set.
        var set = tapped
        set.depth = 30
        #expect(set.changed { $0.size = "M10x1.5" }.depth == 30)
        #expect(HoleStandard.isoMetric.sizes.first?.name == "M1.6x0.35")
    }

    @Test func holesPlacedOnAFaceAreDrilledThroughIt() async throws {
        var contents = plate()
        let pad = try #require(contents.features.last)
        let top = Placement.sketchPlane(through: SIMD3(0, 0, 10), normal: SIMD3(0, 0, 1))
        let before = try await volume(of: pad.id, in: contents)
        let made = contents.addHoles(
            at: [SIMD2(10, 10), SIMD2(30, 10)], on: top, face: nil, into: pad.id,
            recipe: HoleRecipe(standard: .isoMetric, size: "M6x1", fit: .clearance)
        )
        let after = try await volume(of: made.hole.id, in: contents)
        let drilled = 2 * Double.pi * 3.3 * 3.3 * 10
        #expect(abs((before - after) - drilled) < drilled * 0.01, "removed \(before - after), expected \(drilled)")
        // The holes are on the plate's body, at its tip.
        #expect(contents.body(containing: pad.id)?.tip == made.hole.id)
    }

    @Test func holesGoAtTheCirclesOfASketchWhateverTheirSize() async throws {
        var contents = plate()
        let pad = try #require(contents.features.last)
        let before = try await volume(of: pad.id, in: contents)
        // Three circles of three sizes on the top face, and a construction
        // circle through them that marks nowhere.
        var marks = Feature.Sketch()
        marks.plane = Placement.sketchPlane(through: SIMD3(0, 0, 10), normal: SIMD3(0, 0, 1))
        marks.add(.circle(center: SIMD2(8, 10), radius: 1))
        marks.add(.circle(center: SIMD2(20, 10), radius: 4))
        marks.add(.circle(center: SIMD2(32, 10), radius: 2.5))
        marks.add(.circle(center: SIMD2(20, 10), radius: 12, construction: true))
        let sketch = contents.add(.sketch(marks), named: "Sketch")
        var recipe = HoleRecipe(standard: .isoMetric, size: "M4x0.7", fit: .clearance)
        recipe.depth = nil
        let made = contents.addHoles(at: sketch.id, into: pad.id, recipe: recipe)
        guard case let .hole(hole) = made.kind else { Issue.record("no hole"); return }
        #expect(hole.sketch == sketch.id && hole.diameter == 4.5)
        let one = Double.pi * 2.25 * 2.25 * 10
        let after = try await volume(of: made.id, in: contents)
        #expect(abs((before - after) - 3 * one) < one * 0.03, "removed \(before - after), expected \(3 * one)")
        // The sketch drives them: a circle moved off the plate takes its
        // hole with it.
        guard let index = contents.features.firstIndex(where: { $0.id == sketch.id }),
              case var .sketch(moved) = contents.features[index].kind else { return }
        moved.geometry[0].center = SIMD2(80, 10)
        contents.features[index].kind = .sketch(moved)
        let fewer = try await volume(of: made.id, in: contents)
        #expect(abs((before - fewer) - 2 * one) < one * 0.03, "removed \(before - fewer), expected \(2 * one)")
    }

    // MARK: Patterns

    @Test func whatIsRepeatedIsWorkedOutFromTheSelection() throws {
        var contents = plate()
        let pad = try #require(contents.features.last)
        var circle = Feature.Sketch()
        circle.plane.position = SIMD3(0, 0, 10)
        circle.add(.circle(center: SIMD2(6, 10), radius: 2))
        let sketch = contents.add(.sketch(circle), named: "Hole")
        let pocketMade = contents.sweep(sketch.id, as: .pocket, onto: pad.id)
        let pocket = try #require(pocketMade)

        // A pocket repeats itself, on the body's tip.
        let features = try #require(contents.patternSubject(of: [pocket.id]))
        #expect(features.target == pocket.id && features.sources == [pocket.id])
        // Its sketch stands for it.
        #expect(contents.patternSubject(of: [sketch.id])?.sources == [pocket.id])
        // The pad starts the body: the whole solid is repeated.
        let whole = try #require(contents.patternSubject(of: [pad.id]))
        #expect(whole.target == pocket.id && whole.sources.isEmpty)
        // Asked to, a pocket's solid is repeated whole.
        #expect(contents.patternSubject(of: [pocket.id], whole: true)?.sources == [])
        // A primitive on its own is a whole solid.
        let ball = contents.add(.sphere(Feature.Sphere()), named: "Ball")
        #expect(contents.patternSubject(of: [ball.id])?.sources == [])
        // Features of two bodies are no one pattern.
        #expect(contents.patternSubject(of: [pocket.id, ball.id]) == nil)
    }

    @Test func aDraftStartsWithNumbersThatFitWhatItRepeats() throws {
        #expect(PatternDraft.roomyStep(for: 4) == 10)
        #expect(PatternDraft.roomyStep(for: 6) == 10)
        #expect(PatternDraft.roomyStep(for: 12) == 20)
        #expect(PatternDraft.roomyStep(for: 30) == 50)
        #expect(PatternDraft.onward(SIMD3(-1, 0, 0)) == SIMD3(1, 0, 0))
        #expect(PatternDraft.onward(SIMD3(0, -2, 1e-12)) == SIMD3(0, 1, 0))

        var contents = plate()
        let pad = try #require(contents.features.last)
        var circle = Feature.Sketch()
        circle.plane.position = SIMD3(0, 0, 10)
        circle.add(.circle(center: SIMD2(6, 10), radius: 2))
        let sketch = contents.add(.sketch(circle), named: "Hole")
        let pocketMade = contents.sweep(sketch.id, as: .pocket, onto: pad.id)
        let pocket = try #require(pocketMade)
        let box = (min: SIMD3<Double>(0, 0, 0), max: SIMD3<Double>(40, 20, 10))

        let linear = try #require(contents.patternDraft(.linear, of: [pocket.id], solidBox: box))
        // The circle is 4 across: copies 10 apart, along the sketch's X.
        #expect(linear.direction == SIMD3(1, 0, 0) && linear.spacing == 10)
        #expect(isClose(SIMD2(linear.center.x, linear.center.y), SIMD2(6, 10)))
        #expect(linear.offsets.count == 2)
        #expect(simd_length(linear.runEnd - SIMD3(26, 10, 10)) < 1e-9)

        // Round the middle of the plate, about its sketch's normal, six to
        // a whole turn.
        let polar = try #require(contents.patternDraft(.polar, of: [pocket.id], solidBox: box))
        #expect(polar.axis == SIMD3(0, 0, 1) && polar.origin == SIMD3(20, 10, 5))
        #expect(polar.angleBetween == 60)
        var part = polar
        part.sweep = 90
        part.polarCount = 4
        #expect(part.angleBetween == 30)

        // A mirror of the whole plate is joined to it; kept apart, it is a Mirror.
        var mirror = try #require(contents.patternDraft(.mirror, of: [pad.id], solidBox: box))
        guard case .mirrored = mirror.kindOfFeature else { Issue.record("\(mirror.kindOfFeature)"); return }
        mirror.joinsMirror = false
        guard case .mirror = mirror.kindOfFeature else { Issue.record("\(mirror.kindOfFeature)"); return }
    }

    @Test func aDraftBuildsTheCopiesItShows() async throws {
        var contents = plate()
        let pad = try #require(contents.features.last)
        var circle = Feature.Sketch()
        circle.plane.position = SIMD3(0, 0, 10)
        circle.add(.circle(center: SIMD2(6, 10), radius: 2))
        let sketch = contents.add(.sketch(circle), named: "Hole")
        let pocketMade = contents.sweep(sketch.id, as: .pocket, onto: pad.id)
        let pocket = try #require(pocketMade)
        let box = (min: SIMD3<Double>(0, 0, 0), max: SIMD3<Double>(40, 20, 10))
        let one = try await volume(of: pocket.id, in: contents)
        let bore = try await volume(of: pad.id, in: contents) - one

        var draft = try #require(contents.patternDraft(.linear, of: [pocket.id], solidBox: box))
        draft.formulas = ["instances": "3", "nothing": "1"]
        let shell = Feature(name: "LinearPattern", kind: draft.kindOfFeature)
        let patterned = draft.contents(adding: shell, to: contents)
        // Only formulas of numbers it has are kept.
        #expect(patterned.features.last?.formulas == ["instances": "3"])
        let three = try await volume(of: shell.id, in: patterned)
        #expect(abs((one - three) - 2 * bore) < bore * 0.02)

        // Polar: four round the plate's middle, a whole turn.
        draft = try #require(contents.patternDraft(.polar, of: [pocket.id], solidBox: box))
        draft.polarCount = 2
        let polar = Feature(name: "PolarPattern", kind: draft.kindOfFeature)
        let turned = try await volume(of: polar.id, in: draft.contents(adding: polar, to: contents))
        #expect(abs((one - turned) - bore) < bore * 0.02)

        // The whole plate mirrored across a plane beside it: twice the solid.
        var mirror = try #require(contents.patternDraft(.mirror, of: [pad.id], solidBox: box))
        mirror.planeOrigin = SIMD3(-1, 0, 0)
        let mirrored = Feature(name: "Mirrored", kind: mirror.kindOfFeature)
        let doubled = try await volume(of: mirrored.id, in: mirror.contents(adding: mirrored, to: contents))
        #expect(abs(doubled - 2 * one) < one * 0.01)
    }

    @Test func aStraightEdgeGivesItsDirection() throws {
        func vertex(_ x: Float, _ y: Float, _ z: Float) -> DimensionalVertex {
            DimensionalVertex(position: SIMD3(x, y, z), normal: SIMD3(0, 0, 1))
        }
        // Edge 1 is a line in three pieces, edge 2 a bent line.
        let mesh = DimensionalMesh(
            vertices: [vertex(0, 0, 0), vertex(1, 1, 0), vertex(2, 2, 0), vertex(3, 3, 0), vertex(0, 0, 1), vertex(1, 0, 1), vertex(1, 1, 1)],
            indices: [], edgeIndices: [0, 1, 1, 2, 2, 3, 4, 5, 5, 6], edgeIDs: [1, 1, 1, 2, 2]
        )
        let line = try #require(mesh.line(ofEdge: 1))
        #expect(abs(abs(simd_dot(line.direction, simd_normalize(SIMD3(1, 1, 0)))) - 1) < 1e-9)
        #expect(simd_length(line.point - SIMD3(1.5, 1.5, 0)) < 1e-9)
        #expect(abs(line.length - 3 * 2.0.squareRoot()) < 1e-6)
        #expect(mesh.line(ofEdge: 2) == nil)
        #expect(mesh.line(ofEdge: 3) == nil)
    }

    // MARK: Helpers

    /// A plate 40 × 20 × 10 padded from a sketch on XY.
    private func plate() -> DocumentContents {
        var contents = DocumentContents()
        var outline = Feature.Sketch()
        let corners = [SIMD2(0.0, 0), SIMD2(40, 0), SIMD2(40, 20), SIMD2(0, 20)]
        for index in 0..<4 { outline.add(.line(from: corners[index], to: corners[(index + 1) % 4])) }
        let sketch = contents.add(.sketch(outline), named: "Sketch")
        var extrude = Feature.Extrude(sketch: sketch.id)
        extrude.extent = .length(10)
        contents.add(.extrude(extrude), named: "Pad")
        return contents
    }

    private func volume(of id: UUID, in contents: DocumentContents) async throws -> Double {
        let evaluation = await Evaluator().evaluate(contents)
        let state = try #require(evaluation.states[id])
        if let error = state.error { throw KernelError(error) }
        return try #require(state.info?.volume)
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

@testable import DimensionalCore
import Foundation
import simd
import Testing

/// A drawing that dimensions itself gives what drives its bodies: the
/// sketches' driving dimensions and the sweeps' lengths, each once on the
/// view that shows it true, and nothing read off the lines besides.
@Suite struct DrawingIntentTests {
    /// A plate 40 by 20 drawn on XY and padded 5, with a hole placed from
    /// the origin of a sketch on its top, cut through, and a corner rounded.
    static let bracket = """
    @settings(defaultLengthUnit = mm)

    Bracket = body() {
      outline = sketch(on = XY) {
        bottom = line(start = [0, 0], end = [38, 1])
        right = line(start = [38, 1], end = [41, 19])
        top = line(start = [41, 19], end = [1, 22])
        left = line(start = [1, 22], end = [0, 0])
        coincident([bottom.end, right.start])
        coincident([right.end, top.start])
        coincident([top.end, left.start])
        coincident([left.end, bottom.start])
        coincident([bottom.start, ORIGIN])
        horizontal(bottom)
        horizontal(top)
        vertical(left)
        vertical(right)
        horizontalDistance([bottom.start, bottom.end], var 40 <= plate width)
        verticalDistance([bottom.start, top.end], 20)
      }
      plate = extrude(outline, length = 5)
      hole = sketch(on = offsetPlane(XY, offset = 5)) {
        c = circle(center = [10, 10], radius = 3)
        diameter(c, 8)
        horizontalDistance([ORIGIN, c.center], 12)
        verticalDistance([ORIGIN, c.center], 10)
      }
      bore = extrudeCut(hole)
      rounded = fillet(radius = 2, edges = [edge(plate.bottom, plate.right)])
    }
    """

    private func sources(_ contents: DocumentContents, of names: [String]) async throws -> [DrawingSource] {
        let evaluator = Evaluator()
        let evaluation = await evaluator.evaluate(contents)
        #expect(evaluation.failures == 0)
        let ids = names.compactMap { name in contents.features.first { $0.name == name }?.id }
        #expect(ids.count == names.count)
        return await evaluator.drawingSources(ids, in: contents)
    }

    private func said(by drawing: Drawing, in geometry: DrawingGeometry) -> [String: [String]] {
        var said = [String: [String]]()
        for dimension in drawing.dimensions {
            guard let view = drawing.view(dimension.view), let measure = geometry.measure(dimension, on: view) else { continue }
            said[view.name, default: []].append(Drawing.text(of: dimension, measuring: measure))
        }
        return said.mapValues { $0.sorted() }
    }

    @Test func theDriversAreReadFromTheHistory() async throws {
        let contents = try DocumentContents(script: Self.bracket)
        let sources = try await sources(contents, of: ["rounded"])
        let drivers = try #require(sources.first?.drivers)
        // Two of the outline's, the pad's length, three of the hole's, and
        // the fillet's radius; a cut right through has no length.
        #expect(drivers.map(\.id) == [
            "outline/DistanceX(0.1,0.2)", "outline/DistanceY(0.1,2.2)", "plate/length",
            "hole/Diameter(0.0)", "hole/DistanceX(-1.1,0.3)", "hole/DistanceY(-1.1,0.3)", "rounded/size",
        ])
        #expect(drivers.map(\.value) == [40, 20, 5, 8, 12, 10, 2])
        let width = drivers[0]
        #expect(width.valueName == "plate width")
        // Its ends lie on the faces swept from the lines that meet there.
        #expect(width.ends[0].faces.sorted() == ["plate.bottom", "plate.left"])
        #expect(width.ends[1].faces.sorted() == ["plate.bottom", "plate.right"])
        // The hole's sketch is held off the plate's top, at its origin.
        #expect(drivers[4].ends[0].isOrigin)
        #expect(simd_distance(drivers[4].ends[0].at, SIMD3(0, 0, 5)) < 1e-9)
        #expect(simd_distance(drivers[3].ends[0].at, SIMD3(12, 10, 5)) < 1e-6)
    }

    @Test func eachDriverGoesOnceOnTheViewThatShowsItTrue() async throws {
        var contents = try DocumentContents(script: Self.bracket)
        let sources = try await sources(contents, of: ["rounded"])
        var drawing = contents.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 5))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        let said = said(by: drawing, in: geometry)
        // From above, the outline and the hole as they were drawn, and the
        // rounded corner; from the front the pad's length; and nothing
        // else, not the overall sizes the lines would have given.
        #expect(said["top"] == ["10", "12", "20", "40", "R2", "⌀8"])
        #expect(said["front"] == ["5"])
        #expect(said["right"] == nil)
        #expect(said["isometric"] == nil)
        #expect(drawing.dimensions.count == 7)
        #expect(drawing.dimensions.first { $0.driver == "rounded/size" }?.name == "fillet")
        #expect(drawing.dimensions.allSatisfy { $0.driver != nil })
        // Held by the edges named after the sketch's lines, so that they follow.
        let width = try #require(drawing.dimensions.first { $0.driver == "outline/DistanceX(0.1,0.2)" })
        #expect(width.name == "plateWidth")
        #expect(width.anchors.allSatisfy { if case .edge = $0 { true } else { false } })
        #expect(drawing.driversNotShown(in: geometry).isEmpty)
    }

    @Test func aDriverNoViewShowsTrueIsLeftOffAndSaidToBe() async throws {
        var contents = try DocumentContents(script: Self.bracket)
        let sources = try await sources(contents, of: ["rounded"])
        var drawing = contents.addDrawing(of: sources.map(\.feature), projections: [.front], extents: SIMD3(40, 20, 5))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        // From the front, what runs across or up it; not what runs toward it,
        // and not the hole, which it sees edge on.
        #expect(said(by: drawing, in: geometry)["front"] == ["12", "40", "5"])
        #expect(drawing.driversNotShown(in: geometry).map(\.id) == [
            "outline/DistanceY(0.1,2.2)", "hole/Diameter(0.0)", "hole/DistanceY(-1.1,0.3)", "rounded/size",
        ])
    }

    @Test func automaticDimensionsFollowTheHistory() async throws {
        var contents = try DocumentContents(script: Self.bracket)
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let rounded = try #require(contents.features.first { $0.name == "rounded" })
        var drawing = contents.addDrawing(of: [rounded.id], extents: SIMD3(40, 20, 5))
        drawing.isAutomatic = true
        let before = DrawingGeometry.build(
            drawing, sources: await evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents)
        )
        let first = drawing.resolved(in: before)
        #expect(said(by: first, in: before)["front"] == ["5"])

        // A thinner plate: the same dimension, by the same id, says so. (A
        // thicker one would leave the hole, cut down from the old top,
        // blind from below: another hole.)
        let index = try #require(contents.features.firstIndex { $0.name == "plate" })
        guard case var .extrude(extrude) = contents.features[index].kind else { return }
        extrude.extent = .length(3)
        contents.features[index].kind = .extrude(extrude)
        _ = await evaluator.evaluate(contents)
        let after = DrawingGeometry.build(
            drawing, sources: await evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents),
            reusing: before
        )
        let second = drawing.resolved(in: after)
        #expect(said(by: second, in: after)["front"] == ["3"])
        #expect(Set(first.dimensions.map(\.id)) == Set(second.dimensions.map(\.id)))
    }

    @Test func aSolidWithNoHistoryIsStillDimensionedFromItsLines() async throws {
        let text = Self.bracket + "\nblock = box(length = 10, width = 10, height = 10, position = [65, 5, 5])\n"
        var contents = try DocumentContents(script: text)
        let sources = try await sources(contents, of: ["rounded", "block"])
        #expect(sources.count == 2)
        // Its sizes are given, as ones no dimension is made from.
        #expect(!sources[1].drivers.isEmpty && sources[1].drivers.allSatisfy(\.isOutline))
        var drawing = contents.addDrawing(of: sources.map(\.feature), extents: SIMD3(70, 20, 10))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        #expect(geometry.drivers[1].isEmpty && geometry.outlineSizes[1].count == sources[1].drivers.count)
        drawing.dimensionAutomatically(in: geometry)
        #expect(drawing.dimensions.filter { $0.driver != nil }.count == 7)
        #expect(drawing.dimensions.contains { $0.driver == nil })
    }

    /// The plate alone, padded from its outline, with its body's braces
    /// still open for more to be made on it.
    static let plateOpen = bracket.components(separatedBy: "\n  hole = sketch").first!

    /// What a drawing of the feature `last` says on each view.
    private func dimensioned(
        _ text: String, last: String, ordinates: Drawing.Ordinates = .init()
    ) async throws -> (Drawing, DrawingGeometry, [String: [String]]) {
        let contents = try DocumentContents(script: text)
        let sources = try await sources(contents, of: [last])
        var copy = contents
        var drawing = copy.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 5))
        drawing.ordinates = ordinates
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        return (drawing, geometry, said(by: drawing, in: geometry))
    }

    /// What the ordinates of a drawing say on each view.
    private func ordinates(of drawing: Drawing, in geometry: DrawingGeometry) -> [String: [String]] {
        var said = [String: [String]]()
        for dimension in drawing.dimensions where dimension.isOrdinate {
            guard let view = drawing.view(dimension.view), let measure = geometry.measure(dimension, on: view) else { continue }
            let way = dimension.kind == .horizontal ? "across" : "up"
            said["\(view.name) \(way)", default: []].append(Drawing.text(of: dimension, measuring: measure))
        }
        return said.mapValues { $0.sorted() }
    }

    /// The plate with a notch 6 wide and 4 deep cut in its top, which
    /// nothing places.
    static let notched = plateOpen + """

      notch = sketch(on = offsetPlane(XY, offset = 5)) {
        bottom = line(start = [20, 8], end = [26, 8])
        right = line(start = [26, 8], end = [26, 12])
        top = line(start = [26, 12], end = [20, 12])
        left = line(start = [20, 12], end = [20, 8])
        coincident([bottom.end, right.start])
        coincident([right.end, top.start])
        coincident([top.end, left.start])
        coincident([left.end, bottom.start])
        horizontalDistance([bottom.start, bottom.end], 6)
        verticalDistance([left.end, left.start], 4)
      }
      pocket = extrudeCut(notch, length = 2)
    }
    """

    @Test func aDrawingCanStillBeDimensionedFromItsLinesAlone() async throws {
        var contents = try DocumentContents(script: Self.bracket)
        let sources = try await sources(contents, of: ["rounded"])
        var drawing = contents.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 5))
        drawing.dimensionsFrom = .shapes
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        // As before the history was known: overall sizes, and none driven.
        #expect(drawing.dimensions.allSatisfy { $0.driver == nil })
        #expect(said(by: drawing, in: geometry).values.flatMap { $0 }.contains("40"))
        #expect(drawing.driversNotShown(in: geometry).isEmpty)
        drawing.isAutomatic = true
        drawing.dimensions = []
        contents.drawings = [drawing]
        let read = try DocumentContents(script: contents.script)
        #expect(contents.script.contains("dimensionsFrom = shapes"))
        #expect(read.drawings.first?.dimensionsFrom == .shapes)
    }

    @Test func aDimensionToTheOriginFollowsThePartAndIsWrittenSo() async throws {
        let (owned, geometry, _) = try await dimensioned(Self.bracket, last: "rounded")
        // The hole's place from the origin of its sketch, which is the plate's.
        let across = try #require(owned.dimensions.first { $0.driver == "hole/DistanceX(-1.1,0.3)" })
        #expect(across.anchors.first == .origin)
        let view = try #require(owned.view(across.view))
        guard case let .linear(_, from, to)? = geometry.measure(across, on: view) else {
            Issue.record("the dimension to the origin measures nothing")
            return
        }
        #expect(abs(abs(to.at - from.at) - 12) < 1e-6)
        // Kept by hand, it is written as `origin` and read back.
        var contents = try DocumentContents(script: Self.bracket)
        var kept = owned
        kept.isAutomatic = false
        kept.dimensions = [across]
        kept.sources = try [#require(contents.features.first { $0.name == "rounded" }).id]
        contents.drawings = [kept]
        let script = contents.script
        #expect(script.contains("between = [ORIGIN"))
        let read = try DocumentContents(script: script)
        #expect(read.drawings.first?.dimensions.first?.anchors.first == .origin)
    }

    @Test func aDriverNotShownSaysWhichViewWouldShowIt() async throws {
        var contents = try DocumentContents(script: Self.bracket)
        let sources = try await sources(contents, of: ["rounded"])
        let drawing = contents.addDrawing(of: sources.map(\.feature), projections: [.front], extents: SIMD3(40, 20, 5))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        let missing = drawing.driversNotShown(in: geometry)
        let height = try #require(missing.first { $0.id == "outline/DistanceY(0.1,2.2)" })
        // Drawn on XY: the view from above sees it as it was drawn.
        #expect(drawing.viewToAdd(showing: height) == .top)
        let hole = try #require(missing.first { $0.id == "hole/Diameter(0.0)" })
        #expect(drawing.viewToAdd(showing: hole) == .top)
        let fillet = try #require(missing.first { $0.id == "rounded/size" })
        #expect(drawing.viewToAdd(showing: fillet) == nil)
    }

    @Test func ordinatesAreOffUnlessAskedFor() async throws {
        let (drawing, _, _) = try await dimensioned(Self.notched, last: "pocket")
        #expect(!drawing.dimensions.contains { $0.isOrdinate })
    }

    @Test func ordinatesPlaceOnlyWhatTheDesignLeavesUnplaced() async throws {
        let (drawing, geometry, said) = try await dimensioned(
            Self.notched, last: "pocket", ordinates: .init(isOn: true)
        )
        // The notch's sizes are its sketch's; one figure each way, at its
        // side nearer the origin, places it. The plate, tied to the origin
        // by its own sizes, has none.
        #expect(ordinates(of: drawing, in: geometry) == ["top across": ["0", "20"], "top up": ["0", "8"]])
        #expect(said["top"]?.contains("6") == true)
        #expect(said["top"]?.contains("4") == true)
        // They count from the origin.
        let figure = try #require(drawing.dimensions.first { $0.isOrdinate && $0.name.hasPrefix("xOrdinate") })
        #expect(figure.anchors.first == .origin)
    }

    @Test func aDesignTiedToItsOriginWantsNoOrdinates() async throws {
        let (drawing, _, _) = try await dimensioned(Self.bracket, last: "rounded", ordinates: .init(isOn: true))
        #expect(!drawing.dimensions.contains { $0.isOrdinate })
    }

    @Test func aViewCanTurnOrdinatesOffAndTheDatumCanBeTheCorner() async throws {
        var contents = try DocumentContents(script: Self.notched)
        let sources = try await sources(contents, of: ["pocket"])
        var drawing = contents.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 5))
        drawing.ordinates = .init(isOn: true, datum: .corner)
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        #expect(ordinates(of: drawing, in: geometry) == ["top across": ["0", "20"], "top up": ["0", "8"]])
        let figure = try #require(drawing.dimensions.first { $0.isOrdinate })
        #expect(figure.anchors.first.map { if case .side = $0 { true } else { false } } == true)

        let top = try #require(drawing.view(showing: .top))
        drawing.views[try #require(drawing.views.firstIndex { $0.id == top.id })].ordinates = false
        drawing.dimensionAutomatically(in: geometry)
        #expect(ordinates(of: drawing, in: geometry).isEmpty)

        // All of it is saved, and read back.
        drawing.isAutomatic = true
        drawing.dimensions = []
        contents.drawings = [drawing]
        let script = contents.script
        #expect(script.contains("ordinates = true"))
        #expect(script.contains("ordinatesFrom = corner"))
        #expect(script.contains("ordinates = false"))
        let read = try DocumentContents(script: script)
        #expect(read.drawings.first?.ordinates == drawing.ordinates)
        #expect(read.drawings.first?.view(showing: .top)?.ordinates == false)
        #expect(read.script == script)
    }

    @Test func ordinatesCanBeAddedOnceToADrawingDimensionedByHand() async throws {
        var (drawing, geometry, _) = try await dimensioned(Self.notched, last: "pocket")
        #expect(!drawing.isAutomatic)
        let before = drawing.dimensions.count
        #expect(drawing.addOrdinates(in: geometry) == 4)
        #expect(drawing.dimensions.count == before + 4)
        #expect(!drawing.ordinates.isOn)
        #expect(ordinates(of: drawing, in: geometry) == ["top across": ["0", "20"], "top up": ["0", "8"]])
    }

    /// The plate drilled, with its body's braces still open.
    static let drilledOpen = plateOpen + """

      marks = sketch(on = offsetPlane(XY, offset = 5)) {
        a = circle(center = [8, 10], radius = 1)
        b = circle(center = [30, 10], radius = 1)
        horizontalDistance([ORIGIN, a.center], 8)
        verticalDistance([ORIGIN, a.center], 10)
        horizontalDistance([a.center, b.center], 22)
      }
      drill = hole(marks, diameter = 4, extent = throughAll)
    """

    static let drilled = drilledOpen + "\n}\n"

    @Test func holesAreSizedOnceForAllOfThemAndPlacedAsTheirSketchHasThem() async throws {
        let (drawing, _, said) = try await dimensioned(Self.drilled, last: "drill")
        // The hole's own diameter, once with how many; where its sketch
        // puts the holes; nothing of the circles' own sizes in the sketch.
        #expect(said["top"] == ["10", "20", "22", "2× ⌀4", "40", "8"])
        #expect(said["front"] == ["5"])
        #expect(drawing.dimensions.allSatisfy { $0.driver != nil })
    }

    @Test func aPatternsCopiesAreCountedAndItsSpacingGiven() async throws {
        let text = Self.drilledOpen + "\n  row = linearPattern([drill], instances = 2, spacing = 6, axis = [0, 1, 0])\n}\n"
        let (drawing, _, said) = try await dimensioned(text, last: "row")
        // Two holes, twice: four. From one copy to the next, 6.
        #expect(said["top"] == ["10", "20", "22", "40", "4× ⌀4", "6", "8"])
        #expect(drawing.dimensions.contains { $0.driver == "row/firstSpacing" })
    }

    @Test func circlesMadeEqualAreSizedOnce() async throws {
        let text = Self.plateOpen + """

          pins = sketch(on = offsetPlane(XY, offset = 5)) {
            a = circle(center = [10, 10], radius = 2)
            b = circle(center = [30, 10], radius = 2)
            diameter(a, 6)
            equalRadius([a, b])
            horizontalDistance([ORIGIN, a.center], 10)
            verticalDistance([ORIGIN, a.center], 10)
            horizontalDistance([ORIGIN, b.center], 30)
          }
          bores = extrudeCut(pins)
        }
        """
        let (_, _, said) = try await dimensioned(text, last: "bores")
        #expect(said["top"] == ["10", "10", "20", "2× ⌀6", "30", "40"])
    }

    @Test func aCylinderInASketchedBodyIsSizedAndPlacedByItsOwnNumbers() async throws {
        let text = Self.plateOpen + """

          post = cylinder(radius = 3, height = 5, position = [30, 10, 2.5], union = false)
          bored = cut(post)
        }
        """
        let (drawing, _, said) = try await dimensioned(text, last: "bored")
        // Its diameter, and where it stands from the origin; its height is
        // the plate's, said once.
        #expect(said["top"] == ["10", "20", "30", "40", "⌀6"])
        #expect(said["front"] == ["5"])
        // The bore it leaves is a hole, and called out as one.
        #expect(drawing.dimensions.contains { $0.kind == .hole })
    }

    @Test func aNamedValueCanBeSaidUnderTheSizeOrInItsPlace() async throws {
        var contents = try DocumentContents(script: Self.bracket)
        let sources = try await sources(contents, of: ["rounded"])
        var drawing = contents.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 5))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        let width = try #require(drawing.dimensions.first { $0.driver == "outline/DistanceX(0.1,0.2)" })
        #expect(width.valueName == "plate width")
        func labels(_ names: Drawing.ValueNames) -> [String] {
            var shown = drawing
            shown.valueNames = names
            return shown.rendered(geometry).labels.filter { $0.view == width.id }.map(\.text)
        }
        #expect(labels(.none) == ["40"])
        #expect(labels(.under) == ["40", "plate width"])
        #expect(labels(.only) == ["plate width"])
        // Saying names is said in the drawing's text, and is read back.
        var named = drawing
        named.valueNames = .under
        named.dimensions.removeAll { $0.kind == .hole }
        contents.drawings = [named]
        let script = contents.script
        #expect(script.contains("valueNames = under"))
        let read = try DocumentContents(script: script)
        #expect(read.drawings.first?.valueNames == .under)
    }

    @Test func aChamferIsGivenByItsDistanceWhereItIsSeenEndOn() async throws {
        let text = Self.plateOpen + "\n  eased = chamfer(length = 1, edges = [edge(plate.end, plate.bottom)])\n}\n"
        let (drawing, _, said) = try await dimensioned(text, last: "eased")
        let chamfer = try #require(drawing.dimensions.first { $0.driver == "eased/size" })
        #expect(chamfer.name == "chamfer")
        let view = try #require(drawing.view(chamfer.view))
        #expect(said[view.name]?.contains("1 × 45°") == true)
    }

    /// A disc 30 across and 4 thick with a hole 10 across through its
    /// middle, with its body's braces still open.
    static let discOpen = """
    @settings(defaultLengthUnit = mm)

    Base = body() {
      round = sketch(on = XY) {
        rim = circle(center = [0, 0], radius = 15)
        diameter(rim, 30)
      }
      disc = extrude(round, length = 4)
      middle = sketch(on = offsetPlane(XY, offset = 4)) {
        c = circle(center = [0, 0], radius = 5)
        diameter(c, 10)
      }
      bore = extrudeCut(middle)
    """

    @Test func aChamferRoundARimIsGivenFromTheSideBetweenTheRimsItLeaves() async throws {
        let text = Self.discOpen + "\n  eased = chamfer(length = 1.5, edges = [edge(disc.end, disc.rim)])\n}\n"
        var contents = try DocumentContents(script: text)
        let sources = try await sources(contents, of: ["eased"])
        var drawing = contents.addDrawing(of: sources.map(\.feature), extents: SIMD3(30, 30, 4))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        let said = said(by: drawing, in: geometry)
        let chamfer = try #require(drawing.dimensions.first { $0.driver == "eased/size" })
        #expect(chamfer.name == "chamfer")
        #expect(chamfer.anchors.count == 2)
        let view = try #require(drawing.view(chamfer.view))
        // A view from the side, where the disc's axis is up the sheet.
        #expect(view.projection == .front || view.projection == .right)
        #expect(chamfer.kind == .vertical)
        #expect(said[view.name]?.contains("1.5 × 45°") == true)
        #expect(!drawing.driversNotShown(in: geometry).contains { $0.id == "eased/size" })

        // Written and read back, it says the same.
        contents.drawings = [drawing]
        #expect(contents.script.contains("chamfer = 45deg"))
        let read = try DocumentContents(script: contents.script)
        #expect(read.drawings.first?.dimensions.first { $0.name == chamfer.name }?.chamferAngle == 45)
    }

    @Test func aChamferRoundTheMouthOfABoreIsBehindThePartFromTheSide() async throws {
        let text = Self.discOpen + "\n  eased = chamfer(length = 1, edges = [edge(disc.end, bore.c)])\n}\n"
        let (drawing, geometry, _) = try await dimensioned(text, last: "eased")
        #expect(!drawing.dimensions.contains { $0.driver == "eased/size" })
        #expect(drawing.driversNotShown(in: geometry).contains { $0.id == "eased/size" })
    }
}

extension DrawingIntentTests {
    @Test func whatTheHistorySaysASizeMayBeOutByIsWrittenAfterIt() async throws {
        let script = Self.bracket
            .replacingOccurrences(
                of: "horizontalDistance([bottom.start, bottom.end], var 40 <= plate width)",
                with: "horizontalDistance([bottom.start, bottom.end], var 40 ± 0.1 <= plate width)"
            )
            .replacingOccurrences(of: "extrude(outline, length = 5)", with: "extrude(outline, length = 5 ± 0.05)")
            .replacingOccurrences(of: "diameter(c, 8)", with: "diameter(c, 8 ±[+0.02, -0.01])")
        var contents = try DocumentContents(script: script)
        let evaluator = Evaluator()
        let evaluation = await evaluator.evaluate(contents)
        #expect(evaluation.failures == 0)
        let rounded = try #require(contents.features.first { $0.name == "rounded" })
        let sources = await evaluator.drawingSources([rounded.id], in: contents)
        let drivers = try #require(sources.first?.drivers)
        #expect(drivers.first { $0.id == "plate/length" }?.tolerance == SizeTolerance(0.05))
        #expect(drivers.first { $0.id == "outline/DistanceX(0.1,0.2)" }?.tolerance == SizeTolerance(0.1))
        #expect(drivers.first { $0.id == "hole/Diameter(0.0)" }?.tolerance == SizeTolerance(upper: 0.02, lower: 0.01))
        var drawing = contents.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 5))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        let said = said(by: drawing, in: geometry)
        #expect(said["front"] == ["5 ±0.05"])
        #expect(said["top"] == ["10", "12", "20", "40 ±0.1", "R2", "⌀8 +0.02/−0.01"])
    }

    @Test func whatAValueMayBeOutByReachesTheSizesThatFollowIt() async throws {
        let script = Self.bracket
            .replacingOccurrences(of: "extrude(outline, length = 5)", with: "extrude(outline, length = var 5 <= plate width / 8)")
            .replacingOccurrences(of: "diameter(c, 8)", with: "diameter(c, var 8 <= bore)")
        var contents = try DocumentContents(script: script)
        contents.values = "plate width = 40 ± 0.4 mm\nbore = 8 ±[+0.02, -0.0] mm\n"
        #expect(!contents.resolveValues().hasProblems)
        let evaluator = Evaluator()
        let evaluation = await evaluator.evaluate(contents)
        #expect(evaluation.failures == 0)
        let rounded = try #require(contents.features.first { $0.name == "rounded" })
        let sources = await evaluator.drawingSources([rounded.id], in: contents)
        var drawing = contents.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 5))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        // The plate's width is the value's, its thickness an eighth of it
        // and out by an eighth as much, and the hole only ever over.
        let said = said(by: drawing, in: geometry)
        #expect(said["front"] == ["5 ±0.05"])
        #expect(said["top"] == ["10", "12", "20", "40 ±0.4", "R2", "⌀8 +0.02/−0"])
        // A drawing's dimension keeps it as any other, and the document's
        // text says nothing of it: it is in the values.
        #expect(drawing.dimensions.allSatisfy { $0.tolerance?.follows != true })
        let written = contents.script
        #expect(written.contains("length = var 5 <= plate width / 8") && written.contains("var 8 <= bore)"))
        #expect(written.contains("var 40 <= plate width)"))
        // What a field opened over the size offers is the number alone.
        let width = try #require(drawing.dimensions.first { $0.tolerance == SizeTolerance(0.4) })
        let figure = try #require(contents.figure(of: width, on: drawing, in: geometry))
        #expect(figure.tolerance?.follows == true && drawing.figures.entryText(of: figure) == "40")
    }
}

extension DrawingIntentTests {
    /// A plate with a step out of one corner, drawn on XY and padded 5,
    /// with a hole cut through it. Its outline keeps four reference
    /// dimensions: across the step and up it, which the part has edges
    /// for; from a construction line to the right side, which it has not;
    /// and along the top, which the width across the bottom already says.
    /// The step's keeps a number that is not what it measures.
    static let stepped = """
    @settings(defaultLengthUnit = mm)

    Stepped = body() {
      outline = sketch(on = XY) {
        bottom = line(start = [0, 0], end = [40, 0])
        right = line(start = [40, 0], end = [40, 10])
        tread = line(start = [40, 10], end = [25, 10])
        riser = line(start = [25, 10], end = [25, 20])
        top = line(start = [25, 20], end = [0, 20])
        left = line(start = [0, 20], end = [0, 0])
        mid = line(start = [12, -5], end = [12, 25], construction = true)
        coincident([bottom.end, right.start])
        coincident([right.end, tread.start])
        coincident([tread.end, riser.start])
        coincident([riser.end, top.start])
        coincident([top.end, left.start])
        coincident([left.end, bottom.start])
        coincident([bottom.start, ORIGIN])
        horizontal(bottom)
        horizontal(tread)
        horizontal(top)
        vertical(right)
        vertical(riser)
        vertical(left)
        vertical(mid)
        horizontalDistance([bottom.start, bottom.end], 40)
        verticalDistance([bottom.start, top.end], 20)
        horizontalDistance([bottom.start, riser.start], 25)
        verticalDistance([bottom.start, tread.start], 10)
        horizontalDistance([riser.start, right.end], 99, reference = true)
        verticalDistance([tread.end, top.start], 10, reference = true)
        horizontalDistance([mid.start, bottom.end], 28, reference = true)
        horizontalDistance([top.end, top.start], 25, reference = true)
      }
      plate = extrude(outline, length = 5)
      hole = sketch(on = offsetPlane(XY, offset = 5)) {
        c = circle(center = [8, 6], radius = 4)
        diameter(c, 8)
        radius(c, 4, reference = true)
        horizontalDistance([ORIGIN, c.center], 8)
        verticalDistance([ORIGIN, c.center], 6)
      }
      bore = extrudeCut(hole)
    }
    """

    @Test func aSketchsReferenceDimensionsGoOnInBracketsWhereThePartHasTheirEdges() async throws {
        var contents = try DocumentContents(script: Self.stepped)
        let sources = try await sources(contents, of: ["bore"])
        let read = try #require(sources.first?.drivers)
        // Read with the rest and told apart; none is a number to set.
        let references = read.filter(\.isReference)
        #expect(references.map(\.id) == [
            "outline/DistanceX(3.1,1.2)", "outline/DistanceY(2.2,4.1)", "outline/DistanceX(6.1,0.2)",
            "outline/DistanceX(4.2,4.1)", "hole/Radius(0.0)",
        ])
        #expect(references.allSatisfy { $0.source == nil })
        // As the sketch measures now, and not the number it was left with.
        #expect(references.map { ($0.value * 1e6).rounded() / 1e6 } == [15, 10, 28, 25, 4])

        var drawing = contents.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 5))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        #expect(geometry.allDrivers.allSatisfy { !$0.isReference })
        #expect(geometry.allReferences.count == 5)
        drawing.dimensionAutomatically(in: geometry)
        let said = said(by: drawing, in: geometry)
        // The step's two between edges of the part, in brackets, after
        // what drives. Not the one from a construction line, where the
        // part has nothing; nor the two the driving sizes already say,
        // along the top and the hole's radius.
        #expect(said["top"] == ["(10)", "(15)", "10", "20", "25", "40", "6", "8", "⌀8"])
        #expect(said["front"] == ["5"])
        let bracketed = drawing.dimensions.filter(\.isReference)
        #expect(bracketed.map(\.driver) == ["outline/DistanceX(3.1,1.2)", "outline/DistanceY(2.2,4.1)"])
        // Held by edges, so that they follow the part.
        #expect(bracketed.allSatisfy { $0.anchors.allSatisfy { if case .edge = $0 { true } else { false } } })
        // Every number that drives is shown, as it was without them.
        #expect(drawing.dimensions.filter { !$0.isReference }.count == 8)
        #expect(drawing.driversNotShown(in: geometry).isEmpty)

        // It cannot be typed over, and says why.
        let across = try #require(bracketed.first)
        let figure = try #require(contents.figure(of: across, on: drawing, in: geometry))
        #expect(!figure.drives)
        #expect(figure.reason?.contains("reference dimension of outline") == true)
        #expect(figure.feature == contents.features.first { $0.name == "outline" }?.id)

        // A drawing that keeps its own dimensions keeps the brackets.
        let kept = try #require(contents.drawings.firstIndex { $0.id == drawing.id })
        contents.drawings[kept] = drawing
        #expect(contents.script.contains("reference = true)"))
        let again = try DocumentContents(script: contents.script)
        let reread = try #require(again.drawings.first)
        #expect(reread.dimensions.filter(\.isReference).count == 2)
        #expect(reread.dimensions.count == drawing.dimensions.count)
    }

    @Test func aReferenceDimensionToAnEdgeSinceCutAwayIsLeftOff() async throws {
        // The step's corner rounded: the riser and the tread still stand,
        // and the reference sizes across them still have their edges. Cut
        // the whole step off square and they have not.
        let cut = Self.stepped.replacingOccurrences(of: "  bore = extrudeCut(hole)", with: """
          bore = extrudeCut(hole)
          trim = sketch(on = offsetPlane(XY, offset = 5)) {
            a = line(start = [20, -5], end = [45, -5])
            b = line(start = [45, -5], end = [45, 25])
            c = line(start = [45, 25], end = [20, 25])
            d = line(start = [20, 25], end = [20, -5])
            coincident([a.end, b.start])
            coincident([b.end, c.start])
            coincident([c.end, d.start])
            coincident([d.end, a.start])
            horizontal(a)
            horizontal(c)
            vertical(b)
            vertical(d)
            horizontalDistance([ORIGIN, d.start], 20)
            horizontalDistance([ORIGIN, b.start], 45)
            verticalDistance([a.start, ORIGIN], 5)
            verticalDistance([ORIGIN, c.start], 25)
          }
          trimmed = extrudeCut(trim)
        """)
        var contents = try DocumentContents(script: cut)
        let sources = try await sources(contents, of: ["trimmed"])
        var drawing = contents.addDrawing(of: sources.map(\.feature), extents: SIMD3(20, 20, 5))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        #expect(geometry.allReferences.count == 5)
        drawing.dimensionAutomatically(in: geometry)
        // The riser and the right side are gone from the part, and with
        // them what the brackets measured between.
        #expect(drawing.dimensions.filter(\.isReference).isEmpty)
        #expect(said(by: drawing, in: geometry).values.joined().allSatisfy { !$0.hasPrefix("(") })
    }
}

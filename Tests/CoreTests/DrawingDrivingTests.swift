// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

@testable import DimensionalCore
import Foundation
import simd
import Testing

/// A size on a sheet is typed over to change the model, where one number
/// of the history gives it; where none does, or the number follows a
/// calculation, it is not, and why is said. The drawing itself is never
/// changed, and goes on dimensioning itself.
@Suite struct DrawingDrivingTests {
    /// A disc ⌀80 by 10 with a ⌀6.6 hole through it 25 to the left of its
    /// middle: a distance the sketch keeps below zero.
    static let leftHole = """
    @settings(defaultLengthUnit = mm)

    Disc = body() {
      outline = sketch(on = XY) {
        rim = circle(center = [0, 0], radius = 40)
        bolt = circle(center = [-25, 0], radius = 3.3)
        coincident([rim.center, ORIGIN])
        diameter(rim, 80)
        diameter(bolt, 6.6)
        horizontalDistance([ORIGIN, bolt.center], -25)
      }
      disc = extrude(outline, length = 10)
    }
    """

    /// A right triangle 30 along its foot and 50 up its slope, padded 5:
    /// the slope cannot be made shorter than the foot.
    static let wedge = """
    @settings(defaultLengthUnit = mm)

    Wedge = body() {
      outline = sketch(on = XY) {
        foot = line(start = [0, 0], end = [30, 0])
        back = line(start = [30, 0], end = [30, 40])
        slope = line(start = [30, 40], end = [0, 0])
        coincident([foot.end, back.start])
        coincident([back.end, slope.start])
        coincident([slope.end, foot.start])
        coincident([foot.start, ORIGIN])
        horizontal(foot)
        vertical(back)
        horizontalDistance([foot.start, foot.end], 30)
        distance([slope.start, slope.end], 50)
      }
      block = extrude(outline, length = 5)
    }
    """

    /// A plate with two ⌀8 holes through it, each with a diameter of its
    /// own in the sketch.
    static let twoHoles = """
    @settings(defaultLengthUnit = mm)

    Plate = body() {
      outline = sketch(on = XY) {
        bottom = line(start = [0, 0], end = [60, 0])
        right = line(start = [60, 0], end = [60, 20])
        top = line(start = [60, 20], end = [0, 20])
        left = line(start = [0, 20], end = [0, 0])
        coincident([bottom.end, right.start])
        coincident([right.end, top.start])
        coincident([top.end, left.start])
        coincident([left.end, bottom.start])
        coincident([bottom.start, ORIGIN])
        horizontal(bottom)
        horizontal(top)
        vertical(left)
        vertical(right)
        horizontalDistance([bottom.start, bottom.end], 60)
        verticalDistance([bottom.start, top.end], 20)
        a = circle(center = [15, 10], radius = 4)
        b = circle(center = [45, 10], radius = 4)
        diameter(a, 8)
        diameter(b, 8)
        horizontalDistance([ORIGIN, a.center], 15)
        verticalDistance([ORIGIN, a.center], 10)
        horizontalDistance([ORIGIN, b.center], 45)
        verticalDistance([ORIGIN, b.center], 10)
      }
      plate = extrude(outline, length = 5)
    }
    """

    /// The same plate with two ⌀8 studs standing on it in place of the
    /// holes, each with a diameter of its own.
    static let twoStuds = """
    @settings(defaultLengthUnit = mm)

    Plate = body() {
      outline = sketch(on = XY) {
        bottom = line(start = [0, 0], end = [60, 0])
        right = line(start = [60, 0], end = [60, 20])
        top = line(start = [60, 20], end = [0, 20])
        left = line(start = [0, 20], end = [0, 0])
        coincident([bottom.end, right.start])
        coincident([right.end, top.start])
        coincident([top.end, left.start])
        coincident([left.end, bottom.start])
        coincident([bottom.start, ORIGIN])
        horizontal(bottom)
        horizontal(top)
        vertical(left)
        vertical(right)
        horizontalDistance([bottom.start, bottom.end], 60)
        verticalDistance([bottom.start, top.end], 20)
      }
      plate = extrude(outline, length = 5)
      studs = sketch(on = offsetPlane(XY, offset = 5)) {
        a = circle(center = [15, 10], radius = 4)
        b = circle(center = [45, 10], radius = 4)
        diameter(a, 8)
        diameter(b, 8)
        horizontalDistance([ORIGIN, a.center], 15)
        verticalDistance([ORIGIN, a.center], 10)
        horizontalDistance([ORIGIN, b.center], 45)
        verticalDistance([ORIGIN, b.center], 10)
      }
      stand = extrude(studs, length = 3)
    }
    """

    /// A document read from `text`, with `values` for its named values; a
    /// drawing of the body that ends at `last` that dimensions itself; and
    /// who builds it.
    private func drawn(
        _ text: String, last: String, values: String = ""
    ) async throws -> (contents: DocumentContents, drawing: Drawing, evaluator: Evaluator) {
        var contents = try DocumentContents(script: text)
        if !values.isEmpty {
            contents.values = values
            #expect(!contents.resolveValues().hasProblems)
        }
        let evaluator = Evaluator()
        let feature = try #require(contents.features.first { $0.name == last })
        var drawing = contents.addDrawing(of: [feature.id], extents: SIMD3(80, 80, 10))
        drawing.isAutomatic = true
        contents.drawings = [drawing]
        return (contents, drawing, evaluator)
    }

    /// The drawing's lines, as the document now builds.
    private func lines(of drawing: Drawing, in contents: DocumentContents, by evaluator: Evaluator) async -> DrawingGeometry {
        let evaluation = await evaluator.evaluate(contents)
        #expect(evaluation.failures == 0)
        return DrawingGeometry.build(drawing, sources: await evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents))
    }

    /// The dimension a drawing that dimensions itself made from `driver`.
    private func dimension(_ driver: String, of drawing: Drawing, in geometry: DrawingGeometry) throws -> Drawing.Dimension {
        try #require(drawing.resolved(in: geometry).dimensions.first { $0.driver == driver }, "\(driver)")
    }

    private func said(_ dimension: Drawing.Dimension, on drawing: Drawing, in geometry: DrawingGeometry) -> String? {
        let shown = drawing.resolved(in: geometry)
        guard let dimension = shown.dimension(dimension.id), let view = shown.view(dimension.view),
              let measure = geometry.measure(dimension, on: view)
        else { return nil }
        return Drawing.text(of: dimension, measuring: measure, figures: drawing.figures)
    }

    private func constraint(_ type: String, of sketch: String, in contents: DocumentContents) throws -> SketchConstraint {
        guard case let .sketch(found)? = contents.features.first(where: { $0.name == sketch })?.kind else {
            throw KernelError("\(sketch) is not a sketch")
        }
        return try #require(found.constraints.first { $0.type == type })
    }

    private func refusal(_ change: () throws -> Void) -> String? {
        do { try change() } catch { return error.localizedDescription }
        return nil
    }

    // MARK: Which number

    /// Every driver says which number of the history it is, and its size
    /// is that number as the document keeps it, times what the driver says.
    @Test func everyDriverNamesTheNumberItIs() async throws {
        for (text, last) in [(DrawingIntentTests.bracket, "rounded"), (Self.leftHole, "disc"), (HoleCalloutTests.drilledDisc + "}\n", "drill")] {
            let (contents, drawing, evaluator) = try await drawn(text, last: last)
            let geometry = await lines(of: drawing, in: contents, by: evaluator)
            #expect(!geometry.allDrivers.isEmpty)
            for driver in geometry.allDrivers {
                let source = try #require(driver.source, "\(driver.id)")
                let kept = try #require(contents.number(at: source.place), "\(driver.id)")
                #expect(abs(source.factor * kept - driver.value) < 1e-9, "\(driver.id): \(kept) × \(source.factor) is not \(driver.value)")
            }
        }
    }

    // MARK: Typing over a size

    /// A sketch's dimension, typed over on the sheet, changes the sketch;
    /// the drawing is not touched and still dimensions itself, and the
    /// same dimension, by the same id, says the new size.
    @Test func aSizeTypedOverChangesTheSketchAndLeavesTheDrawingAlone() async throws {
        var (contents, drawing, evaluator) = try await drawn(DrawingIntentTests.bracket, last: "rounded")
        let before = await lines(of: drawing, in: contents, by: evaluator)
        let height = try dimension("outline/DistanceY(0.1,2.2)", of: drawing, in: before)
        let figure = try #require(contents.figure(of: height, on: drawing, in: before))
        #expect(figure.drives && figure.value == 20 && figure.label == "outline")
        #expect(drawing.figures.entryText(of: figure) == "20")

        let was = contents
        try contents.drive(figure, typing: "25", in: drawing.figures)
        contents.resolveValues(since: was)
        #expect(try constraint("DistanceY", of: "outline", in: contents).value == 25)
        // Only the sketch: the drawing is as it was, to the letter.
        #expect(contents.drawings == was.drawings)
        #expect(contents.drawings.first?.isAutomatic == true && contents.drawings.first?.dimensions.isEmpty == true)
        /// The document's text without the sketch, which is drawn again.
        func rest(_ script: String) -> [String] {
            var lines = script.components(separatedBy: "\n")
            if let first = lines.firstIndex(where: { $0.contains("outline = sketch") }),
               let last = lines[first...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "}" }) {
                lines.removeSubrange(first...last)
            }
            return lines
        }
        #expect(rest(contents.script) == rest(was.script) && contents.script != was.script)

        let after = await lines(of: drawing, in: contents, by: evaluator)
        #expect(said(height, on: drawing, in: after) == "25")
        // And what was typed as it stood changes nothing.
        let again = try #require(contents.figure(of: height, on: drawing, in: after))
        let kept = contents
        try contents.drive(again, typing: "25", in: drawing.figures)
        #expect(contents == kept)
    }

    /// A sweep's length is one of the sweep's own numbers.
    @Test func aSweepsLengthIsTypedOver() async throws {
        var (contents, drawing, evaluator) = try await drawn(DrawingIntentTests.bracket, last: "rounded")
        let before = await lines(of: drawing, in: contents, by: evaluator)
        let thick = try dimension("plate/length", of: drawing, in: before)
        let figure = try #require(contents.figure(of: thick, on: drawing, in: before))
        #expect(figure.number?.place == .number(feature: try #require(contents.features.first { $0.name == "plate" }).id, key: "length"))
        try contents.drive(figure, typing: "3 ± 0.1", in: drawing.figures)
        let plate = try #require(contents.features.first { $0.name == "plate" })
        #expect(plate.number("length")?.value == 3)
        // What it may be out by goes to the history, where the drawing
        // reads it from.
        #expect(plate.tolerances["length"] == SizeTolerance(0.1))
        let after = await lines(of: drawing, in: contents, by: evaluator)
        #expect(said(thick, on: drawing, in: after) == "3 ±0.1")
        #expect(contents.drawings.first?.isAutomatic == true)
        // Nothing, and less than nothing, are no sizes.
        let again = try #require(contents.figure(of: thick, on: drawing, in: after))
        #expect(refusal { try contents.drive(again, typing: "0", in: drawing.figures) } == "A size has to be more than zero.")
        #expect(refusal { try contents.drive(again, typing: "-3", in: drawing.figures) } == "A size on a drawing is not less than nothing.")
        #expect(refusal { try contents.drive(again, typing: "three", in: drawing.figures) } != nil)
        #expect(contents.features.first { $0.name == "plate" }?.number("length")?.value == 3)
    }

    /// A rounded corner's radius is the fillet's own number.
    @Test func aRoundsRadiusIsTypedOver() async throws {
        var (contents, drawing, evaluator) = try await drawn(DrawingIntentTests.bracket, last: "rounded")
        let before = await lines(of: drawing, in: contents, by: evaluator)
        let round = try dimension("rounded/size", of: drawing, in: before)
        let view = try #require(drawing.view(round.view))
        let figure = try #require(contents.figure(of: round, on: drawing, in: before))
        #expect(figure.drives && figure.value == 2 && figure.label == "rounded", "\(figure.value) \(figure.reason ?? "") \(String(describing: before.measure(round, on: view))) \(before.allDrivers.filter { $0.id == "rounded/size" }.map(\.value))")
        try contents.drive(figure, typing: "3", in: drawing.figures)
        #expect(contents.features.first { $0.name == "rounded" }?.number("radius")?.value == 3)
        let after = await lines(of: drawing, in: contents, by: evaluator)
        #expect(said(round, on: drawing, in: after) == "R3")
    }

    /// A distance the sketch keeps below zero is shown as a length, and
    /// typed over stays on the side it was.
    @Test func aDistanceKeptBelowZeroStaysOnItsSide() async throws {
        var (contents, drawing, evaluator) = try await drawn(Self.leftHole, last: "disc")
        let before = await lines(of: drawing, in: contents, by: evaluator)
        let driver = try #require(before.allDrivers.first { $0.id.hasPrefix("outline/DistanceX") })
        #expect(driver.value == 25 && driver.source?.factor == -1)
        let out = try dimension(driver.id, of: drawing, in: before)
        let figure = try #require(contents.figure(of: out, on: drawing, in: before))
        #expect(figure.value == 25 && figure.drives, "\(figure.reason ?? "")")
        try contents.drive(figure, typing: "30", in: drawing.figures)
        #expect(try constraint("DistanceX", of: "outline", in: contents).value == -30)
        let after = await lines(of: drawing, in: contents, by: evaluator)
        #expect(said(out, on: drawing, in: after) == "30")
    }

    /// A value the sketch cannot be drawn with is refused, with nothing
    /// changed.
    @Test func aSizeTheSketchCannotTakeIsRefused() async throws {
        var (contents, drawing, evaluator) = try await drawn(Self.wedge, last: "block")
        let geometry = await lines(of: drawing, in: contents, by: evaluator)
        let driver = try #require(geometry.allDrivers.first { $0.id.hasPrefix("outline/Distance(") })
        let slope = try dimension(driver.id, of: drawing, in: geometry)
        let figure = try #require(contents.figure(of: slope, on: drawing, in: geometry))
        #expect(figure.drives && abs(figure.value - 50) < 1e-9, "\(figure.reason ?? "")")
        let was = contents
        // Shorter than the foot it leans over.
        #expect(refusal { try contents.drive(figure, typing: "10", in: drawing.figures) }
            == "outline cannot be drawn with that size: its other constraints do not allow it.")
        #expect(contents == was)
        try contents.drive(figure, typing: "34", in: drawing.figures)
        #expect(try constraint("Distance", of: "outline", in: contents).value == 34)
    }

    // MARK: Calculations

    /// A size that is a named value and nothing more changes the value,
    /// where it is defined, and keeps following it.
    @Test func aSizeThatIsANamedValueChangesTheValue() async throws {
        var (contents, drawing, evaluator) = try await drawn(
            DrawingIntentTests.bracket, last: "rounded", values: "plate width = 40 mm\nhalf = plate width / 2\n"
        )
        let before = await lines(of: drawing, in: contents, by: evaluator)
        let width = try dimension("outline/DistanceX(0.1,0.2)", of: drawing, in: before)
        let figure = try #require(contents.figure(of: width, on: drawing, in: before))
        #expect(figure.drives && figure.valueName == "plate width", "\(figure.reason ?? "")")
        let was = contents
        try contents.drive(figure, typing: "45", in: drawing.figures)
        contents.resolveValues(since: was)
        #expect(contents.values == "plate width = 45 mm\nhalf = plate width / 2\n")
        let kept = try constraint("DistanceX", of: "outline", in: contents)
        #expect(kept.value == 45 && kept.formula == "plate width")
        // A calculation typed over it is not taken for the value's.
        let after = await lines(of: drawing, in: contents, by: evaluator)
        let again = try #require(contents.figure(of: width, on: drawing, in: after))
        #expect(refusal { try contents.drive(again, typing: "= 2 * 20", in: drawing.figures) }
            == "It gives plate width. Type a number, which plate width is then set to.")
    }

    /// A size whose number follows any other calculation is not typed
    /// over, and says the calculation.
    @Test func aSizeThatFollowsACalculationIsNotTypedOver() async throws {
        var (contents, drawing, evaluator) = try await drawn(
            DrawingIntentTests.bracket, last: "rounded", values: "plate width = 40 mm\n"
        )
        let index = try #require(contents.features.firstIndex { $0.name == "outline" })
        guard case var .sketch(sketch) = contents.features[index].kind else { return }
        let height = try #require(sketch.constraints.first { $0.type == "DistanceY" })
        sketch.setFormula("plate width / 2", constraint: height.id)
        contents.features[index].kind = .sketch(sketch)
        let plate = try #require(contents.features.firstIndex { $0.name == "plate" })
        contents.features[plate].formulas["length"] = "2.5 * 2"
        #expect(!contents.resolveValues().hasProblems)

        let geometry = await lines(of: drawing, in: contents, by: evaluator)
        let tall = try dimension("outline/DistanceY(0.1,2.2)", of: drawing, in: geometry)
        let figure = try #require(contents.figure(of: tall, on: drawing, in: geometry))
        #expect(!figure.drives)
        #expect(figure.reason == "It follows a calculation, in outline: = plate width / 2. Change the calculation in the model.")
        let was = contents
        #expect(refusal { try contents.drive(figure, typing: "30", in: drawing.figures) } == figure.reason)
        #expect(refusal { try contents.drive(figure, typing: "= 30", in: drawing.figures) } == figure.reason)
        // Nor one of plain sums: it is a calculation all the same.
        let thick = try dimension("plate/length", of: drawing, in: geometry)
        let sum = try #require(contents.figure(of: thick, on: drawing, in: geometry))
        #expect(sum.reason == "It follows a calculation, in plate: = 2.5 * 2. Change the calculation in the model.")
        #expect(contents == was)
    }

    /// A number with no calculation takes one typed after an `=`.
    @Test func aCalculationTypedOverASizeIsKept() async throws {
        var (contents, drawing, evaluator) = try await drawn(
            DrawingIntentTests.bracket, last: "rounded", values: "plate width = 40 mm\n"
        )
        let geometry = await lines(of: drawing, in: contents, by: evaluator)
        let tall = try dimension("outline/DistanceY(0.1,2.2)", of: drawing, in: geometry)
        let figure = try #require(contents.figure(of: tall, on: drawing, in: geometry))
        let was = contents
        try contents.drive(figure, typing: "plate width / 4", in: drawing.figures)
        contents.resolveValues(since: was)
        let kept = try constraint("DistanceY", of: "outline", in: contents)
        #expect(kept.value == 10 && kept.formula == "plate width / 4")
    }

    // MARK: Units

    /// On a drawing in inches a size is typed in inches, opens as the whole
    /// of what it is, and what it may be out by is in inches too.
    @Test func anInchDrawingsSizesAreTypedInInches() async throws {
        var (contents, drawing, evaluator) = try await drawn(DrawingIntentTests.bracket, last: "rounded")
        drawing.units = .inch
        contents.drawings = [drawing]
        let geometry = await lines(of: drawing, in: contents, by: evaluator)
        let tall = try dimension("outline/DistanceY(0.1,2.2)", of: drawing, in: geometry)
        let figure = try #require(contents.figure(of: tall, on: drawing, in: geometry))
        #expect(drawing.figures.unit(of: figure) == "in")
        // Not the .787 the sheet shows, which is not 20 mm.
        #expect(drawing.figures.entryText(of: figure) == "0.78740157")
        let was = contents
        try contents.drive(figure, typing: "0.78740157", in: drawing.figures)
        #expect(contents == was)
        try contents.drive(figure, typing: "1 ± 0.005", in: drawing.figures)
        var kept = try constraint("DistanceY", of: "outline", in: contents)
        #expect(abs(kept.value - 25.4) < 1e-9)
        #expect(abs((kept.tolerance?.upper ?? 0) - 0.127) < 1e-9 && kept.tolerance?.isEven == true)
        // A unit typed is the unit meant.
        let after = await lines(of: drawing, in: contents, by: evaluator)
        var again = try #require(contents.figure(of: tall, on: drawing, in: after))
        #expect(drawing.figures.entryText(of: again) == "1 ± 0.005")
        try contents.drive(again, typing: "20 mm", in: drawing.figures)
        kept = try constraint("DistanceY", of: "outline", in: contents)
        #expect(abs(kept.value - 20) < 1e-9 && kept.tolerance == nil)
        // A calculation with no unit of its own is in the drawing's, and
        // is kept so that it still is when worked out in the model's.
        let later = await lines(of: drawing, in: contents, by: evaluator)
        again = try #require(contents.figure(of: tall, on: drawing, in: later))
        let before = contents
        try contents.drive(again, typing: "= 3 / 4", in: drawing.figures)
        contents.resolveValues(since: before)
        kept = try constraint("DistanceY", of: "outline", in: contents)
        #expect(abs(kept.value - 19.05) < 1e-9 && kept.formula == "(3 / 4) in", "\(kept.value) \(kept.formula ?? "")")
    }

    // MARK: Without a driver

    /// A dimension made by hand, read back from the document's text, knows
    /// no driver: it finds the number by where it measures.
    @Test func aDimensionMadeByHandFindsItsNumberByWhereItMeasures() async throws {
        var (contents, drawing, evaluator) = try await drawn(DrawingIntentTests.bracket, last: "rounded")
        let geometry = await lines(of: drawing, in: contents, by: evaluator)
        drawing.ownDimensions(in: geometry)
        contents.drawings = [drawing]
        var read = try DocumentContents(script: contents.script)
        let sheet = try #require(read.drawings.first)
        #expect(!sheet.isAutomatic && sheet.dimensions.count == 7 && sheet.dimensions.allSatisfy { $0.driver == nil })
        let lines = await lines(of: sheet, in: read, by: Evaluator())
        func figure(saying text: String) throws -> DimensionFigure {
            let dimension = try #require(sheet.dimensions.first { dimension in
                sheet.view(dimension.view).flatMap { lines.measure(dimension, on: $0) }
                    .map { Drawing.text(of: dimension, measuring: $0) } == text
            }, "\(text)")
            return try #require(read.figure(of: dimension, on: sheet, in: lines))
        }
        let tall = try figure(saying: "20")
        #expect(tall.drives && tall.label == "outline", "\(tall.reason ?? "")")
        let bore = try figure(saying: "⌀8")
        #expect(bore.drives && bore.label == "hole", "\(bore.reason ?? "")")
        try read.drive(tall, typing: "22", in: sheet.figures)
        #expect(try constraint("DistanceY", of: "outline", in: read).value == 22)
        // By hand as it was: its dimensions are its own still.
        #expect(read.drawings.first?.dimensions.count == 7)
    }

    /// What is read from a part's lines says so, where no number gives it:
    /// a box's own size, read from its lines, is still the box's number.
    /// And a size that speaks for two numbers alike says that.
    @Test func aSizeNoOneNumberGivesSaysWhy() async throws {
        let text = DrawingIntentTests.bracket + "\nblock = box(length = 10, width = 10, height = 10, position = [65, 5, 5])\n"
        var contents = try DocumentContents(script: text)
        let evaluator = Evaluator()
        let ids = ["rounded", "block"].compactMap { name in contents.features.first { $0.name == name }?.id }
        var drawing = contents.addDrawing(of: ids, extents: SIMD3(80, 80, 10))
        drawing.isAutomatic = true
        contents.drawings = [drawing]
        let geometry = await lines(of: drawing, in: contents, by: evaluator)
        let shown = drawing.resolved(in: geometry)
        let read = shown.dimensions.filter { $0.driver == nil }
        #expect(!read.isEmpty)
        var given = [String]()
        for dimension in read {
            let figure = try #require(contents.figure(of: dimension, on: drawing, in: geometry))
            if figure.drives {
                #expect(figure.label == "block", "\(dimension.name)")
                given.append(dimension.name)
                continue
            }
            #expect(figure.reason == "No number of the history gives this size: it is measured from the part's lines.", "\(dimension.name)")
            #expect(refusal { try contents.drive(figure, typing: "12", in: drawing.figures) } == figure.reason)
        }
        #expect(given.contains("height") && given.count < read.count, "\(given) of \(read.map(\.name))")
        // The box's height is typed over as any size is, with what it may
        // be out by, and that is written in the model.
        let height = try #require(read.first { $0.name == "height" })
        let tall = try #require(contents.figure(of: height, on: drawing, in: geometry))
        var taller = contents
        try taller.drive(tall, typing: "12 ± 0.1", in: drawing.figures)
        #expect(taller.script.contains("height = 12 ± 0.1"))

        // Two holes alike, each with a diameter of its own, are called
        // out once: which of the two a new size is meant for, none can say.
        var (plate, sheet, builder) = try await drawn(Self.twoHoles, last: "plate")
        let lines = await lines(of: sheet, in: plate, by: builder)
        let holes = try #require(sheet.resolved(in: lines).dimensions.first { $0.kind == .hole && $0.count == 2 })
        let both = try #require(plate.figure(of: holes, on: sheet, in: lines))
        #expect(abs(both.value - 8) < 1e-6 && !both.drives)
        #expect(both.reason == "It says 2 numbers of the history that are alike, in outline. Change each of them in the model.")
        let was = plate
        #expect(refusal { try plate.drive(both, typing: "9", in: sheet.figures) } == both.reason)
        #expect(plate == was)

        // And so are two studs alike, which no callout speaks for.
        let (studded, page, maker) = try await drawn(Self.twoStuds, last: "stand")
        #expect(studded.features.contains { $0.name == "studs" })
        let stood = await self.lines(of: page, in: studded, by: maker)
        let studs = try #require(page.resolved(in: stood).dimensions.first { $0.alike?.isEmpty == false })
        let stud = try #require(studded.figure(of: studs, on: page, in: stood))
        // As the part's lines measure it: no one number is it.
        #expect(abs(stud.value - 8) < 1e-6 && !stud.drives && studs.count == 2)
        #expect(stud.reason == "It says 2 numbers of the history that are alike, in studs. Change each of them in the model.")
    }

    // MARK: Holes

    /// A hole's callout says several sizes: each is the Hole's own number.
    @Test func aCalloutsSizesAreTheHolesOwnNumbers() async throws {
        var (contents, drawing, evaluator) = try await drawn(HoleCalloutTests.drilledDisc + "}\n", last: "drill")
        let before = await lines(of: drawing, in: contents, by: evaluator)
        let shown = drawing.resolved(in: before)
        let callout = try #require(shown.dimensions.first { $0.kind == .hole })
        let figures = contents.figures(of: callout, on: drawing, in: before)
        #expect(figures.map(\.part) == [.size, .depth])
        #expect(figures.map(\.value) == [5, 6])
        #expect(figures.allSatisfy { $0.drives && $0.label == "drill" }, "\(figures.map(\.reason))")
        // Each stands on the sheet where a press can tell it from the other.
        let sheet = shown.rendered(before)
        let places = try #require(sheet.figures[callout.id])
        #expect(places.map(\.part) == [.size, .depth])
        let whole = try #require(sheet.dimensions[callout.id])
        for place in places {
            #expect(whole.contains(place.extent.middle))
            #expect(sheet.figure(of: callout.id, at: place.extent.middle) == place.part)
        }
        #expect(places[0].extent.high.x <= places[1].extent.low.x)

        try contents.drive(figures[1], typing: "8", in: drawing.figures)
        try contents.drive(try #require(contents.figure(.size, of: callout, on: drawing, in: before)), typing: "4.2", in: drawing.figures)
        guard case let .hole(hole)? = contents.features.first(where: { $0.name == "drill" })?.kind else { return }
        #expect(hole.depth == 8 && hole.diameter == 4.2)
    }

    /// A bolt circle's diameter is typed over where one size sets it: the
    /// distance that puts the first hole out from the middle, at half.
    /// And the holes' own size is their circle's in the sketch.
    @Test func aBoltCirclesDiameterSetsTheSizeThatPutsItsHolesOut() async throws {
        var (contents, drawing, evaluator) = try await drawn(HoleCalloutTests.flange, last: "disc")
        let before = await lines(of: drawing, in: contents, by: evaluator)
        let callout = try #require(drawing.resolved(in: before).dimensions.first { $0.kind == .hole })
        let figures = contents.figures(of: callout, on: drawing, in: before)
        #expect(figures.map(\.part) == [.size, .boltCircle])
        #expect(figures.map(\.value) == [6.6, 50])
        let circle = try #require(figures.last)
        #expect(circle.drives && circle.number?.factor == 2 && circle.label == "outline", "\(circle.reason ?? "")")
        try contents.drive(circle, typing: "60", in: drawing.figures)
        #expect(try constraint("DistanceX", of: "outline", in: contents).value == 30)
        let bore = try #require(figures.first)
        #expect(bore.drives && bore.label == "outline", "\(bore.reason ?? "")")
        try contents.drive(bore, typing: "9", in: drawing.figures)

        let after = await lines(of: drawing, in: contents, by: evaluator)
        let shown = drawing.resolved(in: after)
        let again = try #require(shown.dimensions.first { $0.kind == .hole })
        // The same callout, by the same id.
        #expect(again.id == callout.id)
        let view = try #require(shown.view(again.view))
        let measure = try #require(after.measure(again, on: view))
        #expect(shown.callout(of: again, measure, on: view, in: after) == ["6× ⌀9 THRU", "EQUALLY SPACED ON A", "⌀60 BC"])
        #expect(contents.drawings.first?.isAutomatic == true)
    }

    /// With no one size that puts its holes out, a bolt circle's diameter
    /// follows from the sketch and is not typed over.
    @Test func aBoltCircleNoOneSizeSetsIsNotTypedOver() async throws {
        // The first hole put by how far across and how far up.
        let text = HoleCalloutTests.flange
            .replacingOccurrences(of: "bolt = circle(center = [25, 0], radius = 3.3)", with: "bolt = circle(center = [15, 20], radius = 3.3)")
            .replacingOccurrences(
                of: "horizontalDistance([ORIGIN, bolt.center], 25)",
                with: "horizontalDistance([ORIGIN, bolt.center], 15)\n        verticalDistance([ORIGIN, bolt.center], 20)"
            )
        var (contents, drawing, evaluator) = try await drawn(text, last: "disc")
        let geometry = await lines(of: drawing, in: contents, by: evaluator)
        let callout = try #require(drawing.resolved(in: geometry).dimensions.first { $0.kind == .hole })
        let circle = try #require(contents.figure(.boltCircle, of: callout, on: drawing, in: geometry))
        #expect(abs(circle.value - 50) < 1e-9 && !circle.drives)
        #expect(circle.reason == "No one number of the history says how far out its holes are set. Change their sketch in the model.")
        let was = contents
        #expect(refusal { try contents.drive(circle, typing: "60", in: drawing.figures) } == circle.reason)
        #expect(contents == was)
    }
}

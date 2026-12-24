// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing

@testable import DimensionalCore

@Suite struct SplineTests {
    private func volume(_ contents: DocumentContents, of name: String) async throws -> Double {
        let feature = try #require(contents.features.first { $0.name == name })
        let evaluation = await Evaluator().evaluate(contents)
        let state = try #require(evaluation.states[feature.id])
        #expect(state.error == nil)
        return try #require(state.info?.volume)
    }

    @Test func theCurveGoesThroughItsPoints() {
        let through: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(10, 8), SIMD2(20, -3), SIMD2(30, 5), SIMD2(40, 0)]
        let piece = SketchGeometry.spline(through: through)
        let along = piece.polyline()
        #expect(along.count == 4 * 16 + 1)
        // To within what drawing it in chords loses.
        for point in through {
            #expect(piece.distance(to: point) < 0.02)
        }
        #expect(simd_distance(along[0], through[0]) < 1e-9)
        #expect(simd_distance(along[along.count - 1], through[4]) < 1e-9)
        // Smooth: it leaves the straight path between its points.
        #expect(piece.distance(to: SIMD2(5, 4)) > 0.1)
    }

    @Test func aSplineClosesAProfileWithLines() async throws {
        let text = """
        outline = sketch(on = XY) {
          a = line(start = [0, 0], end = [40, 0])
          b = line(start = [40, 0], end = [40, 20])
          top = spline(through = [[40, 20], [30, 26], [20, 20], [10, 26], [0, 20]])
          d = line(start = [0, 20], end = [0, 0])
        }
        slab = extrude(outline, length = 5, material = "PEEK")
        blob = sketch(on = XY) {
          rim = spline(through = [[100, 0], [110, 10], [100, 20], [90, 10]], closed = true)
        }
        pebble = extrude(blob, length = 2)
        """
        let contents = try DocumentContents(script: text)
        // The wavy top adds about as much as it takes away; it is still
        // near the rectangle and not exactly it.
        let slab = try await volume(contents, of: "slab")
        #expect(slab > 40 * 20 * 5 && slab < 40 * 26 * 5)
        // A loop through four points of a circle of radius 10 is close to it.
        let pebble = try await volume(contents, of: "pebble")
        #expect(abs(pebble - Double.pi * 100 * 2) < 0.05 * Double.pi * 100 * 2)

        let again = try DocumentContents(script: contents.script)
        #expect(again.script == contents.script)
        #expect(again.features.first { $0.name == "slab" }?.material == .peek)
        let blob = try #require(again.features.first { $0.name == "blob" })
        guard case let .sketch(sketch) = blob.kind else {
            Issue.record("blob is not a sketch")
            return
        }
        #expect(sketch.geometry.first?.isClosed == true && sketch.geometry.first?.points.count == 4)
    }

    @Test func aSplineFollowsItsEnds() throws {
        var sketch = Feature.Sketch()
        // A spline through points, as the Spline tool drew one before it
        // drew B-splines.
        let plan = SketchDrawPlan(geometry: [.spline(through: [SIMD2(0, 0), SIMD2(10, 5), SIMD2(20, 0)])])
        try sketch.draw(plan)
        try sketch.constrain([
            SketchConstraintSpec(.coincident, SketchElement(geometry: 0, point: .start), .origin),
            SketchConstraintSpec(
                .distance, SketchElement(geometry: 0, point: .start), SketchElement(geometry: 0, point: .end),
                value: 40
            ),
        ])
        let spline = sketch.geometry[0]
        #expect(simd_length(spline.start) < 1e-6)
        #expect(abs(simd_distance(spline.start, spline.end) - 40) < 1e-6)
        // The point between went with them: still midway, twice as far out.
        let middle = spline.points[1]
        #expect(abs(simd_distance(middle, spline.start) - simd_distance(middle, spline.end)) < 1e-6)
        #expect(abs(simd_distance(middle, (spline.start + spline.end) / 2) - 10) < 1e-6)
    }

    @Test func aCenterRectangleStaysCentered() throws {
        var sketch = Feature.Sketch()
        let plan = try #require(SketchPlanner.centerRectangle(
            center: SketchSnap(.zero, target: .point(.origin)), corner: SketchSnap(SIMD2(-15, 10)), base: 0
        ))
        #expect(plan.geometry.map(\.kind) == [.line, .line, .line, .line, .point])
        #expect(plan.geometry[0].start == SIMD2(-15, -10) && plan.geometry[1].end == SIMD2(15, 10))
        try sketch.draw(plan)
        // Where it is is settled; its width and height are what is left.
        #expect(try sketch.solved().state.status == .underConstrained(2))
        try sketch.constrain([SketchConstraintSpec(
            .distance, SketchElement(geometry: 0, point: .start), SketchElement(geometry: 0, point: .end), value: 50
        )])
        let bottom = sketch.geometry[0]
        #expect(abs(bottom.start.x + 25) < 1e-6 && abs(bottom.end.x - 25) < 1e-6)
        #expect(simd_length(sketch.geometry[4].start) < 1e-6)
    }

    @Test func materialsAreInheritedAndNamed() async throws {
        let text = """
        Body = body(material = "black delrin") {
          a = box(length = 10, width = 10, height = 10, position = [5, 5, 5])
          hole = cylinder(radius = 2, height = 10, position = [0, 0, 5], union = false)
          cut = cut(hole)
        }
        """
        #expect(PartMaterial(scriptName: "Aluminium") == .aluminum)
        #expect(PartMaterial(scriptName: "peek") == .peek)
        #expect(PartMaterial(scriptName: "steel") == .steel)
        #expect(PartMaterial(scriptName: "Brass") == .brass)
        #expect(PartMaterial(scriptName: "iron") == .castIron && PartMaterial(scriptName: "Cast Iron") == .castIron)
        #expect(PartMaterial(scriptName: "wood") == .wood && PartMaterial(scriptName: "maple") == .wood)
        #expect(PartMaterial(scriptName: "unobtainium") == nil)
        let contents = try DocumentContents(script: text)
        let evaluation = await Evaluator().evaluate(contents)
        let part = evaluation.model.parts.first { !$0.isSketch }
        #expect(part?.object.material == .blackDelrin)
        #expect(part?.object.color == PartMaterial.blackDelrin.color)
    }
}

@Suite struct SketchToolTests {
    private func snap(_ x: Double, _ y: Double) -> SketchSnap { SketchSnap(SIMD2(x, y)) }

    private func area(_ sketch: Feature.Sketch) async throws -> Double {
        var contents = DocumentContents()
        let outline = Feature(name: "outline", kind: .sketch(sketch))
        contents.features = [outline]
        let text = contents.script + "\nslab = extrude(outline, length = 1)\n"
        let built = try DocumentContents(script: text)
        let evaluation = await Evaluator().evaluate(built)
        let slab = try #require(built.features.first { $0.name == "slab" })
        let state = try #require(evaluation.states[slab.id])
        #expect(state.error == nil, "\(state.error ?? "")")
        return try #require(state.info?.volume)
    }

    @Test func aHexagonStaysRegular() async throws {
        var sketch = Feature.Sketch()
        try sketch.draw(try #require(SketchPlanner.polygon(
            center: SketchSnap(.zero, target: .point(.origin)), corner: snap(10, 0), sides: 6, base: 0
        )))
        // Where it is is settled: its size and its turn are left.
        #expect(try sketch.solved().state.status == .underConstrained(2))
        try sketch.constrain([SketchConstraintSpec(.radius, .curve(6), value: 20)])
        for side in 0..<6 {
            #expect(abs(simd_distance(sketch.geometry[side].start, sketch.geometry[side].end) - 20) < 1e-5)
        }
        #expect(abs(try await area(sketch) - 3 * 3.0.squareRoot() / 2 * 400) < 1e-2)
    }

    @Test func aSlotIsTwoLinesAndTwoHalfCircles() async throws {
        var sketch = Feature.Sketch()
        try sketch.draw(try #require(SketchPlanner.slot(
            from: snap(0, 0), to: snap(30, 0), edge: snap(12, 5), base: 0
        )))
        #expect(sketch.geometry.map(\.kind) == [.line, .arc, .line, .arc])
        let status = try sketch.solved().state
        #expect(status.status == .underConstrained(5), "\(status)")
        #expect(abs(try await area(sketch) - (30 * 10 + Double.pi * 25)) < 1e-2)
    }

    @Test func anEllipseIsSwept() async throws {
        var sketch = Feature.Sketch()
        try sketch.draw(try #require(SketchPlanner.ellipse(
            center: snap(0, 0), end: snap(0, 20), side: snap(8, 3), base: 0
        )))
        let ellipse = sketch.geometry[0]
        #expect(ellipse.radius == 20 && abs(ellipse.minorRadius - 8) < 1e-9)
        #expect(abs(try await area(sketch) - Double.pi * 20 * 8) < 1e-2)
    }

    @Test func aCornerIsRounded() async throws {
        var sketch = Feature.Sketch()
        try sketch.draw(try #require(SketchPlanner.rectangle(from: snap(0, 0), to: snap(30, 20), base: 0)))
        try sketch.fillet(cornerAt: SIMD2(30, 20), radius: 5)
        #expect(sketch.geometry.count == 5 && sketch.geometry[4].kind == .arc)
        #expect(abs(sketch.geometry[4].radius - 5) < 1e-6)
        #expect(abs(try await area(sketch) - (600 - (25 - Double.pi * 25 / 4))) < 1e-2)
        // The radius is a dimension, and changing it keeps the corner whole.
        let radius = try #require(sketch.constraints.firstIndex { $0.kind == .radius })
        try sketch.setDatum(8, constraint: radius)
        #expect(abs(sketch.geometry[4].radius - 8) < 1e-6)
        #expect(simd_distance(sketch.geometry[4].start, sketch.geometry[1].end) < 1e-6)
        #expect(throws: Feature.Sketch.ToolRefusal.noCorner) { try sketch.fillet(cornerAt: SIMD2(15, 0)) }
    }

    @Test func aLineIsTrimmedBackToWhatCrossesIt() throws {
        var sketch = Feature.Sketch()
        _ = sketch.add(.line(from: SIMD2(0, 0), to: SIMD2(30, 0)))
        _ = sketch.add(.line(from: SIMD2(10, -5), to: SIMD2(10, 5)))
        _ = sketch.add(.circle(center: SIMD2(22, 0), radius: 2))
        // Between the line and the circle.
        try sketch.trim(at: SIMD2(15, 0), tolerance: 0.5)
        let lines = sketch.geometry.filter { $0.kind == .line }
        #expect(lines.count == 3)
        #expect(lines.contains { simd_distance($0.start, SIMD2(0, 0)) < 1e-6 && simd_distance($0.end, SIMD2(10, 0)) < 1e-6 })
        #expect(lines.contains { simd_distance($0.start, SIMD2(20, 0)) < 1e-6 && simd_distance($0.end, SIMD2(30, 0)) < 1e-6 })
        // What is left ends on what cut it.
        #expect(sketch.constraints.filter { $0.kind == .pointOnObject }.count == 2)
    }

    @Test func anOutlineIsOffsetWithItsCorners() async throws {
        var sketch = Feature.Sketch()
        try sketch.draw(try #require(SketchPlanner.rectangle(from: snap(0, 0), to: snap(30, 20), base: 0)))
        try sketch.offset(0, through: SIMD2(15, -4))
        #expect(sketch.geometry.count == 8)
        // 38 by 28 outside, 30 by 20 inside: the ring between them.
        #expect(abs(try await area(sketch) - (38 * 28 - 600)) < 1e-2)
        _ = sketch.add(.circle(center: SIMD2(100, 0), radius: 5))
        try sketch.offset(8, through: SIMD2(100, 9))
        #expect(abs(sketch.geometry[9].radius - 9) < 1e-9)
    }
}

@Suite struct SketchDimensionLayoutTests {
    private func line() -> [SketchGeometry] {
        var piece = SketchGeometry.line(from: SIMD2(0, 0), to: SIMD2(10, 0))
        piece.id = 0
        return [piece]
    }

    @Test func aDimensionStandsOffWhatItMeasuresByDefault() throws {
        let constraint = SketchConstraint(id: 0, type: "Distance", value: 10, elements: [.curve(0)])
        let layout = try #require(SketchDimensionLayout(constraint, in: line(), unitsPerPoint: 0.1))
        // To the right of the line's direction, a fixed distance on screen.
        #expect(simd_distance(layout.label, SIMD2(5, -SketchDimensionLayout.standOff * 0.1)) < 1e-9)
        #expect(layout.text == "10 mm")
        #expect(layout.arrows.count == 2)
        #expect(layout.isOnLabel(layout.label + SIMD2(0.5, 0.2), unitsPerPoint: 0.1))
        #expect(!layout.isOnLabel(SIMD2(5, 0), unitsPerPoint: 0.1))
    }

    /// A point's distance from a line is drawn square to the line, even
    /// from a point past its end, since that is what the number measures.
    @Test func aPointPastALinesEndIsMeasuredSquareToIt() throws {
        var point = SketchGeometry.point(SIMD2(-4, 3))
        point.id = 1
        let constraint = SketchConstraint(
            id: 0, type: "Distance", value: 3, elements: [SketchElement(geometry: 1, point: .start), .curve(0)]
        )
        let layout = try #require(SketchDimensionLayout(constraint, in: line() + [point], unitsPerPoint: 0.1))
        // The dimension line runs up and down, the 3 between the point and
        // the line's X axis, and not slanted to the line's start.
        let dimensionLine = try #require(layout.lines.last)
        #expect(abs(dimensionLine.0.x - dimensionLine.1.x) < 1e-9)
        #expect(abs(abs(dimensionLine.0.y - dimensionLine.1.y) - 3) < 1e-9)
    }

    /// A diameter's number stands clear of even a small circle: the
    /// stand-off is to the number's near edge, not its middle.
    @Test func aDiameterStandsClearOfASmallCircle() throws {
        var circle = SketchGeometry.circle(center: SIMD2(0, 0), radius: 0.025)
        circle.id = 0
        let u = 0.002
        for type in ["Diameter", "Radius"] {
            let constraint = SketchConstraint(id: 0, type: type, value: 0.05, elements: [.curve(0)])
            let layout = try #require(SketchDimensionLayout(constraint, in: [circle], unitsPerPoint: u))
            // The nearest point of the number's box to the circle's center.
            let half = SIMD2(Double(layout.text.count) * 3.4 + 6, 9) * u
            let near = simd_clamp(SIMD2<Double>.zero, layout.label - half, layout.label + half)
            let gap = simd_length(near) - 0.025
            #expect(gap >= SketchDimensionLayout.standOff * u - 1e-9 && gap < 2 * SketchDimensionLayout.standOff * u, "\(type): \(gap / u) points clear")
        }
    }

    @Test func aDraggedDimensionStaysWhereItWasPut() throws {
        var constraint = SketchConstraint(id: 0, type: "Distance", value: 10, elements: [.curve(0)])
        constraint.labelOffset = SIMD2(9, 4)
        let layout = try #require(SketchDimensionLayout(constraint, in: line(), unitsPerPoint: 0.1))
        #expect(simd_distance(layout.label, SIMD2(14, 4)) < 1e-9)
        // The dimension line runs on past the end to reach the number.
        let reach = layout.lines.map { max($0.0.x, $0.1.x) }.max() ?? 0
        #expect(abs(reach - 14) < 1e-9)
    }
}

@Suite struct SurfaceFinishTests {
    private let window = """
    @cadmium(version = 1)
    @settings(defaultLengthUnit = mm)

    Body = body(material = "glass") {
      s0 = sketch(on = XY) {
        c = circle(center = [0, 0], radius = 12)
      }
      window = extrude(s0, length = 6)
      ground = surface(texture = ground)
      ar = surface(faces = [window.end], scratchDig = "20-10", flatness = "λ/10", coating = antiReflection, wavelength = "1064 nm", angle = 0deg, reflectance = "R < 0.25 %")
    }
    """

    @Test func aFinishIsWrittenAsItIsRead() throws {
        let contents = try DocumentContents(script: window)
        let saved = contents.script
        #expect(try DocumentContents(script: saved).script == saved)
        #expect(saved.contains(#"coating = antiReflection"#))
        guard case let .surface(surface)? = contents.features.last?.kind else {
            Issue.record("The last feature is not a surface finish.")
            return
        }
        #expect(surface.faces == ["window.end"])
        #expect(surface.finish.scratchDig == "20-10")
        #expect(surface.finish.summary == "20-10 · λ/10 · AR 1064 nm at 0° R < 0.25 %")
    }

    @Test func aFaceTakesTheLastFinishThatNamesIt() async throws {
        let contents = try DocumentContents(script: window)
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        // One part: the finishes leave the solid as it was, and stand for it.
        let part = try #require(evaluation.model.parts.first { !$0.isSketch })
        #expect(evaluation.model.parts.count { !$0.isSketch } == 1)
        #expect(part.object.material == .glass)
        let coated = part.finishes.filter { $0.value.coating == .antiReflection }
        #expect(coated.count == 1)
        // Every other face is ground, by the finish that names none.
        #expect(part.finishes.count >= 3)
        #expect(part.finishes.values.count { $0.texture == .ground } == part.finishes.count - 1)
        #expect(evaluation.model.finishLegend.count == 2)
    }

    @Test func aTextureThatIsNotOneIsRefused() {
        let text = window.replacingOccurrences(of: #"texture = ground"#, with: #"texture = velvet"#)
        #expect(throws: (any Error).self) { try DocumentContents(script: text) }
        let quoted = window.replacingOccurrences(of: #"texture = ground"#, with: #"texture = "ground""#)
        #expect(throws: (any Error).self) { try DocumentContents(script: quoted) }
    }
}

@Suite struct MaterialPropertyTests {
    @Test func everyMaterialHasFiguresThatMakeSense() {
        for material in PartMaterial.allCases {
            let properties = material.properties
            #expect(properties.density > 500 && properties.density < 25000, "\(material.title)")
            #expect(properties.youngsModulus > 0 && properties.thermalConductivity > 0)
            #expect(properties.electricalResistivity > 0)
            // Only plain steel and cast iron are magnetic; stainless 304 barely, by how much it was worked.
            if material == .steel || material == .castIron {
                #expect(properties.relativePermeability > 10)
            } else {
                #expect(abs(properties.relativePermeability - 1) < 0.01, "\(material.title)")
            }
            // What light passes has an index; a conductor has no dielectric constant.
            if material.isTransparent { #expect(properties.refractiveIndex != nil) }
            #expect(PartMaterial(scriptName: material.scriptName) == material)
        }
    }

    @Test func aMassComesFromTheVolume() {
        // A 10 mm cube of copper: one cubic centimeter, a little under nine grams.
        #expect(abs(PartMaterial.copper.properties.mass(ofVolume: 1000) - 8.94) < 1e-9)
        #expect(PartMaterial.copper.properties.electricalConductivity > 5e7)
    }
}

@Suite struct CalculatorTests {
    @Test func aFieldWorksOutWhatIsTyped() throws {
        #expect(try Calculator.value(of: "1+2", unit: "mm") == 3)
        #expect(try Calculator.value(of: "12,5", unit: "mm") == 12.5)
        #expect(abs(try Calculator.value(of: "2 in + 1 mm", unit: "mm") - 51.8) < 1e-9)
        #expect(abs(try Calculator.value(of: "(pi/2) rad", unit: "°") - 90) < 1e-9)
        #expect(abs(try Calculator.value(of: "sqrt(2)*10") - 14.142135623731) < 1e-9)
        #expect(throws: Calculator.Failure.self) { try Calculator.value(of: "3 *", unit: "mm") }
        #expect(throws: Calculator.Failure.self) { try Calculator.value(of: "2 kg", unit: "mm") }
    }

    @Test func anEqualsSignKeepsTheCalculation() throws {
        #expect(try Calculator.entry("1+2", unit: "mm") == Calculator.Entry(value: 3))
        #expect(try Calculator.entry(" = 25.4/2", unit: "mm") == Calculator.Entry(value: 12.7, formula: "25.4/2"))
    }

    @Test func keptCalculationsAreWrittenAndReadBack() throws {
        let text = """
        @cadmium(version = 1)
        @settings(defaultLengthUnit = mm)

        s0 = sketch(on = XY) {
          c = circle(center = [0, 0], radius = 12)
          diameter(c, var 24 <= 2 * 12)
        }
        post = extrude(s0, length = var 12.7 <= 25.4/2)
        """
        let contents = try DocumentContents(script: text)
        let post = try #require(contents.features.last)
        #expect(post.formulas == ["length": "25.4/2"])
        #expect(Feature.formulaKey("Bottom Radius") == "bottomRadius")
        guard case let .sketch(sketch) = contents.features[0].kind else { return }
        #expect(sketch.constraints.contains { $0.formula == "2 * 12" })
        let again = try DocumentContents(script: contents.script)
        #expect(again.features.last?.formulas == post.formulas)
        #expect(again.script == contents.script)
    }
}

/// A FreeCAD document written by hand, for what the files to hand do not
/// have: a body two containers deep, with a hole in it, and a link.
@Suite struct FCStdContainerTests {
    private static func object(_ name: String, _ properties: String) -> String {
        "<Object name=\"\(name)\"><Properties>\(properties)</Properties></Object>"
    }

    private static func property(_ name: String, _ value: String) -> String {
        "<Property name=\"\(name)\">\(value)</Property>"
    }

    private static func placement(_ p: SIMD3<Double> = .zero, q: SIMD4<Double> = SIMD4(0, 0, 0, 1)) -> String {
        property("Placement", "<PropertyPlacement Px=\"\(p.x)\" Py=\"\(p.y)\" Pz=\"\(p.z)\" Q0=\"\(q.x)\" Q1=\"\(q.y)\" Q2=\"\(q.z)\" Q3=\"\(q.w)\"/>")
    }

    private static func group(_ names: [String]) -> String {
        property("Group", "<LinkList count=\"\(names.count)\">" + names.map { "<Link value=\"\($0)\"/>" }.joined() + "</LinkList>")
    }

    private static func link(_ name: String, _ target: String) -> String {
        property(name, "<Link value=\"\(target)\"/>")
    }

    private static func line(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> String {
        "<Geometry type=\"Part::GeomLineSegment\"><LineSegment StartX=\"\(a.x)\" StartY=\"\(a.y)\" StartZ=\"0\" EndX=\"\(b.x)\" EndY=\"\(b.y)\" EndZ=\"0\"/></Geometry>"
    }

    /// A 10 × 20 plate 5 thick with a hole of diameter 4 through it at
    /// (5, 10), in "Inner" — a quarter turn about Z, then 50 along Y — in
    /// "Outer", 100 along X. `depth` nil is through all.
    private static func document(depth: Double? = nil, hidesOuter: Bool = false) -> Data {
        let quarter = SIMD4(0, 0, 0.5.squareRoot(), 0.5.squareRoot())
        let corners = [SIMD2(0.0, 0.0), SIMD2(10, 0), SIMD2(10, 20), SIMD2(0, 20)]
        let outline = (0..<4).map { line(corners[$0], corners[($0 + 1) % 4]) }.joined()
        let types = [
            ("App::Part", "Outer"), ("App::Part", "Inner"), ("PartDesign::Body", "Body"),
            ("Sketcher::SketchObject", "Sketch"), ("PartDesign::Pad", "Pad"),
            ("Sketcher::SketchObject", "Sketch001"), ("PartDesign::Hole", "Hole"), ("App::Link", "Link"),
        ]
        let data = [
            object("Outer", placement(SIMD3(100, 0, 0)) + group(["Inner"])
                + property("Visibility", "<Bool value=\"\(!hidesOuter)\"/>")),
            object("Inner", placement(SIMD3(0, 50, 0), q: quarter) + group(["Body"])),
            object("Body", placement() + group(["Sketch", "Pad", "Sketch001", "Hole"]) + link("Tip", "Hole")),
            object("Sketch", placement() + property("Geometry", "<GeometryList count=\"4\">\(outline)</GeometryList>")),
            object("Pad", link("Profile", "Sketch") + link("BaseFeature", "")
                + property("Length", "<Float value=\"5\"/>") + property("Type", "<Integer value=\"0\"/>")),
            object("Sketch001", placement(SIMD3(0, 0, 5)) + property(
                "Geometry",
                "<GeometryList count=\"1\"><Geometry type=\"Part::GeomCircle\"><Circle CenterX=\"5\" CenterY=\"10\" CenterZ=\"0\" NormalX=\"0\" NormalY=\"0\" NormalZ=\"1\" Radius=\"1\"/></Geometry></GeometryList>"
            )),
            object("Hole", link("Profile", "Sketch001") + link("BaseFeature", "Pad")
                + property("Diameter", "<Float value=\"4\"/>") + property("Depth", "<Float value=\"\(depth ?? 25)\"/>")
                + property("DepthType", "<Integer value=\"\(depth == nil ? 1 : 0)\"/>")
                + property("DrillPoint", "<Integer value=\"1\"/>") + property("Threaded", "<Bool value=\"true\"/>")
                + property("ModelThread", "<Bool value=\"false\"/>")),
            object("Link", link("LinkedObject", "Body")),
        ]
        let xml = "<Document SchemaVersion=\"4\" ProgramVersion=\"1.0.0\"><Objects Count=\"\(types.count)\">"
            + types.map { "<Object type=\"\($0.0)\" name=\"\($0.1)\"/>" }.joined()
            + "</Objects><ObjectData Count=\"\(types.count)\">" + data.joined() + "</ObjectData></Document>"
        return Data(xml.utf8)
    }

    @Test func aBodyStandsWhereItsContainersPutIt() async throws {
        let imported = try FCStdImport(documentXML: Self.document())
        let evaluation = await Evaluator().evaluate(imported.contents)
        // What is left standing: the plate with its hole.
        let last = try #require(imported.contents.features.last {
            !$0.isInstance && evaluation.states[$0.id]?.isConsumed == false && evaluation.states[$0.id]?.infoInBody != nil
        })
        let info = try #require(evaluation.states[last.id]?.infoInBody)
        // The parts stand where FreeCAD's do, and are what put it there:
        // nothing is built to move it.
        #expect(!imported.contents.features.contains { if case .move = $0.kind { true } else { false } })
        let frame = imported.contents.frame(of: last.id)
        #expect(simd_length(frame.position - SIMD3(100, 50, 0)) < 1e-9 && abs(frame.angle - 90) < 1e-9)
        // What the pad and the hole were made from is in the part with them.
        #expect(imported.contents.features.filter(\.isSketch).allSatisfy { imported.contents.partOf[$0.id] != nil })
        // The plate less the hole, and nothing else changed by the move.
        #expect(abs(info.volume - (1000 - .pi * 4 * 5)) < 1e-6)
        // x 0…10, y 0…20 turned to x −20…0, y 0…10, then moved by (100, 50).
        #expect(abs(info.min.x - 80) < 1e-6 && abs(info.max.x - 100) < 1e-6)
        #expect(abs(info.min.y - 50) < 1e-6 && abs(info.max.y - 60) < 1e-6)
        #expect(abs(info.min.z) < 1e-6 && abs(info.max.z - 5) < 1e-6)
        #expect(!last.isHidden)
    }

    @Test func aHoleIsCutAtItsDiameterNotItsSketchs() async throws {
        let imported = try FCStdImport(documentXML: Self.document())
        let hole = try #require(imported.report.first { $0.object == "Hole" })
        // Its thread is cosmetic, in FreeCAD as here, and that is said.
        guard case let .approximated(why) = hole.outcome, why.contains("thread is cosmetic") else {
            Issue.record("a hole with a cosmetic thread should say so: \(hole.outcome)")
            return
        }
        // Blind, and shallower than the plate: the drill's point at its end,
        // 2 / tan 59° deep.
        let blind = try FCStdImport(documentXML: Self.document(depth: 2))
        let evaluation = await Evaluator().evaluate(blind.contents)
        let last = try #require(blind.contents.features.last {
            !$0.isInstance && evaluation.states[$0.id]?.isConsumed == false && evaluation.states[$0.id]?.infoInBody != nil
        })
        let point = Double.pi * 4 * (2 / tan(59 * Double.pi / 180)) / 3
        #expect(abs((evaluation.states[last.id]?.infoInBody?.volume ?? 0) - (1000 - .pi * 4 * 2 - point)) < 1e-6)
    }

    @Test func aLinkToABodyIsAnInstanceOfIt() async throws {
        let imported = try FCStdImport(documentXML: Self.document())
        let link = try #require(imported.report.first { $0.object == "Link" })
        #expect(link.outcome == .translated)
        // Outside the parts the body is in, and at the origin: the plate
        // as it was made, and not where the parts put the body itself.
        let instance = try #require(imported.contents.features.first { $0.name == "Link" })
        #expect(instance.isInstance && imported.contents.partOf[instance.id] == nil)
        let evaluation = await Evaluator().evaluate(imported.contents)
        let info = try #require(evaluation.states[instance.id]?.infoInBody)
        #expect(abs(info.volume - (1000 - .pi * 4 * 5)) < 1e-6)
        #expect(simd_length(info.min) < 1e-6 && simd_length(info.max - SIMD3(10, 20, 5)) < 1e-6)
        // The plate and the link to it: the hole's sketch is the hole's.
        #expect(evaluation.failures == 0 && evaluation.model.parts.count == 2, "\(evaluation.model.parts.map(\.isSketch))")
    }

    @Test func whatIsInAHiddenContainerIsHidden() async throws {
        // The part is what is hidden, and what is in it is not drawn.
        let imported = try FCStdImport(documentXML: Self.document(hidesOuter: true))
        let outer = try #require(imported.contents.features.first { $0.name == "Outer" })
        #expect(outer.isHidden)
        let last = try #require(imported.contents.features.last { !$0.isInstance })
        #expect(!last.isHidden && imported.contents.hiddenByPart.contains(last.id))
        let evaluation = await Evaluator().evaluate(imported.contents)
        // The link to the body is outside the part and shows it still, as
        // it does in FreeCAD; the body itself is not drawn.
        let link = try #require(imported.contents.features.first { $0.name == "Link" })
        #expect(evaluation.model.parts.allSatisfy { evaluation.featureIDs[$0.id] == link.id })
        #expect(evaluation.model.parts.count == 1)
    }

    @Test func freeCADsPartsComeAcrossHoldingWhatTheyHeld() throws {
        let contents = try FCStdImport(documentXML: Self.document()).contents
        let outer = try #require(contents.features.first { $0.name == "Outer" })
        let inner = try #require(contents.features.first { $0.name == "Inner" })
        #expect(outer.isPart && inner.isPart && inner.container == outer.id && outer.container == nil)
        // The body is in the inner part, by its first feature and so by
        // its last.
        let last = try #require(contents.features.last { !$0.isInstance })
        #expect(contents.partOf[last.id] == inner.id)
        #expect(contents.members(of: outer.id).contains(last.id))
        // And reads back from its own script as it was.
        let again = try DocumentContents(script: contents.script)
        #expect(again.features.first { $0.name == "Inner" }?.container == again.features.first { $0.name == "Outer" }?.id)
    }

    /// A shape OpenCascade wrote, from the kernel's own samples.
    private static func sample(_ name: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Kernel/fixtures/brep/\(name).brp"))
    }

    private static func shape(_ file: String) -> String {
        property("Shape", "<Part file=\"\(file)\"/>")
    }

    /// Solids that were imported into FreeCAD and have no history: the same
    /// 10 × 20 × 30 block stored twice, one of them in "Holder", 1000 up; a
    /// chamfer, which is not rebuilt, stored as a cylinder; and a link to
    /// the first block.
    private static func storedDocument() -> Data {
        let types = [
            ("App::Part", "Holder"), ("Part::Feature", "Screw"), ("Part::Feature", "Screw001"),
            ("Part::Chamfer", "Odd"), ("App::Link", "Link"), ("Part::Feature", "Lost"),
        ]
        let data = [
            object("Holder", placement(SIMD3(0, 0, 1000)) + group(["Screw"])),
            object("Screw", placement(SIMD3(100, 0, 0)) + shape("Screw.Shape.brp")),
            object("Screw001", placement(SIMD3(0, 100, 0)) + shape("Screw001.Shape.brp")),
            object("Odd", placement() + shape("Odd.Shape.brp")),
            object("Link", link("LinkedObject", "Screw") + placement(SIMD3(0, 0, 50))),
            object("Lost", placement() + shape("Lost.Shape.brp")),
        ]
        let xml = "<Document SchemaVersion=\"4\" ProgramVersion=\"1.0.0\"><Objects Count=\"\(types.count)\">"
            + types.map { "<Object type=\"\($0.0)\" name=\"\($0.1)\"/>" }.joined()
            + "</Objects><ObjectData Count=\"\(types.count)\">" + data.joined() + "</ObjectData></Document>"
        return Data(xml.utf8)
    }

    private static func storedImport() throws -> FCStdImport {
        let box = try sample("movedbox"), cylinder = try sample("cylinder")
        return try FCStdImport(documentXML: storedDocument()) { file in
            switch file {
            case "Screw.Shape.brp", "Screw001.Shape.brp": box
            case "Odd.Shape.brp": cylinder
            default: nil
            }
        }
    }

    @Test func aSolidWithNoHistoryIsReadFromItsStoredShape() async throws {
        let imported = try Self.storedImport()
        let evaluation = await Evaluator().evaluate(imported.contents)
        func info(_ name: String) throws -> SolidInfo {
            let feature = try #require(imported.contents.features.first { $0.name == name })
            return try #require(evaluation.states[feature.id]?.infoInBody)
        }
        // Where the object's Placement and its container put it, and not
        // where the stored shape itself was last moved to.
        let screw = try info("Screw 2")
        #expect(abs(screw.volume - 6000) < 1e-6)
        #expect(abs(screw.min.x - 100) < 1e-6 && abs(screw.max.x - 110) < 1e-6)
        #expect(abs(screw.min.z - 1000) < 1e-6 && abs(screw.max.z - 1030) < 1e-6)
        let second = try info("Screw001 2")
        #expect(abs(second.min.y - 100) < 1e-6 && abs(second.max.y - 120) < 1e-6 && abs(second.min.z) < 1e-6)
        #expect(imported.report.first { $0.object == "Screw" }?.outcome == .translated)

        // What is not rebuilt stands as it was stored, and is said to.
        #expect(abs(try info("Odd").volume - 942.477796) < 1e-5)
        guard case let .approximated(why) = try #require(imported.report.first { $0.object == "Odd" }).outcome else {
            Issue.record("a shape standing in for a feature should be marked approximated")
            return
        }
        #expect(why.contains("stands in"))

        // A link is what it links to shown again, where the link puts it:
        // an instance, with no solid of its own to carry.
        let link = try info("Link")
        #expect(abs(link.volume - 6000) < 1e-6 && abs(link.min.z - 50) < 1e-6 && abs(link.min.x) < 1e-6)
        let instance = try #require(imported.contents.features.first { $0.name == "Link" })
        #expect(instance.isInstance && !imported.contents.features.contains { $0.note?.text.hasPrefix("Link: ") == true })
        let drawn = try #require(evaluation.model.parts.first { evaluation.featureIDs[$0.id] == instance.id })
        let low = DimensionalBounds(of: drawn.mesh).min
        #expect(abs(low.z - 50) < 1e-3 && abs(low.x) < 1e-3)
        #expect(imported.report.first { $0.object == "Link" }?.outcome == .translated)

        // With no stored shape to read, it is still left out and said so.
        guard case .skipped = try #require(imported.report.first { $0.object == "Lost" }).outcome else {
            Issue.record("a shape that cannot be read should be reported as left out")
            return
        }
    }

    @Test func theSameStoredSolidIsOneFileInTheDocument() throws {
        let imported = try Self.storedImport()
        let package = DocumentPackage(imported.contents)
        // The block twice over and the cylinder once; the link to the
        // block shows it and carries nothing.
        #expect(package.files.keys.filter { $0.hasPrefix("Imports/") }.count == 2)
        let back = try package.contents()
        #expect(back.features.count == imported.contents.features.count)
        func texts(_ contents: DocumentContents) -> [String] {
            contents.features.compactMap { if case let .step(step) = $0.kind { step.text } else { nil } }
        }
        #expect(texts(back) == texts(imported.contents) && texts(back).count == 3)
    }
}

@Suite struct OpticsTests {
    /// A lens flat on the side the light comes in by, its curved face of
    /// radius 50 on the far side, 4 thick at the middle; a beam along Z from
    /// behind it; a detector where a thin sliver of beam comes to a point.
    private static func bench(
        beamRadius: Double = 8, wavelength: Double = 587.6, detectorAt: Double? = nil
    ) -> (contents: DocumentContents, lens: UUID, source: UUID, detector: UUID) {
        var contents = DocumentContents()
        var sphere = Feature.Sphere()
        sphere.radius = 50
        sphere.placement.position = SIMD3(0, 0, 4 - 50)
        let ball = contents.add(.sphere(sphere), named: "Ball")
        var box = Feature.Box()
        (box.length, box.width, box.height) = (60, 60, 4)
        box.corner = Placement(position: SIMD3(-30, -30, 0))
        let slab = contents.add(.box(box), named: "Slab")
        let lens = contents.add(
            .boolean(Feature.Boolean(operation: .intersect, target: ball.id, tools: [slab.id])), named: "Lens"
        )
        contents.features[contents.features.count - 1].material = .glass

        var source = Feature.LightSource()
        source.shape = .beam
        source.radius = beamRadius
        source.wavelength = wavelength
        source.placement.position = SIMD3(0, 0, -20)
        let light = contents.add(.source(source), named: "Light")
        var detector = Feature.Detector()
        let index = PartMaterial.glass.refractiveIndex(at: 587.6)!
        detector.placement.position = SIMD3(0, 0, detectorAt ?? 4 + 50 / (index - 1))
        let plate = contents.add(.detector(detector), named: "Detector")
        return (contents, lens.id, light.id, plate.id)
    }

    @Test func aLensBringsABeamToASpotWhereItsCurveSays() async throws {
        // A sliver of beam down the middle lands on one point.
        let thin = Self.bench(beamRadius: 0.2)
        let narrow = try #require(await Evaluator().evaluate(thin.contents).optics)
        #expect(narrow.problem == nil)
        #expect(narrow.rays.count == 127 && narrow.count(.detector) == 127)
        let point = try #require(narrow.spot)
        #expect(point.rmsRadius < 1e-5)
        // What gets through is what two faces of glass let through.
        let index = PartMaterial.glass.refractiveIndex(at: 587.6)!
        let kept = pow(1 - pow((index - 1) / (index + 1), 2), 2)
        #expect(abs(point.throughput - kept) < 1e-4)

        // A wide beam does not: the edge of the lens is too strong, so the
        // spot is smallest short of where the middle focuses.
        let wide = Self.bench()
        let analysis = try #require(await Evaluator().evaluate(wide.contents).optics)
        let spot = try #require(analysis.spot)
        #expect(spot.rmsRadius > 0.01 && spot.geometricRadius > spot.rmsRadius)
        #expect(abs(simd_length(spot.centroid)) < 1e-9)
        let best = spot.bestFocus
        #expect(best.shift < -0.1 && best.rmsRadius < spot.rmsRadius)
        #expect(spot.encircled(0.8) <= spot.geometricRadius && spot.encircled(0.8) > 0)
        // Moving the detector there gives the spot the sum said it would.
        let moved = Self.bench(detectorAt: 4 + 50 / (index - 1) + best.shift)
        let there = try #require(await Evaluator().evaluate(moved.contents).optics?.spot)
        #expect(abs(there.rmsRadius - best.rmsRadius) < 1e-9)
        #expect(abs(there.bestFocus.shift) < 1e-6)
    }

    @Test func blueFocusesShortOfRed() async throws {
        #expect(abs(PartMaterial.glass.refractiveIndex(at: 587.6)! - 1.5168) < 1e-4)
        #expect(abs(PartMaterial.fusedSilica.refractiveIndex(at: 587.6)! - 1.4585) < 1e-4)
        #expect(PartMaterial.aluminum.refractiveIndex(at: 587.6) == nil)
        func focus(_ wavelength: Double) async throws -> Double {
            let bench = Self.bench(beamRadius: 0.5, wavelength: wavelength)
            return try #require(await Evaluator().evaluate(bench.contents).optics?.spot).bestFocus.shift
        }
        let blue = try await focus(486.1), red = try await focus(656.3)
        // By the two indices: f = R / (n − 1).
        let want = 50 / (PartMaterial.glass.refractiveIndex(at: 486.1)! - 1)
            - 50 / (PartMaterial.glass.refractiveIndex(at: 656.3)! - 1)
        #expect(blue < 0 && red > 0)
        #expect(abs((blue - red) - want) < 0.01)
    }

    @Test func aPartInTheWayStopsLightUntilItIsHidden() async throws {
        var bench = Self.bench()
        var box = Feature.Box()
        (box.length, box.width, box.height) = (40, 40, 2)
        box.corner = Placement(position: SIMD3(0, -20, 30))
        let blade = bench.contents.add(.box(box), named: "Blade")
        let evaluator = Evaluator()
        let clipped = try #require(await evaluator.evaluate(bench.contents).optics)
        #expect(clipped.count(.stopped) > 20 && clipped.count(.detector) > 20)
        #expect(clipped.count(.stopped) + clipped.count(.detector) == clipped.rays.count)
        #expect(try #require(clipped.spot).centroid.x > 0.01)

        let index = try #require(bench.contents.features.firstIndex { $0.id == blade.id })
        bench.contents.features[index].isHidden = true
        let clear = try #require(await evaluator.evaluate(bench.contents).optics)
        #expect(clear.count(.detector) == clear.rays.count)

        // The rays are drawn as the light source's own part, and the
        // detector as its outline.
        let model = await evaluator.evaluate(bench.contents).model
        let rays = try #require(model.parts.first { $0.object.name == "Light" })
        #expect(rays.mesh.indices.isEmpty && rays.mesh.edgeCount > clear.rays.count * 3)
        #expect(model.parts.first { $0.object.name == "Detector" }?.mesh.edgeCount == 6)
    }

    @Test func aMirrorCoatedFaceTurnsLightBack() async throws {
        var contents = DocumentContents()
        var box = Feature.Box()
        (box.length, box.width, box.height) = (40, 40, 5)
        box.corner = Placement(position: SIMD3(-20, -20, 0))
        let plate = contents.add(.box(box), named: "Plate")
        let topology = try #require(await Evaluator().evaluate(contents).states[plate.id]?.topology)
        var source = Feature.LightSource()
        source.shape = .beam
        source.rays = 7
        source.placement.position = SIMD3(0, 0, -30)
        _ = contents.add(.source(source), named: "Light")
        // Bare aluminum stops it.
        let bare = try #require(await Evaluator().evaluate(contents).optics)
        #expect(bare.count(.stopped) == 7)
        // Coated all over, it comes straight back.
        _ = contents.add(
            .surface(Feature.Surface(target: plate.id, finish: SurfaceFinish(coating: .mirror))), named: "Coat"
        )
        let coated = try #require(await Evaluator().evaluate(contents).optics)
        #expect(coated.count(.escaped) == 7)
        #expect(coated.rays.allSatisfy { abs($0.direction.z + 1) < 1e-12 && abs($0.weight - 0.97) < 1e-12 })
        // Lit from both sides and coated one face at a time: the two flats
        // each send one beam back and stop the other, and the four sides do
        // nothing, which is so only if the kernel numbers faces as the
        // drawing names them.
        var above = source
        above.placement = Placement(position: SIMD3(0, 0, 40), rotation: simd_quatd(angle: .pi, axis: SIMD3(1, 0, 0)))
        _ = contents.add(.source(above), named: "Above")
        var returned = [Int]()
        for face in topology.faces {
            contents.features[contents.features.count - 2].kind = .surface(
                Feature.Surface(target: plate.id, faces: face.names.map { FaceReference($0) }, finish: SurfaceFinish(coating: .mirror))
            )
            let lit = try #require(await Evaluator().evaluate(contents).optics)
            #expect(lit.rays.count == 14)
            returned.append(lit.count(.escaped))
        }
        #expect(returned.sorted() == [0, 0, 0, 0, 7, 7])
    }

    @Test func aPointSendsAConeAndTheScriptKeepsIt() throws {
        var source = Feature.LightSource()
        source.halfAngle = 12
        source.rays = 60
        source.placement = Placement(position: SIMD3(1, 2, 3), rotation: simd_quatd(angle: .pi / 2, axis: SIMD3(0, 1, 0)))
        let rays = source.emitted()
        // One, six, twelve, eighteen, twenty-four: the first count past 60.
        #expect(rays.count == 61)
        #expect(rays.allSatisfy { $0.origin == SIMD3(1, 2, 3) && abs(simd_length($0.direction) - 1) < 1e-12 })
        // Turned to point along X, and no further off it than the half angle.
        #expect(abs(rays[0].direction.x - 1) < 1e-12)
        let widest = rays.map { acos(min($0.direction.x, 1)) }.max()! * 180 / .pi
        #expect(abs(widest - 12) < 1e-9)

        var contents = DocumentContents()
        _ = contents.add(.source(source), named: "Light")
        var beam = Feature.LightSource()
        beam.shape = .beam
        beam.radius = 3
        beam.wavelength = 1064
        beam.surroundingIndex = 1.33
        _ = contents.add(.source(beam), named: "Beam")
        var detector = Feature.Detector()
        (detector.width, detector.height) = (12, 8)
        detector.placement.position = SIMD3(0, 0, 40)
        _ = contents.add(.detector(detector), named: "Detector")
        let back = try DocumentContents(script: contents.script)
        #expect(back.features.map(\.kind) == contents.features.map(\.kind))
        #expect(contents.script.contains("lightSource(") && contents.script.contains("detector("))
    }
}

/// A spline held to an equation the user writes, with parameters the
/// solver fits to the curve's points.
@Suite struct SketchEquationTests {
    /// A spline from (0, 0.5) up to (10, 24), its start on the origin and
    /// its end held at (10, 25).
    private func rise() throws -> Feature.Sketch {
        var sketch = Feature.Sketch()
        let plan = SketchDrawPlan(geometry: [.spline(through: [SIMD2(0, 0.5), SIMD2(5, 7), SIMD2(10, 24)])])
        try sketch.draw(plan)
        try sketch.constrain([
            SketchConstraintSpec(.coincident, SketchElement(geometry: 0, point: .start), .origin),
            SketchConstraintSpec(.distanceX, SketchElement(geometry: 0, point: .end), value: 10),
            SketchConstraintSpec(.distanceY, SketchElement(geometry: 0, point: .end), value: 25),
        ])
        return sketch
    }

    private func onParabola(_ point: SIMD2<Double>) -> Bool {
        abs(point.y - point.x * point.x / 4) < 1e-7
    }

    @Test func anEquationIsReadWithItsParameters() throws {
        let parabola = try SketchEquation("y = a*x^2 + c")
        #expect(parabola.form == .graph)
        #expect(parabola.parameters.map(\.name) == ["a", "c"])
        #expect(parabola.parameters.allSatisfy { !$0.isHeld })
        #expect(try SketchEquation("x = k*y^3 - sin(y/w)").form == .sideways)
        #expect(try SketchEquation("x^2 + y^2 = r^2").form == .implicit)
        // π and e are numbers, not parameters.
        #expect(try SketchEquation("y = amp*cos(2*pi*x/period) + e").parameters.map(\.name) == ["amp", "period"])
        #expect(throws: (any Error).self) { try SketchEquation("y = a x^2") }
        #expect(throws: (any Error).self) { try SketchEquation("y = log(x)") }
        #expect(throws: (any Error).self) { try SketchEquation("y = frob(x)") }
        #expect(throws: (any Error).self) { try SketchEquation("y = ") }
        #expect(throws: (any Error).self) { try SketchEquation("y = name*x") }
        // A parameter kept from the equation before keeps its value.
        var held = parabola
        held.parameters[0] = .init(name: "a", value: 0.5, isHeld: true)
        let changed = try SketchEquation("y = a*x^3 + c + d", keeping: held)
        #expect(changed.parameters.map(\.name) == ["a", "c", "d"])
        #expect(changed.parameters[0].value == 0.5 && changed.parameters[0].isHeld)
    }

    @Test func twoPointsFixAParabola() throws {
        var sketch = try rise()
        try sketch.setEquation("y = a*x^2 + c", on: 0)
        let state = try sketch.solve()
        #expect(state.status == .fullyConstrained)
        let equation = try #require(sketch.constraints.last?.equation)
        #expect(abs(equation.parameters[0].value - 0.25) < 1e-9)
        #expect(abs(equation.parameters[1].value) < 1e-9)
        let fit = try #require(state.equations[sketch.constraints.count - 1])
        #expect(fit.problem == nil && abs(fit.values[0] - 0.25) < 1e-9)
        // The point it was drawn through is carried onto the curve, and the
        // curve drawn is the parabola itself between the ends.
        let piece = try #require(sketch.geometry.first)
        #expect(piece.points.allSatisfy(onParabola))
        let curve = try #require(piece.equationCurve)
        #expect(simd_distance(curve.poles.first!, SIMD2(0, 0)) < 1e-9)
        #expect(simd_distance(curve.poles.last!, SIMD2(10, 25)) < 1e-9)
        #expect(piece.polyline().allSatisfy(onParabola))

        // The equation taken off: the spline is the curve through its
        // points again.
        var gone = sketch
        gone.removeConstraints([gone.constraints.count - 1])
        #expect(gone.geometry[0].equationCurve == nil)

        // One end let go: the curve can move, and says how much.
        var loose = sketch
        loose.removeConstraints([2])
        #expect(try loose.solve().degreesOfFreedom == 1)

        // A parameter held: the end it fixed is now worked out from it.
        var held = sketch
        held.removeConstraints([2])
        let position = held.constraints.count - 1
        try held.holdParameter("a", at: 1, constraint: position)
        #expect(try held.solve().status == .fullyConstrained)
        #expect(abs(held.geometry[0].end.y - 100) < 1e-7)
        // Held where both ends fix it already: it would add nothing.
        #expect(throws: Feature.Sketch.EquationRefusal.fixedAlready("a")) {
            try sketch.holdParameter("a", at: 0.25, constraint: sketch.constraints.count - 1)
        }
        // Held elsewhere: the ends cannot both hold.
        #expect(throws: (any Error).self) {
            try sketch.holdParameter("a", at: 1, constraint: sketch.constraints.count - 1)
        }
    }

    @Test func aThirdPointOverConstrainsUnlessItIsOnTheCurve() throws {
        var sketch = try rise()
        try sketch.setEquation("y = a*x^2 + c", on: 0)
        func lockedPoint(_ at: SIMD2<Double>, in sketch: inout Feature.Sketch) throws -> SketchElement {
            let index = sketch.add(.point(at))
            let point = SketchElement(geometry: index, point: .start)
            try sketch.constrain([
                SketchConstraintSpec(.distanceX, point, value: at.x),
                SketchConstraintSpec(.distanceY, point, value: at.y),
            ])
            return point
        }
        // Off the parabola the two fixed ends made: refused, and the sketch
        // is left as it was.
        var off = sketch
        let away = try lockedPoint(SIMD2(4, 4.5), in: &off)
        let before = off
        #expect(throws: Feature.Sketch.Refusal.conflicting) {
            try off.constrain([SketchConstraintSpec(.pointOnObject, away, SketchElement(geometry: 0, point: .curve))])
        }
        #expect(off == before)
        // On it: it adds nothing.
        var on = sketch
        let there = try lockedPoint(SIMD2(4, 4), in: &on)
        #expect(throws: Feature.Sketch.Refusal.redundant) {
            try on.constrain([SketchConstraintSpec(.pointOnObject, there, SketchElement(geometry: 0, point: .curve))])
        }
        on.add([SketchConstraintSpec(.pointOnObject, there, SketchElement(geometry: 0, point: .curve))])
        let state = try on.solve()
        #expect(!state.hasConflicts && state.degreesOfFreedom == 0)
        // A loose point put on the curve slides along it.
        var loose = sketch
        let free = SketchElement(geometry: loose.add(.point(SIMD2(3, 1))), point: .start)
        try loose.constrain([SketchConstraintSpec(.pointOnObject, free, SketchElement(geometry: 0, point: .curve))])
        #expect(try loose.solve().degreesOfFreedom == 1)
        #expect(onParabola(loose.geometry[free.geometry].start))
        // With only the end held, the point and the end fix a and c.
        var two = try rise()
        two.removeConstraints([0])
        try two.setEquation("y = a*x^2 + c", on: 0)
        #expect(try two.solve().degreesOfFreedom == 2)
    }

    @Test func aPointGoesOnASplineOnlyOnceItFollowsAnEquation() throws {
        var sketch = try rise()
        let point = SketchElement(geometry: sketch.add(.point(SIMD2(3, 3))), point: .start)
        let selection = [point, SketchElement(geometry: 0, point: .curve)]
        let kinds = selection.compactMap { SketchSelectionKind($0, in: sketch.geometry) }
        #expect(SketchConstraintRules.commands(for: kinds).contains(.pointOnObject))
        #expect(SketchConstraintRules.commands(for: [.spline]).contains(.equation))
        #expect(SketchConstraintRules.refusal(for: .pointOnObject, selection: selection, geometry: sketch.geometry, solver: nil) != nil)
        try sketch.setEquation("y = a*x^2 + c", on: 0)
        #expect(SketchConstraintRules.refusal(for: .pointOnObject, selection: selection, geometry: sketch.geometry, solver: nil) == nil)
    }

    @Test func aFunctionThatIsNotAPolynomialIsFollowedClosely() throws {
        var sketch = try rise()
        try sketch.setEquation("y = a*sin(x/8) + c", on: 0)
        #expect(try sketch.solve().status == .fullyConstrained)
        let equation = try #require(sketch.constraints.last?.equation)
        let (a, c) = (equation.parameters[0].value, equation.parameters[1].value)
        #expect(abs(c) < 1e-9 && abs(a - 25 / sin(1.25)) < 1e-7)
        let piece = sketch.geometry[0]
        #expect(piece.points.allSatisfy { abs($0.y - (a * sin($0.x / 8) + c)) < 1e-7 })
        // Laid out as a B-spline to within a millionth of its length.
        let along = piece.polyline()
        #expect(along.allSatisfy { abs($0.y - (a * sin($0.x / 8) + c)) < 30e-6 })
    }

    @Test func anEquationIsWrittenAndReadBackAndShapesTheSolid() async throws {
        let text = """
        outline = sketch(on = XY) {
          rim = spline(through = [[0, 0], [5, 7], [10, 25]])
          top = line(start = [10, 25], end = [0, 25])
          side = line(start = [0, 25], end = [0, 0])
          coincident([rim.end, top.start])
          coincident([top.end, side.start])
          coincident([side.end, rim.start])
          coincident([rim.start, ORIGIN])
          horizontal(top)
          horizontalDistance([ORIGIN, rim.end], 10)
          verticalDistance([ORIGIN, rim.end], 25)
          equation(rim, "y = a*x^2 + c")
        }
        slab = extrude(outline, length = 2)
        """
        let contents = try DocumentContents(script: text)
        let feature = try #require(contents.features.first { $0.name == "outline" })
        guard case let .sketch(sketch) = feature.kind else {
            Issue.record("outline is not a sketch")
            return
        }
        // Read without values, the parameters are worked out from the ends.
        let equation = try #require(sketch.constraints.first { $0.kind == .equation }?.equation)
        #expect(equation.text == "y = a*x^2 + c")
        #expect(abs(equation.parameters[0].value - 0.25) < 1e-9 && abs(equation.parameters[1].value) < 1e-9)
        #expect(sketch.geometry[0].points.allSatisfy(onParabola))
        // Written with them, as worked out, and read back the same.
        let script = contents.script
        #expect(script.contains(#"equation(rim, "y = a*x^2 + c", a = var 0.25, c = var 0)"#))
        let again = try DocumentContents(script: script)
        #expect(again.script == script)

        // The solid's side is the parabola: 2 × (250 − ∫ x²/4 from 0 to 10).
        let evaluation = await Evaluator().evaluate(contents)
        let slab = try #require(contents.features.first { $0.name == "slab" })
        let volume = try #require(evaluation.states[slab.id]?.info?.volume)
        let exact = 2 * (250 - 1000.0 / 12)
        #expect(abs(volume - exact) < 1e-3 * exact)
        // Turned about its straight side, Y: ∫ 2πx (25 − x²/4) from 0 to 10.
        let turning = try DocumentContents(script: text.replacingOccurrences(
            of: "slab = extrude(outline, length = 2)", with: "turned = revolve(outline, axis = Y, angle = 360deg)"
        ))
        let turned = try #require(turning.features.first { $0.name == "turned" })
        let turnedVolume = try #require(await Evaluator().evaluate(turning).states[turned.id]?.info?.volume)
        #expect(abs(turnedVolume - 1250 * Double.pi) < 1e-3 * 1250 * Double.pi)

        // A parameter held is written without var, and holds.
        let held = text.replacingOccurrences(of: #""y = a*x^2 + c")"#, with: #""y = a*x^2 + c", a = 0.5)"#)
            .replacingOccurrences(of: "  verticalDistance([ORIGIN, rim.end], 25)\n", with: "")
        let holding = try DocumentContents(script: held)
        #expect(holding.script.contains(#"a = 0.5, c = var 0)"#))
        guard case let .sketch(heldSketch) = try #require(holding.features.first { $0.name == "outline" }).kind else {
            Issue.record("outline is not a sketch")
            return
        }
        #expect(abs(heldSketch.geometry[0].end.y - 50) < 1e-7)
    }

    private func constants(_ contents: DocumentContents) throws -> [Double] {
        guard case let .sketch(sketch) = try #require(contents.features.first { $0.name == "outline" }).kind else { return [] }
        return try #require(sketch.constraints.first { $0.kind == .equation }?.equation).parameters.map(\.value)
    }

    /// An equation's constants are plain numbers of any size, and are
    /// written so as to read back as they are, to the last figure.
    @Test(arguments: [
        "a = -7.5260568e-6, b = -7.2065825e-8, c = 5.1234567890123e-13",
        "a = 0.123456789012345, b = 0.0001, c = 0",
        "a = 2.5e15, b = -1e-300, c = 6.02214076e23",
        "a = 1234567.891234567, b = var -7.2065825e-8, c = var 5.1234e-13",
    ])
    func anEquationsConstantsAreWrittenWhateverTheirSize(given: String) throws {
        let written = "equation(e0, \"x = v - a*y^4 - b*y^6 - c*y^8\", v = var 17.944, \(given))"
        let text = """
        outline = sketch(on = XY) {
          e0 = spline(through = [[var 17.944, var 0], [var 17.944, var 1], [var 17.944, var 2]])
          \(written)
        }
        """
        let contents = try DocumentContents(script: text, settling: false)
        let script = contents.script
        #expect(script.contains(written), "\(script)")
        #expect(try constants(DocumentContents(script: script, settling: false)) == constants(contents))
    }

    /// An aspheric lens's coefficients, the last of which to a length's six
    /// places is nothing, are kept through a solve and through saving, and
    /// a document saved twice is as it was saved once.
    @Test func anAsphericLensKeepsItsCoefficientsWhenSaved() throws {
        let written = #"a = -7.5260568e-6, b = -7.2065825e-8, c = 5.1234e-13"#
        let contents = try DocumentContents(script: """
        outline = sketch(on = XY) {
          e0 = spline(through = [[var 17.9, var 0], [var 17.8, var 5], [var 17.7, var 10]])
          horizontalDistance([ORIGIN, e0.start], 17.944)
          verticalDistance([ORIGIN, e0.start], 0)
          verticalDistance([ORIGIN, e0.end], 10)
          equation(e0, "x = v - a*y^4 - b*y^6 - c*y^8", \(written))
        }
        """)
        #expect(try constants(contents) == [17.944, -7.5260568e-6, -7.2065825e-8, 5.1234e-13])
        guard case let .sketch(sketch) = try #require(contents.features.first).kind else { return }
        let end = 17.944 + 7.5260568e-6 * 1e4 + 7.2065825e-8 * 1e6 - 5.1234e-13 * 1e8
        #expect(abs(sketch.geometry[0].end.x - end) < 1e-7)
        let script = contents.script
        #expect(script.contains("v = var 17.944, " + written), "\(script)")
        let again = try DocumentContents(script: script)
        #expect(try constants(again) == constants(contents))
        #expect(again.script == script)
    }

    @Test func aCurveInTIsReadWithItsParametersAndEnds() throws {
        let ellipse = try SketchEquation("x = a*cos(t), y = b*sin(t)")
        #expect(ellipse.form == .parametric)
        #expect(ellipse.parameters.map(\.name) == ["a", "b"])
        #expect(ellipse.ends.map(\.name) == [SketchEquation.startT, SketchEquation.endT])
        #expect(try SketchEquation("y = r*sin(t); x = r*cos(t)").parameters.map(\.name) == ["r"])
        // In an equation in x and y, t is a parameter like any other.
        #expect(try SketchEquation("y = t*x").ends.isEmpty)
        #expect(throws: (any Error).self) { try SketchEquation("x = a, y = b") }
        #expect(throws: (any Error).self) { try SketchEquation("x = y*t, y = t") }
        #expect(throws: (any Error).self) { try SketchEquation("x = t, x = t^2") }
        // Retyped, a curve in t keeps where along t its ends were.
        var placed = ellipse
        placed.ends[1] = .init(name: SketchEquation.endT, value: 1.5, isHeld: true)
        let changed = try SketchEquation("x = a*cos(t) + h, y = b*sin(t)", keeping: placed)
        #expect(changed.parameters.map(\.name) == ["a", "h", "b"])
        #expect(changed.ends[1].value == 1.5 && changed.ends[1].isHeld)
    }

    /// A spline from near (20, 0) to near (0, 10), its start held at
    /// (20, 0) and its end at (0, 10).
    private func quarter() throws -> Feature.Sketch {
        var sketch = Feature.Sketch()
        let plan = SketchDrawPlan(geometry: [.spline(through: [SIMD2(19.5, 0.3), SIMD2(14, 7), SIMD2(0.2, 9.6)])])
        try sketch.draw(plan)
        let (start, end) = (SketchElement(geometry: 0, point: .start), SketchElement(geometry: 0, point: .end))
        try sketch.constrain([
            SketchConstraintSpec(.distanceX, start, value: 20),
            SketchConstraintSpec(.distanceY, start, value: 0),
            SketchConstraintSpec(.distanceX, end, value: 0),
            SketchConstraintSpec(.distanceY, end, value: 10),
        ])
        return sketch
    }

    private func onEllipse(_ point: SIMD2<Double>, within: Double = 1e-7) -> Bool {
        abs(point.x * point.x / 400 + point.y * point.y / 100 - 1) < within
    }

    @Test func twoPointsFixAQuarterEllipseAndWhereAlongTItsEndsAre() throws {
        var sketch = try quarter()
        try sketch.setEquation("x = a*cos(t), y = b*sin(t)", on: 0)
        #expect(try sketch.solve().status == .fullyConstrained)
        let position = sketch.constraints.count - 1
        let equation = try #require(sketch.constraints[position].equation)
        #expect(abs(equation.parameters[0].value - 20) < 1e-9 && abs(equation.parameters[1].value - 10) < 1e-9)
        #expect(abs(equation.ends[0].value) < 1e-9 && abs(equation.ends[1].value - .pi / 2) < 1e-9)
        // The point between is carried onto the curve, and the curve drawn
        // is the ellipse between the ends.
        #expect(sketch.geometry[0].points.allSatisfy { onEllipse($0) })
        #expect(sketch.geometry[0].polyline().allSatisfy { onEllipse($0, within: 1e-5) })

        // Where along t an end is, held where its point fixes it already,
        // adds nothing.
        #expect(throws: Feature.Sketch.EquationRefusal.fixedAlready(SketchEquation.startT)) {
            try sketch.holdParameter(SketchEquation.startT, at: 0, constraint: position)
        }
        // The end let go, b and its t are free; held, they put the end.
        var held = sketch
        held.removeConstraints([2, 3])
        let now = held.constraints.count - 1
        #expect(try held.solve().degreesOfFreedom == 2)
        try held.holdParameter(SketchEquation.endT, at: .pi / 4, constraint: now)
        try held.holdParameter("b", at: 10, constraint: now)
        #expect(try held.solve().status == .fullyConstrained)
        #expect(simd_distance(held.geometry[0].end, SIMD2(20, 10) * (0.5).squareRoot()) < 1e-7)

        // A loose point put on the curve slides along it.
        var loose = sketch
        let free = SketchElement(geometry: loose.add(.point(SIMD2(12, 12))), point: .start)
        try loose.constrain([SketchConstraintSpec(.pointOnObject, free, SketchElement(geometry: 0, point: .curve))])
        #expect(try loose.solve().degreesOfFreedom == 1)
        #expect(onEllipse(loose.geometry[free.geometry].start))
    }

    @Test func anEndDraggedOntoAPointRefitsTheEquation() throws {
        var sketch = try quarter()
        try sketch.setEquation("x = a*cos(t), y = b*sin(t)", on: 0)
        sketch.removeConstraints([2, 3])
        let mark = sketch.add(.point(SIMD2(0, 12)))
        _ = try sketch.solve()
        // Dragged near the point, the end is caught on it, and what the
        // equation's parameters and its end's t came to goes with it.
        let end = SketchElement(geometry: 0, point: .end)
        let caught = sketch.caught(moving: [SketchMove(end, to: SIMD2(0.1, 11.9))], within: 0.5)
        #expect(caught?.element == end)
        #expect(simd_distance(sketch.geometry[0].end, sketch.geometry[mark].start) < 1e-7)
        let equation = try #require(sketch.constraints.last?.equation)
        #expect(abs(equation.parameters[0].value - 20) < 1e-7 && abs(equation.parameters[1].value - 12) < 1e-7)
        #expect(abs(equation.ends[1].value - .pi / 2) < 1e-7)
    }

    @Test func aCurveInTIsWrittenAndReadBackAndShapesTheSolid() async throws {
        let text = """
        outline = sketch(on = XY) {
          rim = spline(through = [[20, 0], [14, 7], [0, 10]])
          side = line(start = [0, 10], end = [0, 0])
          bottom = line(start = [0, 0], end = [20, 0])
          coincident([rim.end, side.start])
          coincident([side.end, bottom.start])
          coincident([bottom.end, rim.start])
          coincident([side.end, ORIGIN])
          vertical(side)
          horizontal(bottom)
          horizontalDistance([ORIGIN, rim.start], 20)
          verticalDistance([ORIGIN, rim.end], 10)
          equation(rim, "x = a*cos(t), y = b*sin(t)")
        }
        slab = extrude(outline, length = 2)
        """
        let contents = try DocumentContents(script: text)
        // Read with neither the parameters nor the ends' t, all are worked
        // out from the curve's ends, and written as worked out.
        let script = contents.script
        #expect(script.contains(#"equation(rim, "x = a*cos(t), y = b*sin(t)", a = var 20, b = var 10, t = [var 0, var 1.57079632679])"#))
        let again = try DocumentContents(script: script)
        #expect(again.script == script)
        // The solid's side is a quarter of the ellipse: 2 × π·20·10/4.
        let evaluation = await Evaluator().evaluate(contents)
        let slab = try #require(contents.features.first { $0.name == "slab" })
        let volume = try #require(evaluation.states[slab.id]?.info?.volume)
        #expect(abs(volume - 100 * Double.pi) < 1e-3 * 100 * Double.pi)

        // The ends' t held: the curve's end is where the equation puts it.
        let held = text
            .replacingOccurrences(of: #""x = a*cos(t), y = b*sin(t)")"#, with: #""x = a*cos(t), y = b*sin(t)", t = [0, 1])"#)
            .replacingOccurrences(of: "  verticalDistance([ORIGIN, rim.end], 10)\n", with: "")
            .replacingOccurrences(of: "  vertical(side)\n", with: "")
        let holding = try DocumentContents(script: held)
        #expect(holding.script.contains("t = [0, 1])"))
        guard case let .sketch(heldSketch) = try #require(holding.features.first { $0.name == "outline" }).kind else {
            Issue.record("outline is not a sketch")
            return
        }
        let end = heldSketch.geometry[0].end
        let equation = try #require(heldSketch.constraints.first { $0.kind == .equation }?.equation)
        let (a, b) = (equation.parameters[0].value, equation.parameters[1].value)
        #expect(abs(a - 20) < 1e-9)
        #expect(simd_distance(end, SIMD2(a * cos(1), b * sin(1))) < 1e-7)
    }

    @Test func anEquationInXAndYIsFollowedBetweenItsEndsAndShapesTheSolid() async throws {
        // 2x² + y² = a is ellipses of one shape: the start at (20, 0) fixes
        // a = 800, and the end, on the y axis, comes to √800.
        var sketch = try quarter()
        sketch.removeConstraints([3])
        try sketch.setEquation("2x^2 + y^2 = a", on: 0)
        #expect(try sketch.solve().status == .fullyConstrained)
        let equation = try #require(sketch.constraints.last?.equation)
        #expect(equation.form == .implicit)
        #expect(abs(equation.parameters[0].value - 800) < 1e-6)
        #expect(simd_distance(sketch.geometry[0].end, SIMD2(0, 800.squareRoot())) < 1e-6)
        // The point between, and the curve drawn, on the quarter between.
        func onIt(_ q: SIMD2<Double>, within: Double) -> Bool {
            abs(2 * q.x * q.x + q.y * q.y - 800) / simd_length(SIMD2(4 * q.x, 2 * q.y)) < within
                && q.x > -1e-9 && q.y > -1e-9
        }
        #expect(sketch.geometry[0].points.allSatisfy { onIt($0, within: 1e-7) })
        #expect(sketch.geometry[0].polyline().allSatisfy { onIt($0, within: 1e-4) })

        let text = """
        outline = sketch(on = XY) {
          rim = spline(through = [[20, 0], [14, 12], [0, 28]])
          side = line(start = [0, 28], end = [0, 0])
          bottom = line(start = [0, 0], end = [20, 0])
          coincident([rim.end, side.start])
          coincident([side.end, bottom.start])
          coincident([bottom.end, rim.start])
          coincident([side.end, ORIGIN])
          vertical(side)
          horizontal(bottom)
          horizontalDistance([ORIGIN, rim.start], 20)
          equation(rim, "2x^2 + y^2 = a")
        }
        slab = extrude(outline, length = 2)
        """
        let contents = try DocumentContents(script: text)
        let script = contents.script
        #expect(script.contains(#"equation(rim, "2x^2 + y^2 = a", a = var 800)"#))
        let again = try DocumentContents(script: script)
        #expect(again.script == script)
        // The solid's side is a quarter of the ellipse: 2 × π·20·√800/4.
        let evaluation = await Evaluator().evaluate(contents)
        let slab = try #require(contents.features.first { $0.name == "slab" })
        let volume = try #require(evaluation.states[slab.id]?.info?.volume)
        let quarter = 10 * Double.pi * 800.squareRoot()
        #expect(abs(volume - quarter) < 1e-3 * quarter)
    }

    @Test func aCopyOfAnEquationsCurveIsTheCurveMoved() throws {
        var sketch = try rise()
        try sketch.setEquation("y = a*x^2 + c", on: 0)
        let curve = try #require(sketch.geometry[0].equationCurve)
        let motion = SketchMotion.shift(SIMD2(20, 0))
        let copy = try #require(sketch.geometry[0].moved(by: motion))
        #expect(copy.equationCurve?.poles == curve.poles.map(motion.apply))
    }
}

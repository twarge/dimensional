// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

// The smart dimension: what a sketch's Dimension tool makes of what is
// picked and where its number is put, the placement rule it shares with a
// drawing's, the one Horizontal/Vertical tile's choice by slope, and a
// dimension switched to another kind afterwards.

@Suite("Placement rule")
struct DimensionWayTests {
    let low = SIMD2<Double>(0, 0), high = SIMD2<Double>(10, 4)

    @Test func aboveOrBelowIsAcross() {
        #expect(DimensionWay.placed(SIMD2(5, 9), low: low, high: high) == .horizontal)
        #expect(DimensionWay.placed(SIMD2(5, -3), low: low, high: high) == .horizontal)
    }

    @Test func besideIsUp() {
        #expect(DimensionWay.placed(SIMD2(14, 2), low: low, high: high) == .vertical)
        #expect(DimensionWay.placed(SIMD2(-2, 2), low: low, high: high) == .vertical)
    }

    @Test func betweenOrOffACornerIsStraight() {
        #expect(DimensionWay.placed(SIMD2(5, 2), low: low, high: high) == .straight)
        #expect(DimensionWay.placed(SIMD2(14, 9), low: low, high: high) == .straight)
    }

    @Test func noSizeOneWayLeavesTheOther() {
        // Level, the number anywhere: across.
        #expect(DimensionWay.placed(SIMD2(20, 2), low: SIMD2(0, 2), high: SIMD2(10, 2)) == .horizontal)
        #expect(DimensionWay.placed(SIMD2(-5, 30), low: SIMD2(3, 0), high: SIMD2(3, 10)) == .vertical)
    }
}

@Suite("Smart dimension")
struct SmartDimensionTests {
    let geometry = [
        // A slanted line, from (0, 0) to (10, 5).
        SketchGeometry(id: 0, kind: .line, start: SIMD2(0, 0), end: SIMD2(10, 5)),
        // A level line.
        SketchGeometry(id: 1, kind: .line, start: SIMD2(0, -10), end: SIMD2(10, -10)),
        SketchGeometry(id: 2, kind: .circle, center: SIMD2(30, 0), radius: 4),
        SketchGeometry(id: 3, kind: .arc, start: SIMD2(45, 0), end: SIMD2(40, 5), center: SIMD2(40, 0), radius: 5,
                       startAngle: 0, endAngle: .pi / 2),
        SketchGeometry(id: 4, kind: .point, start: SIMD2(6, 8), end: SIMD2(6, 8)),
        // Parallel to line 0, 10 along and 5 up from it.
        SketchGeometry(id: 5, kind: .line, start: SIMD2(0, 10), end: SIMD2(10, 15)),
        SketchGeometry(id: 6, kind: .circle, center: SIMD2(30, 20), radius: 2),
        SketchGeometry(id: 7, kind: .spline, start: SIMD2(-10, 0), end: SIMD2(-5, 5)),
        SketchGeometry(id: 8, kind: .circle, center: SIMD2(50, 20), radius: 1),
    ]
    let point = SketchElement(geometry: 4, point: .start)

    private func smart(_ selection: [SketchElement], at place: SIMD2<Double>? = nil) -> SketchDimensionChoice? {
        SketchConstraintRules.smartDimension(for: selection, in: geometry, at: place)
    }

    @Test func aCircleIsItsDiameterAndAnArcItsRadius() {
        #expect(smart([.curve(2)])?.command == .diameter)
        #expect(smart([.curve(3)])?.command == .radius)
        // Where the number goes does not change that.
        #expect(smart([.curve(2)], at: SIMD2(50, 50))?.command == .diameter)
        // Several, one each: diameters for circles, radii once an arc is in.
        #expect(smart([.curve(2), .curve(6), .curve(3)])?.command == .radius)
        #expect(smart([.curve(2), .curve(6), .curve(8)])?.command == .diameter)
    }

    @Test func aSlantedLineGoesByWhereTheNumberIs() {
        #expect(smart([.curve(0)])?.command == .distance)
        #expect(smart([.curve(0)], at: SIMD2(5, 12))?.command == .distanceX)
        #expect(smart([.curve(0)], at: SIMD2(16, 2))?.command == .distanceY)
        #expect(smart([.curve(0)], at: SIMD2(4, 3))?.command == .distance)
    }

    @Test func aLevelLineIsAlwaysItsLength() {
        // Not its run across, which would let it tilt and grow.
        #expect(smart([.curve(1)], at: SIMD2(5, 0))?.command == .distance)
        #expect(smart([.curve(1)], at: SIMD2(30, -10))?.command == .distance)
    }

    @Test func aPointAloneIsMeasuredFromTheOrigin() throws {
        let straight = try #require(smart([point]))
        #expect(straight.command == .distance)
        #expect(straight.selection == [point, .origin])
        // Above or below the two: across, as the point's own coordinate.
        let across = try #require(smart([point], at: SIMD2(3, 20)))
        #expect(across.command == .distanceX)
        #expect(across.selection == [point])
        #expect(smart([point], at: SIMD2(20, 4))?.command == .distanceY)
    }

    @Test func twoPointsGoByWhereTheNumberIs() {
        let a = SketchElement(geometry: 0, point: .end), b = point
        #expect(smart([a, b])?.command == .distance)
        #expect(smart([a, b], at: SIMD2(8, 20))?.command == .distanceX)
        #expect(smart([a, b], at: SIMD2(20, 6))?.command == .distanceY)
        #expect(smart([a, b], at: SIMD2(8, 6))?.command == .distance)
        // Two level points, with nowhere put yet: across.
        let left = SketchElement(geometry: 1, point: .start), right = SketchElement(geometry: 1, point: .end)
        #expect(smart([left, right])?.command == .distanceX)
    }

    @Test func aPointAndALineIsTheGapSquareOff() {
        #expect(smart([point, .curve(1)])?.command == .distance)
        #expect(smart([point, .curve(1)])?.selection == [point, .curve(1)])
    }

    @Test func twoLinesAreAnAngleOrAGap() throws {
        #expect(smart([.curve(0), .curve(1)])?.command == .angle)
        // Parallel: from an end of the first square across to the second.
        // Line 0's start lies before line 5 begins, so it is its end.
        let gap = try #require(smart([.curve(0), .curve(5)]))
        #expect(gap.command == .distance)
        #expect(gap.selection == [SketchElement(geometry: 0, point: .end), .curve(5)])
        let spec = try #require(try SketchConstraintRules.specs(for: gap.command, selection: gap.selection, geometry: geometry).first)
        #expect(abs(spec.value! - 100 / sqrt(125.0)) < 1e-9)
        // Picked the other way round: line 5's start is across from line 0.
        #expect(smart([.curve(5), .curve(0)])?.selection == [SketchElement(geometry: 5, point: .start), .curve(0)])
        // A level line and the X axis: the line's height.
        let off = try #require(smart([.curve(1), .horizontalAxis]))
        #expect(off.command == .distance)
        #expect(off.selection == [SketchElement(geometry: 1, point: .start), .horizontalAxis])
        #expect(smart([.horizontalAxis, .curve(1)])?.selection == off.selection)
    }

    @Test func aCircleWithSomethingElseStandsForItsCenter() throws {
        let center = SketchElement(geometry: 2, point: .center)
        let toPoint = try #require(smart([.curve(2), point]))
        #expect(toPoint.command == .distance)
        #expect(toPoint.selection == [center, point])
        // Two circles: center to center, the way the number says.
        let between = try #require(smart([.curve(2), .curve(6)], at: SIMD2(40, 10)))
        #expect(between.command == .distanceY)
        #expect(between.selection == [center, SketchElement(geometry: 6, point: .center)])
        // To a line: square off it.
        #expect(smart([.curve(2), .curve(1)])?.selection == [center, .curve(1)])
    }

    @Test func aSplineCannotBeDimensioned() {
        #expect(smart([.curve(7)]) == nil)
        #expect(smart([]) == nil)
    }

    @Test func theOtherKindsAreThereToStepThrough() {
        let kinds = { (selection: [SketchElement]) in
            SketchConstraintRules.dimensionChoices(for: selection, in: geometry).map(\.command)
        }
        #expect(kinds([.curve(0)]) == [.distance, .distanceX, .distanceY, .angle])
        #expect(kinds([.curve(2)]) == [.radius, .diameter])
        #expect(kinds([point]) == [.distance, .distanceX, .distanceY])
        // Two circles: between their centers, or each its own size.
        #expect(kinds([.curve(2), .curve(6)]) == [.distance, .distanceX, .distanceY, .radius, .diameter])
        // Parallel lines have no angle to offer.
        #expect(kinds([.curve(0), .curve(5)]) == [.distance])
    }
}

@Suite("Horizontal or vertical by slope")
struct LevelOrPlumbTests {
    @Test func theNearerOneIsChosen() {
        #expect(SketchConstraintRules.levelOrPlumb(SIMD2(10, 1)) == .horizontal)
        #expect(SketchConstraintRules.levelOrPlumb(SIMD2(-10, 3)) == .horizontal)
        #expect(SketchConstraintRules.levelOrPlumb(SIMD2(1, -10)) == .vertical)
        // Near 45°, it does not guess.
        #expect(SketchConstraintRules.levelOrPlumb(SIMD2(10, 9)) == nil)
        #expect(SketchConstraintRules.levelOrPlumb(.zero) == nil)
    }

    /// Four lines drawn by hand round a box, none quite square.
    let box = [
        SketchGeometry(id: 0, kind: .line, start: SIMD2(0, 0), end: SIMD2(20, 0.6)),
        SketchGeometry(id: 1, kind: .line, start: SIMD2(20, 0.6), end: SIMD2(19.2, 10)),
        SketchGeometry(id: 2, kind: .line, start: SIMD2(19.2, 10), end: SIMD2(-0.4, 9.5)),
        SketchGeometry(id: 3, kind: .line, start: SIMD2(-0.4, 9.5), end: SIMD2(0, 0)),
        SketchGeometry(id: 4, kind: .line, start: SIMD2(30, 0), end: SIMD2(40, 9)),
    ]

    @Test func eachLineFollowsItsOwnSlope() throws {
        let made = try SketchConstraintRules.squaringSpecs(for: [.curve(0), .curve(1), .curve(2), .curve(3)], in: box)
        #expect(made == [
            SketchConstraintSpec(.horizontal, .curve(0)), SketchConstraintSpec(.vertical, .curve(1)),
            SketchConstraintSpec(.horizontal, .curve(2)), SketchConstraintSpec(.vertical, .curve(3)),
        ])
        #expect(SketchConstraintRules.squaringTitle(for: [.curve(0), .curve(2)], in: box) == "Horizontal")
        #expect(SketchConstraintRules.squaringTitle(for: [.curve(0), .curve(1)], in: box) == "Horizontal/Vertical")
    }

    @Test func aLineAlreadyHeldIsLeftAlone() throws {
        let held = [SketchConstraint(id: 0, type: "Horizontal", elements: [.curve(0)])]
        let made = try SketchConstraintRules.squaringSpecs(for: [.curve(0), .curve(1)], in: box, constraints: held)
        #expect(made == [SketchConstraintSpec(.vertical, .curve(1))])
        #expect(throws: SketchConstraintRules.Refusal.alreadyLevel) {
            try SketchConstraintRules.squaringSpecs(for: [.curve(0)], in: box, constraints: held)
        }
    }

    @Test func nearFortyFiveDegreesItAsks() {
        #expect(throws: SketchConstraintRules.Refusal.nearDiagonal) {
            try SketchConstraintRules.squaringSpecs(for: [.curve(4)], in: box)
        }
    }

    @Test func twoPointsGoByTheLineThroughThem() throws {
        let a = SketchElement(geometry: 0, point: .start), b = SketchElement(geometry: 3, point: .start)
        #expect(try SketchConstraintRules.squaringSpecs(for: [a, b], in: box) == [SketchConstraintSpec(.vertical, a, b)])
    }
}

@Suite("Switching a dimension")
struct DimensionSwitchTests {
    @Test func aRadiusBecomesADiameterAndItsFormulaFollows() throws {
        var sketch = Feature.Sketch()
        sketch.add(.circle(center: SIMD2(5, 5), radius: 4))
        try sketch.constrain([SketchConstraintSpec(.radius, .curve(0), value: 4)])
        sketch.setFormula("Size", constraint: 0)
        sketch.setLabelOffset(SIMD2(9, 9), constraint: 0)
        #expect(sketch.switches(of: 0) == [.diameter])
        try sketch.switchDimension(0, to: .diameter)
        let made = sketch.constraints[0]
        #expect(made.type == "Diameter")
        #expect(abs(made.value - 8) < 1e-9)
        #expect(made.formula == "(Size) * 2")
        #expect(made.labelOffset == SIMD2(9, 9))
        try sketch.switchDimension(0, to: .radius)
        #expect(sketch.constraints[0].type == "Radius")
        #expect(abs(sketch.constraints[0].value - 4) < 1e-9)
        #expect(sketch.constraints[0].formula == "((Size) * 2) / 2")
    }

    @Test func aLengthBecomesItsRunAcrossOrUp() throws {
        var sketch = Feature.Sketch()
        sketch.add(.line(from: SIMD2(0, 0), to: SIMD2(6, 8)))
        try sketch.constrain([SketchConstraintSpec(.distance, .curve(0), value: 10)])
        #expect(sketch.switches(of: 0) == [.distanceX, .distanceY])
        try sketch.switchDimension(0, to: .distanceX)
        #expect(sketch.constraints[0].type == "DistanceX")
        #expect(abs(sketch.constraints[0].value - 6) < 1e-9)
        try sketch.switchDimension(0, to: .distanceY)
        #expect(sketch.constraints[0].type == "DistanceY")
        #expect(abs(sketch.constraints[0].value - 8) < 1e-9)
        try sketch.switchDimension(0, to: .distance)
        #expect(sketch.constraints[0].type == "Distance")
        #expect(abs(sketch.constraints[0].value - 10) < 1e-9)
        #expect(simd_distance(sketch.geometry[0].end, SIMD2(6, 8)) < 1e-6)
    }

    @Test func aPointToALineHasNoOtherKind() throws {
        var sketch = Feature.Sketch()
        sketch.add(.line(from: SIMD2(0, 0), to: SIMD2(10, 0)))
        sketch.add(.point(SIMD2(3, 4)))
        try sketch.constrain([SketchConstraintSpec(.distance, SketchElement(geometry: 1, point: .start), .curve(0), value: 4)])
        #expect(sketch.switches(of: 0).isEmpty)
        #expect(throws: SketchConstraintRules.Refusal.self) { try sketch.switchDimension(0, to: .distanceX) }
    }
}

@Suite("A dimension put on without a place")
struct OffPartTests {
    /// A 20 × 10 box drawn clockwise, so that the right of each side is
    /// inside it: top, right, bottom, left.
    var box: [SketchGeometry] {
        let corners: [SIMD2<Double>] = [SIMD2(0, 10), SIMD2(20, 10), SIMD2(20, 0), SIMD2(0, 0)]
        return numbered((0..<4).map { SketchGeometry.line(from: corners[$0], to: corners[($0 + 1) % 4]) })
    }

    /// Each piece's id its place in the list, as a sketch numbers them.
    private func numbered(_ pieces: [SketchGeometry]) -> [SketchGeometry] {
        var pieces = pieces
        for index in pieces.indices { pieces[index].id = index }
        return pieces
    }
    let unitsPerPoint = 0.1
    var standOff: Double { SketchDimensionLayout.standOff * unitsPerPoint }

    private func offset(_ type: String, _ elements: [SketchElement], in geometry: [SketchGeometry],
                        among others: [SketchConstraint] = []) -> SIMD2<Double>? {
        let constraint = SketchConstraint(id: others.count, type: type, value: 1, elements: elements)
        return SketchDimensionLayout.offPart(constraint, in: geometry, among: others + [constraint], unitsPerPoint: unitsPerPoint)
    }

    @Test func eachSideOfABoxIsMeasuredOutsideIt() throws {
        let top = try #require(offset("Distance", [.curve(0)], in: box))
        #expect(abs(top.x) < 1e-9 && abs(top.y - standOff) < 1e-9)
        let right = try #require(offset("Distance", [.curve(1)], in: box))
        #expect(abs(right.x - standOff) < 1e-9 && abs(right.y) < 1e-9)
        let bottom = try #require(offset("DistanceX", [.curve(2)], in: box))
        #expect(abs(bottom.x) < 1e-9 && abs(bottom.y + standOff) < 1e-9)
        let left = try #require(offset("DistanceY", [.curve(3)], in: box))
        #expect(abs(left.x + standOff) < 1e-9 && abs(left.y) < 1e-9)
    }

    @Test func aSideUnderACurveIsMeasuredBelowIt() throws {
        // A floor, with an arc rising over it from one end, and the
        // number's default side, to the right of the floor drawn leftward,
        // up into the shape.
        let floorLine = SketchGeometry.line(from: SIMD2(60, 0), to: SIMD2(0, 0))
        let rise = SketchGeometry.arc(center: SIMD2(0, 40), radius: 40, from: -Double.pi / 2, to: -Double.pi / 4)
        let geometry = numbered([floorLine, rise])
        let floor = try #require(offset("Distance", [.curve(0)], in: geometry))
        #expect(floor.y < 0 && abs(floor.x) < 1e-9)
    }

    @Test func pastThePartAndTheNumbersAlreadyThere() throws {
        // A tab standing 5 above the box's left half, joined to it.
        let tab: [SketchGeometry] = [
            .line(from: SIMD2(0, 10), to: SIMD2(0, 15)),
            .line(from: SIMD2(0, 15), to: SIMD2(10, 15)),
            .line(from: SIMD2(10, 15), to: SIMD2(10, 10)),
        ]
        let geometry = numbered(box + tab)
        // The box's width, measured across its top: past the tab.
        let across = try #require(offset("DistanceX", [SketchElement(geometry: 0, point: .start), SketchElement(geometry: 0, point: .end)], in: geometry))
        #expect(abs(across.y - (5 + standOff)) < 1e-9)
        // A construction line further up, joined to it, is not the part,
        // and a shape drawn apart above it is not either.
        let apart: [SketchGeometry] = [
            .line(from: SIMD2(0, 15), to: SIMD2(0, 30), construction: true),
            .circle(center: SIMD2(15, 40), radius: 3),
        ]
        let guided = numbered(geometry + apart)
        let ignoring = try #require(offset("DistanceX", [SketchElement(geometry: 0, point: .start), SketchElement(geometry: 0, point: .end)], in: guided))
        #expect(abs(ignoring.y - across.y) < 1e-9)
        // With that number on, the top's own length goes past it.
        var first = SketchConstraint(id: 0, type: "DistanceX", value: 20,
                                     elements: [SketchElement(geometry: 0, point: .start), SketchElement(geometry: 0, point: .end)])
        first.labelOffset = across
        let stacked = try #require(offset("Distance", [.curve(0)], in: geometry, among: [first]))
        #expect(abs(stacked.y - (across.y + standOff)) < 1e-9)
    }

    @Test func anUprightLengthReadsUpItsLine() throws {
        let constraint = SketchConstraint(id: 0, type: "Distance", value: 10, elements: [.curve(3)])
        let layout = try #require(SketchDimensionLayout(constraint, in: box, unitsPerPoint: unitsPerPoint))
        #expect(abs(layout.reading.x) < 1e-9 && abs(abs(layout.reading.y) - 1) < 1e-9)
        // Its box is tall and narrow: a click above its middle is on it,
        // one as far beside it is not.
        #expect(layout.isOnLabel(layout.label + SIMD2(0, 15 * unitsPerPoint), unitsPerPoint: unitsPerPoint))
        #expect(!layout.isOnLabel(layout.label + SIMD2(15 * unitsPerPoint, 0), unitsPerPoint: unitsPerPoint))
        #expect(abs(layout.halfReach(toward: SIMD2(1, 0)) - 9) < 1e-9)
    }

    @Test func notALengthIsLeftWhereItStands() {
        let circle = SketchGeometry(id: 0, kind: .circle, center: .zero, radius: 3)
        #expect(offset("Radius", [.curve(0)], in: [circle]) == nil)
    }
}

@Suite("Tolerances")
struct ToleranceTests {
    @Test func aFieldTakesWhatASizeMayBeOutByAfterIt() throws {
        let even = try Calculator.entry("1 ± 0.1", unit: "mm")
        #expect(even.value == 1 && even.tolerance == SizeTolerance(0.1))
        // Calcium's way with a unit, written once after the pair or on the
        // tolerance alone, and the same in inches in a field of millimeters.
        #expect(try Calculator.entry("1±0.1 mm", unit: "mm") == Calculator.Entry(value: 1, tolerance: SizeTolerance(0.1)))
        let inches = try Calculator.entry("(1 ± 0.1) in", unit: "mm")
        #expect(abs(inches.value - 25.4) < 1e-9 && abs((inches.tolerance?.upper ?? 0) - 2.54) < 1e-9)
        let mixed = try Calculator.entry("1 in ± 0.1 mm", unit: "mm")
        #expect(abs(mixed.value - 25.4) < 1e-9 && mixed.tolerance == SizeTolerance(0.1))
        #expect(try Calculator.entry("2 +/- 0.05", unit: "mm").tolerance == SizeTolerance(0.05))
        // Out by more one way than the other, as Calcium writes it: a side
        // over and a side under, told apart by their signs, either first.
        let uneven = SizeTolerance(upper: 0.1, lower: 0.05)
        #expect(try Calculator.entry("10 ±[+0.1, -0.05]", unit: "mm") == Calculator.Entry(value: 10, tolerance: uneven))
        #expect(try Calculator.entry("10 ±[-0.05, +0.1]", unit: "mm").tolerance == uneven)
        #expect(try Calculator.entry("10 +/-[0.1, −0.05]", unit: "mm").tolerance == uneven)
        // A side may be nothing, and the unit after the brackets is the
        // size's and both sides'.
        #expect(try Calculator.entry("1 ±[+0.1, -0.0]", unit: "mm").tolerance == SizeTolerance(upper: 0.1, lower: 0))
        for typed in ["1 ±[+0.1, -0.05] in", "(1 ±[+0.1, -0.05]) in"] {
            let inches = try Calculator.entry(typed, unit: "mm")
            #expect(abs(inches.value - 25.4) < 1e-9, "\(typed)")
            #expect(abs((inches.tolerance?.upper ?? 0) - 2.54) < 1e-9 && abs((inches.tolerance?.lower ?? 0) - 1.27) < 1e-9, "\(typed)")
        }
        #expect(uneven.text { "\($0)" } == "±[+0.1, -0.05]")
        // Two sides over, one side, or three are no tolerance.
        for wrong in ["10 ±[+0.1, +0.05]", "10 ±[0.1, 0.05]", "10 ±[0.1]", "10 ±[+0.1, -0.05, 0]", "10 ±[+0.1, -0.05"] {
            #expect(throws: Calculator.Failure.self, "\(wrong)") { try Calculator.entry(wrong, unit: "mm") }
        }
        // A kept calculation keeps its tolerance apart.
        let kept = try Calculator.entry("=2*3 ± 0.1", unit: "mm")
        #expect(kept.value == 6 && kept.formula == "2*3" && kept.tolerance == SizeTolerance(0.1))
        // Nothing either way is no tolerance; a sign, or two, is refused.
        #expect(try Calculator.entry("1 ± 0", unit: "mm").tolerance == nil)
        #expect(throws: Calculator.Failure.self) { try Calculator.entry("1 ± -0.1", unit: "mm") }
        #expect(throws: Calculator.Failure.self) { try Calculator.entry("1 ± 0.1 ± 0.2", unit: "mm") }
        #expect(throws: Calculator.Failure.self) { try Calculator.entry("1 ±", unit: "mm") }
    }

    @Test func aDocumentsFieldTakesItWithItsNamedValues() throws {
        var contents = DocumentContents()
        contents.values = "fit = 0.02 mm"
        let entry = try contents.entry("=12 ± fit", unit: "mm")
        #expect(entry.value == 12 && entry.formula == "12" && abs((entry.tolerance?.upper ?? 0) - 0.02) < 1e-9)
    }

    @Test func aSketchsDimensionShowsAndWritesItsTolerance() throws {
        let script = """
        @settings(defaultLengthUnit = mm)
        Plate = body() {
          outline = sketch(on = XY) {
            a = line(start = [0, 0], end = [30, 0])
            b = line(start = [0, 0], end = [20, 20])
            distance(a, 30 ± 0.1)
            angle([a, b], 45deg ±[+0.5deg, -0.25deg])
          }
          plate = extrude(outline, length = 5 ± 0.05)
        }
        """
        let contents = try DocumentContents(script: script)
        guard case let .sketch(sketch) = contents.features.first(where: { $0.name == "outline" })?.kind else {
            Issue.record("no sketch")
            return
        }
        let distance = try #require(sketch.constraints.first { $0.type == "Distance" })
        #expect(distance.tolerance == SizeTolerance(0.1))
        // An angle's is kept in radians, as its value is, and shown in degrees.
        let angle = try #require(sketch.constraints.first { $0.type == "Angle" })
        #expect(abs((angle.displayTolerance?.upper ?? 0) - 0.5) < 1e-9 && abs((angle.displayTolerance?.lower ?? 0) - 0.25) < 1e-9)
        #expect(SketchDimensionLayout(distance, in: sketch.geometry, unitsPerPoint: 0.1)?.text == "30 ± 0.1 mm")
        #expect(SketchDimensionLayout(angle, in: sketch.geometry, unitsPerPoint: 0.1)?.text == "45° ±[+0.5°, -0.25°]")
        let plate = try #require(contents.features.first { $0.name == "plate" })
        #expect(plate.tolerances == ["length": SizeTolerance(0.05)])
        // Written as read.
        let written = contents.script
        #expect(written.contains("30 ± 0.1)") && written.contains("45deg ±[+0.5deg, -0.25deg])"))
        #expect(written.contains("length = 5 ± 0.05"))
        #expect(try DocumentContents(script: written).script == written)

        // The sides are read by their signs, and a side of nothing is one.
        let turned = try DocumentContents(script: script.replacingOccurrences(of: "30 ± 0.1", with: "30 ±[-0.0, +0.2]"))
        guard case let .sketch(other) = turned.features.first(where: { $0.name == "outline" })?.kind else {
            Issue.record("no sketch")
            return
        }
        #expect(other.constraints.first { $0.type == "Distance" }?.tolerance == SizeTolerance(upper: 0.2, lower: 0))
        #expect(turned.script.contains("30 ±[+0.2, -0])"))
        // A tolerance on what takes none is refused, as is one written
        // apart from its number, one of two sides over, and the two sides
        // written as they were before, with a stroke between them.
        for (old, new) in [
            ("30 ± 0.1)", "30 ±[+0.1, +0.2])"), ("30 ± 0.1)", "30 ±[0.1])"), ("30 ± 0.1)", "30 +0.1/-0.05)"),
            ("end = [30, 0]", "end = [30 ± 0.1, 0]"), ("length = 5 ± 0.05", "length = 5, tolerances = { length = 0.05 }"),
            ("distance(a, 30 ± 0.1)", "distance(a, 30, tolerance = 0.1)"), ("on = XY", "on = XY, shown = 1 ± 0.1"),
        ] {
            #expect(script.contains(old))
            #expect(throws: ScriptError.self) { try DocumentContents(script: script.replacingOccurrences(of: old, with: new)) }
        }
    }

    @Test func aSizeIsOutByWhatItsCalculationComesTo() throws {
        let script = """
        @settings(defaultLengthUnit = mm)
        Plate = body() {
          outline = sketch(on = XY) {
            a = line(start = [0, 0], end = [10, 0])
            b = line(start = [0, 0], end = [20, 20])
            c = line(start = [0, 0], end = [0, 14])
            distance(a, var 10 <= 2 wall)
            distance(c, var 14 ± 0.5 <= 20 mm - bore)
            angle([a, b], var 45deg <= lean)
          }
          plate = extrude(outline, length = var 6 <= bore)
        }
        """
        var contents = try DocumentContents(script: script)
        contents.values = "wall = 5 ± 0.1 mm\nbore = 6 ±[+0.012, -0.0] mm\nlean = 45 ± 0.5 deg\n"
        let report = contents.resolveValues()
        #expect(!report.hasProblems)
        func sketch(_ contents: DocumentContents) throws -> Feature.Sketch {
            guard case let .sketch(sketch) = contents.features.first(where: { $0.name == "outline" })?.kind else {
                throw Calculator.Failure(message: "no sketch")
            }
            return sketch
        }
        func near(_ tolerance: SizeTolerance?, _ upper: Double, _ lower: Double) -> Bool {
            guard let tolerance else { return false }
            return abs(tolerance.upper - upper) < 1e-9 && abs(tolerance.lower - lower) < 1e-9
        }
        var constraints = try sketch(contents).constraints.filter(\.isDimensional)
        // Twice the wall is out by twice as much, and says that it follows.
        #expect(near(constraints[0].tolerance, 0.2, 0.2) && constraints[0].tolerance?.follows == true)
        #expect(SketchDimensionLayout(constraints[0], in: try sketch(contents).geometry, unitsPerPoint: 0.1)?.text == "10 ± 0.2 mm")
        // One written after the size is the size's own, whatever the bore says.
        #expect(constraints[1].tolerance == SizeTolerance(0.5))
        // An angle's is kept in radians and shown in degrees.
        #expect(near(constraints[2].displayTolerance, 0.5, 0.5) && constraints[2].tolerance?.follows == true)
        // Typed, it is the calculation and then `±` and the size's own: the
        // field keeps the two apart, whatever the bore says for itself.
        let typed = try contents.entry("=20 mm - bore ± 0.5", unit: "mm")
        #expect(typed == Calculator.Entry(value: 14, formula: "20 mm - bore", tolerance: SizeTolerance(0.5)))
        #expect(try contents.entry("20 mm - bore ±[+0.5, -0.2]", unit: "mm").tolerance == SizeTolerance(upper: 0.5, lower: 0.2))
        #expect(try contents.entry("20 mm - bore", unit: "mm") == Calculator.Entry(value: 14, formula: "20 mm - bore"))
        // A feature's number as a dimension's: over, and never under.
        let plate = try #require(contents.features.first { $0.name == "plate" })
        #expect(near(plate.tolerances["length"], 0.012, 0) && plate.tolerances["length"]?.follows == true)
        // Nothing of it is written: it is worked out again from the values.
        let written = contents.script
        #expect(written.contains(", var 10 <= 2 wall)") && written.contains("length = var 6 <= bore)"))
        #expect(written.contains(", var 14 ± 0.5 <= 20 mm - bore)") && written.contains(", var 45deg <= lean)"))
        // Read again, with its values, it is worked out again.
        let again = try DocumentContents(script: written)
        #expect(again.script == written)
        let read = try sketch(again).constraints.filter(\.isDimensional)
        #expect(near(read[0].tolerance, 0.2, 0.2) && read[0].tolerance?.follows == true)
        #expect(read[1].tolerance == SizeTolerance(0.5))
        // What a size falls with turns its sides over: without its own, the
        // second is under by what the bore is over.
        var plain = contents
        var drawn = try sketch(plain)
        drawn.setTolerance(nil, constraint: constraints[1].id)
        plain.features[plain.features.firstIndex { $0.name == "outline" }!].kind = .sketch(drawn)
        plain.resolveValues(since: contents)
        constraints = try sketch(plain).constraints.filter(\.isDimensional)
        #expect(near(constraints[1].tolerance, 0, 0.012) && constraints[1].tolerance?.follows == true)
        #expect(SketchDimensionLayout(constraints[1], in: drawn.geometry, unitsPerPoint: 0.1)?.text == "14 ±[+0, -0.012] mm")
        // A value that no longer says takes it away again, and so does a
        // size that no longer follows.
        var exact = contents
        exact.values = "wall = 5 mm\nbore = 6 ±[+0.012, -0.0] mm\nlean = 45 deg\n"
        exact.resolveValues(since: contents)
        constraints = try sketch(exact).constraints.filter(\.isDimensional)
        #expect(constraints[0].tolerance == nil && constraints[2].tolerance == nil)
        #expect(constraints[1].tolerance == SizeTolerance(0.5))
        var chosen = contents
        chosen.features[chosen.features.firstIndex { $0.name == "plate" }!].formulas = [:]
        chosen.resolveValues(since: contents)
        #expect(chosen.features.first { $0.name == "plate" }?.tolerances.isEmpty == true)
    }
}

@Suite("Distance across a centerline")
struct AcrossCenterlineTests {
    let geometry = [
        // The centerline, a construction line along y = 2.
        SketchGeometry(id: 0, kind: .line, start: SIMD2(-5, 2), end: SIMD2(40, 2), isConstruction: true),
        // The top of a profile, 25 above it.
        SketchGeometry(id: 1, kind: .line, start: SIMD2(0, 27), end: SIMD2(30, 27)),
        SketchGeometry(id: 2, kind: .point, start: SIMD2(10, 12), end: SIMD2(10, 12)),
        // A line of the profile, which is no centerline.
        SketchGeometry(id: 3, kind: .line, start: SIMD2(0, -10), end: SIMD2(30, -10)),
        SketchGeometry(id: 4, kind: .circle, center: SIMD2(20, 40), radius: 3),
        // A construction line at a slant.
        SketchGeometry(id: 5, kind: .line, start: SIMD2(0, 0), end: SIMD2(10, 10), isConstruction: true),
    ]
    let point = SketchElement(geometry: 2, point: .start)

    private func smart(_ selection: [SketchElement], at place: SIMD2<Double>? = nil) -> SketchDimensionChoice? {
        SketchConstraintRules.smartDimension(for: selection, in: geometry, at: place)
    }

    private func value(_ choice: SketchDimensionChoice?) throws -> Double {
        let choice = try #require(choice)
        let specs = try SketchConstraintRules.specs(for: choice.command, selection: choice.selection, geometry: geometry)
        return try #require(specs.first?.value)
    }

    @Test func pastTheCenterlineIsThePointsDistanceAcrossIt() throws {
        let past = smart([point, .curve(0)], at: SIMD2(10, -5))
        #expect(past?.command == .acrossCenterline)
        #expect(past?.selection == [point, .curve(0)])
        #expect(abs(try value(past) - 20) < 1e-9)
        // Picked the other way round, the same.
        #expect(smart([.curve(0), point], at: SIMD2(10, -5))?.selection == [point, .curve(0)])
        // This side of it, the distance from it.
        #expect(smart([point, .curve(0)], at: SIMD2(20, 8))?.command == .distance)
        #expect(smart([point, .curve(0)])?.command == .distance)
    }

    @Test func aParallelLineIsMeasuredFromItsEndNearerTheNumber() throws {
        let past = smart([.curve(0), .curve(1)], at: SIMD2(35, -10))
        #expect(past?.command == .acrossCenterline)
        #expect(past?.selection == [SketchElement(geometry: 1, point: .end), .curve(0)])
        #expect(abs(try value(past) - 50) < 1e-9)
        #expect(smart([.curve(1), .curve(0)], at: SIMD2(-4, -10))?.selection
            == [SketchElement(geometry: 1, point: .start), .curve(0)])
        #expect(smart([.curve(0), .curve(1)], at: SIMD2(35, 20))?.command == .distance)
        // Not parallel: the angle, and no distance across to step to.
        #expect(smart([.curve(1), .curve(5)], at: SIMD2(5, -20))?.command == .angle)
        #expect(!SketchConstraintRules.dimensionChoices(for: [.curve(1), .curve(5)], in: geometry).map(\.command).contains(.acrossCenterline))
    }

    @Test func aCircleIsMeasuredFromItsCenter() throws {
        let past = smart([.curve(4), .curve(0)], at: SIMD2(20, -20))
        #expect(past?.command == .acrossCenterline)
        #expect(past?.selection == [SketchElement(geometry: 4, point: .center), .curve(0)])
        #expect(abs(try value(past) - 76) < 1e-9)
    }

    @Test func anAxisIsACenterlineAndAProfileLineIsNot() throws {
        let past = smart([point, .horizontalAxis], at: SIMD2(10, -5))
        #expect(past?.command == .acrossCenterline)
        #expect(abs(try value(past) - 24) < 1e-9)
        // Of an axis and a construction line, the axis.
        #expect(smart([.curve(0), .horizontalAxis], at: SIMD2(10, -5))?.selection
            == [SketchElement(geometry: 0, point: .start), .horizontalAxis])
        #expect(smart([point, .curve(3)], at: SIMD2(10, -20))?.command == .distance)
        #expect(!SketchConstraintRules.dimensionChoices(for: [point, .curve(3)], in: geometry).map(\.command).contains(.acrossCenterline))
    }

    @Test func itIsThereToStepToButNotOnTheBar() throws {
        #expect(SketchConstraintRules.dimensionChoices(for: [point, .curve(0)], in: geometry).map(\.command)
            == [.distance, .acrossCenterline])
        #expect(!SketchConstraintRules.commands(for: [.point, .line]).contains(.acrossCenterline))
        // It is a distance, the whole way across.
        let made = try #require(try SketchConstraintRules.specs(for: .acrossCenterline, selection: [.curve(0), point], geometry: geometry).first)
        #expect(made == SketchConstraintSpec(.distance, point, .curve(0), value: 20, acrossCenterline: true))
        // A point on the centerline has no distance across it.
        let on = SketchElement(geometry: 0, point: .start)
        #expect(throws: SketchConstraintRules.Refusal.zeroDistance) {
            try SketchConstraintRules.specs(for: .acrossCenterline, selection: [on, .horizontalAxis], geometry: [geometry[0]].map {
                var line = $0; line.start.y = 0; line.end.y = 0; return line
            })
        }
    }

    /// A centerline along X and a point 6 above it, held 30 across.
    private func sketch() throws -> Feature.Sketch {
        var sketch = Feature.Sketch()
        _ = sketch.add(.line(from: SIMD2(-5, 0), to: SIMD2(40, 0), construction: true))
        _ = sketch.add(SketchGeometry(kind: .point, start: SIMD2(10, 6), end: SIMD2(10, 6)))
        try sketch.constrain([
            SketchConstraintSpec(.distanceY, SketchElement(geometry: 0, point: .start), value: 0),
            SketchConstraintSpec(.horizontal, .curve(0)),
            SketchConstraintSpec(.distance, SketchElement(geometry: 1, point: .start), .curve(0), value: 30, acrossCenterline: true),
        ])
        return sketch
    }

    @Test func theSolverHoldsThePointHalfItAway() throws {
        let sketch = try sketch()
        #expect(abs(sketch.geometry[1].start.y - 15) < 1e-6)
        #expect(sketch.constraints[2].type == "Distance" && sketch.constraints[2].isAcrossCenterline)
    }

    @Test func itSwitchesToTheDistanceAndBack() throws {
        var sketch = try sketch()
        sketch.setFormula("Bore", constraint: 2)
        sketch.setLabelOffset(SIMD2(20, 3), constraint: 2)
        let label = try #require(SketchDimensionLayout(sketch.constraints[2], in: sketch.geometry, unitsPerPoint: 0.1)).label
        #expect(sketch.switches(of: 2) == [.distance])
        try sketch.switchDimension(2, to: .distance)
        let distance = sketch.constraints[2]
        #expect(!distance.isAcrossCenterline && abs(distance.value - 15) < 1e-9 && distance.formula == "(Bore) / 2")
        // The number where it was.
        let moved = try #require(SketchDimensionLayout(distance, in: sketch.geometry, unitsPerPoint: 0.1)).label
        #expect(simd_distance(moved, label) < 1e-6)
        #expect(sketch.switches(of: 2) == [.acrossCenterline])
        try sketch.switchDimension(2, to: .acrossCenterline)
        #expect(sketch.constraints[2].isAcrossCenterline && abs(sketch.constraints[2].value - 30) < 1e-9)
        #expect(sketch.constraints[2].formula == "((Bore) / 2) * 2")
        #expect(throws: SketchConstraintRules.Refusal.self) { try sketch.switchDimension(2, to: .distanceX) }
    }

    @Test func itIsDrawnAcrossTheCenterlineToTheMirror() throws {
        let sketch = try sketch()
        var constraint = sketch.constraints[2]
        constraint.labelOffset = SIMD2(30, -4)
        let layout = try #require(SketchDimensionLayout(constraint, in: sketch.geometry, unitsPerPoint: 0.1))
        #expect(layout.text == "⌀ 30")
        // Arrows at the point's height and its mirror's, beside the number.
        let tips = layout.arrows.map(\.tip)
        #expect(tips.count == 2)
        let across = sketch.geometry[1].start.x + 30
        #expect(tips.allSatisfy { abs($0.x - across) < 1e-6 })
        let heights = tips.map(\.y).sorted()
        #expect(abs(heights[0] + 15) < 1e-6 && abs(heights[1] - 15) < 1e-6)
        // An extension line from each of them out to the number.
        #expect(layout.lines.count == 3)
    }

    @Test func aDrawingShowsWhatARevolveTurnsAsADiameter() throws {
        // A ring's profile above the sketch's X axis, its outside 20 across
        // about the axis.
        var profile = Feature.Sketch()
        let corners: [SIMD2<Double>] = [SIMD2(0, 5), SIMD2(15, 5), SIMD2(15, 10), SIMD2(0, 10)]
        for index in corners.indices { _ = profile.add(.line(from: corners[index], to: corners[(index + 1) % 4])) }
        profile.add(SketchConstraint(SketchConstraintSpec(
            .distance, SketchElement(geometry: 1, point: .end), .horizontalAxis, value: 20, acrossCenterline: true
        )))
        let sweeps: [(Feature.Kind, Bool)] = [
            (.revolve(Feature.Revolve(sketch: UUID())), true), (.extrude(Feature.Extrude(sketch: UUID())), false),
        ]
        for (sweep, isTurned) in sweeps {
            var contents = DocumentContents()
            let sketch = contents.add(.sketch(profile), named: "Profile")
            var kind = sweep
            switch kind {
            case var .revolve(revolve):
                revolve.sketch = sketch.id
                revolve.axis = .sketchX
                kind = .revolve(revolve)
            case var .extrude(extrude):
                extrude.sketch = sketch.id
                kind = .extrude(extrude)
            default: break
            }
            let made = contents.add(kind, named: "Made")
            let drivers = contents.drawingDrivers(of: made.id).filter { $0.id.hasPrefix("Profile/") }
            let driver = try #require(drivers.first)
            #expect(drivers.count == 1 && abs(driver.value - 20) < 1e-9)
            switch driver.measure {
            case let .radial(axis, radius, isDiameter):
                #expect(isTurned && isDiameter && abs(radius - 10) < 1e-9 && abs(abs(axis.x) - 1) < 1e-9)
                #expect(simd_length(driver.ends[0].at - SIMD3(15, 0, 0)) < 1e-9)
            case let .length(along):
                #expect(!isTurned && abs(abs(along.y) - 1) < 1e-9 && driver.ends.count == 2)
                #expect(simd_distance(driver.ends[0].at, driver.ends[1].at) - 20 < 1e-9)
            default:
                Issue.record("a distance across a centerline is neither a diameter nor a length on a drawing")
            }
        }
    }

    @Test func itIsWrittenAsADistanceAcrossTheLine() throws {
        var contents = DocumentContents()
        contents.add(.sketch(try sketch()), named: "Profile")
        let text = contents.script
        #expect(text.contains("distance([e1, e0], 30, centerline = true)"))
        // Only where it is so.
        #expect(!text.contains("centerline = false"))
        let back = try DocumentContents(script: text)
        #expect(back.script == text)
        guard case let .sketch(read) = back.features[0].kind else { Issue.record("no sketch"); return }
        #expect(read.constraints[2].type == "Distance" && read.constraints[2].isAcrossCenterline)
        #expect(read.constraints[2].elements == [SketchElement(geometry: 1, point: .start), .curve(0)])
        // Not of a line's length, nor as a diameter.
        let line = "s = sketch(on = XY) {\n  l = line(start = [0, 0], end = [10, 0], construction = true)\n  p = point(at = [3, 4])\n"
        #expect(throws: ScriptError.self) { try DocumentContents(script: line + "  distance(l, 10, centerline = true)\n}\n") }
        #expect(throws: ScriptError.self) { try DocumentContents(script: line + "  diameter([p, l], 8)\n}\n") }
        #expect((try? DocumentContents(script: line + "  distance([p, X], 8, centerline = true)\n}\n")) != nil)
    }

    // MARK: The inspector's switch

    /// The same centerline and point, held 15 from the centerline, or with
    /// `across` 30 across it, named and toleranced, its number put down.
    private func named(across: Bool) throws -> Feature.Sketch {
        var sketch = Feature.Sketch()
        _ = sketch.add(.line(from: SIMD2(-5, 0), to: SIMD2(40, 0), construction: true))
        _ = sketch.add(SketchGeometry(kind: .point, start: SIMD2(10, 15), end: SIMD2(10, 15)))
        try sketch.constrain([
            SketchConstraintSpec(.distanceY, SketchElement(geometry: 0, point: .start), value: 0),
            SketchConstraintSpec(.horizontal, .curve(0)),
            SketchConstraintSpec(
                .distance, SketchElement(geometry: 1, point: .start), .curve(0), value: across ? 30 : 15, acrossCenterline: across
            ),
        ])
        sketch.constraints[2].name = "Bore"
        sketch.setTolerance(SizeTolerance(0.05), constraint: 2)
        return sketch
    }

    private func text(_ sketch: Feature.Sketch) -> String {
        var contents = DocumentContents()
        contents.add(.sketch(sketch), named: "Profile")
        return contents.script
    }

    @Test func theSwitchIsOnlyForADistanceFromACenterline() throws {
        #expect(try named(across: true).isAcrossCenterline(2) == true)
        #expect(try named(across: false).isAcrossCenterline(2) == false)
        // The centerline's own height is from the origin, not a centerline.
        #expect(try named(across: false).isAcrossCenterline(0) == nil)
        #expect(try named(across: false).isAcrossCenterline(7) == nil)
        // A point's distance from a line of the profile, a line's length
        // and a circle's size have none.
        var sketch = Feature.Sketch()
        _ = sketch.add(.line(from: SIMD2(0, 0), to: SIMD2(30, 0)))
        _ = sketch.add(SketchGeometry(kind: .point, start: SIMD2(10, 12), end: SIMD2(10, 12)))
        _ = sketch.add(.circle(center: SIMD2(20, 40), radius: 3))
        try sketch.constrain([
            SketchConstraintSpec(.distance, SketchElement(geometry: 1, point: .start), .curve(0), value: 12),
            SketchConstraintSpec(.distance, .curve(0), value: 30),
            SketchConstraintSpec(.diameter, .curve(2), value: 6),
        ])
        #expect(sketch.constraints.indices.allSatisfy { sketch.isAcrossCenterline($0) == nil })
        // From the sketch's own axis it has, as from a construction line.
        try sketch.constrain([SketchConstraintSpec(.distance, SketchElement(geometry: 2, point: .center), .verticalAxis, value: 20)])
        #expect(sketch.isAcrossCenterline(3) == false && sketch.switches(of: 3) == [.acrossCenterline])
    }

    @Test func switchedOnItIsTheSameDimensionAsOnePlacedAcross() throws {
        var sketch = try named(across: false)
        let before = sketch.constraints[2], geometry = sketch.geometry
        try sketch.switchDimension(2, to: .acrossCenterline)
        let after = sketch.constraints[2]
        #expect(after.isAcrossCenterline && abs(after.value - 30) < 1e-9 && sketch.isAcrossCenterline(2) == true)
        // Itself still, and nothing moved.
        #expect(after.id == before.id && after.name == "Bore" && after.tolerance == SizeTolerance(0.05)
            && after.isDriving && after.elements == before.elements && sketch.constraints.count == 3)
        #expect(zip(sketch.geometry, geometry).allSatisfy {
            simd_distance($0.start, $1.start) < 1e-9 && simd_distance($0.end, $1.end) < 1e-9
        })
        // Written as one placed across the centerline to begin with, and
        // read back the same.
        let written = text(sketch)
        #expect(written == text(try named(across: true)) && written.contains("30 ± 0.05, centerline = true"))
        #expect(try DocumentContents(script: written).script == written)
    }

    @Test func switchedOffItIsTheSameDimensionAsOnePlacedFromTheCenterline() throws {
        var sketch = try named(across: true)
        let before = sketch.constraints[2], geometry = sketch.geometry
        try sketch.switchDimension(2, to: .distance)
        let after = sketch.constraints[2]
        #expect(!after.isAcrossCenterline && abs(after.value - 15) < 1e-9 && sketch.isAcrossCenterline(2) == false)
        #expect(after.id == before.id && after.name == "Bore" && after.tolerance == SizeTolerance(0.05)
            && after.isDriving && after.elements == before.elements && sketch.constraints.count == 3)
        #expect(zip(sketch.geometry, geometry).allSatisfy {
            simd_distance($0.start, $1.start) < 1e-9 && simd_distance($0.end, $1.end) < 1e-9
        })
        let written = text(sketch)
        #expect(written == text(try named(across: false)) && !written.contains("centerline"))
        #expect(try DocumentContents(script: written).script == written)
    }

    @Test func aGapMeasuredFromTheCenterlinesEndIsTakenFromTheLinesEnd() throws {
        // A centerline no longer than the line beside it, picked first: the
        // Dimension tool measures their gap from the centerline's end.
        var sketch = Feature.Sketch()
        _ = sketch.add(.line(from: SIMD2(5, 0), to: SIMD2(20, 0), construction: true))
        _ = sketch.add(.line(from: SIMD2(0, 10), to: SIMD2(30, 10)))
        let choice = try #require(SketchConstraintRules.smartDimension(for: [.curve(0), .curve(1)], in: sketch.geometry, at: SIMD2(12, 5)))
        #expect(choice.command == .distance && choice.selection == [SketchElement(geometry: 0, point: .start), .curve(1)])
        try sketch.constrain([
            SketchConstraintSpec(.distanceY, SketchElement(geometry: 0, point: .start), value: 0),
            SketchConstraintSpec(.horizontal, .curve(0)),
            SketchConstraintSpec(.horizontal, .curve(1)),
        ])
        try sketch.constrain(try SketchConstraintRules.specs(for: choice.command, selection: choice.selection, geometry: sketch.geometry))
        #expect(sketch.isAcrossCenterline(3) == false && sketch.switches(of: 3) == [.acrossCenterline])
        // Its number out past the line's far end, which is the end it is
        // then measured from.
        sketch.setLabelOffset(SIMD2(23, 0), constraint: 3)
        let label = try #require(SketchDimensionLayout(sketch.constraints[3], in: sketch.geometry, unitsPerPoint: 0.1)).label
        let geometry = sketch.geometry
        try sketch.switchDimension(3, to: .acrossCenterline)
        let across = sketch.constraints[3]
        #expect(across.isAcrossCenterline && abs(across.value - 20) < 1e-9)
        #expect(across.elements == [SketchElement(geometry: 1, point: .end), .curve(0)])
        #expect(zip(sketch.geometry, geometry).allSatisfy {
            simd_distance($0.start, $1.start) < 1e-9 && simd_distance($0.end, $1.end) < 1e-9
        })
        let moved = try #require(SketchDimensionLayout(across, in: sketch.geometry, unitsPerPoint: 0.1)).label
        #expect(simd_distance(moved, label) < 1e-6)
        // As the tool makes it of the same two with the number past the
        // centerline, and back to the distance from it.
        let placed = try #require(SketchConstraintRules.smartDimension(for: [.curve(0), .curve(1)], in: geometry, at: SIMD2(28, -5)))
        #expect(placed.command == .acrossCenterline && placed.selection == across.elements)
        let written = text(sketch)
        #expect(written.contains("20, centerline = true"))
        #expect(try DocumentContents(script: written).script == written)
        try sketch.switchDimension(3, to: .distance)
        #expect(!sketch.constraints[3].isAcrossCenterline && abs(sketch.constraints[3].value - 10) < 1e-9)
        #expect(sketch.constraints[3].elements == across.elements && sketch.isAcrossCenterline(3) == false)
    }

    @Test func itSwitchesOffAcrossALineThatIsACenterlineNoMore() throws {
        var sketch = try named(across: true)
        sketch.geometry[0].isConstruction = false
        #expect(sketch.isAcrossCenterline(2) == true && sketch.switches(of: 2) == [.distance])
        try sketch.switchDimension(2, to: .distance)
        #expect(!sketch.constraints[2].isAcrossCenterline && abs(sketch.constraints[2].value - 15) < 1e-9)
        // And with no centerline there, not on again.
        #expect(sketch.isAcrossCenterline(2) == nil && sketch.switches(of: 2).isEmpty)
        #expect(throws: SketchConstraintRules.Refusal.self) { try sketch.switchDimension(2, to: .acrossCenterline) }
    }
}

/// An angle is drawn as an arc about where its lines meet, from one line
/// to the other through its number, with an arrowhead at each end.
@Suite("Angle dimension drawn")
struct AngleDimensionDrawnTests {
    let unitsPerPoint = 0.1

    func sketch(_ body: String) throws -> Feature.Sketch {
        let contents = try DocumentContents(script: "outline = sketch(on = XY) {\n\(body)\n}\n")
        let feature = try #require(contents.features.first { $0.name == "outline" })
        guard case let .sketch(sketch) = feature.kind else { throw SketchConstraintRules.Refusal.selectionChanged }
        return sketch
    }

    func layout(_ sketch: Feature.Sketch, label: SIMD2<Double>? = nil) throws -> SketchDimensionLayout {
        var angle = try #require(sketch.constraints.first { $0.isAngle })
        angle.labelOffset = label
        return try #require(SketchDimensionLayout(angle, in: sketch.geometry, unitsPerPoint: unitsPerPoint))
    }

    func degrees(_ point: SIMD2<Double>) -> Double {
        let angle = atan2(point.y, point.x) * 180 / .pi
        return angle < 0 ? angle + 360 : angle
    }

    /// Whether the arrowheads are at these two angles, in degrees.
    func tips(_ layout: SketchDimensionLayout, at a: Double, _ b: Double) -> Bool {
        func near(_ x: Double, _ y: Double) -> Bool {
            let off = abs(x - y).truncatingRemainder(dividingBy: 360)
            return min(off, 360 - off) < 1e-4
        }
        let tips = layout.arrows.map { degrees($0.tip) }
        return tips.count == 2 && tips.contains { near($0, a) } && tips.contains { near($0, b) }
    }

    @Test func itIsAnArcAboutTheCornerBetweenTheLines() throws {
        let sketch = try sketch("""
          a = line(start = [0, 0], end = [40, 0])
          b = line(start = [0, 0], end = [30.64177772475912, 25.711504387461574])
          coincident([a.start, b.start])
          angle([a.start, b.start], 40deg)
        """)
        let layout = try layout(sketch)
        let radius = simd_length(layout.label)
        // The number in the angle, the arc through it, and the arrowheads
        // on the two lines, pointing out along the arc.
        #expect(degrees(layout.label) > 5 && degrees(layout.label) < 35)
        #expect(layout.lines.allSatisfy { abs(simd_length($0.0) - radius) < 1e-6 && abs(simd_length($0.1) - radius) < 1e-6 })
        #expect(tips(layout, at: 0, 40))
        #expect(layout.arrows.allSatisfy { simd_dot($0.direction, layout.label - $0.tip) < 0 })
        // Clear of the corner, and with room for the number between the
        // lines.
        #expect(radius > SketchDimensionLayout.standOff * unitsPerPoint)
    }

    @Test func linesThatDoNotMeetAreExtendedToTheirCorner() throws {
        // Both lines run on through the origin; neither reaches it.
        let sketch = try sketch("""
          a = line(start = [12, 0], end = [45, 0])
          b = line(start = [6, 10.392304845413264], end = [20, 34.64101615137755])
          angle([a.start, b.start], 60deg)
        """)
        let layout = try layout(sketch)
        let tips = layout.arrows.map(\.tip)
        #expect(tips.count == 2 && abs(simd_length(tips[0]) - simd_length(tips[1])) < 1e-6)
        // Out past the near ends by default, so no extension lines.
        #expect(simd_length(layout.label) > 12)
        // Pulled in toward the corner, an extension line runs from each
        // line's near end in to the arc.
        let near = try self.layout(sketch, label: SIMD2(-12 + 4, 0))
        let radius = simd_length(near.label)
        let extensions = near.lines.filter { abs(simd_length($0.0) - simd_length($0.1)) > 1e-6 }
        #expect(extensions.count == 2)
        #expect(extensions.allSatisfy { min(simd_length($0.0), simd_length($0.1)) < radius })
    }

    @Test func aNumberOutsideTheAngleIsReachedByTheArc() throws {
        let sketch = try sketch("""
          a = line(start = [0, 0], end = [40, 0])
          b = line(start = [0, 0], end = [30.64177772475912, 25.711504387461574])
          coincident([a.start, b.start])
          angle([a.start, b.start], 40deg)
        """)
        // Straight down, nearer the angle across the corner (180° to 220°)
        // than the one measured: the arrowheads are on the lines carried
        // on through the corner, and the arc runs on down to the number.
        let layout = try layout(sketch, label: SIMD2(0, -10))
        #expect(tips(layout, at: 180, 220))
        #expect(layout.lines.contains { simd_distance($0.1, SIMD2(0, -10)) < 1e-6 })
        // The line carried on: from the corner out past the arc along -X.
        #expect(layout.lines.contains { abs($0.0.y) < 1e-9 && abs($0.1.y) < 1e-9 && $0.1.x < -10 })
    }

    @Test func aNarrowAngleHasItsNumberPastTheLines() throws {
        let sketch = try sketch("""
          a = line(start = [0, 0], end = [50, 0])
          b = line(start = [0, 0], end = [49.51340343707852, 6.958655048003272])
          coincident([a.start, b.start])
          angle([a.start, b.start], 8deg)
        """)
        let layout = try layout(sketch)
        #expect(degrees(layout.label) > 8)
        // Too short an arc for the arrowheads between the lines: they
        // stand outside it, pointing in.
        let (low, high) = (layout.arrows[0], layout.arrows[1])
        #expect(low.direction.y > 0 && high.direction.y < 0)
    }

    @Test func oneLineIsFromTheXAxisAndAnArcAboutItsCenter() throws {
        let line = try layout(try sketch("""
          l = line(start = [0, 0], end = [30.31088913245535, 17.5])
          angle(l, 30deg)
        """))
        #expect(tips(line, at: 0, 30))
        // A short line out along X from the line's start, past the arc.
        #expect(line.lines.contains { abs($0.0.y) < 1e-9 && abs($0.1.y) < 1e-9 && $0.1.x > simd_length(line.label) })
        let arc = try layout(try sketch("""
          r = arc(center = [0, 0], start = [20, 0], end = [-10, 17.320508075688775])
          angle(r, 120deg)
        """))
        // Outside the arc, its arrowheads on its ends carried out.
        #expect(tips(arc, at: 0, 120))
        #expect(simd_length(arc.label) > 20)
    }
}

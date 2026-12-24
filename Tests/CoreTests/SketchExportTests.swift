// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// A plate outline 40 × 20 with a hole, a slot's end, a closed spline and a
/// construction line that is not to be cut.
private func plate() -> [SketchGeometry] {
    var sketch = Feature.Sketch()
    sketch.add(.line(from: SIMD2(0, 0), to: SIMD2(40, 0)))
    sketch.add(.line(from: SIMD2(40, 0), to: SIMD2(40, 20)))
    sketch.add(.line(from: SIMD2(40, 20), to: SIMD2(0, 20)))
    sketch.add(.line(from: SIMD2(0, 20), to: SIMD2(0, 0)))
    sketch.add(.circle(center: SIMD2(10, 10), radius: 3))
    var arc = SketchGeometry(kind: .arc, center: SIMD2(30, 10), radius: 4, startAngle: -.pi / 2, endAngle: .pi / 2)
    arc.start = SIMD2(30, 6)
    arc.end = SIMD2(30, 14)
    sketch.add(arc)
    var spline = SketchGeometry(kind: .spline)
    spline.points = [SIMD2(18, 8), SIMD2(22, 8), SIMD2(22, 12), SIMD2(18, 12)]
    spline.isClosed = true
    sketch.add(spline)
    sketch.add(.line(from: SIMD2(0, 10), to: SIMD2(40, 10), construction: true))
    return sketch.geometry
}

/// The DXF's group codes and values, in pairs.
private func pairs(_ dxf: String) -> [(Int, String)] {
    let lines = dxf.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    return stride(from: 0, to: lines.count - 1, by: 2).compactMap { index in
        Int(lines[index].trimmingCharacters(in: .whitespaces)).map { ($0, lines[index + 1]) }
    }
}

struct SketchExportTests {
    @Test func dxfCarriesLinesCirclesAndArcsAsThemselves() {
        let dxf = SketchExport.dxf(plate())
        let entities = pairs(dxf).filter { $0.0 == 0 }.map(\.1)
        #expect(entities.first == "SECTION" && entities.last == "EOF")
        #expect(entities.filter { $0 == "LINE" }.count == 4, "the construction line is left out")
        #expect(entities.filter { $0 == "CIRCLE" }.count == 1)
        #expect(entities.filter { $0 == "ARC" }.count == 1)
        #expect(entities.filter { $0 == "POLYLINE" }.count == 1 && entities.contains("SEQEND"))
        #expect(dxf.contains("AC1009"))
        // The arc from −90° round to +90°, as DXF counts: 270 to 90.
        let all = pairs(dxf)
        guard let arc = all.firstIndex(where: { $0 == (0, "ARC") }) else { return }
        let fields = Dictionary(all[(arc + 1)...].prefix(8).map { ($0.0, $0.1) }, uniquingKeysWith: { first, _ in first })
        #expect(fields[10] == "30" && fields[20] == "10" && fields[40] == "4")
        #expect(fields[50] == "270" && fields[51] == "90")
        // The closed spline is a closed polyline.
        guard let polyline = all.firstIndex(where: { $0 == (0, "POLYLINE") }) else { return }
        #expect(all[polyline...].first(where: { $0.0 == 70 })?.1 == "1")
    }

    @Test func svgIsTrueToSizeAndTurnedOver() {
        let svg = SketchExport.svg(plate())
        // 40 × 20 and a millimeter of room all round.
        #expect(svg.contains("width=\"42mm\" height=\"22mm\""))
        #expect(svg.contains("viewBox=\"0 0 42 22\""))
        #expect(svg.components(separatedBy: "<path").count - 1 == 6, "four lines, the arc and the spline")
        #expect(svg.contains("<circle cx=\"11\" cy=\"11\" r=\"3\"/>"), "the hole, its y counted down from the top")
        // The arc from the slot's bottom to its top, counter-clockwise on the page.
        #expect(svg.contains("M 31 15 A 4 4 0 0 0 31 7"))
    }

    @Test func numbersUseAPointAndNoMoreFiguresThanNeeded() {
        #expect(SketchExport.number(1.5) == "1.5")
        #expect(SketchExport.number(-0.0000001) == "0")
        #expect(SketchExport.number(2) == "2")
        #expect(SketchExport.number(1.0 / 3) == "0.333333")
    }
}

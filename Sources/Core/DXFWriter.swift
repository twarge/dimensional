// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// DXF R12 (AutoCAD's AC1009), the version nearly every program that reads
/// DXF reads: pairs of a group code and a value, a line each. What a
/// sketch's profile (SketchExport.swift) and a drawing's sheet
/// (DrawingDXF.swift) are written with. Lengths are millimeters, said in
/// the header for what reads the units at all.
struct DXFWriter {
    private var out = [String]()

    enum Alignment: Int {
        case left = 0, center = 1, right = 2
    }

    mutating func pair(_ code: Int, _ value: String) {
        out.append(String(code))
        out.append(value)
    }

    mutating func pair(_ code: Int, _ value: Double) { pair(code, SketchExport.number(value)) }

    mutating func point(_ p: SIMD2<Double>, _ x: Int = 10) {
        pair(x, p.x)
        pair(x + 10, p.y)
        pair(x + 20, 0)
    }

    /// The version and the unit; with `extent`, the drawing's limits and
    /// extents, from the origin to it.
    mutating func header(extent: SIMD2<Double>? = nil) {
        pair(0, "SECTION")
        pair(2, "HEADER")
        pair(9, "$ACADVER")
        pair(1, "AC1009")
        // Millimeters, for what reads the units at all.
        pair(9, "$INSUNITS")
        pair(70, "4")
        pair(9, "$MEASUREMENT")
        pair(70, "1")
        if let extent {
            for (name, p) in [("$EXTMIN", SIMD2<Double>.zero), ("$EXTMAX", extent), ("$LIMMIN", .zero), ("$LIMMAX", extent)] {
                pair(9, name)
                pair(10, p.x)
                pair(20, p.y)
                if name.hasPrefix("$EXT") { pair(30, 0) }
            }
            pair(9, "$LTSCALE")
            pair(40, 1)
        }
        pair(0, "ENDSEC")
    }

    /// The linetypes, each its name, what it is, and its dashes and gaps
    /// in millimeters (none for a solid line); the layers, each its name,
    /// its color and its linetype; and the one text style, STANDARD.
    mutating func tables(lineTypes: [(String, String, [Double])], layers: [(String, Int, String)]) {
        pair(0, "SECTION")
        pair(2, "TABLES")
        pair(0, "TABLE")
        pair(2, "LTYPE")
        pair(70, String(lineTypes.count))
        for (name, description, dashes) in lineTypes {
            pair(0, "LTYPE")
            pair(2, name)
            pair(70, "0")
            pair(3, description)
            pair(72, "65")
            pair(73, String(dashes.count))
            pair(40, dashes.reduce(0, +))
            // A dash is drawn, a gap is not: DXF says a gap by its sign.
            for (index, length) in dashes.enumerated() { pair(49, index % 2 == 0 ? length : -length) }
        }
        pair(0, "ENDTAB")
        pair(0, "TABLE")
        pair(2, "LAYER")
        pair(70, String(layers.count))
        for (name, color, lineType) in layers {
            pair(0, "LAYER")
            pair(2, name)
            pair(70, "0")
            pair(62, String(color))
            pair(6, lineType)
        }
        pair(0, "ENDTAB")
        pair(0, "TABLE")
        pair(2, "STYLE")
        pair(70, "1")
        pair(0, "STYLE")
        pair(2, "STANDARD")
        pair(70, "0")
        pair(40, 0)
        pair(41, 1)
        pair(50, 0)
        pair(71, "0")
        pair(42, 2.5)
        pair(3, "txt")
        pair(4, "")
        pair(0, "ENDTAB")
        pair(0, "ENDSEC")
    }

    mutating func beginEntities() {
        pair(0, "SECTION")
        pair(2, "ENTITIES")
    }

    /// An entity's layer, and its linetype where that is not its layer's.
    private mutating func on(_ layer: String, lineType: String?) {
        pair(8, layer)
        if let lineType { pair(6, lineType) }
    }

    mutating func line(_ a: SIMD2<Double>, _ b: SIMD2<Double>, layer: String = "0", lineType: String? = nil) {
        pair(0, "LINE")
        on(layer, lineType: lineType)
        point(a)
        point(b, 11)
    }

    mutating func circle(_ center: SIMD2<Double>, radius: Double, layer: String = "0") {
        pair(0, "CIRCLE")
        on(layer, lineType: nil)
        point(center)
        pair(40, radius)
    }

    /// Counter-clockwise from `start` to `end`, in degrees, as DXF has it.
    mutating func arc(_ center: SIMD2<Double>, radius: Double, start: Double, end: Double, layer: String = "0") {
        pair(0, "ARC")
        on(layer, lineType: nil)
        point(center)
        pair(40, radius)
        pair(50, start)
        pair(51, end)
    }

    /// Points joined in order; closed, it goes round to its first point by
    /// itself, and a last point that is the first is left out.
    mutating func polyline(_ points: [SIMD2<Double>], closed: Bool? = nil, layer: String = "0", lineType: String? = nil) {
        var points = points
        let repeats = points.count > 2 && simd_distance(points[0], points[points.count - 1]) < 1e-9
        let isClosed = closed ?? repeats
        if isClosed, repeats { points.removeLast() }
        pair(0, "POLYLINE")
        on(layer, lineType: lineType)
        pair(66, "1")
        point(.zero)
        pair(70, isClosed ? "1" : "0")
        for vertex in points {
            pair(0, "VERTEX")
            pair(8, layer)
            point(vertex)
        }
        pair(0, "SEQEND")
        pair(8, layer)
    }

    /// A filled triangle. DXF's SOLID takes four corners in an order that
    /// crosses over (the third and fourth swapped); a triangle's third is
    /// given twice.
    mutating func solid(_ corners: [SIMD2<Double>], layer: String) {
        guard corners.count == 3 else { return }
        pair(0, "SOLID")
        pair(8, layer)
        point(corners[0])
        point(corners[1], 11)
        point(corners[2], 12)
        point(corners[2], 13)
    }

    /// One line of words, capitals `height` high, its baseline starting,
    /// centered on or ending at `position`, turned `angle` radians
    /// counterclockwise about it.
    mutating func text(
        _ text: String, at position: SIMD2<Double>, height: Double, angle: Double, alignment: Alignment, layer: String
    ) {
        pair(0, "TEXT")
        pair(8, layer)
        point(position)
        pair(40, height)
        pair(1, text)
        if angle != 0 { pair(50, angle * 180 / .pi) }
        pair(7, "STANDARD")
        if alignment != .left {
            // Placed by the second point, as DXF places all but the plain.
            pair(72, String(alignment.rawValue))
            point(position, 11)
        }
    }

    /// The file, ended.
    mutating func finished() -> String {
        pair(0, "ENDSEC")
        pair(0, "EOF")
        return out.joined(separator: "\n") + "\n"
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A sketch as a flat drawing for another program: DXF for a laser, a
// waterjet, a router or a CAD program, SVG for a vinyl cutter, a browser or
// a drawing program. Both are true to size in millimeters, in the sketch's
// own coordinates, its X across and its Y up. Only the profile goes out:
// construction geometry guides the sketch and is not cut, and a point is
// nothing to cut along.
//
// Lines, circles and arcs go out as themselves, so that what reads them
// gets them exactly; a spline, a B-spline and an ellipse as the polyline the
// canvas draws them as, which DXF R12, the version most of those programs
// read, has no other way to carry.

public enum SketchExportFormat: String, CaseIterable, Identifiable, Sendable {
    case dxf, svg

    public var id: String { rawValue }
    public var title: String { rawValue.uppercased() }
    public var fileExtension: String { rawValue }
}

public enum SketchExport {
    /// The sketch's profile in `format`.
    public static func file(_ geometry: [SketchGeometry], as format: SketchExportFormat) -> String {
        switch format {
        case .dxf: dxf(geometry)
        case .svg: svg(geometry)
        }
    }

    /// What goes out: the profile, without construction or points.
    static func cut(_ geometry: [SketchGeometry]) -> [SketchGeometry] {
        geometry.filter { !$0.isConstruction && $0.kind != .point && $0.kind != .other }
    }

    // MARK: DXF

    /// The profile as DXF R12, in millimeters, on layer 0.
    public static func dxf(_ geometry: [SketchGeometry]) -> String {
        var dxf = DXFWriter()
        dxf.header()
        dxf.beginEntities()
        for piece in cut(geometry) {
            switch piece.kind {
            case .line:
                dxf.line(piece.start, piece.end)
            case .circle:
                dxf.circle(piece.center, radius: piece.radius)
            case .arc:
                dxf.arc(
                    piece.center, radius: piece.radius,
                    start: degrees(piece.startAngle), end: degrees(piece.startAngle + piece.sweep)
                )
            default:
                let along = piece.polyline()
                guard along.count >= 2 else { continue }
                dxf.polyline(along, closed: piece.isClosedCurve)
            }
        }
        return dxf.finished()
    }

    // MARK: SVG

    /// The profile as SVG, true to size: one unit is a millimeter. SVG
    /// counts down from the top, so the sketch is turned over on the way.
    public static func svg(_ geometry: [SketchGeometry]) -> String {
        let pieces = cut(geometry)
        var low = SIMD2(repeating: Double.infinity), high = SIMD2(repeating: -Double.infinity)
        for piece in pieces {
            for p in piece.polyline() {
                low = simd_min(low, p)
                high = simd_max(high, p)
            }
        }
        if pieces.isEmpty { low = .zero; high = .zero }
        // A little room round it, so the stroke is not cut off at the edge.
        let margin = 1.0
        low -= SIMD2(repeating: margin)
        high += SIMD2(repeating: margin)
        let size = high - low
        func at(_ p: SIMD2<Double>) -> String { "\(number(p.x - low.x)) \(number(high.y - p.y))" }

        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        out += "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(number(size.x))mm\" height=\"\(number(size.y))mm\" "
        out += "viewBox=\"0 0 \(number(size.x)) \(number(size.y))\">\n"
        out += "<g fill=\"none\" stroke=\"#000\" stroke-width=\"0.1\" stroke-linecap=\"round\" stroke-linejoin=\"round\">\n"
        for piece in pieces {
            switch piece.kind {
            case .line:
                out += "<path d=\"M \(at(piece.start)) L \(at(piece.end))\"/>\n"
            case .circle:
                let c = SIMD2(piece.center.x - low.x, high.y - piece.center.y)
                out += "<circle cx=\"\(number(c.x))\" cy=\"\(number(c.y))\" r=\"\(number(piece.radius))\"/>\n"
            case .arc:
                let r = number(piece.radius)
                let from = piece.center + SIMD2(cos(piece.startAngle), sin(piece.startAngle)) * piece.radius
                let end = piece.startAngle + piece.sweep
                let to = piece.center + SIMD2(cos(end), sin(end)) * piece.radius
                // Counter-clockwise in the sketch is counter-clockwise on the
                // page too, once turned over: SVG's sweep flag 0.
                let large = piece.sweep > .pi ? 1 : 0
                out += "<path d=\"M \(at(from)) A \(r) \(r) 0 \(large) 0 \(at(to))\"/>\n"
            default:
                let along = piece.polyline()
                guard along.count >= 2 else { continue }
                let closed = piece.isClosedCurve
                let repeats = simd_distance(along[0], along[along.count - 1]) < 1e-9
                let points = (closed && repeats ? along.dropLast() : along[...]).map(at).joined(separator: " L ")
                out += "<path d=\"M \(points)\(closed ? " Z" : "")\"/>\n"
            }
        }
        out += "</g>\n</svg>\n"
        return out
    }

    // MARK: Numbers

    /// A number as both files write it: a point for the decimals whatever
    /// the language, to a millionth of a millimeter, and no more figures
    /// than it needs.
    static func number(_ value: Double) -> String {
        let rounded = (value * 1e6).rounded() / 1e6
        var text = String(format: "%.6f", rounded == 0 ? 0 : rounded)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    private static func degrees(_ radians: Double) -> Double {
        var d = radians * 180 / .pi
        d = d.truncatingRemainder(dividingBy: 360)
        return d < 0 ? d + 360 : d
    }
}

extension SketchGeometry {
    /// Whether it comes back round to where it starts: a closed spline, an
    /// ellipse, or a B-spline that ends where it began.
    var isClosedCurve: Bool {
        switch kind {
        case .spline: isClosed
        case .ellipse, .circle: true
        case .bspline: simd_distance(start, end) < 1e-9
        default: false
        }
    }
}

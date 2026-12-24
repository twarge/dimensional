// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A sheet as DXF, for a CAD program that reads drawings and not PDFs: the
// sheet as drawn, at 1:1 on paper, in millimeters from its bottom left
// corner. Each kind of line is on a layer of its own (`DrawingLayer`, and
// a line style none of those is for on one named after it), so
// that what reads it can turn the hatching off or print the hidden lines
// lighter; a dimension's figures and a note's words are TEXT, which reads
// and edits as text, set in the height the sheet has them. The pictures a
// shaded view or a decal lays on the sheet are not drawings of lines, and
// stay out.
//
// It is DXF R12, which is what nearly everything reads, written by the
// same `DXFWriter` a sketch's profile is (SketchExport.swift).

/// The standard layers a sheet's DXF puts its lines and words on. A line
/// style that is none of these kinds has a layer of its own, named after
/// it (`SheetDrawing.styleLayer`).
public enum DrawingLayer: String, CaseIterable, Sendable {
    /// The edges a view sees, and the lines either side of a break.
    case visible = "VISIBLE"
    /// Those it does not.
    case hidden = "HIDDEN"
    /// Center lines and the marks at a hole's center.
    case center = "CENTER"
    /// What a section cuts, hatched.
    case hatch = "HATCH"
    /// Dimension, extension and leader lines, their arrows and figures.
    case dimensions = "DIMENSIONS"
    /// Notes, view names, cutting planes and detail circles.
    case annotations = "ANNOTATIONS"
    /// The sheet's frame and the zone marks round it.
    case border = "BORDER"
    /// The title block's rules and words.
    case titleBlock = "TITLEBLOCK"

    /// AutoCAD's color number for it: what a program shows it in until
    /// told otherwise.
    var color: Int {
        switch self {
        case .visible, .border, .titleBlock: 7
        case .hidden: 4
        case .center: 1
        case .hatch: 8
        case .dimensions: 3
        case .annotations: 6
        }
    }

    /// The linetype its lines are drawn in.
    var lineType: String {
        switch self {
        case .hidden: "HIDDEN"
        case .center: "CENTER"
        default: "CONTINUOUS"
        }
    }
}

extension SheetDrawing {
    /// The layers the line styles that have one of the standard ones are
    /// on. A thin line is on the title block's or a view's, by where it is;
    /// any other style is on a layer of its own (`styleLayer`).
    static let standardLayers: [Weight: DrawingLayer] = [
        .visible: .visible, .breakLine: .visible, .hidden: .hidden, .dimension: .dimensions,
        .frame: .border, .cutting: .annotations, .cuttingEnd: .annotations,
    ]

    /// The layer of a line style that has none of the standard ones: its
    /// name in capitals, a word apart at each capital, `BEND_TANGENT` for
    /// `bendTangent`.
    static func styleLayer(_ weight: Weight) -> String {
        var name = ""
        for character in String(describing: weight) {
            if character.isUppercase, !name.isEmpty { name += "_" }
            name += character.uppercased()
        }
        return name
    }

    /// The layer a stroke of no layer of its own and no dimension is on.
    static func layer(of weight: Weight, inView: Bool) -> String {
        if weight == .thin { return (inView ? DrawingLayer.annotations : .titleBlock).rawValue }
        return standardLayers[weight]?.rawValue ?? styleLayer(weight)
    }

    /// The layer a stroke is on: what it says, or what its weight and
    /// where it is make it.
    func layer(of stroke: Stroke) -> String {
        if let layer = stroke.layer { return layer.rawValue }
        if let view = stroke.view, dimensions[view] != nil { return DrawingLayer.dimensions.rawValue }
        return Self.layer(of: stroke.weight, inView: stroke.view != nil)
    }

    /// The layers of the line styles that have none of the standard ones,
    /// each drawn in its style's dashes, under the same name.
    static var styleLayers: [Weight] {
        Weight.allCases.filter { $0 != .thin && standardLayers[$0] == nil }
    }

    /// The layer words are on: a dimension's, the title block's (which
    /// belong to no view), or a note's.
    func layer(of label: Label) -> DrawingLayer {
        if let layer = label.layer { return layer }
        guard let view = label.view else { return .titleBlock }
        return dimensions[view] != nil ? .dimensions : .annotations
    }

    /// The linetype a stroke is drawn in where its layer's is not it: a
    /// cutting plane's chain line, and a break's long dashes.
    static func lineType(of weight: Weight) -> String? {
        switch weight {
        case .cutting: "PHANTOM"
        case .breakLine: "DASHED"
        default: nil
        }
    }

    /// The linetype a layer of a style of its own is drawn in.
    static func styleLineType(_ weight: Weight) -> String {
        weight.dashes.isEmpty ? "CONTINUOUS" : styleLayer(weight)
    }

    /// The sheet as DXF R12, in millimeters at 1:1.
    public func dxf() -> String {
        var dxf = DXFWriter()
        dxf.header(extent: size)
        dxf.tables(
            lineTypes: [
                ("CONTINUOUS", "Solid line", []),
                ("HIDDEN", "Hidden", Weight.hidden.dashes),
                ("CENTER", "Center", [8, 1.5, 1.5, 1.5]),
                ("PHANTOM", "Cutting plane", Weight.cutting.dashes),
                ("DASHED", "Break", Weight.breakLine.dashes),
            ] + Self.styleLayers.filter { !$0.dashes.isEmpty }.map { (Self.styleLayer($0), Self.styleLayer($0), $0.dashes) },
            layers: DrawingLayer.allCases.map { ($0.rawValue, $0.color, $0.lineType) }
                + Self.styleLayers.map { (Self.styleLayer($0), 7, Self.styleLineType($0)) }
        )
        dxf.beginEntities()
        for stroke in strokes where stroke.points.count >= 2 {
            let layer = layer(of: stroke)
            let type = Self.lineType(of: stroke.weight)
            if stroke.points.count == 2 {
                dxf.line(stroke.points[0], stroke.points[1], layer: layer, lineType: type)
            } else {
                dxf.polyline(stroke.points, layer: layer, lineType: type)
            }
        }
        // An arrow's head, filled: SOLIDs, three corners or four each.
        for fill in fills where fill.points.count >= 3 {
            let layer = fill.view.map { dimensions[$0] != nil ? DrawingLayer.dimensions : .annotations } ?? .titleBlock
            let p = fill.points
            for i in 1..<(p.count - 1) {
                dxf.solid([p[0], p[i], p[i + 1]], layer: layer.rawValue)
            }
        }
        for label in labels where !label.text.isEmpty {
            dxf.text(
                Self.dxfText(label.text), at: label.position, height: label.height, angle: label.angle,
                alignment: label.anchor == .start ? .left : label.anchor == .middle ? .center : .right,
                layer: layer(of: label).rawValue
            )
        }
        return dxf.finished()
    }

    /// Words as DXF R12 writes them: the diameter, degree and plus-or-minus
    /// signs as its own codes for them, and anything else past ASCII, the
    /// counterbore, countersink and depth signs among them, as the `\U+`
    /// escapes AutoCAD and what follows it read.
    static func dxfText(_ text: String) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "⌀", "Ø", "ø": out += "%%c"
            case "°": out += "%%d"
            case "±": out += "%%p"
            default:
                if scalar.isASCII, scalar.value >= 0x20 {
                    out.unicodeScalars.append(scalar)
                } else if scalar.value >= 0x20 {
                    out += String(format: "\\U+%04X", scalar.value)
                }
            }
        }
        return out
    }
}

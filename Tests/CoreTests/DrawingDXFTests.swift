// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// One entity of a DXF file as read back: its kind, its layer, its
/// linetype where it says one, its points by group code, and its words.
private struct Entity {
    var kind: String
    var layer = ""
    var lineType: String?
    var values = [Int: [String]]()
    var text: String? { values[1]?.first }

    func number(_ code: Int) -> Double? { values[code]?.first.flatMap(Double.init) }
}

/// What a DXF file says: its layers with their colors and linetypes, its
/// linetypes, and the entities in its ENTITIES section, each POLYLINE with
/// its VERTEX points gathered into it.
private struct ReadDXF {
    var layers = [String: (color: Int, lineType: String)]()
    var lineTypes = Set<String>()
    var entities = [Entity]()
    var header = [String: [String]]()

    init(_ text: String) throws {
        let lines = text.components(separatedBy: "\n")
        var pairs = [(Int, String)]()
        var index = 0
        while index + 1 < lines.count {
            let code = try #require(Int(lines[index].trimmingCharacters(in: .whitespaces)), "line \(index + 1): \(lines[index])")
            pairs.append((code, lines[index + 1]))
            index += 2
        }
        #expect(pairs.last.map { $0.0 == 0 && $0.1 == "EOF" } == true)
        var section = ""
        var table = ""
        var current: Entity?
        var variable: String?
        func close() {
            guard let entity = current else { return }
            current = nil
            switch (section, entity.kind) {
            case ("TABLES", "LAYER"):
                layers[entity.values[2]?.first ?? ""] = (Int(entity.values[62]?.first ?? "") ?? 0, entity.values[6]?.first ?? "")
            case ("TABLES", "LTYPE"):
                lineTypes.insert(entity.values[2]?.first ?? "")
            case ("ENTITIES", "VERTEX"):
                // The polyline's points, in order.
                if let x = entity.values[10]?.first, let y = entity.values[20]?.first, !entities.isEmpty {
                    entities[entities.count - 1].values[10, default: []].append(x)
                    entities[entities.count - 1].values[20, default: []].append(y)
                }
            case ("ENTITIES", "SEQEND"):
                break
            case ("ENTITIES", _):
                entities.append(entity)
            default:
                break
            }
        }
        for (code, value) in pairs {
            if code == 0 {
                close()
                switch value {
                case "SECTION", "ENDSEC", "EOF", "ENDTAB", "TABLE": break
                default: current = Entity(kind: value)
                }
                if value == "ENDSEC" { section = "" }
                continue
            }
            if code == 2, current == nil, section.isEmpty {
                section = value
                continue
            }
            if code == 2, current == nil, section == "TABLES" {
                table = value
                continue
            }
            if section == "HEADER" {
                if code == 9 { variable = value } else if let variable { header[variable, default: []].append(value) }
                continue
            }
            guard current != nil else { continue }
            if code == 8, current?.layer.isEmpty == true {
                current?.layer = value
            } else if code == 6, section == "ENTITIES" {
                current?.lineType = value
            } else {
                current?.values[code, default: []].append(value)
            }
        }
        close()
        _ = table
    }

    func on(_ layer: DrawingLayer) -> [Entity] { entities.filter { $0.layer == layer.rawValue } }
}

/// A plate with a hole through it, in Front, Top and a section through
/// the hole, dimensioned as the drawing does by itself.
private let plate = """
Body = body() {
  block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])
  drill = cylinder(radius = 3, height = 10, position = [20, 10, 5], union = false)
  plate = cut(drill)
}
"""

/// A strip of sheet bent up at one end, and its flat pattern on a drawing
/// with each bend's line and its tangent lines.
private let bentStrip = """
Body = body() {
  Outline = sketch(on = XY) {
    e0 = line(start = [var 0, var 0], end = [var 40, var 0])
    e1 = line(start = [var 40, var 0], end = [var 40, var 20])
    e2 = line(start = [var 40, var 20], end = [var 0, var 20])
    e3 = line(start = [var 0, var 20], end = [var 0, var 0])
  }
  Base = sheet(Outline, thickness = 2)
  Up = bend(edge = edge(Base.e1, Base.end), angle = 90deg, radius = 2, length = 10)
}
Sheet = drawing(of = [Body], scale = "1:1", dimensions = none) {
  flat = flat(kFactor = 0.4, tangents = true, at = [150, 110])
}
"""

@Suite struct DrawingDXFTests {
    /// A flat pattern reaches the DXF as any view does: its bend lines and
    /// their tangent lines each on a layer of their own kind of line, in
    /// that kind's dashes, and its bend notes with the other words.
    @Test func aFlatPatternsBendLinesAreOnLayersOfTheirOwn() async throws {
        let contents = try DocumentContents(script: bentStrip)
        let evaluator = Evaluator()
        #expect(await evaluator.evaluate(contents).failures == 0)
        let drawing = try #require(contents.drawings.first)
        let sources = await evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents)
        let sheet = drawing.rendered(DrawingGeometry.build(drawing, sources: sources))
        let dxf = try ReadDXF(sheet.dxf())
        let bends = dxf.entities.filter { $0.layer == "BEND" }
        let tangents = dxf.entities.filter { $0.layer == "BEND_TANGENT" }
        #expect(bends.count == sheet.strokes.filter { $0.weight == .bend }.count && !bends.isEmpty)
        #expect(tangents.count == sheet.strokes.filter { $0.weight == .bendTangent }.count && tangents.count == 2)
        #expect(dxf.layers["BEND"]?.lineType == "BEND" && dxf.lineTypes.contains("BEND"))
        #expect(dxf.layers["BEND_TANGENT"]?.lineType == "CONTINUOUS")
        #expect(dxf.on(.annotations).contains { $0.kind == "TEXT" && $0.text == "UP 90%%d R2" })
        #expect(!dxf.on(.visible).isEmpty)
    }

    @Test func eachKindOfLineIsOnItsOwnLayerAndTheWordsAreText() throws {
        let view = UUID(), dimension = UUID()
        var sheet = SheetDrawing(size: SIMD2(297, 210))
        sheet.extents[view] = SheetDrawing.Extent(low: SIMD2(20, 20), high: SIMD2(120, 120))
        sheet.dimensions[dimension] = SheetDrawing.Extent(low: SIMD2(20, 130), high: SIMD2(120, 140))
        sheet.strokes = [
            .init(points: [SIMD2(20, 20), SIMD2(120, 20), SIMD2(120, 120), SIMD2(20, 120), SIMD2(20, 20)], weight: .visible, view: view),
            .init(points: [SIMD2(30, 30), SIMD2(30, 90)], weight: .hidden, view: view),
            .init(points: [SIMD2(70, 25), SIMD2(70, 115)], weight: .thin, view: view, layer: .center),
            .init(points: [SIMD2(40, 40), SIMD2(50, 50)], weight: .thin, view: view, layer: .hatch),
            .init(points: [SIMD2(20, 135), SIMD2(120, 135)], weight: .dimension, view: dimension),
            .init(points: [SIMD2(10, 10), SIMD2(287, 10), SIMD2(287, 200), SIMD2(10, 200), SIMD2(10, 10)], weight: .frame),
            .init(points: [SIMD2(200, 10), SIMD2(200, 40)], weight: .thin),
            .init(points: [SIMD2(10, 105), SIMD2(5, 105)], weight: .thin, layer: .border),
            .init(points: [SIMD2(15, 60), SIMD2(125, 60)], weight: .cutting, view: view),
            .init(points: [SIMD2(60, 15), SIMD2(60, 125)], weight: .breakLine, view: view),
        ]
        sheet.fills = [.init(points: [SIMD2(20, 135), SIMD2(23, 134), SIMD2(23, 136)], view: dimension)]
        sheet.labels = [
            .init(text: "⌀6 ±0.1", position: SIMD2(70, 137), height: 3.5, anchor: .middle, view: dimension),
            .init(text: "SECTION A-A", position: SIMD2(70, 15), height: 5, anchor: .middle, view: view),
            .init(text: "PLATE", position: SIMD2(205, 20), height: 4.2),
            .init(text: "B", position: SIMD2(7, 105), height: 3.5, anchor: .middle, layer: .border),
            .init(text: "30°", position: SIMD2(90, 90), height: 3.5, anchor: .end, view: view, angle: .pi / 2),
        ]
        let text = sheet.dxf()
        let dxf = try ReadDXF(text)

        // Every layer is declared, each in its linetype, and the linetypes
        // they and the strokes name are too.
        #expect(Set(dxf.layers.keys) == Set(DrawingLayer.allCases.map(\.rawValue) + SheetDrawing.styleLayers.map(SheetDrawing.styleLayer)))
        #expect(dxf.layers["HIDDEN"]?.lineType == "HIDDEN" && dxf.layers["CENTER"]?.lineType == "CENTER")
        #expect(dxf.layers["VISIBLE"]?.lineType == "CONTINUOUS")
        #expect(dxf.lineTypes.isSuperset(of: ["CONTINUOUS", "HIDDEN", "CENTER", "PHANTOM", "DASHED"]))
        // Every line style has a layer that is declared: a standard one, or
        // one named after it, in its own dashes where it has them.
        for weight in SheetDrawing.Weight.allCases {
            for inView in [false, true] {
                let layer = SheetDrawing.layer(of: weight, inView: inView)
                #expect(dxf.layers[layer] != nil, "\(weight): \(layer)")
            }
        }
        for weight in SheetDrawing.styleLayers {
            let layer = SheetDrawing.styleLayer(weight)
            #expect(dxf.layers[layer]?.lineType == (weight.dashes.isEmpty ? "CONTINUOUS" : layer))
            #expect(weight.dashes.isEmpty || dxf.lineTypes.contains(layer))
        }
        #expect(SheetDrawing.styleLayer(.cuttingEnd) == "CUTTING_END" && SheetDrawing.styleLayer(.frame) == "FRAME")
        // In millimeters, the sheet its extent.
        #expect(dxf.header["$ACADVER"] == ["AC1009"] && dxf.header["$INSUNITS"] == ["4"])
        #expect(dxf.header["$EXTMAX"]?.prefix(2) == ["297", "210"])

        // The outline is one closed polyline of four points; the others lines.
        let outline = try #require(dxf.on(.visible).first { $0.kind == "POLYLINE" })
        // Its own point is DXF's dummy origin; its vertices follow.
        #expect(outline.values[70] == ["1"] && outline.values[10] == ["0", "20", "120", "120", "20"])
        #expect(dxf.on(.hidden).map(\.kind) == ["LINE"])
        #expect(dxf.on(.center).map(\.kind) == ["LINE"] && dxf.on(.hatch).map(\.kind) == ["LINE"])
        // A dimension's line, its arrow and its figures.
        #expect(Set(dxf.on(.dimensions).map(\.kind)) == ["LINE", "SOLID", "TEXT"])
        #expect(dxf.on(.border).map(\.kind) == ["POLYLINE", "LINE", "TEXT"])
        #expect(dxf.on(.titleBlock).map(\.kind) == ["LINE", "TEXT"])
        // A cutting plane in its chain line, a break in long dashes.
        let annotations = dxf.on(.annotations)
        #expect(annotations.first { $0.kind == "LINE" }?.lineType == "PHANTOM")
        #expect(dxf.on(.visible).first { $0.kind == "LINE" }?.lineType == "DASHED")

        // Words are TEXT at their height, placed by their anchor, with the
        // signs DXF has codes for written as those codes.
        let figure = try #require(dxf.on(.dimensions).first { $0.kind == "TEXT" })
        #expect(figure.text == "%%c6 %%p0.1")
        #expect(figure.number(40) == 3.5 && figure.values[72] == ["1"] && figure.number(11) == 70)
        let turned = try #require(annotations.first { $0.text == "30%%d" })
        #expect(turned.number(50) == 90 && turned.values[72] == ["2"])
        #expect(dxf.on(.titleBlock).contains { $0.text == "PLATE" && $0.values[72] == nil })
        let ascii = text.allSatisfy { $0.isASCII }
        #expect(ascii)
    }

    @Test func aDrawingOfAPartIsWrittenWithItsViewsDimensionsAndTitleBlock() async throws {
        let contents = try DocumentContents(script: plate)
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let id = try #require(contents.features.first { $0.name == "plate" }?.id)
        let sources = await evaluator.drawingSources([id], in: contents)
        var document = contents
        var drawing = document.addDrawing(of: sources.map(\.feature), projections: [.front, .top], extents: SIMD3(40, 20, 10))
        let top = try #require(drawing.view(showing: .top))
        #expect(drawing.addSection(of: top.id, axis: .y, position: 10, at: SIMD2(150, 80)) != nil)
        let sheet = drawing.rendered(DrawingGeometry.build(drawing, sources: sources))
        let dxf = try ReadDXF(sheet.dxf())

        #expect(!dxf.on(.visible).isEmpty)
        #expect(!dxf.on(.hidden).isEmpty, "the hole seen from the front")
        #expect(!dxf.on(.hatch).isEmpty, "the section's cut")
        #expect(!dxf.on(.center).isEmpty, "the hole's center marks")
        #expect(dxf.on(.dimensions).contains { $0.kind == "TEXT" })
        #expect(dxf.on(.border).contains { $0.kind == "POLYLINE" })
        #expect(dxf.on(.titleBlock).contains { $0.kind == "TEXT" })
        // Every stroke and word of the sheet is there, and nothing else.
        let lines = dxf.entities.filter { $0.kind == "LINE" || $0.kind == "POLYLINE" }.count
        #expect(lines == sheet.strokes.filter { $0.points.count >= 2 }.count)
        #expect(dxf.entities.filter { $0.kind == "TEXT" }.count == sheet.labels.filter { !$0.text.isEmpty }.count)
        // Inside the sheet, at 1:1.
        for entity in dxf.entities {
            for x in entity.values[10] ?? [] { #expect((0...sheet.size.x).contains(Double(x) ?? -1)) }
        }

        // The format the Export sidebar and Export Drawing write it as.
        #expect(DrawingFormat.dxf.fileExtension == "dxf")
        #expect(sheet.data(as: .dxf).map { String(decoding: $0, as: UTF8.self) } == sheet.dxf())
    }
}

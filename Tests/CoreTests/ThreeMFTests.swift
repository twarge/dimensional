// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// A red plate, and a leg shown twice: once where it was made and once as an
/// instance 30 mm along.
private let assembly = """
Plate = body(color = "#CC3333") {
  plate = box(length = 40, width = 20, height = 5, position = [20, 10, 2.5])
}
Leg = body() {
  leg = cylinder(radius = 2, height = 30, position = [0, 0, 15])
}
leg2 = instance(Leg.leg, position = [30, 0, 0])
"""

/// What a 3MF's model says: its objects by id, each with its name, its
/// corners and triangles and the color it is given, and the build's items.
private struct ReadModel {
    struct Object {
        var name = ""
        var pindex = 0
        var vertices = [SIMD3<Float>]()
        var triangles = [SIMD3<Int>]()
        var components = [(object: Int, transform: [Float]?)]()
    }
    var unit = ""
    var colors = [String]()
    var objects = [Int: Object]()
    var items = [(object: Int, transform: [Float]?)]()
}

private final class ModelReader: NSObject, XMLParserDelegate {
    var model = ReadModel()
    private var object: Int?

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        switch name {
        case "model": model.unit = attributes["unit"] ?? ""
        case "base": model.colors.append(attributes["displaycolor"] ?? "")
        case "object":
            let id = Int(attributes["id"] ?? "") ?? -1
            object = id
            model.objects[id] = ReadModel.Object(name: attributes["name"] ?? "", pindex: Int(attributes["pindex"] ?? "") ?? -1)
        case "vertex":
            let p = SIMD3(Float(attributes["x"] ?? "") ?? .nan, Float(attributes["y"] ?? "") ?? .nan, Float(attributes["z"] ?? "") ?? .nan)
            if let object { model.objects[object]?.vertices.append(p) }
        case "triangle":
            let t = SIMD3(Int(attributes["v1"] ?? "") ?? -1, Int(attributes["v2"] ?? "") ?? -1, Int(attributes["v3"] ?? "") ?? -1)
            if let object { model.objects[object]?.triangles.append(t) }
        case "component":
            let transform = attributes["transform"].map { $0.split(separator: " ").compactMap { Float($0) } }
            if let object { model.objects[object]?.components.append((Int(attributes["objectid"] ?? "") ?? -1, transform)) }
        case "item":
            let transform = attributes["transform"].map { $0.split(separator: " ").compactMap { Float($0) } }
            model.items.append((Int(attributes["objectid"] ?? "") ?? -1, transform))
        default: break
        }
    }
}

private func read(_ data: Data) throws -> ReadModel {
    let archive = try ZipArchive(data: data)
    #expect(archive.contains("[Content_Types].xml"))
    let rels = try #require(try archive.contents(ofEntryNamed: "_rels/.rels"))
    #expect(String(decoding: rels, as: UTF8.self).contains("/3D/3dmodel.model"))
    let xml = try #require(try archive.contents(ofEntryNamed: ThreeMF.modelPath))
    let parser = XMLParser(data: xml)
    let reader = ModelReader()
    parser.delegate = reader
    parser.shouldProcessNamespaces = false
    #expect(parser.parse(), "the model is well-formed XML")
    return reader.model
}

/// The volume a closed mesh holds, by the divergence theorem.
private func volume(_ object: ReadModel.Object) -> Float {
    object.triangles.reduce(0) { sum, t in
        sum + simd_dot(object.vertices[t.x], simd_cross(object.vertices[t.y], object.vertices[t.z])) / 6
    }
}

@Suite struct ThreeMFTests {
    @Test func eachSolidIsAClosedNamedColoredObjectAndAnInstanceIsPlacedNotCopied() async throws {
        let contents = try DocumentContents(script: assembly, settling: false)
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        let parts = evaluation.model.solidParts()
        #expect(parts.count == 3)
        let data = ThreeMF.data(of: parts, title: "Assembly", names: contents.bodyNames(of: evaluation))
        // A zip, deflated.
        #expect(data.prefix(4) == Data([0x50, 0x4B, 0x03, 0x04]))
        let model = try read(data)
        #expect(model.unit == "millimeter")

        // Two meshes, the leg's once, and three items of the build: the
        // plate, and each place the leg is, an object of one component.
        let meshes = model.objects.filter { !$0.value.triangles.isEmpty }
        #expect(meshes.count == 2)
        #expect(model.items.count == 3)
        let plate = try #require(meshes.values.first { $0.name == "Plate" })
        let leg = try #require(meshes.first { $0.value.name == "Leg" })
        #expect(model.colors[plate.pindex] == "#CC3333")

        // Closed: every edge is two triangles', once each way round.
        for object in [plate, leg.value] {
            var edges = [SIMD2<Int>: Int]()
            for t in object.triangles {
                for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] { edges[SIMD2(a, b), default: 0] += 1 }
            }
            #expect(edges.allSatisfy { edge, count in count == 1 && edges[SIMD2(edge.y, edge.x)] == 1 }, "\(object.name) is closed")
        }
        // The plate's volume, its triangles facing out.
        #expect(abs(volume(plate) - 40 * 20 * 5) < 1)
        #expect(volume(leg.value) > 0)

        // The leg's two places: one where it was made, one 30 mm along X.
        #expect(model.items.allSatisfy { $0.transform == nil })
        let placed = model.items.compactMap { model.objects[$0.object]?.components.first }.filter { $0.object == leg.key }
        #expect(placed.count == 2)
        let moved = try #require(placed.compactMap(\.transform).first)
        #expect(moved.count == 12)
        #expect(abs(moved[9] - 30) < 1e-4 && abs(moved[10]) < 1e-4 && abs(moved[11]) < 1e-4)
        #expect(placed.contains { $0.transform == nil })
    }

    @Test func oneBodyAloneIsWhatIsWritten() async throws {
        let contents = try DocumentContents(script: assembly, settling: false)
        let evaluation = await Evaluator().evaluate(contents)
        let names = contents.bodyNames(of: evaluation)
        let plate = evaluation.model.solidParts().filter { names[$0.id] == "Plate" }
        let model = try read(ThreeMF.data(of: plate, title: "Plate", names: names))
        #expect(model.objects.count == 1 && model.items.count == 1)
        #expect(model.objects.values.first?.name == "Plate")
        #expect(model.items.first?.object == model.objects.keys.first)
    }

    @Test func theExportSidebarsWordForItReadsAndWritesBack() throws {
        var contents = try DocumentContents(script: assembly, settling: false)
        contents.exports.threeMF = true
        let files = DocumentPackage(contents).files
        let said = String(decoding: try #require(files[DocumentPackage.exportsFile]), as: UTF8.self)
        #expect(said.contains("export(threemf)\n"))
        let again = try DocumentPackage(files: files).contents()
        #expect(again.exports.threeMF)
        let plan = ExportPlan(again.exports, contents: again, name: "Assembly")
        #expect(plan.jobs.map(\.fileName) == ["Assembly.3mf"])
    }
}

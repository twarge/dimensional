// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

// The files these tests import are made here, from a plate 10 × 10 × 2 with
// a square hole 4 × 4 through its middle: 168 mm³, 32 triangles, and 10 flat
// faces once those that lie in one plane are taken together.

/// The plate's corners and triangles, facing out.
private func plate(at offset: SIMD3<Double> = .zero) -> (points: [SIMD3<Double>], triangles: [[Int]]) {
    let outer: [SIMD2<Double>] = [[0, 0], [10, 0], [10, 10], [0, 10]]
    let inner: [SIMD2<Double>] = [[3, 3], [7, 3], [7, 7], [3, 7]]
    var points = [SIMD3<Double>]()
    for z in [0.0, 2.0] {
        for p in outer + inner { points.append(SIMD3(p.x, p.y, z) + offset) }
    }
    // Bottom and top: outer 0…3 and inner 4…7, each 8 on for the top.
    let (o, h, t) = (0, 4, 8)
    var triangles = [[Int]]()
    for i in 0..<4 {
        let j = (i + 1) % 4
        triangles += [[t + o + i, t + o + j, t + h + j], [t + o + i, t + h + j, t + h + i]]
        triangles += [[o + j, o + i, h + j], [h + j, o + i, h + i]]
        triangles += [[o + i, o + j, t + o + j], [o + i, t + o + j, t + o + i]]
        triangles += [[h + j, h + i, t + h + i], [h + j, t + h + i, t + h + j]]
    }
    return (points, triangles)
}

/// The plate as binary STL: no corner shared, as STL writes them.
private func binarySTL(_ shape: (points: [SIMD3<Double>], triangles: [[Int]]) = plate()) -> Data {
    var data = Data(count: 80)
    withUnsafeBytes(of: UInt32(shape.triangles.count).littleEndian) { data.append(contentsOf: $0) }
    for t in shape.triangles {
        var record = [Float](repeating: 0, count: 3)
        for c in t { record += [Float(shape.points[c].x), Float(shape.points[c].y), Float(shape.points[c].z)] }
        record.withUnsafeBytes { data.append(contentsOf: $0) }
        data.append(contentsOf: [0, 0])
    }
    return data
}

private func asciiSTL() -> Data {
    let shape = plate()
    var text = "solid plate\n"
    for t in shape.triangles {
        text += "  facet normal 0 0 0\n    outer loop\n"
        for c in t { text += "      vertex \(shape.points[c].x) \(shape.points[c].y) \(shape.points[c].z)\n" }
        text += "    endloop\n  endfacet\n"
    }
    return Data((text + "endsolid plate\n").utf8)
}

/// The plate as OBJ, its walls as quads (a face of four corners).
private func obj() -> Data {
    let shape = plate()
    var text = "# a plate\no plate\n"
    for p in shape.points { text += "v \(p.x) \(p.y) \(p.z)\n" }
    text += "vn 0 0 1\n"
    var triangles = shape.triangles[...]
    while let t = triangles.popFirst() {
        // Two triangles that are a quad's fan are the quad.
        if let u = triangles.first, t[0] == u[0], t[2] == u[1] {
            triangles.removeFirst()
            text += "f \(t[0] + 1)//1 \(t[1] + 1)//1 \(t[2] + 1)//1 \(u[2] + 1)//1\n"
        } else {
            text += "f \(t.map { String($0 + 1) }.joined(separator: " "))\n"
        }
    }
    return Data(text.utf8)
}

/// The plate as a 3MF in centimeters, its mesh one object shown twice: once
/// where it is, once 2 cm along X.
private func threeMF() -> Data {
    let shape = plate()
    var model = """
    <?xml version="1.0" encoding="UTF-8"?>
    <model unit="centimeter" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">
     <resources>
      <object id="1" type="model"><mesh><vertices>

    """
    for p in shape.points { model += "<vertex x=\"\(p.x / 10)\" y=\"\(p.y / 10)\" z=\"\(p.z / 10)\"/>\n" }
    model += "</vertices><triangles>\n"
    for t in shape.triangles { model += "<triangle v1=\"\(t[0])\" v2=\"\(t[1])\" v3=\"\(t[2])\"/>\n" }
    model += """
    </triangles></mesh></object>
      <object id="2" type="model"><components><component objectid="1" transform="1 0 0 0 1 0 0 0 1 2 0 0"/></components></object>
     </resources>
     <build><item objectid="1"/><item objectid="2"/></build>
    </model>
    """
    return ZipArchive.deflated([
        ("[Content_Types].xml", Data(ThreeMF.contentTypes.utf8)),
        ("_rels/.rels", Data(ThreeMF.relationships.utf8)),
        ("3D/3dmodel.model", Data(model.utf8)),
    ])
}

private func document(_ text: String, files: [String: Data]) throws -> DocumentContents {
    var all = files
    all[DocumentPackage.modelFile] = Data(text.utf8)
    return try DocumentPackage(files: all).contents()
}

private func built(_ contents: DocumentContents, _ name: String) async throws -> SolidInfo {
    let feature = try #require(contents.features.first { $0.name == name })
    let evaluation = await Evaluator().evaluate(contents)
    let state = try #require(evaluation.states[feature.id])
    #expect(state.error == nil, "\(state.error ?? "")")
    return try #require(state.info)
}

@Suite struct MeshImportTests {
    @Test func eachFormatReadsToTheSameCornersAndTriangles() throws {
        for (data, format) in [(binarySTL(), MeshFileFormat.stl), (asciiSTL(), .stl), (obj(), .obj)] {
            let mesh = try MeshTriangles.read(data, as: format)
            #expect(mesh.positions.count == 16, "\(format) \(data.count)")
            #expect(mesh.triangles.count == 32, "\(format)")
        }
        let twice = try MeshTriangles.read(threeMF(), as: .threeMF)
        #expect(twice.unit == 10)
        #expect(twice.positions.count == 32 && twice.triangles.count == 64)
        #expect(twice.positions.contains { abs($0.x - 3) < 1e-9 }, "the copy is 2 cm along, in centimeters")
    }

    @Test func trianglesInOnePlaneAreOneFaceWithItsHoles() throws {
        let faces = try MeshFaces(MeshTriangles.read(binarySTL(), as: .stl), scale: 1)
        #expect(faces.faces.count == 10)
        #expect(faces.faces.filter { $0.count == 2 }.count == 2, "the top and the bottom each have a hole")
        #expect(faces.faces.allSatisfy { $0[0].count == 4 }, "each outline is four corners")
    }

    @Test func aMeshThatIsNotClosedIsRefusedWithWhy() throws {
        var shape = plate()
        shape.triangles.removeLast()
        let mesh = try MeshTriangles.read(binarySTL(shape), as: .stl)
        #expect(throws: MeshTriangles.Refusal(
            "The mesh is not closed: 3 of its edges are on one triangle only, so it bounds no solid. Close its holes in a mesh editor first."
        )) { try MeshFaces(mesh, scale: 1) }
        #expect(throws: MeshTriangles.Refusal.self) { try MeshTriangles.read(Data("not a mesh".utf8), as: .stl) }
        #expect(throws: MeshTriangles.Refusal.self) { try MeshTriangles.read(Data("solid x\nendsolid x\n".utf8), as: .stl) }
    }

    @Test func aMeshTooFineToSewInReasonableTimeIsRefusedBeforeItIs() throws {
        // A ball of rings of quadrilaterals, each two triangles: some 40,000
        // corners.
        let (rings, around) = (100, 100)
        var mesh = MeshTriangles()
        mesh.positions.append(SIMD3(0, 0, -10))
        for r in 1..<rings {
            let a = Double.pi * Double(r) / Double(rings) - Double.pi / 2
            for k in 0..<around {
                let b = 2 * Double.pi * Double(k) / Double(around)
                mesh.positions.append(SIMD3(10 * cos(a) * cos(b), 10 * cos(a) * sin(b), 10 * sin(a)))
            }
        }
        mesh.positions.append(SIMD3(0, 0, 10))
        let top = UInt32(mesh.positions.count - 1)
        func at(_ r: Int, _ k: Int) -> UInt32 { UInt32(1 + (r - 1) * around + k % around) }
        for k in 0..<around {
            mesh.triangles.append(SIMD3(0, at(1, k + 1), at(1, k)))
            mesh.triangles.append(SIMD3(top, at(rings - 1, k), at(rings - 1, k + 1)))
        }
        for r in 1..<(rings - 1) {
            for k in 0..<around {
                mesh.triangles.append(SIMD3(at(r, k), at(r, k + 1), at(r + 1, k + 1)))
                mesh.triangles.append(SIMD3(at(r, k), at(r + 1, k + 1), at(r + 1, k)))
            }
        }
        #expect(throws: MeshTriangles.Refusal.self) { try MeshFaces(mesh, scale: 1) }
        // Two plates apart are two shells, each sewn alone.
        let two = binarySTL((plate().points + plate(at: SIMD3(20, 0, 0)).points,
                             plate().triangles + plate().triangles.map { $0.map { $0 + plate().points.count } }))
        #expect(try MeshFaces(MeshTriangles.read(two, as: .stl), scale: 1).faces.count == 20)
    }

    @Test func anImportIsASolidThatMeasuresAndSavesBackAsItWasRead() async throws {
        for (file, data) in [("Imports/Plate.stl", binarySTL()), ("Imports/Plate.obj", obj()), ("Imports/Plate.3mf", threeMF())] {
            let text = "Plate = importMesh(\"\(file)\")\n"
            let contents = try document(text, files: [file: data])
            let info = try await built(contents, "Plate")
            let copies = file.hasSuffix("3mf") ? 2.0 : 1.0
            #expect(abs(info.volume - 168 * copies) < 1e-6, "\(file): \(info.volume)")
            #expect(abs(info.area - (2 * 84 + 40 * 2 + 16 * 2) * copies) < 1e-6, "\(file): \(info.area)")
            #expect(info.faces == 10 * Int(copies), "\(file)")
            #expect(abs(info.max.x - (file.hasSuffix("3mf") ? 30 : 10)) < 1e-9)
            // The file is kept as it was, and the text says no more than it did.
            let saved = DocumentPackage(contents).files
            #expect(saved[file] == data, "\(file)")
            #expect(String(decoding: try #require(saved[DocumentPackage.modelFile]), as: UTF8.self).hasSuffix(text))
            #expect(DocumentPackage(try DocumentPackage(files: saved).contents()).files == saved)
            // As one file, the file is in the text, and reads back the same.
            let one = contents.script
            let format = file.hasSuffix("3mf") ? "threemf" : String(file.suffix(3))
            #expect(one.contains("Plate = importMesh(data = \"\(data.base64EncodedString())\", format = \(format))"), "\(file)")
            let read = try DocumentContents(script: one)
            #expect(read.script == one, "\(file)")
            #expect(abs(try await built(read, "Plate").volume - 168 * copies) < 1e-6, "\(file)")
        }
    }

    @Test func aFileOfNoUnitIsInTheDocumentsUnitUnlessTheStatementSaysOtherwise() async throws {
        let files = ["Imports/Plate.stl": binarySTL()]
        let inches = try document("Plate = importMesh(\"Imports/Plate.stl\", unit = in)\n", files: files)
        #expect(abs(try await built(inches, "Plate").volume - 168 * pow(25.4, 3)) < 1e-3)
        #expect(String(decoding: try #require(DocumentPackage(inches).files[DocumentPackage.modelFile]), as: UTF8.self)
            .contains("Plate = importMesh(\"Imports/Plate.stl\", unit = in)"))
        // A document in inches reads the file in inches too, and writes it
        // back as it was, saying no unit; one in millimeters there says so.
        let inInches = try document("@settings(defaultLengthUnit = in)\nPlate = importMesh(\"Imports/Plate.stl\")\n", files: files)
        #expect(abs(try await built(inInches, "Plate").volume - 168 * pow(25.4, 3)) < 1e-3)
        #expect(String(decoding: try #require(DocumentPackage(inInches).files[DocumentPackage.modelFile]), as: UTF8.self)
            .contains("Plate = importMesh(\"Imports/Plate.stl\")\n"))
        let millimeters = try document("@settings(defaultLengthUnit = in)\nPlate = importMesh(\"Imports/Plate.stl\", unit = mm)\n", files: files)
        #expect(abs(try await built(millimeters, "Plate").volume - 168) < 1e-6)
        #expect(String(decoding: try #require(DocumentPackage(millimeters).files[DocumentPackage.modelFile]), as: UTF8.self)
            .contains("Plate = importMesh(\"Imports/Plate.stl\", unit = mm)\n"))
        // A document of one file carries the file in it, and reads it back.
        #expect(inInches.script.contains(", format = stl)"))
        #expect(try DocumentContents(script: inInches.script).script == inInches.script)
        #expect(millimeters.script.contains(", format = stl, unit = mm)"))
        #expect(try DocumentContents(script: millimeters.script).script == millimeters.script)
        // A unit is one of the document's words for one.
        #expect(throws: ScriptError.self) {
            try document("Plate = importMesh(\"Imports/Plate.stl\", unit = inch)\n", files: files)
        }
        // A 3MF says its own, which the statement can still overrule.
        let own = try document("Plate = importMesh(\"Imports/Plate.3mf\", unit = mm)\n", files: ["Imports/Plate.3mf": threeMF()])
        #expect(abs(try await built(own, "Plate").volume - 2 * 168 / 1000) < 1e-9)
    }

    @Test func laterFeaturesCutAnImportedMesh() async throws {
        let text = """
        Plate = body() {
          plate = importMesh("Imports/Plate.stl")
          drill = cylinder(radius = 1, height = 2, position = [1.5, 1.5, 1], union = false)
          bored = cut(drill)
        }
        """
        let contents = try document(text, files: ["Imports/Plate.stl": binarySTL()])
        #expect(abs(try await built(contents, "bored").volume - (168 - .pi * 2)) < 1e-3)
    }

    @Test func anImportedMeshIsPatternedAndMatedToAsAnySolid() async throws {
        // Its first face is its top, where its first triangle is.
        let text = """
        Plate = body() {
          plate = importMesh("Imports/Plate.stl")
          row = linearPattern(instances = 3, spacing = 12, axis = [1, 0, 0])
        }

        Lid = body(position = [80, 0, 30]) {
          cover = box(length = 4, width = 4, height = 1, position = [2, 2, 0.5])
        }

        Anchored = anchored(Plate)
        Seat = mateTouching([Lid.cover.start, Plate.plate.f1])
        """
        let contents = try document(text, files: ["Imports/Plate.stl": binarySTL()])
        #expect(abs(try await built(contents, "row").volume - 3 * 168) < 1e-3)
        let settled = await Evaluator().evaluate(settling: contents)
        #expect(settled.evaluation.failures == 0)
        let cover = try #require(contents.features.first { $0.name == "cover" }).id
        let ids = Set(settled.evaluation.partIDs(of: cover))
        let lid = try #require(settled.evaluation.model.parts.first { ids.contains($0.id) })
        #expect(abs(lid.bounds.min.z - 2) < 1e-4)
    }
}

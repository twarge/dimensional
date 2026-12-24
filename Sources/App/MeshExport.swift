// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import Foundation
import UniformTypeIdentifiers
import USDKit
import simd

extension UTType {
    /// A triangle mesh for a slicer or a 3D printer.
    nonisolated static let stl = UTType(filenameExtension: "stl") ?? UTType(importedAs: "public.standard-tesselated-geometry-format")
    /// Wavefront's triangles and polygons, which a mesh import reads.
    nonisolated static let objModel = UTType(filenameExtension: "obj") ?? UTType(importedAs: "public.geometry-definition-format")
    /// Triangles in millimeters, kept body by body and colored, for a slicer.
    nonisolated static let threeMF = UTType(filenameExtension: "3mf") ?? UTType(importedAs: "com.twarge.app.dimensional.3mf", conformingTo: .zip)
}

/// The kinds of file a model is written to as triangles.
enum MeshFormat: String, CaseIterable, Identifiable {
    case usdz, stl, threeMF = "3mf"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .usdz: "USDZ"
        case .stl: "STL"
        case .threeMF: "3MF"
        }
    }
    var type: UTType {
        switch self {
        case .usdz: .usdz
        case .stl: .stl
        case .threeMF: .threeMF
        }
    }
}

/// The model as triangles, for what does not read solids: USDZ for AR Quick
/// Look, Keynote, Reality Composer Pro and renderers, STL and 3MF for
/// slicers (3MF keeps the bodies apart, named and colored, in millimeters:
/// `ThreeMF`).
///
/// All three are the tessellation the canvas draws, so they are as fine as it is
/// and no finer, and neither can be opened again as solids: STEP is the way
/// out for geometry that is to be worked on.
enum MeshExport {
    struct Failure: LocalizedError {
        var errorDescription: String? { "There is no solid to export." }
    }

    /// The parts that are solids as they stand: no sketches, no cut faces
    /// of a section, no sheets through a heat study.
    static func solids(of model: DimensionalModel, named wanted: String? = nil) -> [DimensionalPart] {
        model.solidParts(named: wanted)
    }

    // MARK: STL

    /// Binary STL, in millimeters, of every solid or the one named.
    static func stl(_ model: DimensionalModel, body wanted: String? = nil) throws -> Data {
        let parts = solids(of: model, named: wanted)
        guard !parts.isEmpty else { throw Failure() }
        let count = parts.reduce(0) { $0 + $1.mesh.triangleCount }
        var data = Data(capacity: 84 + count * 50)
        var header = Array("Dimensional \(model.fileName)".utf8.prefix(80))
        header += [UInt8](repeating: 0, count: 80 - header.count)
        data.append(contentsOf: header)
        withUnsafeBytes(of: UInt32(count).littleEndian) { data.append(contentsOf: $0) }
        var record = [Float](repeating: 0, count: 12)
        for part in parts {
            let mesh = part.mesh
            for triangle in 0..<mesh.triangleCount {
                let a = mesh.vertices[Int(mesh.indices[triangle * 3])].position
                let b = mesh.vertices[Int(mesh.indices[triangle * 3 + 1])].position
                let c = mesh.vertices[Int(mesh.indices[triangle * 3 + 2])].position
                let cross = simd_cross(b - a, c - a)
                let length = simd_length(cross)
                let normal = length > 0 ? cross / length : SIMD3<Float>(0, 0, 1)
                record[0] = normal.x; record[1] = normal.y; record[2] = normal.z
                record[3] = a.x; record[4] = a.y; record[5] = a.z
                record[6] = b.x; record[7] = b.y; record[8] = b.z
                record[9] = c.x; record[10] = c.y; record[11] = c.z
                record.withUnsafeBytes { data.append(contentsOf: $0) }
                data.append(contentsOf: [0, 0])
            }
        }
        return data
    }

    // MARK: 3MF

    /// The solids, or the one named, as a 3MF: see `ThreeMF`.
    static func threeMF(_ model: DimensionalModel, body wanted: String? = nil, names: [Int: String] = [:]) throws -> Data {
        let parts = model.parts.filter { wanted != nil && names[$0.id] == wanted }.isEmpty
            ? solids(of: model, named: wanted)
            : model.solidParts().filter { names[$0.id] == wanted }
        guard !parts.isEmpty else { throw Failure() }
        let title = wanted ?? (model.fileName as NSString).deletingPathExtension
        return ThreeMF.data(of: parts, title: title, names: names)
    }

    // MARK: USD

    /// The model as a USDZ package: a mesh for each solid, in millimeters
    /// with Z up, each bound to a material of its color, roughness, metal
    /// and clearness.
    static func usdz(_ model: DimensionalModel) throws -> Data {
        let parts = solids(of: model)
        guard !parts.isEmpty else { throw Failure() }
        let stage = try USDStage(string: usda(parts))
        return try stage.exportPackage()
    }

    /// The same as USD's text, which is what the package is made from.
    static func usda(_ parts: [DimensionalPart]) -> String {
        var text = """
        #usda 1.0
        (
            defaultPrim = "Model"
            metersPerUnit = 0.001
            upAxis = "Z"
        )

        def Xform "Model" (
            kind = "component"
        )
        {
            def Scope "Materials"
            {

        """
        for (index, part) in parts.enumerated() {
            let material = part.object.material
            let color = part.object.color ?? material?.color ?? part.mesh.vertices.first?.color ?? SIMD3(repeating: 0.8)
            text += """
                    def Material "M\(index)"
                    {
                        token outputs:surface.connect = </Model/Materials/M\(index)/Surface.outputs:surface>

                        def Shader "Surface"
                        {
                            uniform token info:id = "UsdPreviewSurface"
                            color3f inputs:diffuseColor = (\(color.x), \(color.y), \(color.z))
                            float inputs:roughness = \(material?.roughness ?? 0.5)
                            float inputs:metallic = \(material?.isMetal == true ? 1 : 0)
                            float inputs:opacity = \(part.object.shownOpacity)
                            float inputs:clearcoat = \(material?.clearcoat ?? 0)
                            token outputs:surface
                        }
                    }


            """
        }
        text += "    }\n\n"
        var used = Set<String>()
        for (index, part) in parts.enumerated() {
            var name = identifier(part.object.label)
            var number = 2
            while used.contains(name) {
                name = "\(identifier(part.object.label))_\(number)"
                number += 1
            }
            used.insert(name)
            let mesh = part.mesh
            var points = [String](), normals = [String]()
            points.reserveCapacity(mesh.vertices.count)
            normals.reserveCapacity(mesh.vertices.count)
            for vertex in mesh.vertices {
                points.append("(\(vertex.position.x), \(vertex.position.y), \(vertex.position.z))")
                normals.append("(\(vertex.normal.x), \(vertex.normal.y), \(vertex.normal.z))")
            }
            text += """
                def Mesh "\(name)" (
                    prepend apiSchemas = ["MaterialBindingAPI"]
                )
                {
                    uniform bool doubleSided = 1
                    int[] faceVertexCounts = [\(Array(repeating: "3", count: mesh.triangleCount).joined(separator: ", "))]
                    int[] faceVertexIndices = [\(mesh.indices.map(String.init).joined(separator: ", "))]
                    rel material:binding = </Model/Materials/M\(index)>
                    normal3f[] normals = [\(normals.joined(separator: ", "))] (
                        interpolation = "vertex"
                    )
                    point3f[] points = [\(points.joined(separator: ", "))]
                    uniform token subdivisionScheme = "none"
                }


            """
        }
        text += "}\n"
        return text
    }

    /// A name USD allows: letters, digits and underscores, not starting
    /// with a digit.
    private static func identifier(_ label: String) -> String {
        var name = String(label.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" })
        if name.isEmpty || name.first!.isNumber { name = "_" + name }
        return name
    }
}

extension Headless {
    mutating func stl(body: String? = nil) async throws -> Data {
        try MeshExport.stl(await built().model, body: body)
    }

    mutating func threeMF(body: String? = nil) async throws -> Data {
        let evaluation = await built()
        return try MeshExport.threeMF(evaluation.model, body: body, names: contents.bodyNames(of: evaluation))
    }

    mutating func usdz() async throws -> Data {
        try MeshExport.usdz(await built().model)
    }
}

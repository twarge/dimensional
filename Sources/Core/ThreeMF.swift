// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

extension DimensionalModel {
    /// The parts that are solids as they stand, or the one named: no
    /// sketches, no cut faces of a section, no sheets through a heat study.
    /// What a file of triangles is written from.
    public func solidParts(named wanted: String? = nil) -> [DimensionalPart] {
        parts.filter { part in
            !part.isSketch && !part.isSectionCap && !part.isThermalSlice && !part.isStudyGlyph && !part.isPlaceholder
                && part.localMesh.triangleCount > 0
                && (wanted == nil || part.object.label == wanted || part.object.name == wanted)
        }
    }
}

extension DocumentContents {
    /// What each of the canvas's parts is called as a body, by part
    /// number: the body its feature is in, or an instance's own label,
    /// where the part is drawn by one. A file that keeps bodies apart
    /// names them so; the part's own label is its last feature's.
    public func bodyNames(of evaluation: Evaluation) -> [Int: String] {
        var names = [Int: String]()
        for (part, id) in evaluation.featureIDs {
            guard let feature = feature(id) else { continue }
            names[part] = feature.showsAgain ? feature.label : body(containing: id)?.label ?? feature.label
        }
        return names
    }
}

/// The model as a 3MF file: what a slicer and most 3D printing software
/// read in place of STL, and better at it. Where an STL is a heap of loose
/// triangles with no unit, a 3MF says it is in millimeters, keeps each body
/// apart under its name, shares a corner between the triangles that meet
/// at it, so that a slicer finds the solid closed, and gives each body its
/// color.
///
/// A 3MF is a zip of XML (the 3MF Consortium's core specification): a
/// `3D/3dmodel.model` holding the meshes, and the two small files that say
/// what it is. Each solid is an object of its own, its mesh written once. A
/// solid shown in one place is an item of the build; one an assembly shows
/// again, as its instances do, is also an object for each place it is
/// shown, made of one component, the mesh and the transform that puts it
/// there, and those are the build's items: a part used eight times is
/// written once. (Two items of one object would say as much, and some
/// readers, FreeCAD's among them, put both where the last one is.)
///
/// The triangles are the canvas's, as STL's are: as fine as the canvas
/// draws, and no finer.
public enum ThreeMF {
    /// What 3MF namespaces its model in.
    public static let namespace = "http://schemas.microsoft.com/3dmanufacturing/core/2015/02"
    /// Where the model is in the zip.
    public static let modelPath = "3D/3dmodel.model"

    /// One mesh written once, and every place it is shown.
    struct Object {
        var name: String
        var color: SIMD3<Float>
        var material: String
        var positions: [SIMD3<Float>]
        var triangles: [SIMD3<UInt32>]
        var placements: [simd_float4x4]
    }

    /// The 3MF of `parts`, the model's solids (`DimensionalModel.solidParts`);
    /// `title` is what the file says it is of, and `names` what each part
    /// is called, by its number, where that is not its label
    /// (`DocumentContents.bodyNames`).
    public static func data(of parts: [DimensionalPart], title: String, names: [Int: String] = [:]) -> Data {
        let model = model(objects(of: parts, names: names), title: title)
        return ZipArchive.deflated([
            ("[Content_Types].xml", Data(contentTypes.utf8)),
            ("_rels/.rels", Data(relationships.utf8)),
            (modelPath, Data(model.utf8)),
        ])
    }

    /// The solids, each mesh once: the copies of a solid an assembly
    /// shows again are the same mesh put elsewhere (`DimensionalPart.placement`),
    /// and are one object with a placement for each.
    static func objects(of parts: [DimensionalPart], names: [Int: String] = [:]) -> [Object] {
        var objects = [Object]()
        var byShape = [String: Int]()
        for part in parts {
            let mesh = part.localMesh
            guard mesh.triangleCount > 0 else { continue }
            let color = part.object.color ?? part.object.material?.color ?? mesh.vertices.first?.color ?? SIMD3(repeating: 0.8)
            let placement = part.placement ?? matrix_identity_float4x4
            // The same mesh, as a copy of it shares its revision and its size.
            let shape = part.revision == 0 ? nil
                : "\(part.revision) \(mesh.vertices.count) \(mesh.indices.count) \(color)"
            if let shape, let index = byShape[shape] {
                objects[index].placements.append(placement)
                continue
            }
            let (positions, triangles) = welded(mesh)
            guard !triangles.isEmpty else { continue }
            objects.append(Object(
                name: names[part.id] ?? part.object.label, color: color,
                material: part.object.material?.title ?? names[part.id] ?? part.object.label,
                positions: positions, triangles: triangles, placements: [placement]
            ))
            if let shape { byShape[shape] = objects.count - 1 }
        }
        return objects
    }

    /// A mesh's corners, each once, and its triangles by them: the canvas
    /// draws a corner once for each face it is on, with that face's normal,
    /// and a slicer takes a corner that is not shared for a hole. Triangles
    /// that come to nothing once their corners are one are left out.
    static func welded(_ mesh: DimensionalMesh) -> ([SIMD3<Float>], [SIMD3<UInt32>]) {
        var positions = [SIMD3<Float>]()
        var index = [SIMD3<UInt32>: UInt32]()
        var corner = [UInt32](repeating: 0, count: mesh.vertices.count)
        for (number, vertex) in mesh.vertices.enumerated() {
            // Alike to the bit: +0 and -0 are one place.
            let p = vertex.position + SIMD3(repeating: 0)
            let key = SIMD3(p.x.bitPattern, p.y.bitPattern, p.z.bitPattern)
            if let found = index[key] {
                corner[number] = found
            } else {
                let made = UInt32(positions.count)
                index[key] = made
                positions.append(p)
                corner[number] = made
            }
        }
        var triangles = [SIMD3<UInt32>]()
        triangles.reserveCapacity(mesh.triangleCount)
        for t in 0..<mesh.triangleCount {
            let a = corner[Int(mesh.indices[t * 3])], b = corner[Int(mesh.indices[t * 3 + 1])]
            let c = corner[Int(mesh.indices[t * 3 + 2])]
            if a != b, b != c, a != c { triangles.append(SIMD3(a, b, c)) }
        }
        return (positions, triangles)
    }

    static func model(_ objects: [Object], title: String) -> String {
        var text = """
        <?xml version="1.0" encoding="UTF-8"?>
        <model unit="millimeter" xml:lang="en-US" xmlns="\(namespace)">
         <metadata name="Title">\(title.xmlEscaped)</metadata>
         <metadata name="Application">Dimensional</metadata>
         <resources>
          <basematerials id="1">

        """
        // A color of each object's, in its order, as the object's index in it.
        for object in objects {
            text += "   <base name=\"\(object.material.xmlEscaped)\" displaycolor=\"\(hex(object.color))\"/>\n"
        }
        text += "  </basematerials>\n"
        for (index, object) in objects.enumerated() {
            text += "  <object id=\"\(index + 2)\" type=\"model\" name=\"\(object.name.xmlEscaped)\" pid=\"1\" pindex=\"\(index)\">\n"
            text += "   <mesh>\n    <vertices>\n"
            text.reserveCapacity(text.utf8.count + object.positions.count * 48 + object.triangles.count * 40)
            for p in object.positions {
                text += "     <vertex x=\"\(number(p.x))\" y=\"\(number(p.y))\" z=\"\(number(p.z))\"/>\n"
            }
            text += "    </vertices>\n    <triangles>\n"
            for t in object.triangles {
                text += "     <triangle v1=\"\(t.x)\" v2=\"\(t.y)\" v3=\"\(t.z)\"/>\n"
            }
            text += "    </triangles>\n   </mesh>\n  </object>\n"
        }
        // Each place a solid shown more than once is shown: an object of
        // one component.
        var items = [String]()
        var next = objects.count + 2
        for (index, object) in objects.enumerated() {
            func placed(_ placement: simd_float4x4) -> String {
                placement == matrix_identity_float4x4 ? "" : " transform=\"\(transform(placement))\""
            }
            guard object.placements.count > 1 else {
                items.append("  <item objectid=\"\(index + 2)\"\(placed(object.placements[0]))/>\n")
                continue
            }
            for placement in object.placements {
                text += "  <object id=\"\(next)\" type=\"model\" name=\"\(object.name.xmlEscaped)\">\n"
                text += "   <components>\n    <component objectid=\"\(index + 2)\"\(placed(placement))/>\n   </components>\n  </object>\n"
                items.append("  <item objectid=\"\(next)\"/>\n")
                next += 1
            }
        }
        text += " </resources>\n <build>\n" + items.joined() + " </build>\n</model>\n"
        return text
    }

    /// A placement as 3MF writes one: the images of X, Y and Z, then where
    /// the origin goes, each across, as a row vector is multiplied.
    static func transform(_ m: simd_float4x4) -> String {
        [m.columns.0, m.columns.1, m.columns.2, m.columns.3]
            .flatMap { [$0.x, $0.y, $0.z] }
            .map(number)
            .joined(separator: " ")
    }

    /// A number as XML has it: no more figures than a float has, and no
    /// "-0".
    static func number(_ value: Float) -> String {
        let value = value == 0 || !value.isFinite ? 0 : value
        if value == value.rounded(), abs(value) < 1e7 { return String(Int(value)) }
        return "\(value)"
    }

    static func hex(_ color: SIMD3<Float>) -> String {
        let byte = { (c: Float) in Int((min(max(c, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(color.x), byte(color.y), byte(color.z))
    }

    static let contentTypes = """
    <?xml version="1.0" encoding="UTF-8"?>
    <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
     <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
     <Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/>
    </Types>

    """

    static let relationships = """
    <?xml version="1.0" encoding="UTF-8"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
     <Relationship Target="/\(modelPath)" Id="rel0" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/>
    </Relationships>

    """
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

// The model as built, as a glTF binary: each solid's triangles, its edges as lines, and its material; and, in the
// scene's extras, each sketch's curves and dimensions, for a page to draw flat.
import DimensionalCore
import Foundation
import simd
func picture(of contents: DocumentContents, _ evaluation: Evaluation) throws -> Data {
var bin = Data()
var views = [[String: Any]](), accessors = [[String: Any]](), meshes = [[String: Any]](), nodes = [[String: Any]]()
var materials = [[String: Any]](), materialOf = [String: Int](), meshOf = [String: Int]()
func view<T>(_ values: [T], target: Int, stride: Int? = nil) -> Int {
    while bin.count % 4 != 0 { bin.append(0) }
    var v: [String: Any] = ["buffer": 0, "byteOffset": bin.count, "target": target]
    values.withUnsafeBytes { bin.append(contentsOf: $0); v["byteLength"] = $0.count }
    if let stride { v["byteStride"] = stride }
    views.append(v)
    return views.count - 1
}
func positions(_ p: [SIMD3<Float>]) -> Int {
    var low = p[0], high = p[0]
    for q in p { low = simd_min(low, q); high = simd_max(high, q) }
    accessors.append(["bufferView": view(p.flatMap { [$0.x, $0.y, $0.z] }, target: 34962), "componentType": 5126, "count": p.count,
                      "type": "VEC3", "min": [low.x, low.y, low.z], "max": [high.x, high.y, high.z]])
    return accessors.count - 1
}
func indices(_ i: [UInt32], below count: Int) -> Int {
    let small = count < 65536
    let v = small ? view(i.map(UInt16.init), target: 34963) : view(i, target: 34963)
    accessors.append(["bufferView": v, "componentType": small ? 5123 : 5125, "count": i.count, "type": "SCALAR"])
    return accessors.count - 1
}
nodeParts = []
var triangles = 0, shownTriangles = 0, segments = 0
let names = contents.bodyNames(of: evaluation)
for part in evaluation.model.parts where !part.isSketch && !part.isSectionCap && !part.isThermalSlice && !part.isStudyGlyph && !part.isPlaceholder {
    let mesh = part.localMesh
    guard mesh.triangleCount > 0 else { continue }
    shownTriangles += mesh.triangleCount
    let color = part.object.color ?? mesh.vertices.first?.color ?? SIMD3(0.72, 0.76, 0.82)
    let made = part.object.material
    let look = "\(color) \(part.object.shownOpacity) \(made?.isMetal ?? false) \(made?.roughness ?? 0.5)"
    let material = materialOf[look] ?? {
        // glTF's factors are linear light.
        let c = color.x.isNaN ? SIMD3<Float>(repeating: 0.7) : color
        var m: [String: Any] = ["pbrMetallicRoughness": [
            "baseColorFactor": [pow(c.x, 2.2), pow(c.y, 2.2), pow(c.z, 2.2), part.object.shownOpacity],
            "metallicFactor": (made?.isMetal ?? false) ? 1 : 0, "roughnessFactor": made?.roughness ?? 0.5]]
        if part.object.isSeenThrough { m["alphaMode"] = "BLEND" }
        if let title = made?.title { m["name"] = title }
        materials.append(m); materialOf[look] = materials.count - 1
        return materials.count - 1
    }()
    // The same solid shown again is the same mesh.
    var hash = Hasher(); hash.combine(look); hash.combine(mesh.indices); for v in mesh.vertices { hash.combine(v.position) }
    let key = "\(hash.finalize())"
    let number = meshOf[key] ?? {
        triangles += mesh.triangleCount; segments += mesh.edgeCount
        // Surface vertices come first; the edges' own follow, and are welded here.
        let used = Int(mesh.indices.max() ?? 0) + 1
        let surface = mesh.vertices[..<used]
        let normals = surface.flatMap { v -> [Int8] in
            let n = simd_length(v.normal) > 0 ? simd_normalize(v.normal) * 127 : .zero
            return [Int8(n.x.rounded()), Int8(n.y.rounded()), Int8(n.z.rounded()), 0]
        }
        let p = positions(surface.map(\.position))
        accessors.append(["bufferView": view(normals, target: 34962, stride: 4), "componentType": 5120, "normalized": true, "count": used, "type": "VEC3"])
        let n = accessors.count - 1
        var primitives: [[String: Any]] = [["attributes": ["POSITION": p, "NORMAL": n], "indices": indices(mesh.indices, below: used), "material": material]]
        if !mesh.edgeIndices.isEmpty {
            var at = [SIMD3<Float>: UInt32](), points = [SIMD3<Float>](), lines = [UInt32]()
            for i in mesh.edgeIndices {
                let q = mesh.vertices[Int(i)].position
                if at[q] == nil { at[q] = UInt32(points.count); points.append(q) }
                lines.append(at[q]!)
            }
            primitives.append(["attributes": ["POSITION": positions(points)], "indices": indices(lines, below: points.count), "mode": 1])
        }
        meshes.append(["name": part.object.name, "primitives": primitives]); meshOf[key] = meshes.count - 1
        return meshes.count - 1
    }()
    var node: [String: Any] = ["name": names[part.id] ?? part.object.label, "mesh": number]
    if let m = part.placement { node["matrix"] = (0..<4).flatMap { c in (0..<4).map { m[c][$0] } } }
    nodes.append(node); nodeParts.append(part.id)
}

func r(_ x: Double) -> Double { (x * 1e5).rounded() / 1e5 }
func xy(_ p: SIMD2<Double>) -> [Double] { [r(p.x), r(p.y)] }
var sketches = [[String: Any]]()
for feature in contents.features {
    guard case let .sketch(said) = feature.kind else { continue }
    let sketch = evaluation.states[feature.id]?.sketch ?? said
    let solved = try? sketch.solved()
    let geometry = solved?.geometry ?? sketch.geometry
    let doubled = Feature.Sketch.doubledCopies(in: geometry)
    var curves = [[String: Any]]()
    for piece in geometry where !doubled.contains(piece.id) {
        var c: [String: Any] = ["k": piece.kind.rawValue]
        if piece.isConstruction { c["c"] = 1 }
        if piece.projection != nil { c["p"] = 1 }
        switch piece.kind {
        case .line: c["a"] = xy(piece.start); c["b"] = xy(piece.end)
        case .circle: c["o"] = xy(piece.center); c["r"] = r(piece.radius)
        case .arc: c["o"] = xy(piece.center); c["r"] = r(piece.radius); c["from"] = r(piece.startAngle); c["sweep"] = r(piece.sweep)
        case .point: c["a"] = xy(piece.start)
        case .other: continue
        default: c["pts"] = piece.polyline().flatMap(xy)
        }
        curves.append(c)
    }
    // A dimension stands off by so many points of the screen, so where its lines are goes with the
    // zoom, and nearly in proportion: laid out at two zooms, a viewer has it at any.
    var low = SIMD2(repeating: Double.infinity), high = -low
    for piece in geometry { for p in piece.polyline() { low = simd_min(low, p); high = simd_max(high, p) } }
    let u = max(simd_reduce_max(high - low), 1e-6) / 600
    var dimensions = [[String: Any]]()
    for constraint in sketch.constraints where constraint.isDimensional {
        guard let a = SketchDimensionLayout(constraint, in: geometry, unitsPerPoint: u, unit: contents.lengthUnit),
              let b = SketchDimensionLayout(constraint, in: geometry, unitsPerPoint: u * 1.01, unit: contents.lengthUnit),
              a.lines.count == b.lines.count, a.arrows.count == b.arrows.count else { continue }
        func line(_ p: SIMD2<Double>, _ q: SIMD2<Double>) -> [Double] { let k = (q - p) / (u * 0.01); return xy(p - k * u) + xy(k) }
        dimensions.append(["text": constraint.isDriving ? a.text : "(\(a.text))", "driving": constraint.isDriving,
            "at": line(a.label, b.label), "reads": xy(a.reading),
            "lines": zip(a.lines, b.lines).map { line($0.0, $1.0) + line($0.1, $1.1) },
            "arrows": zip(a.arrows, b.arrows).map { line($0.tip, $1.tip) + xy($0.direction) }])
    }
    sketches.append(["name": [contents.body(containing: feature.id)?.label, feature.label].compactMap { $0 }.joined(separator: "/"), "curves": curves, "dimensions": dimensions,
                     "constrained": solved.map { !$0.state.hasConflicts && $0.state.degreesOfFreedom == 0 } ?? false])
}

let count = nodes.count
// glTF is in meters with Y up; the document is in millimeters with Z up.
nodes.append(["name": "document", "children": Array(0..<count),
              "rotation": [-0.70710678, 0, 0, 0.70710678], "scale": [0.001, 0.001, 0.001]])
while bin.count % 4 != 0 { bin.append(0) }
var gltf: [String: Any] = [
    "asset": ["version": "2.0", "generator": "Dimensional"], "scene": 0,
    "scenes": [["nodes": [count], "extras": ["sketches": sketches]]], "nodes": nodes,
    "extensionsUsed": ["KHR_mesh_quantization"], "extensionsRequired": ["KHR_mesh_quantization"]]
if !meshes.isEmpty {
    gltf["meshes"] = meshes; gltf["materials"] = materials; gltf["accessors"] = accessors
    gltf["bufferViews"] = views; gltf["buffers"] = [["byteLength": bin.count]]
}
var json = try JSONSerialization.data(withJSONObject: gltf, options: [.sortedKeys, .withoutEscapingSlashes])
while json.count % 4 != 0 { json.append(0x20) }
func word(_ x: Int) -> Data { withUnsafeBytes(of: UInt32(x).littleEndian) { Data($0) } }
var glb = Data("glTF".utf8) + word(2) + word(12 + 8 + json.count + (bin.isEmpty ? 0 : 8 + bin.count)) + word(json.count) + Data("JSON".utf8) + json
if !bin.isEmpty { glb += word(bin.count) + Data("BIN\0".utf8) + bin }
return glb
}

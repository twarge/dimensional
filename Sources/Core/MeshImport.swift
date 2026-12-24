// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A file of triangles brought into the history as a solid: STL (binary or
// text), OBJ and 3MF. The file is kept in the package byte for byte, as a
// STEP file is, and named by a statement:
//
//     Scan = importMesh("Imports/Scan.stl")
//     Bracket = importMesh("Imports/Bracket.obj", unit = in)
//
// The kernel holds it as a solid of flat faces (`dm_mesh_solid`,
// Kernel/src/polyhedron.rs), sewn where the triangles share corners: a
// solid like any other, which later features cut, join, pattern and mate
// to and a section or a drawing cuts through. The triangles that lie in one
// plane and touch are one face, so a box from a CAD program's STL has six
// faces and not twelve, and a flat face can be sketched on, mated to and
// measured; a curved surface stays the triangles it was, each a face.
//
// A mesh that does not close a volume — an edge that only one triangle
// has, or that more than two share — is no solid, and is refused with what
// is wrong with it rather than built into something that fails later.

extension Feature {
    /// A solid read from a file of triangles, which the document carries.
    public struct MeshImport: Codable, Hashable, Sendable {
        /// The file, byte for byte.
        public var data: Data
        public var format: MeshFileFormat
        /// The file's unit, where the statement says (`unit = in`): nil for
        /// a 3MF's own, and for an STL or an OBJ, which say none,
        /// millimeters. Read from a statement that says none, an STL or an
        /// OBJ is in the document's unit.
        public var unit: LengthUnit?

        /// Millimeters in one of the file's units, where it is not the file's own.
        public var millimeters: Double? {
            unit?.millimeters ?? (format == .threeMF ? nil : 1)
        }

        public init(data: Data, format: MeshFileFormat, unit: LengthUnit? = nil) {
            self.data = data
            self.format = format
            self.unit = unit
        }
    }
}

/// The kinds of file of triangles imported.
public enum MeshFileFormat: String, Codable, CaseIterable, Hashable, Sendable {
    case stl, obj, threeMF = "3mf"

    /// What a file of it ends in.
    public var fileExtension: String { rawValue }
    public var title: String {
        switch self {
        case .stl: "STL"
        case .obj: "OBJ"
        case .threeMF: "3MF"
        }
    }

    /// As Cadmium says it, a word: `threemf` for a 3MF, whose ending no
    /// word can start with, as `export(threemf)` has it.
    public var word: String { self == .threeMF ? "threemf" : rawValue }

    public init?(word: String) {
        guard let found = Self.allCases.first(where: { $0.word == word }) else { return nil }
        self = found
    }

    /// The format a file's name says, whatever its case.
    public init?(fileExtension: String) {
        self.init(rawValue: fileExtension.lowercased())
    }
}

/// Triangles as a file has them: corners in its unit, and three corners a
/// triangle, by their place among them.
public struct MeshTriangles: Sendable {
    public var positions: [SIMD3<Double>] = []
    public var triangles: [SIMD3<UInt32>] = []
    /// Millimeters in one of the file's units, where the file says (a 3MF).
    public var unit: Double?

    /// The most triangles a file may have, read before anything else is
    /// asked of them. How many make a solid in reasonable time depends on
    /// how many lie flat together (`MeshFaces.mostCorners`).
    public static let mostTriangles = 200_000
    /// The largest file read: well past the size of the most triangles as
    /// text.
    public static let largestFile = 128 << 20

    public struct Refusal: LocalizedError, Equatable {
        public var message: String
        public init(_ message: String) { self.message = message }
        public var errorDescription: String? { message }
    }

    /// The triangles of `data`, a file of `format`.
    public static func read(_ data: Data, as format: MeshFileFormat) throws -> MeshTriangles {
        guard data.count <= largestFile else {
            throw Refusal("The \(format.title) file is \(data.count >> 20) MB: Dimensional imports one of up to \(largestFile >> 20) MB.")
        }
        var mesh = switch format {
        case .stl: try stl(data)
        case .obj: try obj(data)
        case .threeMF: try threeMF(data)
        }
        guard !mesh.triangles.isEmpty else { throw Refusal("The \(format.title) file has no triangles.") }
        guard mesh.triangles.count <= mostTriangles else {
            throw Refusal(
                "The \(format.title) file has \(mesh.triangles.count.formatted()) triangles: Dimensional imports a mesh of up to \(mostTriangles.formatted()). Reduce it in a mesh editor first."
            )
        }
        guard mesh.positions.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else {
            throw Refusal("The \(format.title) file has a corner that is not a number.")
        }
        mesh.welded()
        return mesh
    }

    // MARK: STL

    /// Binary STL, whose size is what its count of triangles says, or else
    /// STL's text.
    static func stl(_ data: Data) throws -> MeshTriangles {
        if data.count >= 84 {
            let count = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 80, as: UInt32.self).littleEndian }
            if Int(count) <= mostTriangles * 4, 84 + Int(count) * 50 == data.count {
                return binarySTL(data, count: Int(count))
            }
        }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
              text.drop(while: \.isWhitespace).lowercased().hasPrefix("solid") else {
            throw Refusal("This is not an STL file: it is neither binary STL of the size it says nor STL's text.")
        }
        var mesh = MeshTriangles()
        var corners = [SIMD3<Double>]()
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: \.isWhitespace)
            guard words.first?.lowercased() == "vertex" else { continue }
            guard words.count >= 4, let x = Double(words[1]), let y = Double(words[2]), let z = Double(words[3]) else {
                throw Refusal("The STL text has a vertex that is not three numbers: \(line.prefix(60))")
            }
            corners.append(SIMD3(x, y, z))
            if corners.count == 3 {
                let first = UInt32(mesh.positions.count)
                mesh.positions += corners
                mesh.triangles.append(SIMD3(first, first + 1, first + 2))
                corners.removeAll(keepingCapacity: true)
                if mesh.triangles.count > mostTriangles { return mesh }
            }
        }
        return mesh
    }

    static func binarySTL(_ data: Data, count: Int) -> MeshTriangles {
        var mesh = MeshTriangles()
        mesh.positions.reserveCapacity(count * 3)
        mesh.triangles.reserveCapacity(count)
        data.withUnsafeBytes { bytes in
            for t in 0..<count {
                let record = 84 + t * 50
                for c in 0..<3 {
                    let at = record + 12 + c * 12
                    let p = SIMD3(
                        Double(Float(bitPattern: bytes.loadUnaligned(fromByteOffset: at, as: UInt32.self).littleEndian)),
                        Double(Float(bitPattern: bytes.loadUnaligned(fromByteOffset: at + 4, as: UInt32.self).littleEndian)),
                        Double(Float(bitPattern: bytes.loadUnaligned(fromByteOffset: at + 8, as: UInt32.self).littleEndian))
                    )
                    mesh.positions.append(p)
                }
                let first = UInt32(t * 3)
                mesh.triangles.append(SIMD3(first, first + 1, first + 2))
            }
        }
        return mesh
    }

    // MARK: OBJ

    /// Wavefront OBJ's corners (`v`) and faces (`f`), a face of more than
    /// three corners as a fan of triangles. Normals, texture and groups are
    /// passed over: only the shape is taken.
    static func obj(_ data: Data) throws -> MeshTriangles {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw Refusal("The OBJ file is not text.")
        }
        var mesh = MeshTriangles()
        for (number, line) in text.split(whereSeparator: \.isNewline).enumerated() {
            let words = line.split(whereSeparator: \.isWhitespace)
            guard let first = words.first else { continue }
            if first == "v" {
                guard words.count >= 4, let x = Double(words[1]), let y = Double(words[2]), let z = Double(words[3]) else {
                    throw Refusal("Line \(number + 1) of the OBJ file is a corner that is not three numbers.")
                }
                mesh.positions.append(SIMD3(x, y, z))
            } else if first == "f" {
                // `7`, `7/2`, `7/2/5` or `7//5`; negative counts back from
                // the last corner so far.
                var corners = [UInt32]()
                for word in words.dropFirst() {
                    guard let index = Int(word.prefix { $0 != "/" }), index != 0 else {
                        throw Refusal("Line \(number + 1) of the OBJ file is a face with a corner that is not a number.")
                    }
                    let resolved = index > 0 ? index - 1 : mesh.positions.count + index
                    guard (0..<mesh.positions.count).contains(resolved) else {
                        throw Refusal("Line \(number + 1) of the OBJ file is a face with a corner there is not.")
                    }
                    corners.append(UInt32(resolved))
                }
                guard corners.count >= 3 else {
                    throw Refusal("Line \(number + 1) of the OBJ file is a face of fewer than three corners.")
                }
                for i in 1..<(corners.count - 1) {
                    mesh.triangles.append(SIMD3(corners[0], corners[i], corners[i + 1]))
                }
                if mesh.triangles.count > mostTriangles { return mesh }
            }
        }
        return mesh
    }

    // MARK: 3MF

    /// The meshes a 3MF's build places, each where it places it, and the
    /// unit it says. Colors and materials are passed over: only the shape
    /// is taken.
    static func threeMF(_ data: Data) throws -> MeshTriangles {
        let archive: ZipArchive
        do { archive = try ZipArchive(data: data) } catch { throw Refusal("This is not a 3MF file: \(error.localizedDescription)") }
        // The model the package's relationships point at, or where it
        // usually is.
        var path = ThreeMF.modelPath
        if let rels = try archive.contents(ofEntryNamed: "_rels/.rels"),
           let target = ThreeMFRelationships.model(in: rels) {
            path = target.hasPrefix("/") ? String(target.dropFirst()) : target
        }
        guard let xml = try archive.contents(ofEntryNamed: path) else {
            throw Refusal("The 3MF file has no model at \(path).")
        }
        let reader = ThreeMFModelReader()
        let parser = XMLParser(data: xml)
        parser.delegate = reader
        guard parser.parse() else {
            throw Refusal("The 3MF file's model is not XML that can be read: \(parser.parserError?.localizedDescription ?? "")")
        }
        if let problem = reader.problem { throw Refusal(problem) }
        var mesh = MeshTriangles()
        mesh.unit = reader.unit ?? 1
        /// An object's triangles where `placement` puts it, and its
        /// components', each where its own transform puts it after that.
        func add(_ id: String, _ placement: simd_double4x4, depth: Int) throws {
            guard depth < 16, let object = reader.objects[id] else {
                throw Refusal("The 3MF file's build names an object \(id) it does not have.")
            }
            let first = UInt32(mesh.positions.count)
            for p in object.positions {
                let placed = placement * SIMD4(p, 1)
                mesh.positions.append(SIMD3(placed.x, placed.y, placed.z))
            }
            for t in object.triangles {
                guard t.max() < object.positions.count else {
                    throw Refusal("The 3MF file's object \(id) has a triangle with a corner it does not have.")
                }
                mesh.triangles.append(SIMD3(UInt32(t.x), UInt32(t.y), UInt32(t.z)) &+ SIMD3(repeating: first))
            }
            guard mesh.triangles.count <= mostTriangles else { return }
            for component in object.components {
                try add(component.object, placement * component.transform, depth: depth + 1)
            }
        }
        for item in reader.items { try add(item.object, item.transform, depth: 0) }
        return mesh
    }

    // MARK: Corners shared

    /// Corners at one place made one, and triangles that come to nothing
    /// left out. A file of triangles writes a corner again for each
    /// triangle it is on, the same to the bit.
    mutating func welded() {
        var index = [SIMD3<UInt64>: UInt32]()
        var kept = [SIMD3<Double>]()
        let corner = positions.map { p -> UInt32 in
            let p = p + SIMD3(repeating: 0)  // +0 and -0 are one place
            let key = SIMD3(p.x.bitPattern, p.y.bitPattern, p.z.bitPattern)
            if let found = index[key] { return found }
            let made = UInt32(kept.count)
            index[key] = made
            kept.append(p)
            return made
        }
        positions = kept
        triangles = triangles.compactMap { t in
            let w = SIMD3(corner[Int(t.x)], corner[Int(t.y)], corner[Int(t.z)])
            guard w.x != w.y, w.y != w.z, w.x != w.z else { return nil }
            let a = positions[Int(w.x)], b = positions[Int(w.y)], c = positions[Int(w.z)]
            return simd_length_squared(simd_cross(b - a, c - a)) > 0 ? w : nil
        }
    }
}

/// Where a 3MF's relationships say its model is.
enum ThreeMFRelationships {
    static func model(in data: Data) -> String? {
        final class Reader: NSObject, XMLParserDelegate {
            var target: String?
            func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
                if name == "Relationship", target == nil, attributes["Type"]?.hasSuffix("/3dmodel") == true {
                    target = attributes["Target"]
                }
            }
        }
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        _ = parser.parse()
        return reader.target
    }
}

/// A 3MF model's objects, their meshes and components, the build's items,
/// and its unit.
final class ThreeMFModelReader: NSObject, XMLParserDelegate {
    struct Object {
        var positions = [SIMD3<Double>]()
        var triangles = [SIMD3<Int>]()
        var components = [(object: String, transform: simd_double4x4)]()
    }
    var objects = [String: Object]()
    var items = [(object: String, transform: simd_double4x4)]()
    var unit: Double?
    var problem: String?
    private var current: String?
    private var triangleCount = 0

    static let units: [String: Double] = [
        "micron": 0.001, "millimeter": 1, "centimeter": 10, "inch": 25.4, "foot": 304.8, "meter": 1000,
    ]

    /// A 3MF transform, twelve numbers a row vector is multiplied by, as
    /// a matrix a column vector is.
    static func transform(_ text: String?) -> simd_double4x4? {
        guard let text else { return matrix_identity_double4x4 }
        let m = text.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
        guard m.count == 12 else { return nil }
        return simd_double4x4(columns: (
            SIMD4(m[0], m[1], m[2], 0), SIMD4(m[3], m[4], m[5], 0), SIMD4(m[6], m[7], m[8], 0), SIMD4(m[9], m[10], m[11], 1)
        ))
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        // Prefixed names (an extension's) are not the core's.
        switch name {
        case "model":
            if let given = attributes["unit"] {
                guard let unit = Self.units[given] else {
                    problem = "The 3MF file's unit, \(given), is not one 3MF has."
                    parser.abortParsing()
                    return
                }
                self.unit = unit
            } else {
                unit = 1
            }
        case "object":
            current = attributes["id"]
            if let current { objects[current] = Object() }
        case "vertex":
            guard let current else { return }
            guard let x = attributes["x"].flatMap(Double.init), let y = attributes["y"].flatMap(Double.init),
                  let z = attributes["z"].flatMap(Double.init) else {
                problem = "The 3MF file has a vertex that is not three numbers."
                parser.abortParsing()
                return
            }
            objects[current]?.positions.append(SIMD3(x, y, z))
        case "triangle":
            guard let current else { return }
            guard let a = attributes["v1"].flatMap(Int.init), let b = attributes["v2"].flatMap(Int.init),
                  let c = attributes["v3"].flatMap(Int.init), a >= 0, b >= 0, c >= 0 else {
                problem = "The 3MF file has a triangle whose corners are not numbers."
                parser.abortParsing()
                return
            }
            objects[current]?.triangles.append(SIMD3(a, b, c))
            triangleCount += 1
            if triangleCount > MeshTriangles.mostTriangles {
                problem = "The 3MF file has more than \(MeshTriangles.mostTriangles.formatted()) triangles: Dimensional imports a mesh of up to that many. Reduce it in a mesh editor first."
                parser.abortParsing()
            }
        case "component":
            guard let current, let object = attributes["objectid"] else { return }
            guard let transform = Self.transform(attributes["transform"]) else {
                problem = "The 3MF file has a component whose transform is not twelve numbers."
                parser.abortParsing()
                return
            }
            objects[current]?.components.append((object, transform))
        case "item":
            guard let object = attributes["objectid"] else { return }
            guard let transform = Self.transform(attributes["transform"]) else {
                problem = "The 3MF file has an item whose transform is not twelve numbers."
                parser.abortParsing()
                return
            }
            items.append((object, transform))
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "object" { current = nil }
    }
}

// MARK: Flat faces

/// The faces of the solid a mesh makes: triangles that lie in one plane
/// and touch, taken together as one face with its outline and its holes,
/// and each other triangle a face of its own. What the kernel is handed
/// (`Kernel.meshSolid`).
public struct MeshFaces: Sendable {
    /// Corners in millimeters.
    public var points: [SIMD3<Double>]
    /// Each face, the loops round it by corner: its outline first, then
    /// its holes.
    public var faces: [[[UInt32]]]

    /// How far off its plane a corner of a face of several triangles may
    /// be: well inside what the kernel takes for flat (springrep's
    /// `tol::LINEAR`, 1e-7 mm), so that it never refuses a face this makes.
    static let flatness = 2e-8

    /// The faces of `mesh`, scaled by `scale` to millimeters, or why it is
    /// no solid.
    public init(_ mesh: MeshTriangles, scale: Double) throws {
        points = mesh.positions.map { $0 * scale }
        let triangles = mesh.triangles
        // Each edge's triangles, by its corners lower first.
        var edges = [SIMD2<UInt32>: [Int]]()
        edges.reserveCapacity(triangles.count * 3 / 2)
        func edge(_ a: UInt32, _ b: UInt32) -> SIMD2<UInt32> { a < b ? SIMD2(a, b) : SIMD2(b, a) }
        for (number, t) in triangles.enumerated() {
            for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] { edges[edge(a, b), default: []].append(number) }
        }
        let open = edges.values.filter { $0.count == 1 }.count
        let crowded = edges.values.filter { $0.count > 2 }.count
        guard open == 0 else {
            throw MeshTriangles.Refusal(
                "The mesh is not closed: \(open.formatted()) of its edges \(open == 1 ? "is" : "are") on one triangle only, so it bounds no solid. Close its holes in a mesh editor first."
            )
        }
        guard crowded == 0 else {
            throw MeshTriangles.Refusal(
                "The mesh is not one solid surface: \(crowded.formatted()) of its edges \(crowded == 1 ? "is" : "are") shared by more than two triangles."
            )
        }

        // Triangles that touch along an edge and lie in one plane, gathered
        // from each that is not yet in a face, in the file's order.
        var face = [Int](repeating: -1, count: triangles.count)
        var groups = [[Int]]()
        let points = points
        for seed in triangles.indices where face[seed] < 0 {
            let t = triangles[seed]
            let a = points[Int(t.x)]
            let normal = simd_normalize(simd_cross(points[Int(t.y)] - a, points[Int(t.z)] - a))
            let group = groups.count
            face[seed] = group
            var members = [seed]
            var next = 0
            while next < members.count {
                let m = triangles[members[next]]
                next += 1
                for (p, q) in [(m.x, m.y), (m.y, m.z), (m.z, m.x)] {
                    for other in edges[edge(p, q)] ?? [] where face[other] < 0 {
                        let o = triangles[other]
                        let flat = [o.x, o.y, o.z].allSatisfy { abs(simd_dot(points[Int($0)] - a, normal)) <= Self.flatness }
                        // The same way round, not folded back on itself.
                        let n = simd_cross(points[Int(o.y)] - points[Int(o.x)], points[Int(o.z)] - points[Int(o.x)])
                        guard flat, simd_dot(n, normal) > 0 else { continue }
                        face[other] = group
                        members.append(other)
                    }
                }
            }
            groups.append(members)
        }

        var faces = [[[UInt32]]]()
        faces.reserveCapacity(groups.count)
        for members in groups {
            if members.count == 1 {
                let t = triangles[members[0]]
                faces.append([[t.x, t.y, t.z]])
                continue
            }
            if let loops = Self.loops(of: members, triangles: triangles, points: points) {
                faces.append(loops)
            } else {
                // Not a plain face with holes (two of its loops meet at a
                // corner): its triangles, each a face.
                faces += members.map { let t = triangles[$0]; return [[t.x, t.y, t.z]] }
            }
        }
        self.faces = faces

        // The kernel sews each shell, the faces that share corners, by
        // matching every corner of its faces with every other: past
        // `mostCorners` in one shell that takes minutes.
        var root = Array(0..<points.count)
        func find(_ i: Int) -> Int {
            var i = i
            while root[i] != i {
                root[i] = root[root[i]]
                i = root[i]
            }
            return i
        }
        for t in triangles {
            for corner in [t.y, t.z] {
                let (a, b) = (find(Int(t.x)), find(Int(corner)))
                if a != b { root[b] = a }
            }
        }
        var corners = [Int: Int]()
        for face in faces {
            corners[find(Int(face[0][0])), default: 0] += face.reduce(0) { $0 + $1.count }
        }
        let most = corners.values.max() ?? 0
        guard most <= Self.mostCorners else {
            throw MeshTriangles.Refusal(
                "The mesh is too fine to make a solid of in reasonable time: \(corners.count == 1 ? "its triangles make" : "one shell of its triangles makes") faces with \(most.formatted()) corners between them, and Dimensional sews up to \(Self.mostCorners.formatted()), about \((Self.mostCorners / 3).formatted()) triangles on curved surfaces. Reduce it in a mesh editor first."
            )
        }
    }

    /// The most corners the faces of one shell may have between them. A
    /// shell's sewing takes time that grows as the square of its corners:
    /// this many take some ten seconds.
    public static let mostCorners = 30_000

    /// The loops round triangles that lie in one plane, the outline first,
    /// each the way round its triangles run; nil where they are not a
    /// face with holes that can be said by loops alone.
    static func loops(of members: [Int], triangles: [SIMD3<UInt32>], points: [SIMD3<Double>]) -> [[UInt32]]? {
        // The edges of the group's triangles that no other of its triangles
        // has the other way round: its boundary, each from where it starts.
        var inside = Set<SIMD2<UInt32>>()
        for m in members {
            let t = triangles[m]
            for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] { inside.insert(SIMD2(a, b)) }
        }
        var after = [UInt32: UInt32]()
        for directed in inside where !inside.contains(SIMD2(directed.y, directed.x)) {
            // A corner two loops of the boundary pass through.
            guard after[directed.x] == nil else { return nil }
            after[directed.x] = directed.y
        }
        var loops = [[UInt32]]()
        var left = after
        while let start = left.keys.min() {
            var loop = [start]
            var at = start
            var closed = false
            while let next = left.removeValue(forKey: at) {
                if next == start {
                    closed = true
                    break
                }
                loop.append(next)
                at = next
            }
            guard closed, loop.count >= 3 else { return nil }
            loops.append(loop)
        }
        guard !loops.isEmpty else { return nil }
        // The outline is the loop that encloses the most.
        let t = triangles[members[0]]
        let normal = simd_cross(points[Int(t.y)] - points[Int(t.x)], points[Int(t.z)] - points[Int(t.x)])
        func area(_ loop: [UInt32]) -> Double {
            var sum = SIMD3<Double>()
            let origin = points[Int(loop[0])]
            for i in 1..<(loop.count - 1) {
                sum += simd_cross(points[Int(loop[i])] - origin, points[Int(loop[i + 1])] - origin)
            }
            return simd_dot(sum, normal)
        }
        let areas = loops.map(area)
        guard let outline = areas.indices.max(by: { areas[$0] < areas[$1] }), areas[outline] > 0 else { return nil }
        // The others are holes, and run the other way.
        guard areas.indices.allSatisfy({ $0 == outline || areas[$0] < 0 }) else { return nil }
        var ordered = [loops[outline]]
        ordered += loops.indices.filter { $0 != outline }.map { loops[$0] }
        return ordered
    }
}

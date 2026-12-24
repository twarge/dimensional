// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CryptoKit
import Foundation
import simd

/// The meshes a document last built, kept in a folder of the system's
/// caches so that it has something to show the moment it opens, until its
/// first build is in.
///
///     ~/Library/Caches/Dimensional/Meshes/
///         5be1…09.meshes          one document's, named for its files
///
/// It is a picture and nothing more: not a solid of the document, not one
/// of an import's stand-ins (a stored shape standing for a feature that
/// could not be built again). Nothing is picked, measured, cut, projected
/// or exported from it, and it goes as soon as the first build is in. See
/// docs/design/canvas.md.
///
/// **Outside the document.** It is nothing of what the document is, and it
/// changes with every save, so it is no file of the package: the package
/// is what was written and no more, whether it is kept in git, synced or
/// sent. It is kept beside the studies' answers (`StudyCache`).
///
/// **Optional.** A document is whole without it: the history alone says
/// what the model is, and a document with no meshes kept, or with a file
/// this cannot read, opens as it always did. The folder is the system's to
/// empty; it is kept under `limit` bytes, the meshes longest unused going
/// first, and those not used for `age` go whatever it holds.
///
/// **Named for the files.** A file's name is `key(of:)` of the files it was
/// built from: a SHA-256 of every file of the document but what is hidden.
/// It begins with the key too, and is not read for any other. An edit saved
/// by a Dimensional that kept no meshes, `model.cadmium` changed in an
/// editor, a `git pull`: any of these and the files come to another key,
/// with nothing kept for it. A save keeps the meshes for its files and
/// drops those of the files it replaced, so a document has one file here.
///
/// **Small.** A part of more than `coarseFrom` triangles is kept with about
/// an eighth as many (`DimensionalMesh.coarsened(toward:)`), and the whole
/// is compressed. Faces' numbers are not kept, nor edges', since nothing
/// is picked from it.
///
/// The file, all numbers little-endian:
///
///     "DMSH"                  4 bytes
///     version                 UInt32, 1
///     key                     32 bytes, key(of:)
///     body's length           UInt64, before compression
///     body                    LZFSE
///
/// and the body:
///
///     parts                   UInt32
///     for each part:
///       flags                 UInt8: 1 a sketch, 2 a color, 4 an opacity, 8 a material
///       color                3 × Float32
///       opacity               Float32
///       material              UInt8 length, then its name in UTF-8 (`PartMaterial`)
///       vertices, indices, edge indices   3 × UInt32
///       positions             3 × Float32 a vertex
///       normals               3 × Int8 a vertex, from -127 to 127
///       colors               3 × UInt8 a vertex
///       indices               UInt32 each
///       edge indices          UInt32 each
///
/// A version this does not know is not read. A later Dimensional that
/// needs more than this writes another version.
public struct MeshCache: Sendable {
    public static let fileExtension = "meshes"
    public static let version: UInt32 = 1
    /// The most the folder holds, in bytes.
    public static let limit = 256 << 20
    /// Meshes not used for this long go: thirty days.
    public static let age: TimeInterval = 30 * 24 * 3600
    private static let magic = Data("DMSH".utf8)
    /// A part with more triangles is kept coarser.
    public static let coarseFrom = 2_000

    /// One part as it was drawn: its mesh, in the document's coordinates,
    /// and what it was drawn in.
    public struct Part: Sendable {
        public var mesh: DimensionalMesh
        public var color: SIMD3<Float>?
        public var opacity: Float?
        public var material: PartMaterial?
        public var isSketch: Bool

        public init(
            mesh: DimensionalMesh, color: SIMD3<Float>? = nil, opacity: Float? = nil, material: PartMaterial? = nil,
            isSketch: Bool = false
        ) {
            self.mesh = mesh
            self.color = color
            self.opacity = opacity
            self.material = material
            self.isSketch = isSketch
        }
    }

    /// The files the meshes were built from: `key(of:)`.
    public var key: Data
    public var parts: [Part]

    public init(key: Data, parts: [Part]) {
        self.key = key
        self.parts = parts
    }

    // MARK: The key

    /// What a package's files come to, as far as the meshes go: a SHA-256
    /// of every file that is the document (`DocumentPackage.document`),
    /// which what is hidden is not, by path, in order of path.
    public static func key(of files: [String: Data]) -> Data {
        var hash = SHA256()
        for (path, data) in DocumentPackage.document(files).sorted(by: { $0.key < $1.key }) {
            hash.update(data: Data(path.utf8))
            hash.update(data: Data([0]))
            withUnsafeBytes(of: UInt64(data.count).littleEndian) { hash.update(bufferPointer: $0) }
            hash.update(data: data)
        }
        return Data(hash.finalize())
    }

    // MARK: Made from a model

    /// The parts of a built model worth keeping: what the document is, not
    /// a section's cut faces nor a thermal study's slices, coarsened where
    /// they are big, a part on each core.
    public static func keeping(_ model: DimensionalModel) async -> [Part] {
        let wanted = model.parts.filter { !$0.isSectionCap && !$0.isThermalSlice && !$0.mesh.indices.isEmpty }
        return await withTaskGroup(of: (Int, Part).self) { group in
            for (index, part) in wanted.enumerated() {
                group.addTask {
                    var mesh = part.mesh
                    if mesh.triangleCount > coarseFrom,
                       let coarse = mesh.coarsened(toward: max(mesh.triangleCount / 8, 500)) {
                        mesh = coarse
                    }
                    return (index, Part(
                        mesh: mesh, color: part.object.color, opacity: part.object.opacity,
                        material: part.object.material, isSketch: part.isSketch
                    ))
                }
            }
            var made = [(Int, Part)]()
            for await one in group { made.append(one) }
            return made.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    /// The meshes as a model the canvas can draw: each part numbered from
    /// -2 down, which no object of a document is (and -1 is the canvas's
    /// own for a model of one merged mesh), so that nothing that knows a
    /// part by its number takes one of these for a part of the document.
    public func model(fileName: String) -> DimensionalModel {
        var bounds = DimensionalBounds()
        var parts = [DimensionalPart]()
        for (index, kept) in self.parts.enumerated() {
            for vertex in kept.mesh.vertices { bounds.expand(to: vertex.position) }
            let object = DimensionalObject(
                name: "Kept \(index + 1)", label: "Kept \(index + 1)", color: kept.color, material: kept.material,
                opacity: kept.opacity
            )
            var part = DimensionalPart(id: -2 - index, object: object, mesh: kept.mesh)
            part.isSketch = kept.isSketch
            parts.append(part)
        }
        return DimensionalModel(
            fileName: fileName, mesh: DimensionalMesh(vertices: [], indices: []), bounds: bounds,
            objects: parts.map(\.object), parts: parts
        )
    }

    // MARK: Writing

    /// The file's bytes, or nil if they could not be compressed.
    public func encoded() -> Data? {
        var body = Data()
        body.append(UInt32(parts.count))
        for part in parts {
            let mesh = part.mesh
            var flags: UInt8 = 0
            if part.isSketch { flags |= 1 }
            if part.color != nil { flags |= 2 }
            if part.opacity != nil { flags |= 4 }
            let material = Data((part.material?.rawValue ?? "").utf8.prefix(255))
            if part.material != nil { flags |= 8 }
            body.append(flags)
            let color = part.color ?? .zero
            body.append(color.x)
            body.append(color.y)
            body.append(color.z)
            body.append(part.opacity ?? 1)
            body.append(UInt8(material.count))
            body.append(material)
            body.append(UInt32(mesh.vertices.count))
            body.append(UInt32(mesh.indices.count))
            body.append(UInt32(mesh.edgeIndices.count))
            var positions = [Float]()
            positions.reserveCapacity(mesh.vertices.count * 3)
            var normals = [UInt8]()
            normals.reserveCapacity(mesh.vertices.count * 3)
            var colors = [UInt8]()
            colors.reserveCapacity(mesh.vertices.count * 3)
            for vertex in mesh.vertices {
                for axis in 0..<3 {
                    positions.append(vertex.position[axis])
                    let n = vertex.normal[axis], c = vertex.color[axis]
                    normals.append(UInt8(bitPattern: Int8((min(max(n.isFinite ? n : 0, -1), 1) * 127).rounded())))
                    colors.append(UInt8((min(max(c.isFinite ? c : 0, 0), 1) * 255).rounded()))
                }
            }
            body.appendLittleEndian(positions)
            body.append(contentsOf: normals)
            body.append(contentsOf: colors)
            body.appendLittleEndian(mesh.indices)
            body.appendLittleEndian(mesh.edgeIndices)
        }
        guard let packed = try? (body as NSData).compressed(using: .lzfse) as Data else { return nil }
        var file = Self.magic
        file.append(Self.version)
        file.append(key.prefix(32))
        file.append(UInt64(body.count))
        file.append(packed)
        return file
    }

    // MARK: In the system's caches

    /// The folder the app keeps them in: one of the system's caches, which
    /// it empties when it wants the room.
    public static var folder: URL {
        URL.cachesDirectory.appending(path: "Dimensional/Meshes", directoryHint: .isDirectory)
    }

    /// The file the meshes of files coming to `key` are kept in.
    public static func file(for key: Data, in folder: URL) -> URL {
        folder.appending(path: key.map { String(format: "%02x", $0) }.joined() + "." + fileExtension)
    }

    /// The meshes kept for a package's `files`, if there are any of those
    /// same files, in `folder`. Reading them is using them, as far as what
    /// goes first is concerned.
    public static func kept(for files: [String: Data], in folder: URL?) -> MeshCache? {
        guard let folder else { return nil }
        let key = key(of: files), url = file(for: key, in: folder)
        guard let data = try? Data(contentsOf: url), let kept = decoded(data, for: key) else { return nil }
        used(url)
        return kept
    }

    /// Brings the meshes kept in `folder` in line with the `files` of a
    /// package just saved: those of `model` are kept for them, if it is
    /// given and there are none for them already, and those of the files it
    /// had before, `previous`, go.
    ///
    /// - Returns: What it did: "kept", "written" or "none".
    @discardableResult
    public static func update(
        files: [String: Data], previous: [String: Data]?, model: DimensionalModel?, in folder: URL
    ) async throws -> String {
        let wanted = key(of: files)
        let url = file(for: wanted, in: folder)
        let manager = FileManager.default
        if let before = previous.map(key(of:)), before != wanted {
            try? manager.removeItem(at: file(for: before, in: folder))
        }
        if let data = try? Data(contentsOf: url), key(ofFile: data) == wanted {
            used(url)
            return "kept"
        }
        guard let model, let data = await MeshCache(key: wanted, parts: keeping(model)).encoded() else { return "none" }
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        prune(folder, keeping: wanted)
        return "written"
    }

    /// Marks a file of meshes as used now.
    private static func used(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path(percentEncoded: false))
    }

    /// Brings `folder` under `limit` — to three quarters of it, so that it
    /// is not done at every save — by removing the meshes longest unused,
    /// and those unused for `age` whatever it holds. Those for `key`, just
    /// written, stay.
    public static func prune(_ folder: URL, keeping key: Data? = nil, limit: Int = limit, now: Date = Date()) {
        let manager = FileManager.default
        let asked: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        guard let urls = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(asked)) else { return }
        let kept = key.map { file(for: $0, in: folder).lastPathComponent }
        var files = [(url: URL, size: Int, used: Date)]()
        for url in urls where url.pathExtension == fileExtension {
            guard let values = try? url.resourceValues(forKeys: asked), let size = values.fileSize else { continue }
            files.append((url, size, values.contentModificationDate ?? .distantPast))
        }
        files.sort { $0.used < $1.used }
        var total = files.reduce(0) { $0 + $1.size }
        let over = total > limit
        for file in files where file.url.lastPathComponent != kept {
            let old = now.timeIntervalSince(file.used) > age
            guard old || (over && total > limit / 4 * 3) else { continue }
            if (try? manager.removeItem(at: file.url)) != nil { total -= file.size }
        }
    }

    // MARK: Reading

    /// The key a file of meshes was made for, read without the rest: nil
    /// for what is not such a file, or one of a version this does not know.
    public static func key(ofFile data: Data) -> Data? {
        var reader = Reader(data)
        guard reader.bytes(4) == magic, reader.number(UInt32.self) == version, let key = reader.bytes(32) else {
            return nil
        }
        return key
    }

    /// The meshes a file holds, if it holds them for `key`: nil for a file
    /// that is not one, of a version this does not know, made for other
    /// files, or damaged.
    public static func decoded(_ data: Data, for key: Data) -> MeshCache? {
        var reader = Reader(data)
        guard reader.bytes(4) == magic, reader.number(UInt32.self) == version,
              let kept = reader.bytes(32), kept == key,
              let length = reader.number(UInt64.self), length < 1 << 34,
              let unpacked = try? (reader.rest as NSData).decompressed(using: .lzfse) as Data,
              unpacked.count == Int(length)
        else { return nil }
        var body = Reader(unpacked)
        guard let count = body.number(UInt32.self) else { return nil }
        var parts = [Part]()
        for _ in 0..<count {
            guard let flags = body.number(UInt8.self),
                  let r = body.number(Float.self), let g = body.number(Float.self), let b = body.number(Float.self),
                  let opacity = body.number(Float.self),
                  let materialLength = body.number(UInt8.self), let materialName = body.bytes(Int(materialLength)),
                  let vertexCount = body.number(UInt32.self).map(Int.init),
                  let indexCount = body.number(UInt32.self).map(Int.init),
                  let edgeCount = body.number(UInt32.self).map(Int.init),
                  let positions = body.numbers(Float.self, count: vertexCount * 3),
                  let normals = body.bytes(vertexCount * 3),
                  let colors = body.bytes(vertexCount * 3),
                  let indices = body.numbers(UInt32.self, count: indexCount),
                  let edges = body.numbers(UInt32.self, count: edgeCount),
                  indices.allSatisfy({ Int($0) < vertexCount }), edges.allSatisfy({ Int($0) < vertexCount }),
                  indexCount % 3 == 0, edgeCount % 2 == 0
            else { return nil }
            let normal = [UInt8](normals), color = [UInt8](colors)
            var vertices = [DimensionalVertex]()
            vertices.reserveCapacity(vertexCount)
            for i in 0..<vertexCount {
                func snorm(_ byte: UInt8) -> Float { Float(Int8(bitPattern: byte)) / 127 }
                let n = SIMD3(snorm(normal[i * 3]), snorm(normal[i * 3 + 1]), snorm(normal[i * 3 + 2]))
                vertices.append(DimensionalVertex(
                    position: SIMD3(positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2]),
                    normal: simd_length_squared(n) > 0 ? simd_normalize(n) : n,
                    color: SIMD3(Float(color[i * 3]), Float(color[i * 3 + 1]), Float(color[i * 3 + 2])) / 255
                ))
            }
            parts.append(Part(
                mesh: DimensionalMesh(vertices: vertices, indices: indices, edgeIndices: edges),
                color: flags & 2 != 0 ? SIMD3(r, g, b) : nil,
                opacity: flags & 4 != 0 ? opacity : nil,
                // A material a later Dimensional knows and this does not, or
                // one of the document's own, which is not read here, is drawn
                // as none until the document is built: in its color, which
                // the mesh has, and with a plain finish.
                material: flags & 8 != 0 ? String(data: materialName, encoding: .utf8).flatMap(PartMaterial.init(rawValue:)) : nil,
                isSketch: flags & 1 != 0
            ))
        }
        return MeshCache(key: key, parts: parts)
    }

    /// Reads numbers off the front of some bytes, and says nil rather than
    /// read past their end.
    private struct Reader {
        private let data: Data
        private var at: Int

        init(_ data: Data) {
            self.data = data
            at = data.startIndex
        }

        var rest: Data { data[at...] }

        mutating func bytes(_ count: Int) -> Data? {
            guard count >= 0, data.endIndex - at >= count else { return nil }
            defer { at += count }
            return data[at..<at + count]
        }

        mutating func number<T: FixedWidthInteger>(_: T.Type) -> T? {
            numbers(T.self, count: 1)?.first
        }

        mutating func number(_: Float.Type) -> Float? {
            number(UInt32.self).map(Float.init(bitPattern:))
        }

        mutating func numbers<T: FixedWidthInteger>(_: T.Type, count: Int) -> [T]? {
            guard count >= 0, count <= Int.max / MemoryLayout<T>.size,
                  let raw = bytes(count * MemoryLayout<T>.size) else { return nil }
            return raw.withUnsafeBytes { buffer in
                (0..<count).map { T(littleEndian: buffer.loadUnaligned(fromByteOffset: $0 * MemoryLayout<T>.size, as: T.self)) }
            }
        }

        mutating func numbers(_: Float.Type, count: Int) -> [Float]? {
            numbers(UInt32.self, count: count)?.map(Float.init(bitPattern:))
        }
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func append(_ value: Float) {
        append(value.bitPattern)
    }

    mutating func appendLittleEndian(_ values: [UInt32]) {
        // Every Mac and iPad Dimensional runs on is little-endian already.
        values.map(\.littleEndian).withUnsafeBytes { append(contentsOf: $0) }
    }

    mutating func appendLittleEndian(_ values: [Float]) {
        appendLittleEndian(values.map(\.bitPattern))
    }
}

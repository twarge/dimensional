// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import Testing
import simd
@testable import DimensionalCore

/// The meshes kept of a document's last build (MeshCache.swift).
struct MeshCacheTests {
    private let script = """
        block = box(length = 10, width = 20, height = 30, position = [5, 10, 15], color = [1, 0, 0])
        ball = sphere(radius = 10, position = [40, 0, 0], material = "aluminum")
        """

    private func built() async throws -> (files: [String: Data], model: DimensionalModel) {
        let contents = try DocumentContents(script: script)
        let model = await Evaluator().evaluate(contents).model
        try #require(model.parts.count == 2)
        return (DocumentPackage(contents).files, model)
    }

    /// A folder of its own for a test's meshes, to be removed after.
    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Meshes-" + UUID().uuidString, isDirectory: true)
    }

    @Test func meshesComeBackAsTheyWereWritten() async throws {
        let (files, model) = try await built()
        let key = MeshCache.key(of: files)
        let parts = await MeshCache.keeping(model)
        let data = try #require(MeshCache(key: key, parts: parts).encoded())
        let back = try #require(MeshCache.decoded(data, for: key))
        #expect(back.parts.count == 2)
        for (a, b) in zip(parts, back.parts) {
            #expect(a.mesh.indices == b.mesh.indices)
            #expect(a.mesh.edgeIndices == b.mesh.edgeIndices)
            #expect(a.mesh.vertices.count == b.mesh.vertices.count)
            #expect(zip(a.mesh.vertices, b.mesh.vertices).allSatisfy { isClose($0.position, $1.position, tolerance: 0) })
            // Normals are kept in a byte an axis.
            #expect(zip(a.mesh.vertices, b.mesh.vertices).allSatisfy { isClose($0.normal, $1.normal, tolerance: 0.02) })
            #expect(a.color == b.color)
            #expect(a.opacity == b.opacity)
            #expect(a.material == b.material)
            #expect(a.isSketch == b.isSketch)
        }
        #expect(back.parts[0].color == SIMD3(1, 0, 0))
        #expect(back.parts[1].material == .aluminum)
    }

    @Test func aBigPartIsKeptCoarserAndAllIsCompressed() async throws {
        let (_, model) = try await built()
        let ball = try #require(model.parts.first { $0.mesh.triangleCount > MeshCache.coarseFrom })
        let parts = await MeshCache.keeping(model)
        #expect(parts[1].mesh.triangleCount < ball.mesh.triangleCount / 4)
        let raw = parts.reduce(0) { $0 + $1.mesh.vertices.count * 18 + $1.mesh.indices.count * 4 }
        let data = try #require(MeshCache(key: MeshCache.key(of: [:]), parts: parts).encoded())
        #expect(data.count < raw)
    }

    @Test func theModelDrawnFromItIsNoPartOfTheDocument() async throws {
        let (files, model) = try await built()
        let cache = MeshCache(key: MeshCache.key(of: files), parts: await MeshCache.keeping(model))
        let drawn = cache.model(fileName: "Bracket")
        // Numbered where no object of a document is.
        #expect(drawn.parts.map(\.id) == [-2, -3])
        #expect(!drawn.bounds.isEmpty)
        #expect(simd_length(drawn.bounds.center - model.bounds.center) < 1)
    }

    @Test func aChangedFileMakesThemStale() async throws {
        let (files, model) = try await built()
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(try await MeshCache.update(files: files, previous: nil, model: model, in: folder) == "written")
        #expect(MeshCache.kept(for: files, in: folder) != nil)

        // What is hidden and the Finder's pictures are no part of the key.
        var aside = files
        aside[".git/HEAD"] = Data("ref".utf8)
        aside["QuickLook/Thumbnail.png"] = Data([1, 2, 3])
        #expect(MeshCache.kept(for: aside, in: folder) != nil)

        // model.cadmium edited elsewhere.
        var edited = files
        edited[DocumentPackage.modelFile]?.append(Data("\n".utf8))
        #expect(MeshCache.kept(for: edited, in: folder) == nil)
        // A file added, or one taken away.
        var added = files
        added["Imports/Screw.step"] = Data("ISO-10303-21;".utf8)
        #expect(MeshCache.kept(for: added, in: folder) == nil)
        var removed = files
        removed[DocumentPackage.modelFile] = nil
        #expect(MeshCache.kept(for: removed, in: folder) == nil)
    }

    @Test func whatCannotBeReadIsIgnored() async throws {
        let (files, model) = try await built()
        let key = MeshCache.key(of: files)
        let data = try #require(MeshCache(key: key, parts: await MeshCache.keeping(model)).encoded())
        #expect(MeshCache.decoded(Data(), for: key) == nil)
        #expect(MeshCache.decoded(Data("DMSH".utf8), for: key) == nil)
        // Cut short anywhere.
        for length in [8, 40, 48, data.count / 2, data.count - 1] {
            #expect(MeshCache.decoded(data.prefix(length), for: key) == nil)
        }
        // A version this does not know.
        var later = data
        later[4] = 2
        #expect(MeshCache.decoded(later, for: key) == nil)
        #expect(MeshCache.key(ofFile: later) == nil)
        // Damaged in the middle.
        var damaged = data
        damaged[data.count / 2] ^= 0xFF
        damaged[data.count / 2 + 1] ^= 0xFF
        #expect(MeshCache.decoded(damaged, for: key) == nil || MeshCache.decoded(damaged, for: key)?.parts.count == 2)
    }

    @Test func aSaveKeepsWritesAndDropsThem() async throws {
        let (files, model) = try await built()
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = MeshCache.file(for: MeshCache.key(of: files), in: folder)

        #expect(try await MeshCache.update(files: files, previous: nil, model: model, in: folder) == "written")
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(MeshCache.kept(for: files, in: folder)?.parts.count == 2)

        // Saved again with nothing changed, it is not written again.
        #expect(try await MeshCache.update(files: files, previous: files, model: model, in: folder) == "kept")
        #expect(try await MeshCache.update(files: files, previous: files, model: nil, in: folder) == "kept")

        // Saved with an edit and no model to keep, those of the files before go.
        var edited = files
        edited[DocumentPackage.modelFile]?.append(Data("// note\n".utf8))
        #expect(try await MeshCache.update(files: edited, previous: files, model: nil, in: folder) == "none")
        #expect(!FileManager.default.fileExists(atPath: url.path))
        // With one, the edit's are kept in their place: one file a document.
        #expect(try await MeshCache.update(files: edited, previous: edited, model: model, in: folder) == "written")
        var again = edited
        again[DocumentPackage.modelFile]?.append(Data("// another\n".utf8))
        #expect(try await MeshCache.update(files: again, previous: edited, model: model, in: folder) == "written")
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(left == [MeshCache.file(for: MeshCache.key(of: again), in: folder).lastPathComponent])
    }

    @Test func theFolderIsKeptSmall() throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let now = Date()
        // Four files of 1 kB, used a day apart, and one older than `age`.
        var urls = [URL]()
        for day in 0..<4 {
            let url = MeshCache.file(for: Data(repeating: UInt8(day), count: 32), in: folder)
            try Data(count: 1000).write(to: url)
            try FileManager.default.setAttributes(
                [.modificationDate: now.addingTimeInterval(-Double(day) * 24 * 3600)], ofItemAtPath: url.path)
            urls.append(url)
        }
        let old = MeshCache.file(for: Data(repeating: 9, count: 32), in: folder)
        try Data(count: 10).write(to: old)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-MeshCache.age - 60)], ofItemAtPath: old.path)
        let other = folder.appendingPathComponent("notes.txt")
        try Data(count: 10).write(to: other)

        // Under the limit, only what is too old goes.
        MeshCache.prune(folder, limit: 10_000, now: now)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        // Over it, the longest unused go, down to three quarters, but not the one just kept.
        let kept = Data(repeating: 3, count: 32)
        MeshCache.prune(folder, keeping: kept, limit: 3000, now: now)
        #expect(urls.map { FileManager.default.fileExists(atPath: $0.path) } == [true, false, false, true])
        // What is not meshes is left alone.
        #expect(FileManager.default.fileExists(atPath: other.path))
    }
}

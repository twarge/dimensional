// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CryptoKit
import Foundation
import os

/// What the kernel found for a study, kept in a folder of the system's
/// caches so that the same study of the same parts is solved once: a
/// document that opens with a study's results up shows them as soon as its
/// parts are built, and a change taken back shows what it showed before.
///
///     ~/Library/Caches/Dimensional/Studies/
///         3f9a…c2.study           one answer, named for what was asked
///
/// **Outside the document.** A study's answer is every node of its grid,
/// megabytes of it, and nothing of what the document is: the history says
/// what is studied, and the answer follows from it. So it is no file of
/// the package, nor are the meshes of the last build, kept beside it here
/// (`MeshCache`), and a document is the same size whether its study has
/// been solved or not.
///
/// **Named for the question.** A file's name is `key(...)` of what the
/// kernel was asked: the kind of study, the kernel that answers, the `Ask`
/// as text (the grid, the materials, the fixtures and loads at every point
/// they act on), and each solid — what the kernel measures of it and its
/// faces as triangles, to the fineness the study's cells call for, which is
/// worked out once for a solid and that fineness and kept with the solid
/// (`studyPrint`), since a solid never changes: a load changed asks for
/// the solids' part again and does not tessellate them again. Nothing
/// of the document is in it: not its name, not where it is, not the ids of
/// its features, which are made anew each time it is read. Two documents
/// that ask the same thing share the answer; a part moved, a load changed,
/// a finer grid, a newer kernel, and the name is another.
///
/// **Only the kernel's answer.** What is kept is what `dm_structural_study`
/// or `dm_thermal_study` gave back: its report, each cell's part and each
/// node's or cell's numbers. What a study makes of that — each part's
/// worst, the notes, the colors — is worked out again from the document
/// as it now is, so a part renamed is named rightly beside an answer found
/// before it was.
///
/// **To be thrown away.** The folder is the system's to empty, and nothing
/// is lost when it does: the study is solved again. It is kept under
/// `limit` bytes, the answers longest unused going first, and one not used
/// for `age` goes whatever the folder holds. A file that cannot be read,
/// was made for another question or is of a version this does not know is
/// not used.
///
/// The file, all numbers little-endian:
///
///     "DSTU"                  4 bytes
///     version                 UInt32, 1
///     key                     32 bytes
///     body's length           UInt64, before compression
///     body                    LZFSE
///
/// and the body:
///
///     report's length         UInt32
///     report                  the kernel's `Report`, as it gave it
///     parts                   UInt64, then a UInt16 each: every cell's part
///     numbers                 UInt64, then a Float32 each
public final class StudyCache: Sendable {
    public enum Kind: String, Sendable {
        case heat, stress
        /// A study of how the parts move, whose answer is as long as it is.
        case dynamics
    }

    /// What the kernel gave back for a study.
    public struct Answer: Sendable {
        public var report: Data
        /// Each cell's part, from 1; 0 for none.
        public var bodies: [UInt16]
        /// A stress study's nodes, nine numbers each; a heat study's cells.
        public var values: [Float]

        public init(report: Data, bodies: [UInt16], values: [Float]) {
            self.report = report
            self.bodies = bodies
            self.values = values
        }
    }

    /// How often an answer was found, and how often one had to be solved;
    /// and what it took, in seconds, to make the keys and to solve.
    public struct Tally: Sendable, Equatable {
        public var found = 0
        public var solved = 0
        public var written = 0
        public var keying: TimeInterval = 0
        public var solving: TimeInterval = 0
    }

    public static let version: UInt32 = 1
    public static let fileExtension = "study"
    private static let magic = Data("DSTU".utf8)
    /// An answer not used for this long goes: thirty days.
    public static let age: TimeInterval = 30 * 24 * 3600

    public let directory: URL
    /// The most the folder holds, in bytes.
    public let limit: Int
    private let counted = OSAllocatedUnfairLock(initialState: Tally())
    /// Answers are written one after another, off the build that found them.
    private let writing = DispatchQueue(label: "com.twarge.dimensional.studies", qos: .utility)

    public init(directory: URL, limit: Int = 1 << 30) {
        self.directory = directory
        self.limit = limit
    }

    public var tally: Tally { counted.withLock { $0 } }

    /// The folder the app keeps them in: one of the system's caches, which
    /// it empties when it wants the room.
    public static var folder: URL {
        URL.cachesDirectory.appending(path: "Dimensional/Studies", directoryHint: .isDirectory)
    }

    // MARK: The key

    /// What a study asks of the kernel, as 32 bytes: see above. `fine` is
    /// how closely the solids' faces are followed, in mm; `meshes` those
    /// already made that closely, by a solid's place in `solids`.
    public static func key(
        _ kind: Kind, json: String, cells: Int, values: Int?, solids: [KernelSolid], infos: [SolidInfo], fine: Double,
        meshes: [Int: DimensionalMesh] = [:]
    ) throws -> Data {
        var hash = SHA256()
        func add(_ text: String) {
            let bytes = Data(text.utf8)
            add(UInt64(bytes.count))
            hash.update(data: bytes)
        }
        func add(_ number: UInt64) {
            withUnsafeBytes(of: number.littleEndian) { hash.update(bufferPointer: $0) }
        }
        func add(_ number: Double) { add(number.bitPattern) }
        func add(_ vector: SIMD3<Double>) {
            add(vector.x)
            add(vector.y)
            add(vector.z)
        }
        add("DSTU")
        add(UInt64(version))
        add(kind.rawValue)
        add(Kernel.version)
        add(UInt64(cells))
        add(UInt64(values ?? 0))
        add(json)
        add(fine)
        add(UInt64(solids.count))
        for (index, solid) in solids.enumerated() {
            if index < infos.count {
                let info = infos[index]
                add(info.volume)
                add(info.area)
                add(info.min)
                add(info.max)
                add(info.center)
                add(UInt64(info.solids))
                add(UInt64(info.faces))
            }
            hash.update(data: try studyPrint(of: solid, fine: fine, mesh: meshes[index]))
        }
        return Data(hash.finalize())
    }

    /// A solid's faces as triangles to the fineness `fine`, as 32 bytes:
    /// from `mesh` where it is made already, and kept with the solid, which
    /// never changes, for the next study of it.
    static func studyPrint(of solid: KernelSolid, fine: Double, mesh: DimensionalMesh?) throws -> Data {
        if let kept = solid.studyPrints.withLock({ $0[fine.bitPattern] }) { return kept }
        let mesh = try mesh ?? Kernel.mesh(solid, linear: fine).mesh
        var hash = SHA256()
        func add(_ number: UInt64) {
            withUnsafeBytes(of: number.littleEndian) { hash.update(bufferPointer: $0) }
        }
        add(UInt64(mesh.vertices.count))
        var positions = [UInt32]()
        positions.reserveCapacity(mesh.vertices.count * 3)
        for vertex in mesh.vertices {
            positions.append(vertex.position.x.bitPattern.littleEndian)
            positions.append(vertex.position.y.bitPattern.littleEndian)
            positions.append(vertex.position.z.bitPattern.littleEndian)
        }
        positions.withUnsafeBytes { hash.update(bufferPointer: $0) }
        add(UInt64(mesh.indices.count))
        mesh.indices.map(\.littleEndian).withUnsafeBytes { hash.update(bufferPointer: $0) }
        let print = Data(hash.finalize())
        solid.studyPrints.withLock { $0[fine.bitPattern] = print }
        return print
    }

    /// The file an answer to `key` is kept in.
    public func file(for key: Data) -> URL {
        directory.appending(path: key.map { String(format: "%02x", $0) }.joined() + "." + Self.fileExtension)
    }

    // MARK: Asking

    /// The answer to a study: the one kept for it, or what `solve` finds,
    /// which is then kept. The numbers are as `key` takes them; `cells` and
    /// `values` are how many parts and numbers an answer must hold, any for nil. A key
    /// that cannot be made — a solid that will not tessellate — is solved
    /// and not kept.
    public func answer(
        _ kind: Kind, json: String, cells: Int, values: Int?, solids: [KernelSolid], infos: [SolidInfo], fine: Double,
        meshes: [Int: DimensionalMesh] = [:], solve: () throws -> Answer
    ) throws -> Answer {
        let began = Date()
        guard let key = try? Self.key(
            kind, json: json, cells: cells, values: values, solids: solids, infos: infos, fine: fine, meshes: meshes
        ) else { return try solve() }
        let keying = Date().timeIntervalSince(began)
        if let kept = kept(for: key, cells: cells, values: values) {
            counted.withLock {
                $0.found += 1
                $0.keying += keying
            }
            Trace.log.info("a \(kind.rawValue, privacy: .public) study's answer was found, and not solved again")
            return kept
        }
        let asked = Date()
        let answer = try solve()
        let solving = Date().timeIntervalSince(asked)
        counted.withLock {
            $0.solved += 1
            $0.keying += keying
            $0.solving += solving
        }
        keep(answer, for: key)
        return answer
    }

    /// The answer kept for `key`, if it is whole and of the size asked for.
    /// Reading it is using it, as far as what goes first is concerned.
    public func kept(for key: Data, cells: Int, values: Int?) -> Answer? {
        let url = file(for: key)
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let answer = Self.decoded(data, for: key),
              answer.bodies.count == cells, values.map({ answer.values.count == $0 }) ?? true
        else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path(percentEncoded: false))
        return answer
    }

    /// Keeps `answer` for `key`, later and elsewhere: what asked has its
    /// answer already and does not wait for the file.
    public func keep(_ answer: Answer, for key: Data) {
        writing.async { [self] in
            guard let data = Self.encoded(answer, for: key) else { return }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: file(for: key), options: .atomic)
                counted.withLock { $0.written += 1 }
                prune(keeping: key)
            } catch {
                Trace.log.error("a study's answer was not kept: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Waits for the answers on their way to disk.
    public func settle() {
        writing.sync {}
    }

    /// Brings the folder under `limit` — to three quarters of it, so that
    /// it is not done at every answer — by removing the answers longest
    /// unused, and those unused for `age` whatever it holds. The answer to
    /// `key`, just written, stays.
    public func prune(keeping key: Data? = nil, now: Date = Date()) {
        let manager = FileManager.default
        let asked: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        guard let urls = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(asked)) else { return }
        let kept = key.map { file(for: $0).lastPathComponent }
        var files = [(url: URL, size: Int, used: Date)]()
        for url in urls where url.pathExtension == Self.fileExtension {
            guard let values = try? url.resourceValues(forKeys: asked), let size = values.fileSize else { continue }
            files.append((url, size, values.contentModificationDate ?? .distantPast))
        }
        files.sort { $0.used < $1.used }
        var total = files.reduce(0) { $0 + $1.size }
        let over = total > limit
        for file in files where file.url.lastPathComponent != kept {
            let old = now.timeIntervalSince(file.used) > Self.age
            guard old || (over && total > limit / 4 * 3) else { continue }
            if (try? manager.removeItem(at: file.url)) != nil { total -= file.size }
        }
    }

    // MARK: The file

    /// The file's bytes, or nil if they could not be compressed.
    public static func encoded(_ answer: Answer, for key: Data) -> Data? {
        var body = Data(capacity: answer.report.count + answer.bodies.count * 2 + answer.values.count * 4 + 32)
        body.append(number: UInt32(answer.report.count))
        body.append(answer.report)
        body.append(number: UInt64(answer.bodies.count))
        // Every Mac and iPad Dimensional runs on is little-endian already.
        answer.bodies.withUnsafeBytes { body.append(contentsOf: $0) }
        body.append(number: UInt64(answer.values.count))
        answer.values.withUnsafeBytes { body.append(contentsOf: $0) }
        guard let packed = try? (body as NSData).compressed(using: .lzfse) as Data else { return nil }
        var file = magic
        file.append(number: version)
        file.append(key.prefix(32))
        file.append(number: UInt64(body.count))
        file.append(packed)
        return file
    }

    /// The answer a file holds, if it holds one for `key`: nil for a file
    /// that is not one, of a version this does not know, made for another
    /// question, or damaged.
    public static func decoded(_ data: Data, for key: Data) -> Answer? {
        var at = data.startIndex
        func take(_ count: Int, of data: Data, at: inout Int) -> Data? {
            guard count >= 0, data.endIndex - at >= count else { return nil }
            defer { at += count }
            return data[at..<at + count]
        }
        func number<T: FixedWidthInteger>(_: T.Type, of data: Data, at: inout Int) -> T? {
            take(MemoryLayout<T>.size, of: data, at: &at).map { bytes in
                bytes.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(as: T.self)) }
            }
        }
        guard take(4, of: data, at: &at) == magic, number(UInt32.self, of: data, at: &at) == version,
              let made = take(32, of: data, at: &at), made == key.prefix(32),
              let length = number(UInt64.self, of: data, at: &at), length < 1 << 36,
              let body = try? (data[at...] as NSData).decompressed(using: .lzfse) as Data,
              body.count == Int(length)
        else { return nil }
        var place = body.startIndex
        guard let reportLength = number(UInt32.self, of: body, at: &place),
              let report = take(Int(reportLength), of: body, at: &place),
              let partCount = number(UInt64.self, of: body, at: &place), partCount < 1 << 34,
              let parts = take(Int(partCount) * 2, of: body, at: &place),
              let numberCount = number(UInt64.self, of: body, at: &place), numberCount < 1 << 34,
              let numbers = take(Int(numberCount) * 4, of: body, at: &place),
              place == body.endIndex
        else { return nil }
        var bodies = [UInt16](repeating: 0, count: Int(partCount))
        bodies.withUnsafeMutableBytes { $0.copyBytes(from: parts) }
        var values = [Float](repeating: 0, count: Int(numberCount))
        values.withUnsafeMutableBytes { $0.copyBytes(from: numbers) }
        return Answer(report: Data(report), bodies: bodies, values: values)
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(number: T) {
        Swift.withUnsafeBytes(of: number.littleEndian) { append(contentsOf: $0) }
    }
}

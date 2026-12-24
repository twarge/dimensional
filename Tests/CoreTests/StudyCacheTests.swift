// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing

@testable import DimensionalCore

/// The kernel's answers to studies, kept outside the document
/// (StudyCache.swift).
@Suite struct StudyCacheTests {
    /// A folder of its own for each test, gone when the test is.
    private final class Folder {
        let url = FileManager.default.temporaryDirectory.appending(path: "StudyCacheTests-\(UUID().uuidString)")
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    private static func beam(_ name: String = "Beam", length: Int = 100, force: Int = -100, resolution: Int = 32) -> String {
        """
        \(name) = box(length = \(length), width = 10, height = 10, position = [\(Double(length) / 2), 5, 5], material = "steel")
        Study = stress(resolution = \(resolution)) {
          Wall = fixture(\(name), faces = [\(name).u_min])
          Tip = load(\(name), faces = [\(name).u_max], force = [0, 0, \(force)])
        }
        """
    }

    private static func bits(_ values: [Float]) -> [UInt32] { values.map(\.bitPattern) }

    /// An answer comes back from its file as it went in, the nodes of no
    /// element still not numbers; and a file made for another question, cut
    /// short or changed is no answer.
    @Test func anAnswerIsReadBackAsItWasWritten() throws {
        let answer = StudyCache.Answer(
            report: Data(#"{"converged":true}"#.utf8), bodies: [0, 1, 1, 2, 0],
            values: [0.25, -3, .nan, 1e-12, .infinity, 7]
        )
        let key = Data((0..<32).map { UInt8($0) })
        let file = try #require(StudyCache.encoded(answer, for: key))
        let back = try #require(StudyCache.decoded(file, for: key))
        #expect(back.report == answer.report)
        #expect(back.bodies == answer.bodies)
        #expect(Self.bits(back.values) == Self.bits(answer.values))

        #expect(StudyCache.decoded(file, for: Data(repeating: 9, count: 32)) == nil)
        #expect(StudyCache.decoded(file.dropLast(3), for: key) == nil)
        #expect(StudyCache.decoded(Data("not an answer".utf8), for: key) == nil)
        var later = file
        later[4] = 2
        #expect(StudyCache.decoded(later, for: key) == nil)
    }

    /// The same study of the same parts is solved once: a document read
    /// again, its features with new ids and a new evaluator building it,
    /// has the answer from the folder — and names its parts as they are
    /// named now.
    @Test func theSameStudyOfTheSamePartsIsSolvedOnce() async throws {
        let folder = Folder()
        let cache = StudyCache(directory: folder.url)
        let first = try #require(await Evaluator(studies: cache).evaluate(try DocumentContents(script: Self.beam())).structural)
        #expect(first.problem == nil, "\(first.problem ?? "")")
        #expect(cache.tally.solved == 1 && cache.tally.found == 0, "\(cache.tally)")
        cache.settle()
        #expect(cache.tally.written == 1)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.url.path(percentEncoded: false))
        #expect(files.count == 1 && files[0].hasSuffix(".study"), "\(files)")

        let renamed = try DocumentContents(script: Self.beam("Girder"))
        let again = try #require(await Evaluator(studies: cache).evaluate(renamed).structural)
        #expect(cache.tally.solved == 1 && cache.tally.found == 1, "\(cache.tally)")
        #expect(again.problem == nil)
        #expect(Self.bits(again.nodes) == Self.bits(first.nodes))
        #expect(again.cellBodies == first.cellBodies)
        #expect(again.maxStress == first.maxStress)
        #expect(again.maxDisplacement == first.maxDisplacement)
        #expect(again.iterations == first.iterations && again.converged == first.converged)
        #expect(again.bodies.map(\.label) == ["Girder"])
        #expect(again.bodies.map(\.id) == [renamed.features[0].id])
        #expect(again.study == renamed.features[1].id)
    }

    /// What changes the answer changes the question: a load, a part's
    /// size, the grid. Each is solved, and kept beside the others.
    @Test func aStudyThatAsksSomethingElseIsSolved() async throws {
        let folder = Folder()
        let cache = StudyCache(directory: folder.url)
        var worst = [Double]()
        for script in [Self.beam(), Self.beam(force: -200), Self.beam(length: 90), Self.beam(resolution: 40)] {
            let analysis = try #require(await Evaluator(studies: cache).evaluate(try DocumentContents(script: script)).structural)
            worst.append(try #require(analysis.maxStress))
        }
        #expect(cache.tally.solved == 4 && cache.tally.found == 0, "\(cache.tally)")
        #expect(Set(worst).count == 4, "\(worst)")
        cache.settle()
        // And each is there to be found.
        let analysis = try #require(await Evaluator(studies: cache).evaluate(try DocumentContents(script: Self.beam(force: -200))).structural)
        #expect(cache.tally.found == 1)
        #expect(analysis.maxStress == worst[1])
    }

    /// A heat study's temperatures are kept the same way.
    @Test func aHeatStudyIsSolvedOnce() async throws {
        let folder = Folder()
        let cache = StudyCache(directory: folder.url)
        let text = """
        Ball = sphere(radius = 6, material = "aluminum")
        Study = thermal(medium = "air", ambient = 25, boundary = fixed, margin = 20mm, resolution = 32) {
          Heater = heat(Ball, power = 0.05)
        }
        """
        let first = try #require(await Evaluator(studies: cache).evaluate(try DocumentContents(script: text)).thermal)
        #expect(first.problem == nil, "\(first.problem ?? "")")
        cache.settle()
        let again = try #require(await Evaluator(studies: cache).evaluate(try DocumentContents(script: text)).thermal)
        #expect(cache.tally.found == 1 && cache.tally.solved == 1 && cache.tally.written == 1, "\(cache.tally)")
        #expect(Self.bits(again.temperatures) == Self.bits(first.temperatures))
        #expect(again.cellBodies == first.cellBodies)
    }

    /// An answer of another size than is asked for is not used: a grid of
    /// other cells could not have made it.
    @Test func anAnswerOfAnotherSizeIsNotUsed() throws {
        let folder = Folder()
        let cache = StudyCache(directory: folder.url)
        let key = Data(repeating: 7, count: 32)
        cache.keep(StudyCache.Answer(report: Data("{}".utf8), bodies: [1, 2, 3], values: [1, 2]), for: key)
        cache.settle()
        #expect(cache.kept(for: key, cells: 3, values: 2) != nil)
        #expect(cache.kept(for: key, cells: 4, values: 2) == nil)
        #expect(cache.kept(for: key, cells: 3, values: 9) == nil)
        #expect(cache.kept(for: Data(repeating: 8, count: 32), cells: 3, values: 2) == nil)
    }

    /// The folder is kept under its limit by letting go of the answers
    /// longest unused; one not used for a month goes whatever it holds.
    @Test func theFolderIsKeptUnderItsLimit() throws {
        let folder = Folder()
        // Numbers that do not pack down, so that each file is a known size.
        var seed: UInt64 = 0x9e37_79b9_7f4a_7c15
        func noise(_ count: Int) -> [Float] {
            (0..<count).map { _ in
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Float(bitPattern: UInt32(truncatingIfNeeded: seed >> 24))
            }
        }
        let cache = StudyCache(directory: folder.url, limit: 20_000)
        let keys = (1...6).map { Data(repeating: UInt8($0), count: 32) }
        let manager = FileManager.default
        let now = Date()
        for (index, key) in keys.enumerated() {
            cache.keep(StudyCache.Answer(report: Data(), bodies: [], values: noise(1_000)), for: key)
            cache.settle()
            // Each used a minute after the one before.
            let url = cache.file(for: key)
            if manager.fileExists(atPath: url.path(percentEncoded: false)) {
                try manager.setAttributes(
                    [.modificationDate: now.addingTimeInterval(Double(index - 10) * 60)], ofItemAtPath: url.path(percentEncoded: false)
                )
            }
        }
        func there() -> [Int] {
            keys.indices.filter { manager.fileExists(atPath: cache.file(for: keys[$0]).path(percentEncoded: false)) }
        }
        func total() -> Int {
            there().reduce(0) { sum, index in
                sum + ((try? cache.file(for: keys[index]).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        // Six of about 4 kB each are over 20 kB: the oldest went as the
        // later ones came, and the newest are there.
        #expect(total() <= 20_000, "\(total())")
        #expect(there().contains(5) && !there().contains(0), "\(there())")
        let left = there()

        // Used again, the oldest of what is left is the last to go.
        let oldest = try #require(left.first)
        #expect(cache.kept(for: keys[oldest], cells: 0, values: 1_000) != nil)
        let small = StudyCache(directory: folder.url, limit: 6_000)
        small.prune()
        #expect(there().contains(oldest), "\(there())")
        #expect(total() <= 6_000, "\(total())")

        // And a month on, it goes though the folder is nearly empty.
        small.prune(now: Date().addingTimeInterval(StudyCache.age + 3600))
        #expect(there().isEmpty, "\(there())")
    }
}

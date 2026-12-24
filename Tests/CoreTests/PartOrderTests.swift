// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

private func fixture(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures").appendingPathComponent(name)
    return try Data(contentsOf: url)
}

/// A square of `side` with a corner at `corner`, as the lines of a sketch.
private func square(_ side: Double, at corner: SIMD2<Double> = .zero) -> String {
    let (x0, y0, x1, y1) = (corner.x, corner.y, corner.x + side, corner.y + side)
    return """
      e0 = line(start = [\(x0), \(y0)], end = [\(x1), \(y0)])
      e1 = line(start = [\(x1), \(y0)], end = [\(x1), \(y1)])
      e2 = line(start = [\(x1), \(y1)], end = [\(x0), \(y1)])
      e3 = line(start = [\(x0), \(y1)], end = [\(x0), \(y0)])
    """
}

/// What building `contents` made of each feature, as the probe prints it,
/// with the plane a sketch on a face was put on and how each face it names
/// was found; and what was drawn, by the feature it was drawn for.
private func built(_ contents: DocumentContents) async -> (features: [UUID: String], drawn: [String]) {
    let evaluation = await Evaluator().evaluate(contents)
    func numbers(_ values: [Double]) -> String { values.map { String(format: "%.4f", $0) }.joined(separator: " ") }
    var features = [UUID: String]()
    for feature in contents.features {
        guard let state = evaluation.states[feature.id] else {
            features[feature.id] = "not built"
            continue
        }
        var line = state.error.map { "! \($0)" } ?? "✓"
        if let info = state.info {
            line += String(format: " volume %.4f faces %d", info.volume, info.faces)
            line += " box " + numbers([info.min.x, info.min.y, info.min.z, info.max.x, info.max.y, info.max.z])
            line += " center " + numbers([info.center.x, info.center.y, info.center.z])
        }
        if state.isConsumed { line += " consumed" }
        if let plane = state.plane {
            line += " plane " + numbers(plane.position.array + plane.xAxis.array + plane.yAxis.array)
        }
        for (reference, status) in state.references.sorted(by: { $0.key < $1.key }) { line += " \(reference)=\(status)" }
        if let warning = state.warning { line += " warning \(warning)" }
        features[feature.id] = line
    }
    let drawn = evaluation.model.parts.map { part in
        "\(evaluation.featureIDs[part.id]?.uuidString ?? "?") \(part.isSectionCap) \(part.mesh.triangleCount)"
    }.sorted()
    return (features, drawn)
}

/// How many runs each part's statements come in, by the part's label.
private func runs(_ contents: DocumentContents) -> [String: Int] {
    let sections = contents.partSections
    var found = [String: Int]()
    var last: Int?
    for feature in contents.features {
        let section = sections.section[feature.id] ?? sections.loose
        if section != last { found[sections.title(section), default: 0] += 1 }
        last = section
    }
    return found
}

/// A document's history kept a part at a time (PartOrder.swift): what it
/// builds is the same, it settles, and two people adding to two parts can
/// merge what they did.
@Suite struct PartOrderTests {
    @Test(arguments: [
        "Blends.FCStd", "FEMBox.FCStd", "Links.FCStd", "PartDesign.FCStd", "PartDesign4.FCStd", "Pipes.FCStd", "SheetMetal.FCStd",
        "StandIns.FCStd", "TwoLengthsPadCyclicExpr.FCStd",
    ])
    func anImportBuildsTheSameInPartOrder(_ name: String) async throws {
        let imported = try FCStdImport(data: try fixture(name)).contents
        let ordered = imported.inPartOrder()
        #expect(ordered.features.count == imported.features.count)
        #expect(Set(ordered.features.map(\.id)) == Set(imported.features.map(\.id)))

        let before = await built(imported)
        let after = await built(ordered)
        for feature in imported.features {
            #expect(before.features[feature.id] == after.features[feature.id], "\(name): \(feature.label)")
        }
        #expect(before.drawn == after.drawn, "\(name) draws something else")

        // Sorting again changes nothing.
        #expect(ordered.inPartOrder().features.map(\.id) == ordered.features.map(\.id), "\(name)")
        // Each part is in one run where the history lets it be, and in
        // no more runs than it was.
        let was = runs(imported)
        for (part, count) in runs(ordered) {
            #expect(count <= max(1, was[part] ?? 1), "\(name): \(part) is in \(count) runs, was in \(was[part] ?? 0)")
        }
        // And it is read back from its text as it was written. The text
        // has each body whole, so what is read is in the bodies' order:
        // the same features, and the same text again.
        let again = try DocumentContents(script: ordered.script)
        #expect(again.features.map(\.name).sorted() == ordered.features.map(\.name).sorted())
        #expect(again.script == ordered.script)
    }

    /// A FreeCAD document opened is in part order; one with no parts in
    /// it is as FreeCAD had it.
    @Test func anOpenedFreeCADDocumentIsInPartOrder() throws {
        func opened(_ name: String) throws -> DocumentContents {
            try DocumentContents.open(try fixture(name), fileExtension: "FCStd", name: name).contents
        }
        let links = try opened("Links.FCStd")
        let raw = try FCStdImport(data: try fixture("Links.FCStd")).contents
        #expect(links.features.map(\.name) == raw.inBodyOrder().inPartOrder().features.map(\.name))
        #expect(runs(links) == ["Holder": 1, "In no part": 1])
        #expect(links.script.contains("\nHolder = part("))
        #expect(links.script.contains("\nAway = instance("))

        let bodies = try opened("PartDesign.FCStd")
        let imported = try FCStdImport(data: try fixture("PartDesign.FCStd")).contents
        // With no parts, each body together and after the tools it uses up.
        #expect(bodies.features.map(\.name) == imported.inBodyOrder().features.map(\.name))
        #expect(bodies.inBodyOrder() == bodies)
        #expect(!bodies.script.contains("\n//"))
    }

    @Test func aDocumentWithoutPartsIsLeftAsItIs() throws {
        let contents = try DocumentContents(script: """
        b = box(length = 10, width = 10, height = 10, position = [5, 5, 5])
        s = sphere(radius = 3)
        c = cylinder(radius = 1, height = 20, position = [0, 0, 10])
        """)
        #expect(contents.inPartOrder() == contents)
        #expect(!contents.script.contains("//"))
    }

    @Test func eachPartsStatementsComeTogetherInTheOrderTheSidebarShows() throws {
        // Text holds a part's things together, in its braces: a history
        // with them apart is one that was put so in the app.
        let read = try DocumentContents(script: """
        Rig = part() {
          Frame = part() {
            rail = box(length = 40, width = 4, height = 4, position = [20, 2, 2])
            post = box(length = 4, width = 4, height = 30, position = [2, 2, 15])
          }
          stand = box(length = 10, width = 10, height = 10, position = [5, 5, 5])
        }
        Lid = part() {
          cap = box(length = 10, width = 10, height = 2, position = [5, 5, 1])
          knob = sphere(radius = 2)
        }
        loose = sphere(radius = 3)
        """)
        var contents = read
        contents.features = try ["Rig", "Frame", "Lid", "rail", "cap", "stand", "loose", "post", "knob"].map { name in
            try #require(read.features.first { $0.name == name })
        }
        let ordered = contents.inPartOrder()
        #expect(ordered.features.map(\.name) == ["Rig", "stand", "Frame", "rail", "post", "Lid", "cap", "knob", "loose"])
        #expect(ordered.inPartOrder() == ordered)
        let text = ordered.script
        #expect(text.contains("\nRig = part() {\n  stand = "))
        #expect(text.contains("\n  Frame = part() {\n    rail = "))
        #expect(text.contains("\nLid = part() {\n  cap = "))
        #expect(text.contains("\nloose = sphere("))
        // The comments are labels only, and what is in what is as it was.
        let again = try DocumentContents(script: text)
        func homes(_ contents: DocumentContents) -> [String: String] {
            let partOf = contents.partOf
            var found = [String: String]()
            for feature in contents.features {
                if let part = partOf[feature.id] { found[feature.name] = contents.feature(part)?.name }
            }
            return found
        }
        #expect(homes(again) == homes(contents))
        #expect(again.script == text)
    }

    /// A sketch in one part on a face of another part's body, which is
    /// changed after the sketch, by the feature called `change`: the
    /// sketch was put on the face as the body was before that, and part
    /// order keeps it before it, out of its own part's run if need be.
    ///
    /// A history is not left so: a body is built whole (`inBodyOrder`),
    /// and the sketch then follows the face. Part order is sorted from
    /// whatever it is given all the same, and changes nothing that is
    /// built.
    private func crossed(_ change: String) throws -> DocumentContents {
        let whole = try DocumentContents(script: """
        A = part() {
          Base = body() {
            base = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
            \(change)
          }
        }
        B = part() {
          top = sketch(on = A.Base.base.end) {
          \(square(4, at: SIMD2(2, 2)))
          }
          peg = extrude(top, length = 3)
        }
        """)
        let changed = String(change.prefix { $0 != " " })
        #expect(whole.features.map(\.name) == ["A", "base", changed, "B", "top", "peg"])
        var crossed = whole
        crossed.features = try ["A", "B", "base", "top", changed, "peg"].map { name in
            try #require(whole.features.first { $0.name == name })
        }
        return crossed
    }

    @Test func aSketchOnAnotherPartsFaceStaysBeforeWhatChangesThatBody() async throws {
        let contents = try crossed("round = fillet(radius = 2, edges = [edge(base.u_max, base.end)])")
        let ordered = contents.inPartOrder()
        let names = ordered.features.map(\.name)
        let at = { (name: String) in names.firstIndex(of: name)! }
        #expect(at("top") < at("round"))
        #expect(at("base") < at("top"))
        #expect(names == ["A", "base", "B", "top", "round", "peg"])
        #expect(ordered.inPartOrder() == ordered)

        let before = await built(contents)
        let after = await built(ordered)
        #expect(before.features == after.features)
        #expect(before.drawn == after.drawn)
        // B's run is broken by A's fillet in that history. It is written
        // with the body whole, the fillet in its braces in A's run, and
        // B's run is whole there: the sketch is on the face as the body
        // ends up.
        #expect(ordered.script.contains("\nB = part() {\n"))
        #expect(ordered.script.components(separatedBy: "B = part()").count == 2)
        #expect(ordered.script.contains("\n  top = sketch(on = A.Base.base.end) {"))
        let again = try DocumentContents(script: ordered.script)
        #expect(again.features.map(\.name) == ["A", "base", "round", "B", "top", "peg"])
        #expect(again.features.map(\.name) == ordered.inBodyOrder().features.map(\.name))
    }

    @Test func aSketchOnAnotherPartsFaceKeepsWhereTheFaceWas() async throws {
        // The same with the body moved after the sketch, which would carry
        // the face, and the sketch on it, 5 up if the sketch came after.
        let contents = try crossed("raised = move(by = [0, 0, 5])")
        let ordered = contents.inPartOrder()
        #expect(ordered.features.map(\.name) == ["A", "base", "B", "top", "raised", "peg"])
        let top = try #require(contents.features.first { $0.name == "top" })
        let evaluation = await Evaluator().evaluate(ordered)
        let plane = try #require(evaluation.states[top.id]?.plane)
        #expect(abs(plane.position.z - 10) < 1e-9)
        let before = await built(contents)
        let after = await built(ordered)
        #expect(before.features == after.features)

        // Sorted by part alone, it would not be.
        var naive = contents
        naive.features = ["A", "base", "raised", "B", "top", "peg"].map { name in
            contents.features.first { $0.name == name }!
        }
        let wrong = await Evaluator().evaluate(naive)
        let moved = try #require(wrong.states[top.id]?.plane)
        #expect(abs(moved.position.z - 15) < 1e-9)
        // Which is where the sketch goes once the body is kept whole: up
        // with the face.
        #expect(contents.inBodyOrder().inPartOrder().features.map(\.name) == naive.features.map(\.name))
    }

    @Test func aBodyIsCarriedOnByTheFirstFeatureBuiltOntoIt() throws {
        // Two features built onto one solid from two parts: the first is
        // the body's next step, and stays first, though the second is in
        // the part that comes first.
        let read = try DocumentContents(script: """
        B = part() {
          Body = body() {
            block = box(length = 10, width = 10, height = 10, position = [5, 5, 5])
            lifted = move(by = [0, 0, 1])
          }
        }
        A = part() {
          turned = body(from = B.Body.block) {
            turned = move(axis = Z, angle = 90deg)
          }
        }
        """)
        var contents = read
        contents.features = try ["A", "B", "block", "lifted", "turned"].map { name in
            try #require(read.features.first { $0.name == name })
        }
        let ordered = contents.inPartOrder()
        let names = ordered.features.map(\.name)
        #expect(names == ["A", "B", "block", "lifted", "turned"])
        #expect(ordered.bodies.map { $0.features } == contents.bodies.map { $0.features })
    }

    /// The gits to merge with, the developer tools' own first.
    /// /usr/bin/git is only a stand-in that looks for one of those, and on
    /// the CI runner it fails from inside a test (exit 72, saying nothing).
    private static let gits: [String] = {
        var candidates = [String]()
        if let developer = ProcessInfo.processInfo.environment["DEVELOPER_DIR"] {
            candidates.append(developer + "/usr/bin/git")
        }
        candidates += [
            "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
            "/Library/Developer/CommandLineTools/usr/bin/git",
            "/opt/homebrew/bin/git",
            "/usr/local/bin/git",
            "/usr/bin/git",
        ]
        return candidates.filter { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    /// What `git merge-file` makes of two changes to one text: the merged
    /// text, and how many conflicts it left. Each git in turn until one
    /// merges: git exits with the number of conflicts, or with more than
    /// 127 when it could not merge at all; and -p always prints the merged
    /// text, so nothing printed is a failure too.
    private func merge(base: String, ours: String, theirs: String) throws -> (text: String, conflicts: Int32) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PartOrder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var paths = [String]()
        for (name, text) in [("ours", ours), ("base", base), ("theirs", theirs)] {
            let url = folder.appendingPathComponent("\(name).txt")
            try Data(text.utf8).write(to: url)
            paths.append(url.path)
        }
        var failures = [String]()
        for git in Self.gits {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: git)
            process.arguments = ["merge-file", "-p"] + paths
            let output = Pipe()
            let errors = Pipe()
            process.standardOutput = output
            process.standardError = errors
            do { try process.run() } catch {
                failures.append("\(git): \(error)")
                continue
            }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            let complaint = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let status = process.terminationStatus
            if process.terminationReason == .exit, status <= 127, !data.isEmpty {
                return (String(decoding: data, as: UTF8.self), status)
            }
            failures.append("\(git) exited \(status): \(String(decoding: complaint, as: UTF8.self))")
        }
        Issue.record("No git merged: \(failures.joined(separator: "; "))")
        return ("", -1)
    }

    @Test func twoPeopleAddingToTwoPartsMergeWithoutConflict() throws {
        let base = try DocumentContents(script: """
        A = part() {
          a1 = box(length = 10, width = 10, height = 10, position = [5, 5, 5])
          a2 = sphere(radius = 3, position = [0, 0, 12])
        }
        B = part() {
          b1 = box(length = 10, width = 10, height = 10, position = [35, 5, 5])
          b2 = cylinder(radius = 2, height = 8, position = [30, 0, 14])
        }
        """).inPartOrder()
        let a = try #require(base.features.first { $0.name == "A" }).id
        let b = try #require(base.features.first { $0.name == "B" }).id

        // Each adds a feature to one part, as an edit in the app does.
        func adding(_ name: String, to part: UUID, sorted: Bool) -> DocumentContents {
            var changed = base
            changed.add(.box(Feature.Box()), named: name)
            changed.adopt(into: part, since: base)
            return sorted ? changed.inPartOrder() : changed
        }
        let ours = adding("bracket", to: a, sorted: true)
        let theirs = adding("boss", to: b, sorted: true)
        let merged = try merge(base: base.script, ours: ours.script, theirs: theirs.script)
        #expect(merged.conflicts == 0, "\(merged.text)")
        let read = try DocumentContents(script: merged.text)
        let partOf = read.partOf
        let named = { (name: String) in read.features.first { $0.name == name }?.id }
        #expect(partOf[try #require(named("bracket"))] == named("A"))
        #expect(partOf[try #require(named("boss"))] == named("B"))
        #expect(read.script == merged.text)

        // Each put at the end of the history is written in its part's
        // braces all the same, so those merge as well.
        let oursAtEnd = adding("bracket", to: a, sorted: false)
        let theirsAtEnd = adding("boss", to: b, sorted: false)
        #expect(try merge(base: base.script, ours: oursAtEnd.script, theirs: theirsAtEnd.script).conflicts == 0)
    }
}

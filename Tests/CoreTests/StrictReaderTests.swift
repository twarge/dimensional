// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import Testing
@testable import DimensionalCore

// What is written in a document is either read and kept, or refused with
// its line: nothing is read and dropped. The first suite tries the ways
// that once were; the second takes every statement of the repository's own
// documents and of the reference's examples, says something more or
// something wrong in it, and expects each to be refused.

private func failure(_ text: String) -> ScriptError? {
    do {
        _ = try DocumentContents(script: text, settling: false)
        return nil
    } catch {
        return error as? ScriptError
    }
}

private func read(_ text: String) throws -> DocumentContents { try DocumentContents(script: text, settling: false) }

private let block = "Block = body() {\n  Box = box(length = 10, width = 10, height = 10)\n}\n"
private let sketched = """
Plate = body() {
  Outline = sketch(on = XY) {
    e0 = circle(center = [0, 0], radius = 5)
  }
  Pad = extrude(Outline, length = 4)
}

"""

@Suite struct StrictReaderTests {
    @Test func aForceTakesUnitsOfForceAndNoOther() throws {
        let study = block + "Study = stress() {\n  fixture(Block, faces = [Block.Box.start])\n  load(Block, faces = [Block.Box.end], force = FORCE)\n}\n"
        func force(_ said: String) throws -> SIMD3<Double>? {
            let contents = try read(study.replacingOccurrences(of: "FORCE", with: said))
            for feature in contents.features {
                if case let .structural(.load(load)) = feature.kind, case let .force(force) = load.kind { return force }
            }
            return nil
        }
        let converted = try #require(try force("[1kN, 0, 2lbf]"))
        #expect(abs(converted.x - 1000) < 1e-9 && converted.y == 0 && abs(converted.z - 8.896443230521) < 1e-9)
        #expect(try force("[1, 0, 2]") == SIMD3(1, 0, 2))
        let wrong = try #require(failure(study.replacingOccurrences(of: "FORCE", with: "[1mm, 0, 0]")))
        #expect(wrong.line == 6 && wrong.message.hasPrefix("'mm' is not a unit of force"), "\(wrong)")
        #expect(failure(study.replacingOccurrences(of: "FORCE", with: "[1kg, 0, 0]")) != nil)
    }

    @Test func eachQuantityConvertsItsOwnUnitsAndRefusesOthers() throws {
        let pressure = block + "Study = stress() {\n  fixture(Block, faces = [Block.Box.start])\n  load(Block, faces = [Block.Box.end], pressure = P)\n}\n"
        func pressed(_ said: String) throws -> Double? {
            try read(pressure.replacingOccurrences(of: "P", with: said)).features.lazy.compactMap { feature -> Double? in
                if case let .structural(.load(load)) = feature.kind, case let .pressure(value) = load.kind { return value }
                return nil
            }.first
        }
        #expect(try pressed("200kPa") == 0.2)
        #expect(try pressed("3") == 3)
        #expect(failure(pressure.replacingOccurrences(of: "P", with: "3N")) != nil)
        // A temperature through its zero: 300 K is 26.85 °C.
        let heat = block + "Hot = thermal() {\n  heat(Block, faces = [Block.Box.end], temperature = T)\n}\n"
        let held = try read(heat.replacingOccurrences(of: "T", with: "300K")).features.lazy.compactMap { feature -> Double? in
            if case let .heat(heat) = feature.kind, case let .temperature(value) = heat.load { return value }
            return nil
        }.first
        #expect(abs((held ?? 0) - 26.85) < 1e-9)
        #expect(failure(heat.replacingOccurrences(of: "T", with: "25C"))?.message.hasPrefix("'C' is not a unit of temperature") == true)
        // What is in g takes g, its own unit, and no other: Calcium's g is
        // a gram, and is not asked.
        #expect(failure(block + "Shock = shock(peak = 50g)\n") == nil)
        #expect(failure(block + "Shock = shock(peak = 50m)\n")?.message.contains("written with no unit") == true)
        // A direction is no length.
        #expect(failure(block + "Flip = body() {\n  Box = box(length = 1, width = 1, height = 1, axis = [0, 0, 1mm], angle = 90deg)\n}\n")?
            .message.hasPrefix("A direction is a plain number, written with no unit") == true)
        // An axis with no angle turns nothing.
        #expect(failure("Box = box(length = 1, width = 1, height = 1, axis = [0, 1, 0])")
            == ScriptError(line: 1, "'axis' is what 'angle' turns about: say the angle with it, axis = [0, 0, 1], angle = 90deg."))
        // A material's figures in units of their kind.
        let invar = try read(block + "material(\"Stiff\", base = \"steel\", youngsModulus = 200000MPa)\n")
        #expect(invar.materials.first?.figures[.youngsModulus] == 200)
        #expect(failure(block + "material(\"Stiff\", base = \"steel\", youngsModulus = 200mm)") != nil)
        // A color's parts are from 0 to 1.
        #expect(failure("Box = box(color = [255, 0, 0])") != nil)
    }

    @Test func anObjectTakesOnlyItsOwnFields() {
        let hole = sketched.replacingOccurrences(
            of: "  Pad = extrude(Outline, length = 4)\n",
            with: "  Pad = extrude(Outline, length = 4)\n  Spot = sketch(on = Pad.end) {\n    e0 = point(at = [0, 0])\n  }\n"
                + "  Drilled = hole(Spot, depth = 2, diameter = 1, MOUTH)\n"
        )
        let bogus = failure(hole.replacingOccurrences(of: "MOUTH", with: "countersink = { diameter = 3, angle = 90deg, bogus = 7 }"))
        #expect(bogus == ScriptError(line: 9, "'countersink' has no 'bogus': it takes diameter, angle."))
        #expect(failure(hole.replacingOccurrences(of: "MOUTH", with: "countersink = { diameter = 3, angle = 90deg }")) == nil)
        #expect(failure(hole.replacingOccurrences(of: "MOUTH", with: "counterbore = { diameter = 3, depth = 1, angle = 90deg }")) != nil)
        #expect(failure(hole.replacingOccurrences(of: "MOUTH", with: "takes = { standard = \"ISO8734\", size = \"1\", fit = 1 }")) != nil)
        // A plane by its axes, and one by its turn.
        #expect(failure("S = sketch(on = { origin = [0, 0, 0], xAxis = [1, 0, 0], yAxis = [0, 1, 0], zAxis = [0, 0, 1] }) {\n}") != nil)
        #expect(failure("S = sketch(on = { origin = [0, 0, 0], xAxis = [1, 0, 0], yAxis = [0, 1, 0] }) {\n}") == nil)
        // A key said twice is refused where it is.
        #expect(failure(hole.replacingOccurrences(of: "MOUTH", with: "countersink = { diameter = 3, diameter = 4, angle = 90deg }"))
            == ScriptError(line: 9, "'diameter' is said twice in these braces: say it once."))
    }

    @Test func anArgumentSaidTwiceOrAsTwoWaysIsRefused() {
        #expect(failure("Box = box(length = 3, length = 4)") == ScriptError(line: 1, "'length' is said twice in 'box': say it once."))
        // Faces are said after each part a load is on, and once after it.
        let block = "Beam = box(length = 100, width = 10, height = 10)\nPost = box(length = 10, width = 10, height = 40)\n"
        let study = "S = stress() {\n  Push = load(Post, faces = [Post.end], Beam, faces = [Beam.end], force = [0, 0, -1])\n}"
        #expect(failure(block + study) == nil)
        #expect(failure(block + study.replacingOccurrences(of: "Beam, faces", with: "faces"))
            == ScriptError(line: 4, "'faces' is said twice in 'load': say it once."))
        #expect(failure(sketched.replacingOccurrences(of: "extrude(Outline, length = 4)", with: "extrude(length = 3, Outline, length = 4)"))?
            .message == "'length' is said twice in 'extrude': say it once.")
        let extrude = sketched.replacingOccurrences(of: "length = 4)", with: "length = 4, extent = throughAll)")
        #expect(failure(extrude)?.message.hasPrefix("An extrusion goes one way") == true)
        // Symmetric, there is no second side to say anything of.
        for second in ["lengthBehind = 3", "extentBehind = throughAll", "taperBehind = 2deg"] {
            let both = sketched.replacingOccurrences(of: "length = 4)", with: "length = 4, symmetric = true, \(second))")
            #expect(failure(both)?.message.hasPrefix("Symmetric, it goes the same each way") == true, "\(second)")
        }
        let turned = sketched.replacingOccurrences(of: "Pad = extrude(Outline, length = 4)", with: "Pad = revolve(Outline, axis = Y, to = XY, extent = toFirst)")
        #expect(failure(turned)?.message.hasPrefix("A revolution turns through an angle or up to one thing") == true)
        // An angle it would not turn through, and would not write again.
        let angled = turned.replacingOccurrences(of: ", extent = toFirst", with: ", angle = 90deg")
        #expect(failure(angled)?.message.hasPrefix("A revolution turns through an angle or up to one thing") == true)
    }

    @Test func numbersAreNotMovedIntoRangeWithoutAWord() {
        #expect(failure(block + "Study = stress(highest = 2)")?.message.hasPrefix("'highest' is the share") == true)
        #expect(failure(block + "Study = stress(safetyFactor = 0.5)") != nil)
        #expect(failure(block + "Study = stress(resolution = 4000)") != nil)
        #expect(failure(block + "Study = stress(resolution = 32.5)") != nil)
        #expect(failure(block + "Modes = modes(modeCount = 0)") != nil)
        #expect(failure(block + "Modes = modes(damping = 2)") != nil)
        #expect(failure(block + "Heat = thermal(film = -1)") != nil)
        #expect(failure(block + "Hero = render(size = [8, 8])") != nil)
        #expect(failure(block + "Hero = render(fieldOfView = 200deg)") != nil)
        #expect(failure(block + "Parts = bom(build = 0)") != nil)
        #expect(failure(block + "Light = lightSource(rays = 2.5)") != nil)
        // Isosurfaces as once written, whose level was dropped.
        #expect(failure(block + "Study = stress(level = 0.3)") != nil)
    }

    @Test func whatNamesOrHoldsNothingIsRefused() {
        let sketch = "S = sketch(on = XY) {\n  e0 = line(start = [0, 0], end = [1, 0])\n  h = horizontal(e0)\n}"
        #expect(failure(sketch)?.message.hasPrefix("A constraint is not named by 'h ='") == true)
        #expect(failure("S = sketch(on = XY) {\n  e0 = line(start = [0, 0], end = [1, 0]) {\n  }\n}")?.line == 2)
        #expect(failure(block + "Parts = bom() {\n}") != nil)
        let drawing = block + "Sheet = drawing(of = [Block]) {\n  front = view(front)\n  n = note(\"Deburr\", at = [10, 10])\n}\n"
        #expect(failure(drawing)?.message.hasPrefix("A note is not named") == true)
        let braced = block + "Sheet = drawing(of = [Block]) {\n  front = view(front) {\n  }\n}\n"
        #expect(failure(braced)?.line == 5)
        // `var` before a number nothing works out.
        #expect(failure("Box = box(length = var 10)")?.message.hasPrefix("'var' before 'length' of 'box'") == true)
        #expect(failure("Box = box(length = var 10 <= 5 + 5)") == nil)
        // A copy is construction where its source is, and says nothing of it.
        let copies = "S = sketch(on = XY) {\n  e0 = circle(center = [10, 0], radius = 1, construction = true)\n"
            + "  e1 = circle(center = [-10, 0], radius = 1, copy = [p0, e0, 1]COPY)\n  p0 = circularPattern([e0], instances = 2)\n}"
        #expect(failure(copies.replacingOccurrences(of: "COPY", with: "")) == nil)
        #expect(failure(copies.replacingOccurrences(of: "COPY", with: ", construction = true"))
            == ScriptError(line: 3, "A copy is construction where what it copies is: say 'construction' of that, not of the copy."))
        let read = try? DocumentContents(script: copies.replacingOccurrences(of: "COPY", with: ""), settling: false)
        if case let .sketch(sketch)? = read?.features.first?.kind {
            #expect(sketch.geometry.allSatisfy { $0.isConstruction })
        } else {
            Issue.record("no sketch")
        }
        #expect(read?.script.components(separatedBy: "construction = true").count == 2)
        // A flat pattern and a mesh take what they take.
        #expect(failure(block + "Sheet = drawing(of = [Block]) {\n  f = flat(at = [10, 10], zz = 1)\n}\n")?.message == "'flat' does not take an argument 'zz'.")
        #expect(failure("M = importMesh(data = \"AAAA\", format = stl, zz = 1)")?.message == "'importMesh' does not take an argument 'zz'.")
        // Values in a body's braces say nothing more.
        #expect(failure("Block = body() {\n  values(of = 3) {\n    a = 1\n  }\n  Box = box()\n}") != nil)
    }

    @Test func aValuesFileThatIsNotTextIsRefused() {
        let files = [DocumentPackage.modelFile: Data(block.utf8), DocumentPackage.valuesFile: Data([0xff, 0xfe, 0xfd])]
        #expect(throws: ScriptError.self) { try DocumentContents(script: block, files: files, settling: false) }
    }
}

// MARK: - Every statement, said wrong

/// Statements as the parser reads them, written back as Cadmium, so that
/// one can be changed and the whole read again.
private enum Printed {
    static func number(_ value: Double) -> String {
        var text = "\(value)"
        if text.hasSuffix(".0") { text.removeLast(2) }
        return text
    }

    static func value(_ value: ScriptValue) -> String {
        switch value.kind {
        case let .number(number, unit):
            var text = (value.isVariable ? "var " : "") + Self.number(number) + (unit ?? "")
            if let tolerance = value.tolerance {
                func side(_ value: ScriptValue) -> String {
                    guard case let .number(number, unit) = value.kind else { return "" }
                    return Self.number(number) + (unit ?? "")
                }
                if case let .list(sides) = tolerance.kind, sides.count == 2 {
                    text += " ±[+\(side(sides[0])), -\(side(sides[1]))]"
                } else {
                    text += " ± " + side(tolerance)
                }
            }
            if let formula = value.formula { text += " <= " + ScriptFormulas.written(formula) }
            return text
        case let .string(text): return ScriptName.string(text)
        case let .bool(flag): return flag ? "true" : "false"
        case let .path(path): return path.map(ScriptName.text).joined(separator: ".")
        case let .list(items): return "[" + items.map(Self.value).joined(separator: ", ") + "]"
        case let .object(fields):
            return "{ " + fields.map { ScriptName.text($0.key) + " = " + Self.value($0.value) }.joined(separator: ", ") + " }"
        case let .call(call): return Self.call(call)
        case .entry: return "?"
        }
    }

    static func call(_ call: ScriptCall) -> String {
        let arguments = call.arguments.map { ($0.label.map { ScriptName.text($0) + " = " } ?? "") + value($0.value) }
        return call.name + "(" + arguments.joined(separator: ", ") + ")"
    }

    static func statement(_ statement: ScriptStatement, _ indent: String) -> String {
        var text = indent + (statement.name.map { ScriptName.text($0) + " = " } ?? "")
        let call = statement.call
        if let raw = call.text {
            text += call.arguments.isEmpty ? call.name : Self.call(call)
            let lines = raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            return text + " {\n" + lines.map { $0.isEmpty ? "\n" : indent + "  " + $0 + "\n" }.joined() + indent + "}"
        }
        text += Self.call(call)
        if let body = call.body {
            text += " {\n" + body.map { Self.statement($0, indent + "  ") + "\n" }.joined() + indent + "}"
        }
        return text
    }

    static func file(_ file: ScriptFile) -> String {
        file.attributes.map { "@" + call($0) + "\n" }.joined() + file.statements.map { statement($0, "") + "\n" }.joined()
    }
}

/// A document of the repository's, as files of text and others.
private struct Corpus: Sendable {
    var name: String
    /// Its files of Cadmium by their paths, the model's `model.cadmium`.
    var texts: [String: String]
    var others: [String: Data] = [:]
    /// One file and no package: a reference's example.
    var isAlone = false

    func read(_ texts: [String: String]) throws -> DocumentContents {
        guard isAlone else {
            var files = others
            for (path, text) in texts { files[path] = Data(text.utf8) }
            return try DocumentContents(script: texts[DocumentPackage.modelFile] ?? "", files: files, settling: false)
        }
        return try DocumentContents(script: texts[DocumentPackage.modelFile] ?? "", settling: false)
    }

    /// All it writes, every file together: what tells whether something
    /// said in it is kept.
    static func written(_ contents: DocumentContents) -> String {
        DocumentPackage(contents).files.sorted { $0.key < $1.key }.map { String(decoding: $0.value, as: UTF8.self) }.joined()
    }

    static func repository() -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// The packages in Examples and Tests/Fixtures, and each example of the
    /// reference that reads alone.
    static func all() throws -> [Corpus] {
        let root = repository()
        var found = [Corpus]()
        for folder in ["Examples", "Tests/Fixtures"] {
            let url = root.appendingPathComponent(folder)
            for name in try FileManager.default.contentsOfDirectory(atPath: url.path).sorted() where name.hasSuffix(".dimensional") {
                let package = try DocumentPackage(directory: url.appendingPathComponent(name))
                var corpus = Corpus(name: name, texts: [:])
                for (path, data) in package.files {
                    if Cadmium.isFile(path) { corpus.texts[path] = String(decoding: data, as: UTF8.self) } else { corpus.others[path] = data }
                }
                found.append(corpus)
            }
        }
        // The reference, as the source writes it: a Swift string whose
        // lines end in `\` where they go on.
        let source = try String(contentsOf: root.appendingPathComponent("Sources/App/MCPReference.swift"), encoding: .utf8)
        if let start = source.range(of: "static let reference = \"\"\"\n"),
           let end = source.range(of: "\n        \"\"\"", range: start.upperBound..<source.endIndex) {
            let literal = String(source[start.upperBound..<end.lowerBound])
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.hasPrefix("        ") ? String($0.dropFirst(8)) : String($0) }
                .joined(separator: "\n")
                .replacingOccurrences(of: "\\\n", with: "")
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\\\", with: "\\")
            let blocks = try NSRegularExpression(pattern: "\n\n((?:    .*\n)+)")
                .matches(in: literal + "\n", range: NSRange(location: 0, length: (literal + "\n").utf16.count))
                .compactMap { Range($0.range(at: 1), in: literal + "\n").map { String((literal + "\n")[$0]) } }
            for (index, block) in blocks.enumerated() {
                let text = "@settings(defaultLengthUnit = mm)\n\n" + block.split(separator: "\n", omittingEmptySubsequences: false)
                    .map { $0.hasPrefix("    ") ? String($0.dropFirst(4)) : String($0) }.joined(separator: "\n")
                let corpus = Corpus(name: "reference example \(index + 1)", texts: [DocumentPackage.modelFile: text], isAlone: true)
                if (try? corpus.read(corpus.texts)) != nil { found.append(corpus) }
            }
        }
        return found
    }
}

/// A way of saying something more, or something wrong, in one statement.
private enum Mutation: String, CaseIterable {
    case unknownArgument, extraPositional, argumentTwice, unknownField, fieldTwice, wrongUnit, braces, name, otherArgument
}

/// One statement's place in a file: its index at each depth of braces.
private typealias Place = [Int]

private func statementAt(_ place: Place, in statements: [ScriptStatement]) -> ScriptStatement {
    var found = statements[place[0]]
    for index in place.dropFirst() { found = found.call.body![index] }
    return found
}

private func changing(_ place: Place, in statements: inout [ScriptStatement], _ change: (inout ScriptStatement) -> Void) {
    if place.count == 1 {
        change(&statements[place[0]])
        return
    }
    var body = statements[place[0]].call.body!
    changing(Array(place.dropFirst()), in: &body, change)
    statements[place[0]].call.body = body
}

/// Every place a value is reached by, among a call's arguments, with what
/// calls hold it: the numbers and objects to change.
private func values(in call: ScriptCall, at path: [Int] = [], into found: inout [(path: [Int], value: ScriptValue, holder: String)]) {
    for (index, argument) in call.arguments.enumerated() {
        values(in: argument.value, at: path + [index], holder: call.name + "." + (argument.label ?? "#"), into: &found)
    }
}

private func values(in value: ScriptValue, at path: [Int], holder: String, into found: inout [(path: [Int], value: ScriptValue, holder: String)]) {
    found.append((path, value, holder))
    switch value.kind {
    case let .list(items):
        for (index, item) in items.enumerated() { values(in: item, at: path + [index], holder: holder + "[]", into: &found) }
    case let .object(fields):
        for (index, field) in fields.enumerated() {
            values(in: field.value, at: path + [index], holder: holder + "." + field.key, into: &found)
        }
    case let .call(inner):
        for (index, argument) in inner.arguments.enumerated() {
            values(in: argument.value, at: path + [index], holder: holder + "/" + inner.name + "." + (argument.label ?? "#"), into: &found)
        }
    default:
        break
    }
}

/// The value at `path` among a call's arguments, changed.
private func changingValue(_ path: [Int], in call: inout ScriptCall, _ change: (inout ScriptValue) -> Void) {
    func walk(_ value: inout ScriptValue, _ rest: ArraySlice<Int>) {
        guard let first = rest.first else { return change(&value) }
        switch value.kind {
        case var .list(items):
            walk(&items[first], rest.dropFirst())
            value.kind = .list(items)
        case var .object(fields):
            walk(&fields[first].value, rest.dropFirst())
            value.kind = .object(fields)
        case var .call(inner):
            walk(&inner.arguments[first].value, rest.dropFirst())
            value.kind = .call(inner)
        default:
            break
        }
    }
    walk(&call.arguments[path[0]].value, path.dropFirst())
}

/// What may be said, changed so, and still read, and why: each is no
/// statement dropping what it is told.
private let exceptions: [(mutation: Mutation, holder: String, why: String)] = [
    // An instance's overrides are named by the values of what it shows,
    // whatever they are: one it has no value of is said where it is built
    // ("… has no value named …"), not where it is read.
    (.unknownField, "instance.overrides", "overrides are by the names of the part's values, checked as it is built"),
]

@Suite struct EveryStatementSaidWrongTests {
    /// Each repository document reads as the printer writes it back, which
    /// is what the mutations are printed by.
    @Test func thePrinterWritesWhatWasRead() throws {
        for corpus in try Corpus.all() {
            let original = try corpus.read(corpus.texts)
            var printed = corpus.texts
            for (path, text) in corpus.texts { printed[path] = Printed.file(try ScriptParser.parse(text)) }
            let again = try corpus.read(printed)
            #expect(Corpus.written(again) == Corpus.written(original), "\(corpus.name)")
            // And what the app writes of it reads, and writes the same:
            // nothing it writes is what the reader refuses.
            let files = DocumentPackage(original).files
            var texts = [String: String]()
            for (path, data) in files where Cadmium.isFile(path) { texts[path] = String(decoding: data, as: UTF8.self) }
            var saved = corpus
            saved.others = corpus.others.merging(files.filter { !Cadmium.isFile($0.key) }) { _, new in new }
            let reread = try saved.read(corpus.isAlone ? [DocumentPackage.modelFile: original.script] : texts)
            // The same lines, if not in the same order: a study read from
            // a file of its own comes first and may move what it names.
            func lines(_ contents: DocumentContents) -> [Substring] { Corpus.written(contents).split(separator: "\n").sorted() }
            #expect(lines(reread) == lines(original), "\(corpus.name) as saved")
        }
    }

    /// Every statement, with something more or wrong said in it, is
    /// refused: an argument it does not take, one positional argument too
    /// many, an argument twice, a field an object of it does not have, a
    /// field twice, a unit on a number that is no unit of anything a number
    /// there is (a kilogram), braces on what holds nothing; and a name on
    /// one that has none is refused or kept. One statement of each shape
    /// is tried, its call, the calls round it and the arguments it says.
    @Test func everyMutationIsRefused() throws {
        var tried = Set<String>()
        var accepted = [String]()
        var count = 0
        var (statements, arguments, kinds) = (0, 0, Set<String>())
        let holds: Set<String> = ["body", "part", "sketch", "drawing", "structural", "thermal", "modes", "shock", "vibration", "drop"]
        let corpora = try Corpus.all()
        // What each call is said with anywhere, by the call round it and
        // its own: arguments to give a statement of it that says none.
        var known = [String: [String: ScriptValue]]()
        for corpus in corpora {
            for text in corpus.texts.values {
                func gather(_ statements: [ScriptStatement], _ outer: String) {
                    for statement in statements {
                        for argument in statement.call.arguments {
                            guard let label = argument.label else { continue }
                            // What is the same as saying nothing, which
                            // nothing need keep: false, and zeros.
                            if case .bool(false) = argument.value.kind { continue }
                            if case let .list(items) = argument.value.kind, items.allSatisfy({ item in
                                if case .number(0, _) = item.kind { return true } else { return false }
                            }) { continue }
                            known[outer + "/" + statement.call.name, default: [:]][label] = argument.value
                        }
                        gather(statement.call.body ?? [], statement.call.name)
                    }
                }
                gather(try ScriptParser.parse(text).statements, "")
            }
        }
        for corpus in corpora {
            let unchanged = Corpus.written(try corpus.read(corpus.texts))
            for path in corpus.texts.keys.sorted() {
                let file = try ScriptParser.parse(corpus.texts[path] ?? "")
                var places = [(place: Place, context: String)]()
                func gather(_ statements: [ScriptStatement], _ at: Place, _ context: String) {
                    for (index, statement) in statements.enumerated() {
                        places.append((at + [index], context))
                        if let body = statement.call.body { gather(body, at + [index], context + "/" + statement.call.name) }
                    }
                }
                gather(file.statements, [], "")
                for (place, context) in places {
                    let statement = statementAt(place, in: file.statements)
                    let call = statement.call
                    statements += 1
                    arguments += call.arguments.count
                    kinds.formUnion(call.arguments.compactMap { $0.label.map { call.name + "." + $0 } })
                    let shape = context + "/" + call.name + "(" + call.arguments.compactMap(\.label).sorted().joined(separator: ",") + ")"
                    func attempt(_ mutation: Mutation, _ key: String, holder: String, _ change: (inout ScriptStatement) -> Void) {
                        // A name, or an argument the call takes, may be
                        // kept: then what is written says it.
                        guard tried.insert(mutation.rawValue + " " + key).inserted else { return }
                        count += 1
                        var statements = file.statements
                        changing(place, in: &statements, change)
                        var texts = corpus.texts
                        texts[path] = Printed.file(ScriptFile(attributes: file.attributes, statements: statements))
                        guard let contents = try? corpus.read(texts) else { return }
                        if mutation == .name, Corpus.written(contents).contains("zzName") { return }
                        if mutation == .otherArgument, Corpus.written(contents) != unchanged { return }
                        if exceptions.contains(where: { $0.mutation == mutation && holder.hasSuffix($0.holder) }) { return }
                        accepted.append("\(mutation.rawValue) at \(key) in \(corpus.name)/\(path) line \(statement.line)")
                    }
                    let unknown = ScriptValue(kind: .number(1, unit: nil), line: statement.line)
                    attempt(.unknownArgument, shape, holder: call.name) {
                        $0.call.arguments.append(ScriptArgument(label: "zzUnknown", value: unknown))
                    }
                    attempt(.extraPositional, shape, holder: call.name) {
                        $0.call.arguments.append(ScriptArgument(label: nil, value: unknown))
                    }
                    if let first = call.arguments.first(where: { $0.label != nil }) {
                        attempt(.argumentTwice, shape, holder: call.name) { $0.call.arguments.append(first) }
                    }
                    if call.body == nil, call.text == nil, !holds.contains(call.name) {
                        attempt(.braces, shape, holder: call.name) { $0.call.body = [] }
                    }
                    if statement.name == nil {
                        attempt(.name, shape, holder: call.name) { $0.name = "zzName" }
                    }
                    let outer = context.split(separator: "/").last.map(String.init) ?? ""
                    let said = Set(call.arguments.compactMap(\.label))
                    for (label, value) in (known[outer + "/" + call.name] ?? [:]).sorted(by: { $0.key < $1.key }) where !said.contains(label) {
                        attempt(.otherArgument, shape + " + " + label, holder: call.name + "." + label) {
                            $0.call.arguments.append(ScriptArgument(label: label, value: value))
                        }
                    }
                    var found = [(path: [Int], value: ScriptValue, holder: String)]()
                    values(in: call, into: &found)
                    for (valuePath, value, holder) in found {
                        let key = context + "/" + holder
                        switch value.kind {
                        case let .object(fields):
                            attempt(.unknownField, key, holder: holder) { changed in
                                changingValue(valuePath, in: &changed.call) { object in
                                    object.kind = .object(fields + [(key: "zzUnknown", value: unknown)])
                                }
                            }
                            if let first = fields.first {
                                attempt(.fieldTwice, key, holder: holder) { changed in
                                    changingValue(valuePath, in: &changed.call) { object in object.kind = .object(fields + [first]) }
                                }
                            }
                        case let .number(number, _):
                            attempt(.wrongUnit, key, holder: holder) { changed in
                                changingValue(valuePath, in: &changed.call) { said in said.kind = .number(number, unit: "kg") }
                            }
                        default:
                            break
                        }
                    }
                }
            }
        }
        let said = "Strict reading: \(count) mutations of \(statements) statements with \(arguments) arguments "
            + "(\(kinds.count) labels of calls), in \(try Corpus.all().map(\.name).joined(separator: ", "))."
        print(said)
        try? said.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("strict-reading.txt"), atomically: true, encoding: .utf8)
        #expect(count > 500, "only \(count) mutations were tried")
        #expect(accepted.isEmpty, "read and dropped:\n\(accepted.joined(separator: "\n"))")
    }
}

// MARK: Units, as Calcium reads them

/// A number's unit is read by Calcium, as the named values' units are:
/// whatever unit it knows, with powers, products and quotients, and
/// refused where it is not of the kind wanted. What the app writes reads
/// back alike in Cadmium and in Calcium.
@Suite struct UnitsByCalciumTests {
    private let thermal = block + "Heat = thermal(ambient = 25, boundary = surfaces, film = FILM, resolution = 160CONTACT) {\n  Hold = heat(Block, temperature = 150)\n}\n"

    private func study(film: String = "10", contact: String = "") throws -> Feature.ThermalStudy? {
        let text = thermal.replacingOccurrences(of: "FILM", with: film)
            .replacingOccurrences(of: "CONTACT", with: contact.isEmpty ? "" : ", contactResistance = \(contact)")
        for feature in try read(text).features { if case let .thermal(study) = feature.kind { return study } }
        return nil
    }

    /// `7.85g/cm^3` was refused at its `/`.
    @Test func aUnitWithASlashIsRead() throws {
        let contents = try read(block + "material(\"Dense\", base = \"steel\", density = 7.85g/cm^3)\n")
        #expect(contents.material(named: "Dense")?.properties.density == 7850)
        let pounds = try read(block + "material(\"Dense\", base = \"steel\", density = 0.284lb/inch^3)\n")
        #expect(abs(Double(try #require(pounds.material(named: "Dense")?.properties.density)) - 0.284 * 27679.90471020312) < 0.01)
        #expect(try study(film: "25W/(m^2*K)")?.h == 25)
        #expect(try study(film: "0.025kW/(m^2*K)")?.h == 25)
        #expect(try study(contact: "1e-4m^2*K/W")?.contact == 1e-4)
        #expect(abs(try #require(try study(contact: "100mm^2*K/W")?.contact) - 1e-4) < 1e-18)
        // And what does not go on a unit is left for the reader to refuse.
        #expect(failure(block.replacingOccurrences(of: "length = 10", with: "length = 10mm/2"))?.message == "Unexpected '/'.")
    }

    /// Of the wrong kind, a unit is still refused, by what it is not.
    @Test func aUnitOfAnotherKindIsStillRefused() {
        let pressure = block + "Study = stress() {\n  fixture(Block, faces = [Block.Box.start])\n  load(Block, faces = [Block.Box.end], pressure = PRESSURE)\n}\n"
        #expect(failure(pressure.replacingOccurrences(of: "PRESSURE", with: "1kN"))?.message
            == "'kN' is not a unit of pressure: a pressure is written in MPa, or with a unit of its kind, as 200kPa or 40psi.")
        #expect(failure(pressure.replacingOccurrences(of: "PRESSURE", with: "1N/mm"))?.message
            == "'N/mm' is not a unit of pressure: a pressure is written in MPa, or with a unit of its kind, as 200kPa or 40psi.")
        #expect(failure(pressure.replacingOccurrences(of: "PRESSURE", with: "1MPA"))?.message
            == "'MPA' is not a unit of pressure: a pressure is written in MPa, or with a unit of its kind, as 200kPa or 40psi.")
        #expect(failure(block.replacingOccurrences(of: "length = 10", with: "length = 10kg"))?.message == "'kg' is not a unit of length.")
        #expect(failure(block.replacingOccurrences(of: "length = 10", with: "length = 1in^2"))?.message == "'in^2' is not a unit of length.")
        // A constant of Calcium's is no unit.
        #expect(failure(block.replacingOccurrences(of: "length = 10", with: "length = 5pi"))?.message == "'pi' is not a unit of length.")
        #expect(failure(pressure.replacingOccurrences(of: "PRESSURE", with: "2e"))?.message.hasPrefix("'e' is not a unit of pressure") == true)
        #expect(failure(block + "material(\"Dense\", base = \"steel\", density = 7.85g/cm^2)\n")?.message.hasPrefix("'g/cm^2' is not a unit of") == true)
    }

    /// Lengths and angles in any unit Calcium knows of their kind.
    @Test func aLengthOrAnAngleTakesAnyUnitOfItsKind() throws {
        func box(_ length: String) throws -> Double? {
            for feature in try read(block.replacingOccurrences(of: "length = 10", with: "length = \(length)")).features {
                if case let .box(box) = feature.kind { return box.length }
            }
            return nil
        }
        #expect(try box("0.4375in") == 11.1125)
        #expect(try box("0.4375inch") == 11.1125)
        #expect(try box("3mil") == 0.0762)
        #expect(try box("1ft") == 304.8)
        #expect(try box("10mm") == 10)
        #expect(try box("2500um") == 2.5)
        let turned = "Plate = body() {\n  Box = box(length = 10, width = 10, height = 10, axis = [0, 0, 1], angle = ANGLE)\n}\n"
        func angle(_ said: String) throws -> Double? {
            for feature in try read(turned.replacingOccurrences(of: "ANGLE", with: said)).features {
                if case let .box(box) = feature.kind { return box.placement.angle }
            }
            return nil
        }
        #expect(try angle("90deg") == 90)
        #expect(try angle("90°") == 90)
        #expect(try angle("0.25turn") == 90)
        #expect(abs(try #require(try angle("0.5rad")) - 0.5 * 180 / .pi) < 1e-12)
    }

    /// `volume of Screws in in^3` was dropped from the values without a
    /// word: Calcium cannot read a power of `in`, and now says so, on its
    /// line; written `inch^3`, it is read.
    @Test func aValueLineCalciumCannotReadIsSaid() throws {
        var contents = try DocumentPackage(files: [
            DocumentPackage.modelFile: Data(("@settings(defaultLengthUnit = in)\n\n" + block).utf8),
            DocumentPackage.valuesFile: Data("screw = 2 inch^3\nsmall = screw in in^3\nsmaller = screw in inch^3\n".utf8),
        ]).contents()
        let scope = try #require(contents.resolveValues().scopes[.document])
        #expect(scope.names.map(\.name) == ["screw", "smaller"])
        #expect(scope.names.last?.value == "2 inch^3")
        let problems = scope.notes.filter(\.isProblem)
        #expect(problems.map(\.line) == [1])
        #expect(problems.first?.text == "Calcium cannot read in^3, a power of inches: write inch^3.")
    }

    /// A number a millionth cannot hold is written in the fewest figures
    /// that read back as it, as Calcium writes a number: and Calcium and
    /// Cadmium read it back alike.
    @Test func anExactNumberIsWrittenAsCalciumWritesOne() throws {
        let table: [(Double, String)] = [
            (1e-4, "0.0001"), (5e-5, "5e-5"), (1.7e-8, "1.7e-8"), (-2.5e-7, "-2.5e-7"), (3e-6, "3e-6"),
            (0.000123, "0.000123"), (123.25, "123.25"), (1, "1"), (-0.0, "0"), (100, "100"),
            (2e15, "2e15"), (999_999_999_999_999, "999999999999999"), (1.5e16, "1.5e16"), (0.1, "0.1"),
        ]
        for (value, written) in table {
            #expect(ScriptNumber.exact(value) == written)
            #expect(try Calculator.value(of: written) == value, "\(written)")
        }
        #expect(ScriptNumber.exact(Float(1e-5)) == "1e-5")
        #expect(ScriptNumber.exact(Float(0.785398)) == "0.785398")
        // A contact's resistance, which was written in Swift's own way, `5e-05`.
        for (contact, written) in [(5e-5, "5e-5"), (1e-4, "0.0001"), (2.5e-6, "2.5e-6")] {
            var contents = try read(thermal.replacingOccurrences(of: "FILM", with: "10").replacingOccurrences(of: "CONTACT", with: ""))
            let index = try #require(contents.features.firstIndex { if case .thermal = $0.kind { true } else { false } })
            guard case var .thermal(study) = contents.features[index].kind else { return }
            study.contact = contact
            contents.features[index].kind = .thermal(study)
            let script = contents.script
            let said = script.components(separatedBy: "contactResistance = ").dropFirst().first?.prefix { $0 != "," && $0 != ")" }
            #expect(said.map(String.init) == written, "\(script)")
            #expect(try self.study(contact: written)?.contact == contact)
        }
    }

    /// Plain numbers that are no length or angle are of any size, and are
    /// written as they were: a study's loads, heat's, a body's film, a
    /// B-spline's weights and knots, a helix's turns.
    @Test func plainNumbersAreWrittenAsTheyWereWhateverTheirSize() throws {
        let text = block + """
        curve = sketch(on = XY) {
          e0 = bspline(poles = [[0, 0], [1, 2], [3, 2], [4, 0]], degree = 2, weights = [1, 3.5e-7, 0.7071067811865476, 1], knots = [0, 1.25e-8, 1], multiplicities = [3, 1, 3])
        }
        Push = stress(acceleration = [0, 0, -2.5e-8]) {
          fixture(Block, faces = [Block.Box.start])
          load(Block, faces = [Block.Box.end], force = [0, 1.5e-7, -123456.789012345])
          load(Block, faces = [Block.Box.end], pressure = 2.5e-9)
        }
        Shaken = vibration(damping = 0.0123456789, psd = [[20, 1.5e-9], [2000, 3e-12]]) {
          fixture(Block, faces = [Block.Box.start])
        }
        Hot = thermal(ambient = 25, boundary = surfaces, film = 4.5e-8) {
          heat(Block, power = 3.25e-9)
        }
        """
        let contents = try DocumentContents(script: text, settling: false)
        let script = contents.script
        for said in [
            "weights = [1, 3.5e-7, 0.7071067811865476, 1]", "knots = [0, 1.25e-8, 1]", "acceleration = [0, 0, -2.5e-8]",
            "force = [0, 1.5e-7, -123456.789012345]", "pressure = 2.5e-9", "damping = 0.0123456789",
            "psd = [[20, 1.5e-9], [2000, 3e-12]]", "film = 4.5e-8", "power = 3.25e-9",
        ] { #expect(script.contains(said), "\(said) in \(script)") }
        #expect(try DocumentContents(script: script, settling: false).script == script)
    }
}

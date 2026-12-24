// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A document written out as text: one statement per feature. A body is
// written whole, `Name = body(…) { … }`, where its first feature is built:
// in its braces, in the order they are built, what is done to it, each
// statement to the body as the one before left it, and the sketches, the
// datums and the solids left apart that it is made from, of which a solid
// more was done to is a body declared there. A body is built whole, and
// the history is kept in that order (`inBodyOrder`), so what names a body
// from outside is written after it and finds it finished. Only what
// differs from a default is written, lengths and angles are rounded to a
// millionth, plain numbers read back as they were (`ScriptNumber.exact`), and
// nothing in it is random, so the same document always gives the same text
// and a small change gives a small diff.

enum ScriptNumber {
    /// A length or an angle, to a millionth of a millimeter or of a
    /// degree: far below what the kernel tells apart, and enough to drop
    /// the noise a solver leaves behind. A plain number, which may be
    /// smaller than that, is written by `exact`.
    static func text(_ value: Double) -> String {
        var text = String(format: "%.6f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    static func list(_ values: [Double]) -> String {
        "[" + values.map(text).joined(separator: ", ") + "]"
    }

    /// The unit of the document being written, while one is: what a
    /// length is written in. The model's millimeters with none.
    @TaskLocal static var unit = LengthUnit.millimeter

    /// A length of the model, in millimeters, as the text writes it: in
    /// the document's unit, in the fewest figures that read back as the
    /// length written in millimeters would (`ScriptReader.millimeters`). So a
    /// document changed to another unit and back is written as it was, and
    /// what is round in the unit is written round: 6.35 mm is 0.25 in.
    static func length(_ millimeters: Double) -> String {
        let said = text(millimeters)
        guard unit != .millimeter else { return said }
        let exact = Double(said)
        return inUnit(millimeters, places: 12, read: { ScriptReader.millimeters($0, per: unit.millimeters) }) { $0 == exact }
    }

    /// A length kept as it was worked out, a camera's or a section's: in
    /// millimeters the shortest text that reads back as exactly it, and in
    /// another unit the fewest figures that do, read as
    /// `ScriptReader.exactLength` reads them, not rounded to a millionth.
    static func exactLength(_ millimeters: Double) -> String {
        guard unit != .millimeter else { return exact(millimeters) }
        let scale = unit.millimeters
        return inUnit(millimeters, places: 17, read: { $0 * scale }) { $0 == millimeters }
    }

    /// The same, of a length kept in single precision.
    static func exactLength(_ millimeters: Float) -> String {
        guard unit != .millimeter else { return exact(millimeters) }
        let scale = unit.millimeters
        return inUnit(Double(millimeters), places: 12, read: { $0 * scale }) { Float($0) == millimeters }
    }

    /// A length in the document's unit, in the fewest figures, up to so
    /// many places, whose reading is `same`; in the most if none is.
    private static func inUnit(
        _ millimeters: Double, places most: Int, read: (Double) -> Double, same: (Double) -> Bool
    ) -> String {
        let unit = Self.unit
        guard millimeters.isFinite else { return "0" }
        func figures(_ places: Int) -> String {
            var text = String(format: "%.\(places)f", unit.length(millimeters))
            if text.contains(".") {
                while text.hasSuffix("0") { text.removeLast() }
                if text.hasSuffix(".") { text.removeLast() }
            }
            return text == "-0" ? "0" : text
        }
        for places in 0...most {
            let written = figures(places)
            if let number = Double(written), same(read(number)) { return written }
        }
        return figures(most)
    }

    /// A number of a feature in the unit it is shown in (`FeatureNumber.unit`):
    /// a length's "mm" in the document's unit, "°" in degrees, and any
    /// other as it is.
    static func number(_ value: Double, unit: String) -> String {
        unit == "°" ? degrees(value) : unit == "mm" ? length(value) : exact(value)
    }

    /// Lengths, as a list: a point or a place.
    static func lengths(_ values: [Double]) -> String {
        "[" + values.map(length).joined(separator: ", ") + "]"
    }

    static func degrees(_ value: Double) -> String { text(value) + "deg" }

    /// What a size may be out by, as it is written after the size: `± 0.1`
    /// when it is the same either way, and otherwise `±[+0.1, -0.05]`, as
    /// Calcium writes one out by more one way than the other. In the unit
    /// of the number it is of: "°", a length's "mm", or none.
    static func tolerance(_ tolerance: SizeTolerance, unit: String) -> String {
        func write(_ value: Double) -> String { number(value, unit: unit) }
        return tolerance.isEven
            ? "± " + write(tolerance.upper) : "±[+\(write(tolerance.upper)), -\(write(tolerance.lower))]"
    }

    /// A number kept in single precision, a camera's, as the shortest text
    /// that reads back as exactly it. A render's picture is told from
    /// another's by its numbers (`ExportRender.key`), so one that came back
    /// a hair off would be a picture to make again every time the document
    /// was opened.
    static func exact(_ value: Float) -> String {
        guard value.isFinite else { return "0" }
        return calcium("\(value)")
    }

    /// A number as the fewest figures that read back as exactly it, for
    /// one that is no length or angle, and so may be of any size: an
    /// equation's constant, a B-spline's weight, a study's load, a
    /// material's resistivity, a camera's. Written
    /// as Calcium writes a number, plainly from 0.0001 up to 10^15 and
    /// beyond that in powers of ten, `1.7e-8`, `2e15`; so Cadmium and
    /// Calcium read it alike, and it reads back as what was written.
    static func exact(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        return calcium("\(value)")
    }

    /// The same, as a list: a force, a B-spline's weights.
    static func exactList(_ values: [Double]) -> String {
        "[" + values.map { exact($0) }.joined(separator: ", ") + "]"
    }

    /// A plain number the solver worked out, an equation's parameter: to
    /// twelve significant figures whatever its size, which is as closely
    /// as it is known, without the noise a solver leaves in the last few.
    static func solved(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        return exact(Double(String(format: "%.11e", value)) ?? value)
    }

    /// Swift's shortest text of a number, as Calcium writes one: no `.0`
    /// on a whole number, an exponent without its `+` or leading zeros,
    /// and the same places for an exponent as Calcium has.
    private static func calcium(_ shortest: String) -> String {
        var (mantissa, exponent) = (shortest, 0)
        if let e = shortest.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            mantissa = String(shortest[..<e])
            exponent = Int(shortest[shortest.index(after: e)...]) ?? 0
        }
        let negative = mantissa.hasPrefix("-")
        if negative { mantissa.removeFirst() }
        // The figures, and how many of them come before the point.
        var digits = mantissa.replacingOccurrences(of: ".", with: "")
        var point = (mantissa.firstIndex(of: ".").map { mantissa.distance(from: mantissa.startIndex, to: $0) } ?? mantissa.count)
            + exponent
        while digits.count > 1, digits.hasPrefix("0") { digits.removeFirst(); point -= 1 }
        while digits.count > 1, digits.hasSuffix("0") { digits.removeLast() }
        guard digits != "0" else { return "0" }
        let sign = negative ? "-" : ""
        // Its size is 10^(point - 1): plainly from 1e-4 to under 1e15.
        let power = point - 1
        if power < -4 || power >= 15 {
            let rest = digits.dropFirst()
            return sign + String(digits.prefix(1)) + (rest.isEmpty ? "" : "." + rest) + "e\(power)"
        }
        if point <= 0 { return sign + "0." + String(repeating: "0", count: -point) + digits }
        if point >= digits.count { return sign + digits + String(repeating: "0", count: point - digits.count) }
        let split = digits.index(digits.startIndex, offsetBy: point)
        return sign + digits[..<split] + "." + digits[split...]
    }

    /// An angle kept in radians and single precision, in degrees: the
    /// fewest figures that read back as exactly the angle it was, so that
    /// 45° is `45deg` and not seventeen figures of it.
    static func exactDegrees(_ radians: Float) -> String {
        guard radians.isFinite else { return "0deg" }
        let degrees = Double(radians) * 180 / .pi
        for places in 0...17 {
            let text = String(format: "%.\(places)f", degrees)
            if let read = Double(text), ScriptNumber.radians(read) == radians {
                return (text == "-0" ? "0" : text) + "deg"
            }
        }
        return exact(degrees) + "deg"
    }

    /// Degrees as a camera keeps an angle: what `exactDegrees` is read back by.
    static func radians(_ degrees: Double) -> Float { Float(degrees * .pi / 180) }
}

enum ScriptBlock {
    /// A block of text that is not Cadmium, after `head`: its lines set in
    /// two spaces between braces, as `Lexer.rawBlock` reads them back. An
    /// empty line stays empty.
    static func text(_ head: String, _ text: String) -> String {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        return head + " {\n" + lines.map { $0.isEmpty ? "\n" : "  \($0)\n" }.joined() + "}"
    }
}

/// What a document says it exports, as the text and `DocumentLayout` name it.
enum Exported {
    /// The model as STEP, as a FreeCAD document, and as a 3MF. A word
    /// starts with a letter, which "3mf" does not.
    static let step = "step"
    static let fcstd = "fcstd"
    static let threeMF = "threemf"
    /// The words `export(…)` takes that are no thing's name.
    static let words: Set<String> = [step, fcstd, threeMF]

    /// A thing exported, by what it is and not what it is called, so that
    /// one renamed keeps the line that exports it where it was.
    static func key(_ id: UUID) -> String { id.uuidString }
}

enum ScriptName {
    static let reserved: Set<String> = ["var", "true", "false"]

    static func startsName(_ c: Character) -> Bool { c.isLetter || c == "_" }
    private static func continuesName(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }

    /// Where the name that starts at `start` ends: words of letters,
    /// digits and `_`, with one space or one hyphen between each and the
    /// next, on one line. Nothing in Cadmium puts a word straight after a
    /// name, so a name needs no mark round it to be told from what follows.
    /// Only `var` has a number after it, `var 12`, and is a word by itself.
    static func end(in text: [Character], from start: Int) -> Int {
        var end = start
        while true {
            while end < text.count, continuesName(text[end]) { end += 1 }
            if end - start == 3, text[start..<end].elementsEqual("var") { return end }
            guard end + 1 < text.count, text[end] == " " || text[end] == "-", continuesName(text[end + 1]) else { return end }
            end += 1
        }
    }

    /// Whether a name reads as one as it stands. One that does not starts
    /// with a digit, or has something in it besides words: `1/4-20 hole`.
    static func isPlain(_ name: String) -> Bool {
        let name = Array(name)
        guard let first = name.first, startsName(first) else { return false }
        return end(in: name, from: 0) == name.count && !reserved.contains(String(name))
    }

    /// Whether a name is one word, as a piece of a sketch is called.
    static func isWord(_ name: String) -> Bool {
        isPlain(name) && name.allSatisfy(continuesName)
    }

    static func text(_ name: String) -> String { isPlain(name) ? name : "`\(name)`" }

    /// The names of the document being written, while one is
    /// (`DocumentContents.fragments`): what a feature and a face of one
    /// are named by from where the statement in hand is. With none, a
    /// name is written as the kernel has it.
    @TaskLocal static var writing: NameWriting?

    /// The feature the kernel calls `name`, as it is named from where the
    /// statement being written is.
    static func feature(_ name: String) -> String { writing?.feature(named: name) ?? text(name) }

    static func string(_ value: String) -> String {
        var out = "\""
        for c in value {
            switch c {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            case "\r": out += "\\r"
            default: out.append(c)
            }
        }
        return out + "\""
    }

    /// A face's name, which is a feature's name and what the feature called
    /// the face: `Pad.e3`.
    ///
    /// In a document being written it is the feature as it is named from
    /// where this is said, `Lid.Pad.e3` from outside the body `Lid`, each
    /// name that is not plain in backquotes.
    static func face(_ name: String) -> String {
        if let said = writing?.face(name) { return said }
        let parts = name.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        return parts.allSatisfy(isPlain) ? name : string(name)
    }

    /// A face: its name alone where that is all there is to it, and
    /// otherwise every name it carries and what tells it from the others,
    /// `face(Pad.e3, Shell.inner)` or `face(Pad.end, beside = [Slot.e2],
    /// near = [10, 5, 20])`.
    static func face(_ reference: FaceReference) -> String {
        if reference.isPlain { return face(reference.name) }
        var arguments = reference.names.map { face($0) }
        if let disambiguator = reference.disambiguator {
            if disambiguator.isOriginal { arguments.append("original = true") }
            if !disambiguator.beside.isEmpty {
                arguments.append("beside = [" + disambiguator.beside.map { face($0) }.joined(separator: ", ") + "]")
            }
            if let near = disambiguator.near {
                arguments.append("near = \(ScriptNumber.lengths([near.x, near.y, near.z]))")
            }
        }
        return "face(" + arguments.joined(separator: ", ") + ")"
    }
}

/// The sketch planes that have a name.
enum ScriptPlacement {
    /// Where something stands, as arguments: `position = …`, and `axis = …,
    /// angle = …` where it is turned. Neither where it is at the origin,
    /// unturned.
    static func arguments(_ placement: Placement) -> [String] {
        var arguments = [String]()
        if simd_length(placement.position) > 1e-12 {
            arguments.append("position = \(ScriptNumber.lengths(placement.position.array))")
        }
        if simd_length(placement.rotation.imag) > 1e-12 {
            arguments.append("axis = \(ScriptNumber.list(placement.axis.array))")
            arguments.append("angle = \(ScriptNumber.degrees(placement.angle))")
        }
        return arguments
    }
}

enum ScriptPlane: String, CaseIterable {
    case XY, XZ, YZ

    var placement: Placement {
        switch self {
        case .XY: Placement.identity
        case .XZ: Placement(axis: SIMD3(1, 0, 0), angle: 90)
        case .YZ: Placement(axis: SIMD3(1, 1, 1) / 3.0.squareRoot(), angle: 120)
        }
    }

    static func text(_ plane: Placement) -> String {
        for named in allCases {
            let frame = named.placement
            guard simd_length(plane.xAxis - frame.xAxis) < 1e-9,
                  simd_length(plane.yAxis - frame.yAxis) < 1e-9 else { continue }
            let offset = simd_dot(plane.position, frame.zAxis)
            guard simd_length(plane.position - offset * frame.zAxis) < 1e-9 else { continue }
            if abs(offset) < 1e-9 { return named.rawValue }
            return "offsetPlane(\(named.rawValue), offset = \(ScriptNumber.length(offset)))"
        }
        return framed(plane)
    }

    /// A plane that is none of those, by where it is and its two axes.
    static func framed(_ plane: Placement) -> String {
        "{ origin = \(ScriptNumber.lengths(plane.position.array)), "
            + "xAxis = \(ScriptNumber.list(plane.xAxis.array)), yAxis = \(ScriptNumber.list(plane.yAxis.array)) }"
    }

    /// A plane by where it is and the turn it is XY turned by: how one is
    /// written whose axis or angle follows a formula, which need those
    /// numbers to be written on.
    static func turned(_ plane: Placement) -> String {
        "{ origin = \(ScriptNumber.lengths(plane.position.array)), "
            + "axis = \(ScriptNumber.list(plane.axis.array)), angle = \(ScriptNumber.degrees(plane.angle)) }"
    }

    /// The origin plane, or the one offset from it, that `plane` is once
    /// it is turned back over (`Feature.Sketch.flipSides`); nil where it
    /// is none of them.
    static func turnedOver(_ plane: Placement) -> String? {
        let back = text(plane.then(.flipSides))
        return back.hasPrefix("{") ? nil : back
    }
}

/// Where a feature's statement is written, which is part of what it says.
struct ScriptPlace {
    /// In a body's braces: it is in the body's part, and what it works on
    /// is the body as it stands, `tip`, which it does not name. With no
    /// tip it is the body's first statement.
    var inBody = false
    var tip: UUID?
    /// A solid made in a body and left apart from it: `union = false`.
    var apart = false
    /// Of a fastener in a Hole feature's holes: whether they are for inch
    /// hardware, which says the standard its head and drive name.
    var inchHoles = false
    /// The first feature of a body with braces, whose look and material
    /// the body's statement says.
    var bodySays = false
}

/// One file of Cadmium as it is put together: its statements by kind,
/// which is the order they are written in.
private struct Fragment {
    /// Blocks of values: the document's, and those of parts said in no
    /// file of their own nor beside their part.
    var values = [String]()
    /// The document's own materials, a line each.
    var materials = [String]()
    /// The features, as `fragments` spaces them.
    var history = ""
    /// The order of the parts that are files of their own: `parts([…])`.
    var order: String?
    var drawings = [String]()
    var boms = [String]()
    var items = [String]()
    var renders = [String]()
    var exports = [String]()

    var isEmpty: Bool {
        values.isEmpty && materials.isEmpty && history.isEmpty && drawings.isEmpty && boms.isEmpty
            && items.isEmpty && renders.isEmpty && exports.isEmpty
    }

    /// The file's text. The history's alone says the unit the numbers of
    /// every file are in, which is the document's.
    func text(isModel: Bool) -> String {
        var out = Cadmium.header + (isModel ? "@settings(defaultLengthUnit = \(ScriptNumber.unit.symbol))\n" : "")
        // What runs over several lines stands apart; what is a line each
        // stands together, a kind to a paragraph.
        for block in values { out += "\n\(block)\n" }
        if !materials.isEmpty { out += "\n" + materials.map { $0 + "\n" }.joined() }
        out += history
        if let order { out += "\n\(order)\n" }
        for drawing in drawings { out += "\n\(drawing)\n" }
        for lines in [boms, items, renders, exports] where !lines.isEmpty {
            out += "\n" + lines.map { $0 + "\n" }.joined()
        }
        return out
    }
}

extension DocumentContents {
    /// The document as one text, with whatever it imported written out
    /// inside it: what a document is exported as, to be sent as one file.
    public var script: String {
        fragments(files: [:], inOneFile: true)[DocumentPackage.modelFile] ?? ""
    }

    /// The document as files of Cadmium, by their paths in a package: the
    /// history in `model.cadmium`, and each other thing in the file it was
    /// read from (`layout`) or else where its kind is put — a drawing in a
    /// file of its own, what is exported and the renders in one, the bills
    /// of materials in another. `inOneFile` puts all of it in the one text.
    ///
    /// A feature in `files` keeps what it has in a file of that path —
    /// its text is the caller's to keep there — and any other has it
    /// inside its statement: an import its text, a decal its picture, and
    /// a part its values in a block after it.
    func fragments(files: [UUID: String], inOneFile: Bool = false) -> [String: String] {
        // A body is written whole, so the history is first put in the
        // order that reads back as it is: it is in it already, unless
        // something changed it without saying (`inBodyOrder`).
        asWritten.written(files: files, inOneFile: inOneFile)
    }

    /// The history in the order that reads back as it is, with each
    /// fixture, load and heat in a study of its kind, whose braces it is
    /// written in. One that no study of its kind is there for is solved
    /// in nothing, and is not written.
    var asWritten: DocumentContents {
        var ordered = inBodyOrder()
        if ordered.features.contains(where: { $0.isCondition && ordered.study(of: $0) == nil }) { ordered.keepConditionsInStudies() }
        // Each under a name nothing beside it has, as it is already unless
        // something put two together without saying.
        ordered.nameApart()
        return ordered
    }

    /// Written with each thing under what it is called in its braces and
    /// named from elsewhere through what holds it (`NameWriting`).
    private func written(files: [UUID: String], inOneFile: Bool) -> [String: String] {
        writtenWithNames(files: files, inOneFile: inOneFile).text
    }

    private func writtenWithNames(files: [UUID: String], inOneFile: Bool) -> (text: [String: String], names: NameWriting) {
        let naming = nameWriting()
        let out = ScriptNumber.$unit.withValue(lengthUnit) {
            ScriptName.$writing.withValue(naming) { written(files: files, inOneFile: inOneFile, naming) }
        }
        return (out, naming)
    }

    /// What the document's text calls each feature, as `script` and a
    /// saved document have it: found by writing it, less what it imports.
    public var textNames: TextNames {
        let imports = Dictionary(
            features.compactMap { feature -> (UUID, String)? in
                if case .step = feature.kind { return (feature.id, "") }
                if case .mesh = feature.kind { return (feature.id, "") }
                return nil
            },
            uniquingKeysWith: { first, _ in first }
        )
        return TextNames(naming: asWritten.writtenWithNames(files: imports, inOneFile: true).names, unit: lengthUnit)
    }

    private func written(files: [UUID: String], inOneFile: Bool, _ naming: NameWriting) -> [String: String] {
        let model = DocumentPackage.modelFile
        let nameLayout = self.nameLayout
        /// The braces a feature's statement is written in, among the names'.
        func scope(_ id: UUID) -> Int { naming.scopes[nameLayout.home[id] ?? .document] ?? 0 }
        func name(_ id: UUID?) -> String { id.flatMap { naming.feature($0) } ?? "missing" }
        /// What a thing is written under, without backticks: what a
        /// drawing is titled for.
        func plainName(_ id: UUID?) -> String { id.flatMap { naming.written($0) } ?? "missing" }

        /// The file a thing is said in.
        func home(_ item: DocumentLayout.Item, _ standard: String) -> String {
            if inOneFile { return model }
            if let home = layout.homes[item], Cadmium.isFile(home) { return home }
            return standard
        }
        var texts = [model: Fragment()]

        // The document's values are a file of their own unless they were
        // read from a block, or there is one text for everything.
        if !values.isEmpty, inOneFile || layout.homes[.values].map(Cadmium.isFile) == true {
            texts[home(.values, model), default: Fragment()].values.append(ScriptBlock.text("values", values))
        }

        // A material of the document's own is a file named after it, with
        // what it says and no more.
        for material in writtenMaterials {
            texts[home(.material(material.id), material.standardPath), default: Fragment()].materials.append(material.script)
        }

        func named(_ name: String, _ call: String, _ arguments: [String]) -> String {
            "\(ScriptName.text(name)) = \(call)(" + arguments.joined(separator: ", ") + ")"
        }
        // A body is written whole, in braces, where its first statement
        // comes: built up of more than one feature, or named, or standing
        // somewhere of its own, or started from another's solid, or with
        // something in it beside the sketches it is made from. One
        // primitive, import or sweep with nothing done to it is a statement
        // on its own, and so is whatever is in no body. What is in a body
        // is all that `bodyMembership` puts there, in the order of the
        // history; of that, what is not built onto the body's solid is a
        // sketch or a datum, or a solid left apart: said so where it is
        // made, `union = false`, or where more was done to it or it has a
        // name, a body declared there in braces of its own (`bodyLayout`).
        let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let position = Dictionary(features.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let bodyLayout = self.bodyLayout
        let braced = bodyLayout.braced
        // What is in each body's braces, a body made in it with what is
        // in that one's among them.
        var members = [UUID: [Feature]]()
        for feature in features {
            guard let base = bodyLayout.blockOf[feature.id] else { continue }
            let outer = bodyLayout.within[base]
            for block in [outer, base].compactMap({ $0 }) { members[block, default: []].append(feature) }
        }

        // Each STEP text written inside a statement, with its feature: a
        // later piece of the same file names that one rather than holding
        // megabytes of it again. Pieces share one text, so the comparison
        // is of where it is kept.
        var inline = [(text: String, feature: UUID)]()
        /// One feature's statement, `Name = kind(…)`, with a part's values
        /// in a block after it where they are kept there.
        var ownValues = [UUID: String]()
        func statement(_ given: Feature, _ placed: ScriptPlace) -> String {
            var feature = given
            var place = placed
            if case let .fastener(fastener) = feature.kind, let holes = fastener.holes,
               let drilled = features.first(where: { $0.name == holes.hole }), case let .hole(hole) = drilled.kind {
                place.inchHoles = hole.isInch
            }
            // Under what it is written as, which is what it is called
            // unless it says so; and what it names is named from here.
            let written = naming.written(feature.id) ?? feature.name
            feature.name = written
            naming.from = scope(feature.id)
            var sameFileAs: UUID?
            if case var .step(step) = feature.kind {
                if files[feature.id] == nil {
                    sameFileAs = inline.first { $0.text == step.text }?.feature
                    if sameFileAs == nil { inline.append((step.text, feature.id)) }
                }
                // Only what came before it in the history is what it was
                // made from: a sketch on its own faces is not.
                let own = position[feature.id] ?? 0
                step.madeFrom.removeAll { (position[$0] ?? .max) >= own }
                feature.kind = .step(step)
            }
            // A pattern of bodies names the body it repeats by the body's
            // name, where the body is written in braces under one.
            let body = feature.repeatedBody.flatMap { naming.body($0) }
            // So does what anchors a body, and what locks two.
            let whole: [UUID] = feature.mate.map { mate in
                switch mate.kind {
                case .anchored: [mate.held.of].compactMap { $0 }
                case .locked: [mate.held.of, mate.target.of].compactMap { $0 }
                default: []
                }
            } ?? []
            let named = { (id: UUID?) -> String in
                if let body, id == feature.repeatedBody { return body }
                if let id, whole.contains(id), let called = naming.body(id) { return called }
                return name(id)
            }
            let text = feature.script(
                named, stepPath: files[feature.id], sameFileAs: sameFileAs, place: place,
                part: { id in naming.part(id) ?? "missing" }
            )
            // A part's values with no file of their own are a block in
            // the part's braces, where they need not say whose they are.
            if case let .part(part) = feature.kind, !part.values.isEmpty, files[feature.id] == nil {
                ownValues[feature.id] = ScriptBlock.text("values", part.values)
            }
            return "\(ScriptName.text(written)) = \(text)"
        }
        /// A body's statement: what it is called, where it stands in its
        /// part and the part, the solid of another it starts from, and in
        /// its braces all that is in it. One made in another is written in
        /// that one's braces, and is where that one is.
        func block(_ body: FeatureBody, _ first: Feature) -> String {
            let isInner = bodyLayout.within[body.base] != nil
            var arguments = isInner ? [] : ScriptPlacement.arguments(first.bodyPlacement ?? .identity)
            // What it says of itself is said beside it, outside its braces.
            naming.from = naming.scopes[nameLayout.parent[.body(body.base)] ?? .document] ?? 0
            if let from = first.target { arguments.append("from = \(name(from))") }
            arguments += first.bodyArguments
            var out = named(naming.writtenBody(body.base) ?? Self.called(body, first), "body", arguments) + " {\n"
            let chain = Set(body.features)
            var tip = first.target
            var afterBlock = true
            var isFirst = true
            // Its own values first, where they need not say whose they are.
            if let values = first.bodyValues, !values.isEmpty {
                out += ScriptBlock.text("values", values).split(separator: "\n", omittingEmptySubsequences: false)
                    .map { $0.isEmpty ? "\n" : "  \($0)\n" }.joined()
                afterBlock = true
                isFirst = false
            }
            // An empty body says nothing of itself in its braces.
            for member in members[body.base] ?? [] where !member.isEmptyBody {
                let text: String
                var isMade = false
                if let inner = bodyLayout.blockOf[member.id], inner != body.base {
                    // A body made in this one, whole, where the first of
                    // it comes.
                    guard members[inner]?.first?.id == member.id, let made = braced[inner], let start = byID[inner] else { continue }
                    text = block(made, start)
                    isMade = true
                } else {
                    var place = ScriptPlace(inBody: true, tip: tip)
                    // What shows solids again makes none to leave apart.
                    place.apart = !chain.contains(member.id) && member.startsSolid && !member.showsAgain
                    place.bodySays = member.id == body.base
                    text = statement(member, place)
                }
                let isBlock = text.contains("\n")
                if isBlock || afterBlock, !isFirst { out += "\n" }
                // The empty lines of a body made in this one stand between
                // its statements, and stay empty.
                out += text.split(separator: "\n", omittingEmptySubsequences: false)
                    .map { isMade && $0.isEmpty ? "\n" : "  \($0)\n" }.joined()
                afterBlock = isBlock
                isFirst = false
                if chain.contains(member.id) { tip = member.id }
            }
            return out + "}"
        }
        // What is written at the top, and in each part's braces: a part
        // holds all that is in it, a part in it among them, each where it
        // comes in the history. Nothing says the part it is in.
        // A study holds what it is solved with the same way: its fixtures
        // and loads, or its heat, in its braces.
        let parts = Set(features.filter(\.isPart).map(\.id))
        let studies = Set(features.filter(\.isStudyHead).map(\.id))
        var top = [(feature: Feature, text: String)]()
        var held = [UUID: [(feature: Feature, text: String)]]()
        for feature in features {
            let text: String
            var container = feature.container
            if let base = bodyLayout.top(feature.id), let body = braced[base] {
                // The whole body, where the first of it comes.
                guard members[base]?.first?.id == feature.id, let first = byID[base] else { continue }
                text = block(body, first)
                container = first.container
            } else {
                text = statement(feature, ScriptPlace())
            }
            if let study = feature.inStudy, feature.isCondition, studies.contains(study) {
                held[study, default: []].append((feature, text))
            } else if feature.isCondition {
                // In no study, it is solved in nothing.
                continue
            } else if let container, parts.contains(container), container != feature.id {
                held[container, default: []].append((feature, text))
            } else {
                top.append((feature, text))
            }
        }
        /// Statements one after another, an empty line round each that
        /// has lines of its own.
        func lines(_ items: [(feature: Feature, text: String)], _ seen: Set<UUID>) -> String {
            var out = ""
            var afterBlock = true
            for (index, item) in items.enumerated() {
                var text = item.text
                let inner = seen.contains(item.feature.id) ? [] : held[item.feature.id] ?? []
                if !inner.isEmpty || ownValues[item.feature.id] != nil {
                    // The part's own line, and in its braces its values,
                    // where they are a block, and then what is in it.
                    var within = lines(inner, seen.union([item.feature.id]))
                    if let values = ownValues[item.feature.id] {
                        within = values + "\n" + (within.isEmpty ? "" : "\n") + within
                    }
                    text += " {\n" + within.dropLast().split(separator: "\n", omittingEmptySubsequences: false)
                        .map { $0.isEmpty ? "\n" : "  \($0)\n" }.joined() + "}"
                }
                let isBlock = text.contains("\n")
                if isBlock || afterBlock, index > 0 || seen.isEmpty { out += "\n" }
                out += text + "\n"
                afterBlock = isBlock
            }
            return out
        }
        // Parts that are each in the other have no braces to be in.
        var reached = Set<UUID>()
        func reach(_ items: [(feature: Feature, text: String)]) {
            for item in items where reached.insert(item.feature.id).inserted { reach(held[item.feature.id] ?? []) }
        }
        reach(top)
        for feature in features where parts.contains(feature.id) && !reached.contains(feature.id) {
            for item in held[feature.id] ?? [] where !reached.contains(item.feature.id) { top.append(item) }
        }
        // A part in no other is a file of its own, named after it; what
        // is in no part is the model's. Either is written back to another
        // file it was read from.
        var partPaths = Set(([model] + layout.homes.values).map(DocumentPackage.folded))
        var filed = [(path: String, items: [(feature: Feature, text: String)])]()
        for item in top {
            var path = model
            if !inOneFile {
                if let kept = layout.homes[.history(item.feature.id)], Cadmium.isFile(kept),
                   !((item.feature.isPart || item.feature.isStudyHead) && kept == model) {
                    path = kept
                } else if item.feature.isStudyHead {
                    // A study is a file of its own too, named after it.
                    path = DocumentPackage.path(
                        in: DocumentPackage.studiesFolder, named: DocumentPackage.fileName(item.feature.label),
                        extension: Cadmium.fileExtension, apartFrom: &partPaths
                    )
                } else if item.feature.isPart {
                    path = DocumentPackage.path(
                        in: DocumentPackage.partsFolder, named: DocumentPackage.fileName(item.feature.label),
                        extension: Cadmium.fileExtension, apartFrom: &partPaths
                    )
                }
            }
            if let at = filed.firstIndex(where: { $0.path == path }) {
                filed[at].items.append(item)
            } else {
                filed.append((path, [item]))
            }
        }
        for (path, items) in filed { texts[path, default: Fragment()].history = lines(items, []) }
        // Read back, the parts' files come in the order of their paths.
        // Where the parts are in another, the model says which.
        let asWritten = top.filter(\.feature.isPart).map(\.feature.id)
        let asRead = (filed.filter { $0.path != model }.sorted { DocumentPackage.readsBefore($0.path, $1.path) } + filed.filter { $0.path == model })
            .flatMap { $0.items.filter(\.feature.isPart).map(\.feature.id) }
        // The rest is said outside every part and body.
        naming.from = 0
        if asWritten != asRead {
            texts[model, default: Fragment()].order = "parts([" + asWritten.map(name).joined(separator: ", ") + "])"
        }

        // A drawing is a file named after it, unless it was read from
        // another. `Sheet` and `sheet` are two drawings and, where the
        // volume makes nothing of case, one file: the second is
        // `sheet-2`, as an import's file is.
        var paths = Set(([model, DocumentPackage.exportsFile, DocumentPackage.bomFile] + layout.homes.values)
            .map(DocumentPackage.folded))
        for drawing in drawings {
            var kept = home(.drawing(drawing.id), "")
            if kept.isEmpty {
                kept = DocumentPackage.path(
                    in: Drawing.folder, named: drawing.fileName, extension: Cadmium.fileExtension, apartFrom: &paths
                )
            }
            texts[kept, default: Fragment()].drawings.append(
                "\(ScriptName.text(drawing.name)) = " + drawing.script(
                    name, shown: plainName, drawn: { naming.bodyOf[$0].flatMap { naming.writtenBody($0) } },
                    written: { naming.part($0) ?? "missing" }
                )
            )
        }

        let bills = boms.pruned(for: self)
        var exported = [(what: String, key: String)]()
        if exports.step { exported.append((Exported.step, Exported.step)) }
        if exports.fcstd { exported.append((Exported.fcstd, Exported.fcstd)) }
        if exports.threeMF { exported.append((Exported.threeMF, Exported.threeMF)) }
        for drawing in drawings where exports.drawings.contains(drawing.name) {
            // One called what `export` has a meaning of its own for says
            // what it is.
            let what = (Exported.words.contains(drawing.name) ? "drawing = " : "") + ScriptName.text(drawing.name)
            // A PDF, unless it says otherwise.
            let format = exports.format(ofDrawing: drawing.name)
            exported.append((what + (format == .pdf ? "" : ", format = \(format.rawValue)"), Exported.key(drawing.id)))
        }
        for bom in bills.lists {
            let name = naming.freeOutside(bom.name, else: "Bill of Materials")
            texts[home(.bom(bom.id), DocumentPackage.bomFile), default: Fragment()].boms.append(
                named(name, "bom", bom.scriptArguments)
            )
            if exports.boms.contains(bom.name) {
                exported.append((ScriptName.text(name), Exported.key(bom.id)))
            }
        }
        /// What an item is kept by, as it is written: a fastener's key in
        /// quotes, and a body by its name, or by its first feature where it
        /// is written without one, as that is named from outside
        /// everything; with what a variant of it changes after.
        func item(_ key: String) -> [String] {
            guard !key.hasPrefix(BOMItem.fastenerPrefix) else { return [ScriptName.string(key)] }
            let first = BOMItem.featureName(inKey: key)
            let variant = key.dropFirst(first.count)
            let body = naming.kernels[first].flatMap { naming.body($0, from: 0) }
            return [body ?? naming.feature(named: first, from: 0)]
                + (variant.isEmpty ? [] : ["variant = \(ScriptName.string(String(variant.dropFirst().dropLast())))"])
        }
        // In the order of what they are written by, which is the same
        // however the kernel numbers the features.
        let items = bills.items.filter { !$0.value.isEmpty }.map { (key: $0.key, said: item($0.key), info: $0.value) }
        for (key, said, info) in items.sorted(by: { ($0.said.joined(), $0.key) < ($1.said.joined(), $1.key) }) {
            texts[home(.item(key), DocumentPackage.bomFile), default: Fragment()].items.append(
                "item(" + (said + info.scriptArguments).joined(separator: ", ") + ")"
            )
        }
        for render in exports.renders {
            let name = naming.freeOutside(render.name, else: "Render")
            texts[home(.render(render.id), DocumentPackage.exportsFile), default: Fragment()].renders.append(
                named(name, "render", render.scriptArguments)
            )
            // A render not ticked is one nothing exports.
            if render.isEnabled { exported.append((ScriptName.text(name), Exported.key(render.id))) }
        }
        for (what, key) in exported {
            texts[home(.export(key), DocumentPackage.exportsFile), default: Fragment()].exports.append("export(\(what))")
        }
        if exports.updatesOnClose || exports.keepsUpdated {
            let when = (exports.updatesOnClose ? ["onClose = true"] : []) + (exports.keepsUpdated ? ["onChange = true"] : [])
            texts[home(.updating, DocumentPackage.exportsFile), default: Fragment()].exports.append(
                "updateExports(" + when.joined(separator: ", ") + ")"
            )
        }

        var out = [String: String]()
        for (path, fragment) in texts where path == model || !fragment.isEmpty {
            out[path] = fragment.text(isModel: path == model)
        }
        return out
    }
}

extension BillOfMaterials {
    /// What a bill of materials says of itself, where it is not what one
    /// says by default: `Parts = bom(of = Fixture, categories = [hardware], build = 10)`.
    var scriptArguments: [String] {
        func list(_ categories: Set<BOMCategory>) -> String {
            "[" + categories.sorted { $0.order < $1.order }.map(\.rawValue).joined(separator: ", ") + "]"
        }
        let standard = BillOfMaterials(name: "")
        var arguments = [String]()
        if let scope { arguments.append("of = \(ScriptName.feature(scope))") }
        if categories != standard.categories { arguments.append("categories = \(list(categories))") }
        if !filter.isEmpty { arguments.append("filter = \(ScriptName.string(filter))") }
        if buildQuantity != 1 { arguments.append("build = \(buildQuantity)") }
        if layout != .flattened { arguments.append("layout = \(layout.rawValue)") }
        if marginPercent != 0 { arguments.append("margin = \(ScriptNumber.exact(marginPercent))") }
        if marginMinimum != 0 { arguments.append("marginMinimum = \(marginMinimum)") }
        if marginCategories != standard.marginCategories { arguments.append("marginOn = \(list(marginCategories))") }
        if !showsCost { arguments.append("cost = false") }
        if !mergesCopies { arguments.append("mergeCopies = false") }
        if !countsHidden { arguments.append("includeHidden = false") }
        return arguments
    }
}

extension BOMItemInfo {
    /// What is said of an item, after its key: `item(Pad, partNumber =
    /// "TL-1001", vendor = "Xometry", cost = 12.5)`.
    var scriptArguments: [String] {
        var arguments = [String]()
        if let category { arguments.append("category = \(category.rawValue)") }
        if isExcluded { arguments.append("excluded = true") }
        if !partNumber.isEmpty { arguments.append("partNumber = \(ScriptName.string(partNumber))") }
        if !description.isEmpty { arguments.append("description = \(ScriptName.string(description))") }
        if !vendor.isEmpty { arguments.append("vendor = \(ScriptName.string(vendor))") }
        if let unitCost { arguments.append("cost = \(ScriptNumber.exact(unitCost))") }
        if let currency, !currency.isEmpty { arguments.append("currency = \(ScriptName.string(currency))") }
        if let packSize { arguments.append("pack = \(packSize)") }
        return arguments
    }
}

extension ExportRender {
    /// The camera and the picture, where they are not what a render has by
    /// default: `Hero = render(azimuth = 45deg, elevation = 35.264deg, size
    /// = [2048, 2048])`. The camera's numbers are written so as to read
    /// back exactly: see `ScriptNumber.exact`.
    var scriptArguments: [String] {
        var arguments = [
            "azimuth = \(ScriptNumber.exactDegrees(azimuth))", "elevation = \(ScriptNumber.exactDegrees(elevation))",
        ]
        if roll != 0 { arguments.append("roll = \(ScriptNumber.exactDegrees(roll))") }
        if zoom != 1 { arguments.append("zoom = \(ScriptNumber.exact(zoom))") }
        if let target, target.count == 3 {
            arguments.append("target = [" + target.map(ScriptNumber.exactLength).joined(separator: ", ") + "]")
        }
        if let fitRadius { arguments.append("fitRadius = \(ScriptNumber.exactLength(fitRadius))") }
        if projection == "orthographic" { arguments.append("orthographic = true") }
        if style != "shaded" { arguments.append("style = \(ScriptName.text(style))") }
        if isRayTraced { arguments.append("rayTraced = true") }
        if !isLight { arguments.append("dark = true") }
        if width != 1920 || height != 1080 { arguments.append("size = [\(width), \(height)]") }
        if fieldOfView != Self.standardFieldOfView { arguments.append("fieldOfView = \(ScriptNumber.exact(fieldOfView))deg") }
        if isLocked { arguments.append("locked = true") }
        if isFreeform { arguments.append("freeform = true") }
        return arguments
    }
}

extension Feature {
    /// What it says of its body: how the body is drawn and gives off heat,
    /// and what it is made of. Written on the body's statement where the
    /// body has braces, and on its first feature where it has none.
    var bodyArguments: [String] {
        var arguments = [String]()
        if let color {
            let bytes = [color.x, color.y, color.z].map { Double($0) * 255 }
            if bytes.allSatisfy({ abs($0 - $0.rounded()) < 1e-3 && (0...255).contains($0) }) {
                arguments.append("color = \"#" + bytes.map { String(format: "%02x", Int($0.rounded())) }.joined() + "\"")
            } else {
                arguments.append("color = \(ScriptNumber.list([color.x, color.y, color.z].map(Double.init)))")
            }
        }
        // A decal's own opacity is the picture's, among its arguments.
        if let opacity, !isDecal { arguments.append("opacity = \(ScriptNumber.text(opacity))") }
        if let material { arguments.append("material = \(ScriptName.string(material.scriptName))") }
        if let emissivity { arguments.append("emissivity = \(ScriptNumber.exact(emissivity))") }
        if let film { arguments.append("film = \(ScriptNumber.exact(film))") }
        return arguments
    }

    /// What every feature can say about itself, after its own arguments.
    private func commonArguments(_ named: (UUID?) -> String, _ place: ScriptPlace) -> [String] {
        var arguments = [String]()
        if place.apart { arguments.append("union = false") }
        if isHidden { arguments.append("hidden = true") }
        if isShown, isSketch { arguments.append("shown = true") }
        if isSuppressed { arguments.append("suppressed = true") }
        // What a body says is on its statement where it has one.
        if !place.bodySays { arguments += bodyArguments }
        return arguments
    }

    /// Its statement, with what its numbers follow and what they may be
    /// out by written on them: `radius = var 30 <= holes / 2`,
    /// `length = 10 ± 0.1`. A number its statement would leave out, for
    /// being what it is anyway, is written for them to be on. See
    /// ScriptFormulas.swift.
    ///
    /// `part` is what a study, a fixture, a load or heat writes a part as:
    /// a body as it ends up by the body's name, anything else by its own.
    fileprivate func script(
        _ name: (UUID?) -> String, stepPath: String?, sameFileAs: UUID? = nil, place: ScriptPlace = ScriptPlace(),
        part written: ((UUID) -> String)? = nil
    ) -> String {
        let plain = plainScript(name, stepPath: stepPath, sameFileAs: sameFileAs, place: place, part: written)
        // One that only follows the number's calculation is worked out
        // again from it, and is not written.
        let tolerances = tolerances.compactMapValues(\.written)
        guard !formulas.isEmpty || !tolerances.isEmpty else { return plain }
        let numbers = self.numbers
        func text(_ number: FeatureNumber) -> String {
            ScriptNumber.number(number.value, unit: number.unit)
        }
        let placed = Set(formulas.keys).union(tolerances.keys).sorted().compactMap { key -> ScriptFormulas.Placed? in
            guard let number = numbers.first(where: { $0.key == key }), let first = number.paths.first else { return nil }
            // What is written where the statement has left it out: itself,
            // or the list it is one of.
            var missing: String?
            if first.count == 1, case let .label(label) = first[0] {
                missing = "\(label) = \(text(number))"
            } else if first.count == 2, case let .label(label) = first[0], case .index = first[1] {
                let items = numbers.compactMap { other -> (Int, String)? in
                    guard let path = other.paths.first, path.count == 2, path[0] == .label(label),
                          case let .index(index) = path[1] else { return nil }
                    return (index, text(other))
                }.sorted { $0.0 < $1.0 }
                missing = "\(label) = [" + items.map(\.1).joined(separator: ", ") + "]"
            }
            return ScriptFormulas.Placed(
                paths: number.paths, formula: formulas[key],
                tolerance: tolerances[key].map { ScriptNumber.tolerance($0, unit: number.unit) }, missing: missing
            )
        }
        return ScriptFormulas.placing(placed, in: plain).text
    }

    /// Its statement with no formulas written.
    private func plainScript(
        _ name: (UUID?) -> String, stepPath: String?, sameFileAs: UUID? = nil, place: ScriptPlace = ScriptPlace(),
        part written: ((UUID) -> String)? = nil
    ) -> String {
        func part(_ id: UUID) -> String { written?(id) ?? name(id) }
        /// What a fixture, a load or heat is on: each part, and after it
        /// `faces = […]` where it is only some of its faces.
        /// The faces are the part's own, and are said as in its braces
        /// where it has them.
        func loaded(_ on: [Loaded]) -> [String] {
            on.flatMap { loaded -> [String] in
                let named = part(loaded.part)
                guard !loaded.faces.isEmpty else { return [named] }
                let naming = ScriptName.writing
                let outside = naming?.from
                if let naming, let inside = naming.opened(by: loaded.part) { naming.from = inside }
                defer { if let naming, let outside { naming.from = outside } }
                return [named, "faces = [" + loaded.faces.map(ScriptName.face).joined(separator: ", ") + "]"]
            }
        }
        /// The parts a study is of, where it is not of them all.
        func studied(_ parts: [UUID]) -> [String] {
            let named = parts.map { part($0) }.filter { $0 != "missing" }
            return named.isEmpty ? [] : ["of = [" + named.joined(separator: ", ") + "]"]
        }
        func call(_ function: String, _ arguments: [String]) -> String {
            "\(function)(" + (arguments + commonArguments(name, place)).joined(separator: ", ") + ")"
        }
        /// The solid it works on, where that has to be named: in a body's
        /// braces it is the body as it stands, and goes unnamed. A body's
        /// first statement names the solid of another that it starts from.
        func on(_ target: UUID) -> [String] {
            // A pattern of bodies names the body it repeats wherever it
            // is written, the body it is in too.
            place.inBody && place.tip == target && !isPatternOfBodies ? [] : [name(target)]
        }
        /// What a swept sketch is called: by what it does to its body.
        func swept(_ function: String, _ operation: SolidOperation) -> String {
            operation == .cut ? function + "Cut" : function
        }
        /// Whether a formula or a tolerance is kept for any of its numbers
        /// of these titles: such a number is written whatever it is, to
        /// carry it.
        func follows(_ titles: String...) -> Bool {
            titles.contains { formulas[Feature.formulaKey($0)] != nil || tolerances[Feature.formulaKey($0)]?.written != nil }
        }
        func placed(_ placement: Placement) -> [String] {
            var arguments = [String]()
            if simd_length(placement.position) > 1e-12
                || follows("Placement Position X", "Placement Position Y", "Placement Position Z") {
                arguments.append("position = \(ScriptNumber.lengths(placement.position.array))")
            }
            if simd_length(placement.rotation.imag) > 1e-12
                || follows("Placement Axis X", "Placement Axis Y", "Placement Axis Z", "Placement Angle") {
                arguments.append("axis = \(ScriptNumber.list(placement.axis.array))")
                arguments.append("angle = \(ScriptNumber.degrees(placement.angle))")
            }
            return arguments
        }
        /// How a move or a binder carries its solid, as it was said: a turn,
        /// then `by`, or `from` and `to`. An axis along one of the model's
        /// is named.
        func moved(_ motion: Feature.Motion) -> [String] {
            var arguments = [String]()
            func point(_ label: String, _ point: SIMD3<Double>) -> String {
                "\(label) = " + (point == .zero ? "ORIGIN" : ScriptNumber.lengths(point.array))
            }
            if let from = motion.from, let to = motion.to { arguments += [point("from", from), point("to", to)] }
            if motion.turns || follows("Axis X", "Axis Y", "Axis Z", "Angle") {
                let axis = ["X", "Y", "Z"].indices.first { index in
                    motion.axis == SIMD3((0..<3).map { $0 == index ? 1.0 : 0.0 }) && !follows("Axis X", "Axis Y", "Axis Z")
                }
                arguments.append("axis = " + (axis.map { ["X", "Y", "Z"][$0] } ?? ScriptNumber.list(motion.axis.array)))
                arguments.append("angle = \(ScriptNumber.degrees(motion.angle))")
                if let about = motion.about, motion.from == nil { arguments.append(point("about", about)) }
            }
            if motion.from == nil, simd_length(motion.by) > 1e-12 || follows("By X", "By Y", "By Z") {
                arguments.append("by = \(ScriptNumber.lengths(motion.by.array))")
            }
            return arguments
        }
        func length(_ label: String, _ value: Double) -> String { "\(label) = \(ScriptNumber.length(value))" }
        /// One face of a lens, `label`: its radius where it is not flat or
        /// `isSaid`, and what makes it aspheric where it is.
        func face(_ label: String, _ face: Feature.LensFace, isSaid: Bool) -> [String] {
            var arguments = [String]()
            if isSaid || face.radius != 0 { arguments.append(length(label, face.radius)) }
            if face.conic != 0 || follows(label + " Conic") { arguments.append("\(label)Conic = \(ScriptNumber.exact(face.conic))") }
            if !face.aspheric.isEmpty { arguments.append("\(label)Aspheric = \(ScriptNumber.exactList(face.aspheric))") }
            return arguments
        }
        /// The regions of its sketch a profile feature uses, where not all.
        func regions(_ ids: [SketchRegionID]) -> [String] {
            ids.isEmpty ? [] : ["regions = [" + ids.map(\.description).joined(separator: ", ") + "]"]
        }
        func faces(_ names: [FaceReference]) -> String {
            "faces = [" + names.map(ScriptName.face).joined(separator: ", ") + "]"
        }
        /// What a Mirrored or a pattern repeats: a list of features, onto
        /// the body as it stands, or with none that body whole.
        func repeating(_ sources: [UUID], onto target: UUID, whole: Bool) -> [String] {
            on(target) + (whole ? [] : ["[" + sources.map(name).joined(separator: ", ") + "]"])
        }

        func blend(_ function: String, _ size: String, _ blend: Blend) -> String {
            let edges = blend.edges.map { edge in
                "edge(\(ScriptName.face(edge.a)), \(ScriptName.face(edge.b))"
                    + (edge.exact ? "" : ", exact = false") + ")"
            }
            let listed = edges.count < 2
                ? "[" + edges.joined() + "]"
                : "[\n" + edges.map { "  \($0),\n" }.joined() + "]"
            // Of whole faces, `faces = [Pad.end]`: every edge round them.
            // The edges listed besides follow, and with faces and none
            // listed there are no `edges` to write.
            var taken = blend.faces.isEmpty ? [] : [faces(blend.faces)]
            if blend.faces.isEmpty || !edges.isEmpty { taken.append("edges = \(listed)") }
            var arguments = on(blend.target) + [length(size, blend.size)]
            if let angle = blend.angle {
                arguments.append("angle = \(ScriptNumber.degrees(angle))")
            } else if let second = blend.secondSize {
                arguments.append(length("secondLength", second))
            }
            // What sets the blend off from one of a single size, under the
            // size's own word: `radii`, `endRadius`; `lengths`, `endLength`.
            let word = size == "radius" ? "Radius" : "Length"
            if let sizes = blend.sizes { arguments.append("\(size == "radius" ? "radii" : "lengths") = \(ScriptNumber.lengths(sizes))") }
            if let end = blend.endSize { arguments.append(length("end\(word)", end)) }
            if let end = blend.endSecondSize { arguments.append(length("endSecondLength", end)) }
            if let rho = blend.rho { arguments.append("rho = \(ScriptNumber.exact(rho))") }
            if let middle = blend.middleRadius { arguments.append(length("middleRadius", middle)) }
            if let setback = blend.setback { arguments.append(length("setback", setback)) }
            return call(function, arguments + taken)
        }

        switch kind {
        case let .box(box):
            return call("box", [
                length("length", box.length), length("width", box.width), length("height", box.height),
            ] + placed(box.placement))
        case let .cylinder(cylinder):
            return call("cylinder", [
                length("radius", cylinder.radius), length("height", cylinder.height),
            ] + placed(cylinder.placement))
        case let .sphere(sphere):
            return call("sphere", [length("radius", sphere.radius)] + placed(sphere.placement))
        case let .cone(cone):
            return call("cone", [
                length("bottomRadius", cone.bottomRadius), length("topRadius", cone.topRadius),
                length("height", cone.height),
            ] + placed(cone.placement))
        case let .torus(torus):
            return call("torus", [
                length("majorRadius", torus.majorRadius), length("minorRadius", torus.minorRadius),
            ] + placed(torus.placement))
        case let .wedge(wedge):
            // Each bound written where it is not what a new wedge has.
            let fresh = Feature.Wedge()
            let bounds: [(String, KeyPath<Feature.Wedge, Double>)] = [
                ("xMin", \.xMin), ("yMin", \.yMin), ("zMin", \.zMin), ("xMax", \.xMax), ("yMax", \.yMax),
                ("zMax", \.zMax), ("x2Min", \.x2Min), ("z2Min", \.z2Min), ("x2Max", \.x2Max), ("z2Max", \.z2Max),
            ]
            return call("wedge", bounds.compactMap { label, path in
                wedge[keyPath: path] == fresh[keyPath: path] ? nil : length(label, wedge[keyPath: path])
            } + placed(wedge.placement))
        case let .ellipsoid(ellipsoid):
            return call("ellipsoid", [
                length("xRadius", ellipsoid.xRadius), length("yRadius", ellipsoid.yRadius),
                length("zRadius", ellipsoid.zRadius),
            ] + placed(ellipsoid.placement))
        case let .polyhedron(solid):
            return call(solid.shape.rawValue, [length("edge", solid.edge)] + placed(solid.placement))
        case let .fastener(fastener) where fastener.holes != nil:
            // In a Hole feature's holes, which size it: its head, unless
            // a socket head cap screw's, or its standard where it is not a
            // head's own; what is with it, where there is anything.
            guard let holes = fastener.holes else { return "" }
            var arguments = [ScriptName.feature(holes.hole)]
            let found = FastenerCatalog.standard(fastener.standard)
            if let found, let head = FastenerHead.of(found.id), found.isInch == place.inchHoles,
               head.standard(drive: found.drive, inch: found.isInch) == found.id {
                // Its head and drive say it, in holes for metric or inch
                // hardware as it is: the drive where it is not the head's
                // usual one.
                if head != .socket { arguments.append("head = \(head.rawValue)") }
                if found.id != head.standard(inch: found.isInch) { arguments.append("drive = \(found.drive.rawValue)") }
            } else {
                arguments.append("standard = \(ScriptName.string(found?.id ?? fastener.standard))")
            }
            if found?.shape.hasLength ?? true {
                // An inch screw's length in inches.
                arguments.append(found?.isInch == true
                    ? "length = \(ScriptNumber.text(fastener.length / 25.4))in" : length("length", fastener.length))
            }
            if holes.washer { arguments.append("washer = " + (holes.washerStandard.map(ScriptName.string) ?? "true")) }
            if holes.lockWasher { arguments.append("lockWasher = true") }
            if holes.offset != 0 { arguments.append(length("offset", holes.offset)) }
            if let nut = holes.nut {
                var fields = [String]()
                if let standard = nut.standard { fields.append("standard = \(ScriptName.string(standard))") }
                if nut.washer { fields.append("washer = " + (nut.washerStandard.map(ScriptName.string) ?? "true")) }
                if nut.lockWasher { fields.append("lockWasher = true") }
                if let depth = nut.depth { fields.append(length("depth", depth)) }
                // The usual nut is true, and another its standard, unless
                // there is more to say of it.
                if fields.isEmpty {
                    arguments.append("nut = true")
                } else if fields.count == 1, let standard = nut.standard {
                    arguments.append("nut = \(ScriptName.string(standard))")
                } else {
                    arguments.append("nut = { " + fields.joined(separator: ", ") + " }")
                }
            }
            if fastener.isThreadModeled { arguments.append("modeledThread = true") }
            if fastener.isLeftHanded { arguments.append("leftHanded = true") }
            return call("fasten", arguments)
        case let .fastener(fastener):
            // A nut or a washer has no length of its own to write.
            let found = try? fastener.resolved().0
            let hasLength = found?.shape.hasLength ?? true
            var arguments = [ScriptName.string(fastener.standard), "size = \(ScriptName.string(fastener.size))"]
            if hasLength {
                // An inch screw's length in inches.
                arguments.append(found?.isInch == true
                    ? "length = \(ScriptNumber.text(fastener.length / 25.4))in" : length("length", fastener.length))
            }
            if fastener.isThreadModeled { arguments.append("modeledThread = true") }
            if fastener.isLeftHanded { arguments.append("leftHanded = true") }
            if let seat = fastener.seat {
                // On an edge of a solid, which says where it is; its
                // placement is where it last was, which tells the edge from
                // others of the same name.
                let edge = "edge(\(ScriptName.face(seat.edge.a)), \(ScriptName.face(seat.edge.b))"
                    + (seat.edge.exact ? "" : ", exact = false") + ")"
                arguments += ["on = \(ScriptName.feature(seat.solid))", "seat = \(edge)"]
                if seat.offset != 0 { arguments.append(length("offset", seat.offset)) }
                if seat.isFlipped { arguments.append("flipped = true") }
                if seat.angle != 0 { arguments.append("turn = \(ScriptNumber.degrees(seat.angle))") }
            }
            return call("fastener", arguments + placed(fastener.placement))
        case let .sketch(sketch):
            var plane: String
            // On the other side of what it lies on: written after it.
            var flipped = sketch.attachment?.isFlipped ?? sketch.datum?.isFlipped ?? false
            if let attachment = sketch.attachment {
                // The face says where it is: the plane is worked out from it.
                let face = ScriptName.face(attachment.face)
                let within = attachment.placement
                if within.isIdentity, !follows("Offset from Face") {
                    plane = face
                } else if simd_length(within.rotation.imag) < 1e-12, abs(within.position.x) < 1e-12,
                          abs(within.position.y) < 1e-12 {
                    plane = "offsetPlane(\(face), offset = \(ScriptNumber.length(attachment.offset)))"
                } else {
                    // Somewhere of its own in the face's frame.
                    plane = "facePlane(" + ([face] + placed(within)).joined(separator: ", ") + ")"
                }
            } else if let on = sketch.datum {
                // So does the datum plane.
                let datum = name(on.datum)
                let within = on.placement
                if within.isIdentity {
                    plane = datum
                } else if simd_length(within.rotation.imag) < 1e-12, abs(within.position.x) < 1e-12,
                          abs(within.position.y) < 1e-12 {
                    plane = "offsetPlane(\(datum), offset = \(ScriptNumber.length(on.offset)))"
                } else {
                    plane = "facePlane(" + ([datum] + placed(within)).joined(separator: ", ") + ")"
                }
            } else if formulas.keys.contains(where: { $0.hasPrefix("plane") }) {
                // Where it is follows a formula: written by its numbers,
                // which the formula is written on.
                plane = follows("Plane Axis X", "Plane Axis Y", "Plane Axis Z", "Plane Angle")
                    ? ScriptPlane.turned(sketch.plane) : ScriptPlane.framed(sketch.plane)
            } else {
                plane = ScriptPlane.text(sketch.plane)
                // An origin plane turned over is that plane, flipped.
                if plane.hasPrefix("{"), let turned = ScriptPlane.turnedOver(sketch.plane) {
                    plane = turned
                    flipped = true
                }
            }
            return call("sketch", ["on = \(plane)"] + (flipped ? ["flipped = true"] : [])) + " {\n"
                + sketch.scriptLines(following: formulas).map { "  \($0)\n" }.joined() + "}"
        case let .extrude(extrude):
            var arguments = [name(extrude.sketch)]
            switch extrude.extent {
            case let .length(value): arguments.append(length("length", value))
            // A cut goes through unless it says how far.
            case .throughAll where extrude.operation == .cut: break
            case .throughAll, .toFirst, .toLast, .toShape: arguments.append("extent = \(extrude.extent.word!)")
            case let .toFace(face): arguments.append("to = \(ScriptName.face(face))")
            case .toPlane:
                // A datum plane by its name, or a plane that is no datum's.
                if let datum = extrude.endDatum {
                    arguments.append("to = \(name(datum))")
                } else if let plane = extrude.endPlane {
                    arguments.append(
                        "to = { origin = \(ScriptNumber.lengths(plane.origin.array)), "
                            + "normal = \(ScriptNumber.list(plane.normal.array)) }"
                    )
                }
            }
            if extrude.extent.takesOffset, extrude.offset != 0 { arguments.append(length("offset", extrude.offset)) }
            // The second side: its length, or what it goes to in place of
            // one. Symmetric, it has none, whatever is kept of the one it had.
            let second = extrude.isSymmetric ? nil : extrude.extentBehind
            switch second {
            case nil, .length, .toShape:
                if extrude.lengthBehind != 0, !extrude.isSymmetric { arguments.append(length("lengthBehind", extrude.lengthBehind)) }
            case .throughAll, .toFirst, .toLast: arguments.append("extentBehind = \(second!.word!)")
            case let .toFace(face): arguments.append("toBehind = \(ScriptName.face(face))")
            case .toPlane:
                if let datum = extrude.behindDatum {
                    arguments.append("toBehind = \(name(datum))")
                } else if let plane = extrude.behindPlane {
                    arguments.append(
                        "toBehind = { origin = \(ScriptNumber.lengths(plane.origin.array)), "
                            + "normal = \(ScriptNumber.list(plane.normal.array)) }"
                    )
                }
            }
            if second?.isUpTo == true, extrude.offsetBehind != 0 {
                arguments.append(length("offsetBehind", extrude.offsetBehind))
            }
            // Where it starts, when that is not its sketch's plane: a face,
            // a datum plane, or a plane that is no longer either's.
            if let face = extrude.startFace {
                arguments.append("start = \(ScriptName.face(face))")
            } else if let datum = extrude.startDatum {
                arguments.append("start = \(name(datum))")
            } else if let plane = extrude.startPlane {
                arguments.append(
                    "start = { origin = \(ScriptNumber.lengths(plane.origin.array)), "
                        + "normal = \(ScriptNumber.list(plane.normal.array)) }"
                )
            }
            if extrude.startOffset != 0 { arguments.append(length("startOffset", extrude.startOffset)) }
            if extrude.isSymmetric { arguments.append("symmetric = true") }
            // And into the solid its sketch lies on, unless it says not.
            if extrude.isReversed != (extrude.operation == .cut) {
                arguments.append("reversed = \(extrude.isReversed)")
            }
            if extrude.taper != 0 { arguments.append("taper = \(ScriptNumber.degrees(extrude.taper))") }
            if extrude.taperBehind != 0, !extrude.isSymmetric { arguments.append("taperBehind = \(ScriptNumber.degrees(extrude.taperBehind))") }
            if let datum = extrude.directionDatum {
                arguments.append("direction = \(name(datum))")
                if extrude.isLengthAlongDirection { arguments.append("alongDirection = true") }
            } else if let direction = extrude.direction {
                arguments.append("direction = \(ScriptNumber.list(direction.array))")
                if extrude.isLengthAlongDirection { arguments.append("alongDirection = true") }
            }
            return call(swept("extrude", extrude.operation), arguments + regions(extrude.regions))
        case let .revolve(revolve):
            var arguments = [name(revolve.sketch)]
            switch revolve.axis {
            case .sketchX: arguments.append("axis = X")
            case .sketchY: arguments.append("axis = Y")
            case let .line(origin, direction):
                arguments.append("axis = { origin = \(ScriptNumber.lengths(origin.array)), "
                    + "direction = \(ScriptNumber.list(direction.array)) }")
            case let .datum(datum):
                arguments.append("axis = \(name(datum))")
            }
            switch revolve.upTo {
            case nil: arguments.append("angle = \(ScriptNumber.degrees(revolve.angle))")
            case let .face(face): arguments.append("to = \(ScriptName.face(face))")
            case .first: arguments.append("extent = toFirst")
            case .last: arguments.append("extent = toLast")
            }
            if revolve.angleBehind != 0, !revolve.isSymmetric { arguments.append("angleBehind = \(ScriptNumber.degrees(revolve.angleBehind))") }
            if revolve.isSymmetric { arguments.append("symmetric = true") }
            if revolve.isReversed { arguments.append("reversed = true") }
            return call(swept("revolve", revolve.operation), arguments + regions(revolve.regions))
        case let .helix(helix):
            var arguments = [name(helix.sketch)]
            switch helix.axis {
            case .sketchX: arguments.append("axis = X")
            case .sketchY: arguments.append("axis = Y")
            case let .line(origin, direction):
                arguments.append("axis = { origin = \(ScriptNumber.lengths(origin.array)), "
                    + "direction = \(ScriptNumber.list(direction.array)) }")
            case let .datum(datum):
                arguments.append("axis = \(name(datum))")
            }
            arguments.append(length("pitch", helix.pitch))
            arguments.append("turns = \(ScriptNumber.exact(helix.turns))")
            if helix.isLeftHanded { arguments.append("leftHanded = true") }
            if helix.isReversed { arguments.append("reversed = true") }
            if helix.growth != 0 { arguments.append(length("growth", helix.growth)) }
            return call(swept("helix", helix.operation), arguments + regions(helix.regions))
        case let .hole(hole):
            // A tapped hole is drilled at its thread's tap drill, a
            // clearance hole at its screw's clearance, and one made to take
            // a pin or an insert at the hole that takes it, so none says its
            // diameter but last, as `var`, for whoever reads it.
            let standard = hole.standardDiameter
            var arguments = [name(hole.sketch)]
            if standard == nil { arguments.append(length("diameter", hole.diameter)) }
            // To its point's tip, where it is said so.
            let toTip = hole.isDepthToTip && hole.point != nil
            if let depth = hole.depth {
                arguments.append(length("depth", toTip ? hole.saidDepth ?? depth : depth))
            } else {
                arguments.append("extent = throughAll")
            }
            if hole.startsAtEntry { arguments.append("start = entry") }
            if let point = hole.point { arguments.append("point = \(ScriptNumber.degrees(point))") }
            if toTip, hole.depth != nil { arguments.append("depthToTip = true") }
            switch hole.mouth {
            case .plain: break
            case let .counterbore(diameter, depth):
                arguments.append("counterbore = { \(length("diameter", diameter)), \(length("depth", depth)) }")
            case let .countersink(diameter, angle):
                arguments.append("countersink = { \(length("diameter", diameter)), angle = \(ScriptNumber.degrees(angle)) }")
            case let .counterdrill(diameter, depth, angle):
                arguments.append(
                    "counterdrill = { \(length("diameter", diameter)), \(length("depth", depth)), angle = \(ScriptNumber.degrees(angle)) }"
                )
            }
            if hole.taper != 0 { arguments.append("taper = \(ScriptNumber.degrees(hole.taper))") }
            if hole.isReversed { arguments.append("reversed = true") }
            if let clearance = hole.clearance {
                var fields = ["size = \(ScriptName.string(clearance.size))"]
                if clearance.fit != .medium {
                    let inch = ThreadSize.named(clearance.size).map { HoleStandard.of($0).isInch } ?? false
                    fields.append("fit = \(clearance.fit.word(inch: inch))")
                }
                arguments.append("clearance = { " + fields.joined(separator: ", ") + " }")
            } else if let thread = hole.thread {
                var fields = ["size = \(ScriptName.string(thread.size))"]
                if !thread.tolerance.isEmpty { fields.append("class = \(ScriptName.string(thread.tolerance))") }
                if let depth = thread.depth {
                    fields.append(length("depth", depth))
                } else if thread.isTapped {
                    fields.append("depth = tapped")
                }
                if thread.isLeftHanded { fields.append("leftHanded = true") }
                if thread.isModeled { fields.append("modeled = true") }
                arguments.append("thread = { " + fields.joined(separator: ", ") + " }")
            } else if let takes = hole.takes {
                arguments.append("takes = { standard = \(ScriptName.string(takes.standard)), size = \(ScriptName.string(takes.size)) }")
            }
            if let standard {
                arguments.append(abs(hole.diameter - standard) < 1e-9
                    ? "diameter = var \(ScriptNumber.length(hole.diameter))" : length("diameter", hole.diameter))
            }
            return call("hole", arguments)
        case let .boolean(boolean):
            // With the body as it stands: the solid named, or a list of them.
            let tools = boolean.tools.map(name)
            let with = tools.count == 1 ? tools[0] : "[" + tools.joined(separator: ", ") + "]"
            switch boolean.operation {
            case .cut: return call("cut", on(boolean.target) + [with])
            case .union: return call("union", on(boolean.target) + [with])
            case .intersect: return call("intersect", on(boolean.target) + [with])
            }
        case let .fillet(fillet):
            return blend("fillet", "radius", fillet)
        case let .chamfer(chamfer):
            return blend("chamfer", "length", chamfer)
        case let .shell(shell):
            var arguments = on(shell.target) + [length("thickness", shell.thickness), faces(shell.faces)]
            if shell.isOutward { arguments.append("outward = true") }
            if shell.isRounded { arguments.append("rounded = true") }
            return call("shell", arguments)
        case let .defeature(defeature):
            return call("defeature", on(defeature.target) + [faces(defeature.faces)])
        case let .offset(offset):
            return call("offset", on(offset.target) + [length("distance", offset.distance)])
        case let .thicken(thicken):
            return call("thicken", on(thicken.target) + [length("thickness", thicken.thickness), faces(thicken.faces)])
        case let .moveFaces(moveFaces):
            return call("moveFaces", on(moveFaces.target) + [length("distance", moveFaces.distance), faces(moveFaces.faces)])
        case let .fullRound(fullRound):
            return call("fullRound", on(fullRound.target) + [faces(fullRound.faces)])
        case let .surface(surface):
            var arguments = on(surface.target)
            if !surface.faces.isEmpty { arguments.append(faces(surface.faces)) }
            let finish = surface.finish
            func text(_ label: String, _ value: String?) {
                if let value, !value.isEmpty { arguments.append("\(label) = \(ScriptName.string(value))") }
            }
            if let texture = finish.texture { arguments.append("texture = \(texture.rawValue)") }
            if let roughness = finish.roughness { arguments.append("ra = \(ScriptNumber.exact(roughness))") }
            text("scratchDig", finish.scratchDig)
            text("flatness", finish.flatness)
            if let coating = finish.coating { arguments.append("coating = \(coating.rawValue)") }
            text("wavelength", finish.wavelength)
            if let angle = finish.angle { arguments.append("angle = \(ScriptNumber.degrees(angle))") }
            text("reflectance", finish.reflectance)
            text("spec", finish.spec)
            text("note", finish.note)
            return call("surface", arguments)
        case let .draft(draft):
            return call("draft", on(draft.target) + [
                "angle = \(ScriptNumber.degrees(draft.angle))", faces(draft.faces),
                "origin = \(ScriptNumber.lengths(draft.origin.array))",
                "pull = \(ScriptNumber.list(draft.pull.array))",
            ] + (draft.isParted ? ["parted = true"] : []))
        case let .thread(thread):
            // What is chosen and no more: the whole face, from its open
            // end, right-handed and cosmetic are said by leaving them out.
            var arguments = on(thread.target) + [
                "face = \(ScriptName.face(thread.face))", "size = \(ScriptName.string(thread.thread.size))",
            ]
            if !thread.thread.tolerance.isEmpty { arguments.append("class = \(ScriptName.string(thread.thread.tolerance))") }
            if let long = thread.length { arguments.append(length("length", long)) }
            if thread.offset != 0 { arguments.append(length("offset", thread.offset)) }
            if thread.thread.isLeftHanded { arguments.append("leftHanded = true") }
            if thread.thread.isModeled { arguments.append("modeled = true") }
            if thread.isReversed { arguments.append("reversed = true") }
            return call("thread", arguments)
        case let .sweep(sweep):
            return call(
                swept("sweep", sweep.operation),
                [name(sweep.profile), "path = \(name(sweep.path))"] + regions(sweep.regions)
                    + (sweep.twist == 0 ? [] : ["twist = \(ScriptNumber.degrees(sweep.twist))"])
            )
        case let .loft(loft):
            var arguments = ["[" + loft.sections.map(name).joined(separator: ", ") + "]"]
            if loft.isRuled { arguments.append("ruled = true") }
            if let apex = loft.apex { arguments.append("apex = \(ScriptNumber.lengths(apex.array))") }
            if loft.isDevelopable { arguments.append("developable = true") }
            return call(swept("loft", loft.operation), arguments)
        case let .move(move):
            return call("move", on(move.target) + moved(move.motion))
        case let .binder(binder):
            return call("bind", [name(binder.source)] + moved(binder.motion))
        case let .mirror(mirror):
            if let datum = mirror.planeDatum { return call("mirror", on(mirror.target) + ["plane = \(name(datum))"]) }
            return call("mirror", on(mirror.target) + [
                "origin = \(ScriptNumber.lengths(mirror.origin.array))",
                "normal = \(ScriptNumber.list(mirror.normal.array))",
            ])
        case let .mirrored(mirrored):
            let repeated = repeating(mirrored.sources, onto: mirrored.target, whole: mirrored.isWholeSolid)
            if let datum = mirrored.planeDatum { return call("mirrorFeatures", repeated + ["plane = \(name(datum))"]) }
            return call("mirrorFeatures", repeated + [
                "origin = \(ScriptNumber.lengths(mirrored.origin.array))",
                "normal = \(ScriptNumber.list(mirrored.normal.array))",
            ])
        case let .linearPattern(pattern):
            /// How far apart a run's copies are: one spacing, or each.
            func spaced(_ run: LinearPattern.Run, _ suffix: String) -> String {
                guard let spacings = run.spacings else { return length("spacing" + suffix, run.spacing) }
                return "spacings\(suffix) = \(ScriptNumber.lengths(spacings))"
            }
            var arguments = repeating(pattern.sources, onto: pattern.target, whole: pattern.isWholeSolid) + [
                "instances = \(pattern.first.count)", spaced(pattern.first, ""),
                "axis = " + (pattern.first.directionDatum.map(name) ?? ScriptNumber.list(pattern.first.direction.array)),
            ]
            if let second = pattern.second {
                arguments += [
                    "instances2 = \(second.count)", spaced(second, "2"),
                    "axis2 = " + (second.directionDatum.map(name) ?? ScriptNumber.list(second.direction.array)),
                ]
            }
            return call("linearPattern", arguments)
        case let .polarPattern(pattern):
            // A whole turn unless it says, as a sketch's circular pattern.
            let turn = pattern.angles.map { ["angles = [" + $0.map(ScriptNumber.degrees).joined(separator: ", ") + "]"] }
                ?? (abs(pattern.angle - 360) > 1e-12 || follows("Angle") ? ["angle = \(ScriptNumber.degrees(pattern.angle))"] : [])
            // About something of the model, or a datum axis, by its name,
            // turned the other way only where it says so; or about a line.
            var about: [String]
            if let reference = pattern.axisReference {
                switch reference {
                case let .face(face): about = ["axis = \(ScriptName.face(face))"]
                case let .edge(edge):
                    about = ["axis = edge(\(ScriptName.face(edge.a)), \(ScriptName.face(edge.b))"
                        + (edge.exact ? "" : ", exact = false") + ")"]
                case let .sketch(sketch, piece): about = ["axis = \(name(sketch)).\(piece)"]
                }
            } else if let datum = pattern.axisDatum {
                about = ["axis = \(name(datum))"]
            } else {
                about = [
                    "axis = \(ScriptNumber.list(pattern.axis.array))",
                    "center = \(ScriptNumber.lengths(pattern.origin.array))",
                ]
            }
            if pattern.isReversed, pattern.axisReference != nil || pattern.axisDatum != nil { about.append("reversed = true") }
            return call("circularPattern", repeating(pattern.sources, onto: pattern.target, whole: pattern.isWholeSolid) + [
                "instances = \(pattern.count)",
            ] + turn + about)
        case let .datum(datum):
            return call("datum" + datum.kind.title, datum.scriptArguments(name))
        case let .mate(mate):
            return call(mate.kind.scriptName, mate.scriptArguments(name))
        case let .scaledPattern(pattern):
            return call("scaledPattern", repeating(pattern.sources, onto: pattern.target, whole: pattern.isWholeSolid) + [
                "instances = \(pattern.count)", "factor = \(ScriptNumber.exact(pattern.factor))",
            ])
        case let .source(source):
            var arguments = ["shape = \(source.shape.rawValue)"]
            switch source.shape {
            case .point:
                arguments.append(source.fillsLens ? "halfAngle = fill" : "halfAngle = \(ScriptNumber.degrees(source.halfAngle))")
            case .beam: arguments.append(length("radius", source.radius))
            case .bar:
                arguments += [
                    "fastAngle = \(ScriptNumber.degrees(source.fastAngle))", "slowAngle = \(ScriptNumber.degrees(source.slowAngle))",
                ]
                if source.slowOrder != Feature.LightSource.multimode || follows("Slow Order") {
                    arguments.append("slowOrder = \(ScriptNumber.exact(source.slowOrder))")
                }
                if source.stripe != 0 || follows("Stripe") { arguments.append(length("stripe", source.stripe)) }
                // How far apart they are says nothing of one alone, but a
                // calculation it follows is kept.
                if source.emitters != 1 || follows("Emitters", "Pitch") {
                    arguments += ["emitters = \(source.emitters)", length("pitch", source.pitch)]
                }
            }
            arguments.append("rays = \(source.rays)")
            if source.pattern != .regular { arguments.append("pattern = \(source.pattern.rawValue)") }
            if source.pattern == .random, source.seed != 1 || follows("Seed") { arguments.append("seed = \(source.seed)") }
            arguments.append("wavelength = " + (source.wavelengths.count == 1
                ? ScriptNumber.exact(source.wavelength) : ScriptNumber.exactList(source.wavelengths)))
            if abs(source.surroundingIndex - 1) > 1e-12 {
                arguments.append("surroundingIndex = \(ScriptNumber.exact(source.surroundingIndex))")
            }
            return call("lightSource", arguments + placed(source.placement))
        case let .detector(detector):
            return call("detector", [
                length("width", detector.width), length("height", detector.height),
            ] + (detector.followsFocus ? ["focus = follow"] : []) + placed(detector.placement))
        case let .lens(lens):
            return call("lens", face("front", lens.front, isSaid: true) + face("back", lens.back, isSaid: true) + [
                length("thickness", lens.thickness), length("diameter", lens.diameter),
            ] + placed(lens.placement))
        case let .cylinderLens(lens):
            // A flat face goes unsaid.
            var arguments = face("front", lens.front, isSaid: follows("Front")) + face("back", lens.back, isSaid: follows("Back"))
            arguments += [length("thickness", lens.thickness), length("height", lens.height), length("length", lens.length)]
            if lens.along != .y { arguments.append("along = \(lens.along.rawValue)") }
            return call("cylinderLens", arguments + placed(lens.placement))
        case let .thermal(study):
            var arguments = studied(study.parts) + [
                "medium = \(ScriptName.string(study.medium.rawValue))",
                "ambient = \(ScriptNumber.exact(study.ambient))",
                "boundary = \(study.boundary.rawValue)",
            ]
            if study.boundary.convects { arguments.append("film = \(ScriptNumber.exact(study.h))") }
            // Where the parts' faces convect, the space about them is as small as it can be.
            if study.boundary != .surfaces { arguments.append(length("margin", study.margin)) }
            arguments.append("resolution = \(study.resolution)")
            if study.contact != 0 { arguments.append("contactResistance = \(ScriptNumber.exact(study.contact))") }
            if study.radiation { arguments.append("radiation = true") }
            if let slice = study.slice {
                arguments += ["slice = \(slice.plane)", length("offset", study.slicePosition)]
            }
            if let view = study.view { arguments += view.scriptArguments }
            return call("thermal", arguments)
        case .emptyBody:
            // Written as its braces, with what is drawn in it (`block`).
            return call("body", [])
        case let .part(part):
            // Where it stands, when that is anywhere but where it is made.
            var arguments = placed(part.placement)
            // Its values as a file of the package. Where they have none
            // they are a block after the part, which the document writes
            // (`DocumentContents.fragments`).
            if !part.values.isEmpty, let stepPath {
                arguments.append("values = \(ScriptName.string(stepPath))")
            }
            return call("part", arguments)
        case let .instance(instance):
            var arguments = [name(instance.of)] + placed(instance.placement)
            if instance.isRelative { arguments.append("relative = true") }
            if !instance.overrides.isEmpty {
                let fields = instance.overrides.sorted { $0.key < $1.key }
                    .map { "\(ScriptName.text($0.key)) = \(ScriptName.string($0.value))" }
                arguments.append("overrides = { " + fields.joined(separator: ", ") + " }")
            }
            return call("instance", arguments)
        case let .heat(heat):
            var arguments = loaded(heat.on)
            switch heat.load {
            case let .power(watts): arguments.append("power = \(ScriptNumber.exact(watts))")
            case let .temperature(held): arguments.append("temperature = \(ScriptNumber.exact(held))")
            case let .film(h): arguments.append("film = \(ScriptNumber.exact(h))")
            }
            return call("heat", arguments)
        case let .structural(.study(study)):
            var arguments = studied(study.parts) + ["resolution = \(study.resolution)"]
            let analysis = study.analysis
            if analysis == .stress, study.acceleration != .zero {
                arguments.append("acceleration = \(ScriptNumber.exactList(study.acceleration.array))")
            }
            let standard = Feature.StructuralStudy(analysis)
            if analysis.isModal, study.modeCount != standard.modeCount {
                arguments.append("modeCount = \(study.modeCount)")
            }
            if analysis == .modes, study.mode != 1 { arguments.append("mode = \(study.mode)") }
            if analysis == .shock || analysis == .vibration, study.direction != standard.direction {
                arguments.append("direction = \(ScriptNumber.list(study.direction.array))")
            }
            if analysis == .shock || analysis == .vibration || analysis == .modes, study.damping != standard.damping {
                arguments.append("damping = \(ScriptNumber.exact(study.damping))")
            }
            if analysis == .shock || analysis == .vibration || analysis == .modes, study.temperature != standard.temperature {
                arguments.append("temperature = \(ScriptNumber.exact(study.temperature))")
            }
            func table(_ rows: [SIMD2<Double>]) -> String {
                "[" + rows.map { "[\(ScriptNumber.exact($0.x)), \(ScriptNumber.exact($0.y))]" }.joined(separator: ", ") + "]"
            }
            if analysis == .shock {
                if study.spectrum.count >= 2 {
                    arguments.append("spectrum = \(table(study.spectrum))")
                } else {
                    if study.pulse != standard.pulse { arguments.append("pulse = \(study.pulse.rawValue)") }
                    arguments.append("peak = \(ScriptNumber.exact(study.peak))")
                    arguments.append("duration = \(ScriptNumber.exact(study.duration))")
                }
            }
            if analysis == .vibration, study.psd != standard.psd { arguments.append("psd = \(table(study.psd))") }
            if analysis == .drop {
                arguments.append(length("height", study.height))
                if study.down != standard.down { arguments.append("down = \(ScriptNumber.list(study.down.array))") }
            }
            if analysis == .shock || analysis == .drop, let time = study.time { arguments.append("time = \(ScriptNumber.exact(time))") }
            if analysis != .stress, analysis != .vibration, !study.animates { arguments.append("animates = false") }
            if study.quantity != analysis.standardQuantity { arguments.append("show = \(study.quantity.rawValue)") }
            if let exaggeration = study.exaggeration { arguments.append("exaggeration = \(ScriptNumber.exact(exaggeration))") }
            if !study.deformed { arguments.append("deformed = false") }
            if !study.marksYield { arguments.append("markYield = false") }
            if study.safetyFactor != 1 { arguments.append("safetyFactor = \(ScriptNumber.exact(study.safetyFactor))") }
            if !study.ghost { arguments.append("ghost = false") }
            if study.isosurface { arguments.append("isosurface = true") }
            if study.highest != Feature.StructuralStudy.standardHighest {
                arguments.append("highest = \(ScriptNumber.exact(study.highest))")
            }
            if analysis == .stress {
                if study.contact != .bonded { arguments.append("contact = \(study.contact.rawValue)") }
                // A heat study that is gone is not named.
                if let heat = study.heat, case let named = name(heat), named != "missing" { arguments.append("temperatures = \(named)") }
                if let free = study.stressFreeAt { arguments.append("stressFreeAt = \(ScriptNumber.exact(free))") }
            }
            if let view = study.view { arguments += view.scriptArguments }
            return call(analysis.statement, arguments)
        case let .structural(.fixture(fixture)):
            var arguments = loaded(fixture.on)
            if fixture.kind != .fixed { arguments.append("kind = \(fixture.kind.rawValue)") }
            return call("fixture", arguments)
        case let .structural(.load(load)):
            var arguments = loaded(load.on)
            switch load.kind {
            case let .force(force): arguments.append("force = \(ScriptNumber.exactList(force.array))")
            case let .pressure(pressure): arguments.append("pressure = \(ScriptNumber.exact(pressure))")
            }
            return call("load", arguments)
        case let .structural(.contact(contact)):
            var arguments = contact.parts.map { part($0) }
            if contact.kind != .bonded { arguments.append("kind = \(contact.kind.rawValue)") }
            return call("contact", arguments)
        case let .decal(decal):
            var arguments = on(decal.on) + ["face = \(ScriptName.face(decal.face))"]
            // The picture as a file of the package, or where there is no
            // package, as its bytes in base64.
            if let stepPath {
                arguments.append("image = \(ScriptName.string(stepPath))")
            } else {
                arguments.append("data = \(ScriptName.string(decal.image.data.base64EncodedString()))")
            }
            arguments.append(length("width", decal.width))
            if decal.offset != .zero { arguments.append("offset = \(ScriptNumber.lengths(decal.offset.array))") }
            if decal.rotation != 0 { arguments.append("rotation = \(ScriptNumber.degrees(decal.rotation))") }
            if decal.opacity != 1 { arguments.append("opacity = \(ScriptNumber.text(decal.opacity))") }
            return call("decal", arguments)
        case let .note(note):
            return call(note.isCaveat ? "caveat" : "note", [ScriptName.string(note.text)])
        case let .sheet(sheet):
            var arguments = [name(sheet.sketch), length("thickness", sheet.thickness)]
            if sheet.isSymmetric { arguments.append("symmetric = true") }
            if sheet.isReversed { arguments.append("reversed = true") }
            return call("sheet", arguments)
        case let .bend(bend):
            let edge = "edge(\(ScriptName.face(bend.edge.a)), \(ScriptName.face(bend.edge.b))"
                + (bend.edge.exact ? "" : ", exact = false") + ")"
            var arguments = on(bend.target) + [
                "edge = \(edge)", "angle = \(ScriptNumber.degrees(bend.angle))",
                length("radius", bend.radius), length("length", bend.length),
            ]
            if bend.lengthTo != .leg { arguments.append("lengthTo = \(bend.lengthTo.rawValue)") }
            switch bend.position {
            case .outside: break
            case .offset: arguments.append(length("offset", bend.offset))
            case .inside, .thicknessOutside: arguments.append("position = \(bend.position.rawValue)")
            }
            if bend.gapStart != 0 || bend.gapEnd != 0 {
                arguments.append("gap = \(ScriptNumber.lengths([bend.gapStart, bend.gapEnd]))")
            }
            if bend.extendStart != 0 || bend.extendEnd != 0 {
                arguments.append("extend = \(ScriptNumber.lengths([bend.extendStart, bend.extendEnd]))")
            }
            if bend.reliefWidth != 0 || bend.reliefDepth != 0 {
                arguments.append("relief = \(ScriptNumber.lengths([bend.reliefWidth, bend.reliefDepth]))")
            }
            if let factor = bend.reliefFactor { arguments.append("reliefFactor = \(ScriptNumber.exact(factor))") }
            if bend.reliefShape != .rectangle { arguments.append("reliefShape = \(bend.reliefShape.rawValue)") }
            if bend.reliefLeastGap != 1 { arguments.append(length("reliefLeastGap", bend.reliefLeastGap)) }
            if bend.miterStart != 0 || bend.miterEnd != 0 {
                arguments.append("miter = [\(ScriptNumber.degrees(bend.miterStart)), \(ScriptNumber.degrees(bend.miterEnd))]")
            }
            return call("bend", arguments)
        case let .unfold(unfold):
            return call("unfold", [
                "face = \(ScriptName.face(unfold.face))", "kFactor = \(ScriptNumber.exact(unfold.kFactor))",
            ])
        case let .step(step):
            let replacing = step.replacing == nil ? [] : ["replacing = true"]
                        let rest = replacing + (step.piece.map { ["piece = \(ScriptName.string($0))"] } ?? [])
                + (step.madeFrom.isEmpty ? [] : ["madeFrom = [" + step.madeFrom.map(name).joined(separator: ", ") + "]"])
            if let stepPath { return call("importStep", [ScriptName.string(stepPath)] + rest) }
            if let sameFileAs { return call("importStep", ["sameFileAs = \(name(sameFileAs))"] + rest) }
            return call("importStep", ["text = \(ScriptName.string(step.text))"] + rest)
        case let .mesh(mesh):
            // Its unit where it is not what the statement would read with
            // none said: a 3MF's own, an STL's or an OBJ's the document's.
            let said = mesh.format == .threeMF ? mesh.unit : mesh.unit ?? .millimeter
            let unit = said.flatMap { $0 == (mesh.format == .threeMF ? nil : ScriptNumber.unit) ? nil : ["unit = \($0.symbol)"] } ?? []
            if let stepPath { return call("importMesh", [ScriptName.string(stepPath)] + unit) }
            return call("importMesh", ["data = \(ScriptName.string(mesh.data.base64EncodedString()))", "format = \(mesh.format.word)"] + unit)
        }
    }
}

extension Feature.Sketch {
    /// The geometry, then the constraints, a line each. `formulas` are what
    /// the sketch's numbers follow (`Feature.formulas`), a pattern's
    /// spacing among them.
    fileprivate func scriptLines(following formulas: [String: String]) -> [String] {
        func point(_ p: SIMD2<Double>) -> String {
            "[var \(ScriptNumber.length(p.x)), var \(ScriptNumber.length(p.y))]"
        }
        // A whole shape is its statement, in its first piece's place.
        let shapes = shapeWriting()
        var lines = geometry.compactMap { piece -> String? in
            if let statement = shapes.statements[piece.id] { return statement }
            if shapes.hidden.contains(piece.id) { return nil }
            var arguments: [String]
            let function: String
            switch piece.kind {
            case .line:
                function = "line"
                arguments = ["start = \(point(piece.start))", "end = \(point(piece.end))"]
            case .arc:
                // Its center, and from where to where round it.
                function = "arc"
                arguments = [
                    "center = \(point(piece.center))",
                    "start = \(point(piece.start))", "end = \(point(piece.end))",
                ]
            case .circle:
                // What the solver has of a circle: its center and its
                // radius, each free to move.
                function = "circle"
                arguments = [
                    "center = \(point(piece.center))", "radius = var \(ScriptNumber.length(piece.radius))",
                ]
            case .point:
                function = "point"
                arguments = ["at = \(point(piece.start))"]
            case .ellipse:
                function = "ellipse"
                arguments = [
                    "center = \(point(piece.center))", "majorRadius = \(ScriptNumber.length(piece.radius))",
                    "minorRadius = \(ScriptNumber.length(piece.minorRadius))",
                ]
                if piece.startAngle != 0 {
                    arguments.append("rotation = \(ScriptNumber.degrees(piece.startAngle * 180 / .pi))")
                }
            case .spline:
                function = "spline"
                arguments = ["through = [" + piece.points.map(point).joined(separator: ", ") + "]"]
                if piece.isClosed { arguments.append("closed = true") }
            case .bspline:
                // What `uniform` would give it is left unsaid.
                function = "bspline"
                let curve = piece.bspline ?? .uniform(poles: [])
                arguments = ["poles = [" + curve.poles.map(point).joined(separator: ", ") + "]"]
                if curve.degree != 3 { arguments.append("degree = \(curve.degree)") }
                if curve.weights.contains(where: { $0 != 1 }) {
                    arguments.append("weights = \(ScriptNumber.exactList(curve.weights))")
                }
                if !curve.hasUniformKnots {
                    arguments.append("knots = \(ScriptNumber.exactList(curve.knots))")
                    arguments.append("multiplicities = [" + curve.multiplicities.map(String.init).joined(separator: ", ") + "]")
                }
                if curve.isPeriodic { arguments.append("periodic = true") }
            case .other:
                function = "other"
                arguments = []
            }
            // A copy's is worked out where it is placed, from its source.
            if piece.isConstruction, piece.copy == nil { arguments.append("construction = true") }
            switch piece.projection {
            case let .edge(edge)?:
                arguments.append(
                    "projects = edge(\(ScriptName.face(edge.a)), \(ScriptName.face(edge.b))"
                        + (edge.exact ? "" : ", exact = false") + ")"
                )
            case let .vertex(corner)?:
                let near = corner.near.map { ["near = " + ScriptNumber.lengths([$0.x, $0.y, $0.z])] } ?? []
                arguments.append("projects = vertex(" + (corner.faces.map { ScriptName.face($0) } + near).joined(separator: ", ") + ")")
            case nil:
                break
            }
            if let copy = piece.copy, let pattern = pattern(copy.pattern),
               let source = geometry.first(where: { $0.tag == copy.source }) {
                // What it is a copy of: put where that says when read.
                var said = [pattern.name, source.name, "\(copy.instance.step)"]
                if copy.instance.row != 0 { said.append("\(copy.instance.row)") }
                arguments.append("copy = [" + said.joined(separator: ", ") + "]")
            }
            return "\(piece.name) = \(function)(" + arguments.joined(separator: ", ") + ")"
        }
        lines += patterns.map { script($0, following: formulas) }
        lines += constraints.filter { !shapes.holding.contains($0.id) }.map(script)
        return lines
    }

    /// A mirror or a pattern: what it repeats, then how, saying only what
    /// differs from a new one's.
    private func script(_ pattern: SketchPattern, following formulas: [String: String]) -> String {
        func name(_ tag: Int) -> String? { geometry.first { $0.tag == tag }?.name }
        /// One of its lengths, with what it follows.
        func length(_ key: String, _ value: Double) -> String {
            ScriptFormulas.text(ScriptNumber.length(value), following: formulas[pattern.formulaKey(key)])
        }
        var arguments = [String]()
        switch pattern.sources {
        case .all: arguments.append("all")
        case let .pieces(tags): arguments.append("[" + tags.compactMap(name).joined(separator: ", ") + "]")
        }
        let function: String
        switch pattern.kind {
        case let .mirror(axis):
            function = "mirror"
            switch axis {
            case .horizontal: arguments.append("axis = X")
            case .vertical: arguments.append("axis = Y")
            case let .line(tag): arguments.append("axis = " + (name(tag) ?? "Y"))
            }
        case let .linear(linear):
            function = "linearPattern"
            let fresh = SketchPattern.Linear()
            // One row in the sketch's X, said shortly; anything more as two
            // of each, a direction to an item.
            if let fill = linear.fill {
                // Filling an outline: no count, and one spacing where the
                // two directions have the same.
                arguments.append("within = [" + fill.boundary.compactMap(name).joined(separator: ", ") + "]")
                let (first, second) = (length("spacing", linear.spacing), length("rowSpacing", linear.rowSpacing))
                arguments.append(first == second ? "spacing = \(first)" : "spacing = [\(first), \(second)]")
                if linear.angle != 0 || abs(linear.rowAngle - fresh.rowAngle) > 1e-12 {
                    arguments.append("angle = [" + [linear.angle, linear.rowAngle].map { ScriptNumber.degrees($0 * 180 / .pi) }
                        .joined(separator: ", ") + "]")
                }
                if fill.margin != 0 || formulas[pattern.formulaKey("margin")] != nil {
                    arguments.append("margin = " + length("margin", fill.margin))
                }
            } else if linear.rows == 1, linear.rowSpacing == fresh.rowSpacing, abs(linear.rowAngle - fresh.rowAngle) < 1e-12 {
                arguments.append("instances = \(linear.count)")
                arguments.append("spacing = " + length("spacing", linear.spacing))
                if linear.angle != 0 { arguments.append("angle = \(ScriptNumber.degrees(linear.angle * 180 / .pi))") }
            } else {
                arguments.append("instances = [\(linear.count), \(linear.rows)]")
                arguments.append("spacing = [" + length("spacing", linear.spacing) + ", " + length("rowSpacing", linear.rowSpacing) + "]")
                if linear.angle != 0 || abs(linear.rowAngle - fresh.rowAngle) > 1e-12 {
                    arguments.append("angle = [" + [linear.angle, linear.rowAngle].map { ScriptNumber.degrees($0 * 180 / .pi) }
                        .joined(separator: ", ") + "]")
                }
            }
        case let .circular(circular):
            function = "circularPattern"
            arguments.append("instances = \(circular.count)")
            if case let .point(tag, point) = circular.center, let piece = geometry.first(where: { $0.tag == tag }) {
                arguments.append("center = " + script(SketchElement(geometry: piece.id, point: point)))
            }
            if !circular.isWholeTurn { arguments.append("angle = \(ScriptNumber.degrees(circular.angle * 180 / .pi))") }
        }
        if !pattern.skipped.isEmpty {
            let skipped = pattern.skipped.sorted()
            let rows = skipped.contains { $0.row != 0 } || { if case .linear = pattern.kind { true } else { false } }()
            arguments.append("skip = [" + skipped.map { rows ? "[\($0.step), \($0.row)]" : "\($0.step)" }
                .joined(separator: ", ") + "]")
        }
        return "\(pattern.name) = \(function)(" + arguments.joined(separator: ", ") + ")"
    }

    private func script(_ element: SketchElement) -> String {
        if element == .origin { return "ORIGIN" }
        if element == .horizontalAxis { return "X" }
        if element == .verticalAxis { return "Y" }
        guard let piece = geometry.first(where: { $0.id == element.geometry }) else {
            return "element(\(element.geometry), \(element.point.rawValue))"
        }
        switch (element.point, piece.kind) {
        case (.curve, .point): return "element(\(element.geometry), 0)"
        case (.curve, _), (.start, .point): return piece.name
        case (.start, _): return "\(piece.name).start"
        case (.end, _): return "\(piece.name).end"
        case (.center, _): return "\(piece.name).center"
        case (.pole, _): return "\(piece.name).pole\(element.index)"
        case (.leg, _): return "\(piece.name).leg\(element.index)"
        }
    }

    private func script(_ constraint: SketchConstraint) -> String {
        let elements = constraint.elements.map(script)
        let function: String
        var third = "at"
        switch constraint.kind {
        case .coincident, .pointOnObject: function = "coincident"
        case .horizontal: function = "horizontal"
        case .vertical: function = "vertical"
        case .parallel: function = "parallel"
        case .perpendicular: function = "perpendicular"
        case .tangent: function = "tangent"
        case .equal:
            let first = constraint.elements.first.flatMap { element in
                geometry.first { $0.id == element.geometry }
            }
            // A B-spline's leg is a line.
            function = first?.kind == .line || constraint.elements.first?.point == .leg ? "equalLength" : "equalRadius"
        case .symmetric:
            function = "symmetric"
            third = "about"
        case .block: function = "fixed"
        case .distance: function = "distance"
        case .distanceX: function = "horizontalDistance"
        case .distanceY: function = "verticalDistance"
        case .angle: function = "angle"
        case .radius: function = "radius"
        case .diameter: function = "diameter"
        case .equation: function = "equation"
        case nil: function = "constraint"
        }
        var arguments = [String]()
        if constraint.kind == nil { arguments.append(ScriptName.string(constraint.type)) }
        if elements.count == 1 {
            arguments.append(elements[0])
        } else {
            arguments.append("[" + elements.prefix(2).joined(separator: ", ") + "]")
        }
        // A dimension's value is its second argument, as a feature's sizes
        // are its arguments: distance(e6, 30).
        // What it may be out by and what it follows are written after it:
        // distance(e6, 30 ± 0.1), distance(e6, var 30 ± 0.1 <= gap). An
        // angle's tolerance is in degrees, as it is.
        // One that only follows the value's calculation is not written.
        let written = constraint.tolerance?.written
        if constraint.isDimensional || (constraint.kind == nil && constraint.value != 0) || constraint.formula != nil
            || written != nil {
            let value = constraint.isAngle
                ? ScriptNumber.degrees(constraint.displayValue) : ScriptNumber.length(constraint.value)
            let tolerance = written.map {
                ScriptNumber.tolerance(constraint.isAngle ? $0.scaled(by: 180 / .pi) : $0, unit: constraint.isAngle ? "°" : "mm")
            }
            arguments.append(ScriptFormulas.text(value, tolerance: tolerance, following: constraint.formula))
        }
        // A point's distance across a line, to its mirror on the far side.
        if constraint.isAcrossCenterline { arguments.append("centerline = true") }
        // The equation, then each parameter: `var` where the solver works
        // it out, as a point's coordinates are; bare where it is held.
        if let equation = constraint.equation {
            arguments.append(ScriptName.string(equation.text))
            func written(_ parameter: SketchEquation.Parameter) -> String {
                parameter.isHeld ? ScriptNumber.exact(parameter.value) : "var " + ScriptNumber.solved(parameter.value)
            }
            for parameter in equation.parameters {
                arguments.append("\(parameter.name) = " + written(parameter))
            }
            // A curve in t: where along t its start and its end are.
            if equation.ends.count == 2 {
                arguments.append("t = [" + equation.ends.map(written).joined(separator: ", ") + "]")
            }
        }
        if elements.count > 2 { arguments.append("\(third) = \(elements[2])") }
        if !constraint.name.isEmpty { arguments.append("name = \(ScriptName.string(constraint.name))") }
        if !constraint.isDriving { arguments.append("reference = true") }
        if let offset = constraint.labelOffset {
            arguments.append("labelOffset = \(ScriptNumber.lengths([offset.x, offset.y]))")
        }
        return "\(function)(" + arguments.joined(separator: ", ") + ")"
    }
}

extension Feature.Datum.Reference {
    /// As it is written in the script: a face by its name, an edge by the
    /// two faces it is between, a corner by the faces that meet at it, a
    /// datum by its name, an origin plane or axis by its letters.
    func scriptText(_ name: (UUID?) -> String) -> String {
        switch self {
        case let .face(face): return ScriptName.face(face)
        case let .edge(edge):
            return "edge(\(ScriptName.face(edge.a)), \(ScriptName.face(edge.b))"
                + (edge.exact ? "" : ", exact = false") + ")"
        case let .vertex(vertex):
            return "vertex(" + (vertex.faces.map { ScriptName.face($0) }
                + (vertex.near.map { ["near = " + ScriptNumber.lengths([$0.x, $0.y, $0.z])] } ?? [])).joined(separator: ", ") + ")"
        case let .datum(id): return name(id)
        case let .origin(origin): return origin.rawValue
        }
    }
}

extension Feature.Mate {
    /// Its own arguments in the script: what is held and what it is held
    /// to, then its distance and which way round it goes where it has
    /// them. A thing's own origin is `origin(Lid, XY)`; something an
    /// instance shows is `through(Instance, Base.end)`. What anchors a
    /// thing has the thing alone, `anchored(Base)`: a body in braces by
    /// its own name.
    func scriptArguments(_ name: (UUID?) -> String) -> [String] {
        if kind == .anchored { return [name(held.of)] }
        func text(_ reference: Reference) -> String {
            var text = reference.what.scriptText(name)
            if case let .origin(origin) = reference.what, let of = reference.of {
                text = "origin(\(name(of)), \(origin.rawValue))"
            }
            for instance in reference.through.reversed() { text = "through(\(name(instance)), \(text))" }
            return text
        }
        // A lock is between two things by their names, and has where the
        // first stands by the second once that has been settled.
        if kind == .locked {
            var arguments = ["[\(name(held.of)), \(name(target.of))]"]
            if let relative {
                let stands = ScriptPlacement.arguments(relative)
                arguments += stands.isEmpty ? ["position = \(ScriptNumber.list([0, 0, 0]))"] : stands
            }
            return arguments
        }
        // A width has two faces of what it holds between, and of what is
        // held where that is held by two.
        func pair(_ first: Reference, _ second: Reference?) -> String {
            second.map { "[\(text(first)), \(text($0))]" } ?? text(first)
        }
        var arguments = ["[\(pair(held, heldPair)), \(pair(target, targetPair))]"]
        if let about { arguments.append("about = \(text(about))") }
        if kind.takesDistance, distance != 0 {
            arguments.append("\(kind.distanceTitle.lowercased()) = \(ScriptNumber.length(distance))")
        }
        if kind.takesAngle, angle != 0 { arguments.append("angle = \(ScriptNumber.degrees(angle))") }
        if kind.takesFlip, let isFlipped { arguments.append("flipped = \(isFlipped)") }
        return arguments
    }
}

extension Feature.Datum {
    /// Its own arguments in the script: its references, then what differs
    /// from a new one's.
    func scriptArguments(_ name: (UUID?) -> String) -> [String] {
        let references = self.references.map { $0.scriptText(name) }
        var arguments = ["[" + references.joined(separator: ", ") + "]"]
        if offset != 0 { arguments.append("offset = \(ScriptNumber.length(offset))") }
        if angle != 0 { arguments.append("angle = \(ScriptNumber.degrees(angle))") }
        if isFlipped { arguments.append("flipped = true") }
        if let method { arguments.append("method = \(method.rawValue)") }
        if let size { arguments.append("size = \(ScriptNumber.length(size))") }
        return arguments
    }
}

extension Feature {
    /// The file a study is written in unless it was read from another.
    var standardStudyPath: String {
        DocumentPackage.standardPath(in: DocumentPackage.studiesFolder, named: label, extension: Cadmium.fileExtension)
    }

    /// The file a part in no other is written in unless it was read from another.
    var standardPartPath: String {
        DocumentPackage.standardPath(in: DocumentPackage.partsFolder, named: label, extension: Cadmium.fileExtension)
    }
}
